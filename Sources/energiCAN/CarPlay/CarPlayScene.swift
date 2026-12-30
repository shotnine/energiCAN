#if canImport(CarPlay)
import CarPlay
import UIKit

/// The CarPlay screen: a tab bar with Ride, Journey, Trip and Battery lists (each can be turned off in
/// Settings → CarPlay screen). Each list has drawn gauge cards on top (iOS 26) and text rows
/// below, every one of them optional. Without bike data each tab says how to connect.
/// A Connect / Disconnect button sits at the top right. Alerts (CPAlertTemplate) come up for a
/// forgotten turn signal and for the rider's battery % alerts.
///
/// CarPlay only lets "driving task" apps use Apple's templates (no custom drawing in the view),
/// so the gauges are images drawn by CarPlayArt and shown in list cards. The scene only connects
/// when the app is signed with the com.apple.developer.carplay-driving-task entitlement.
/// The scene is declared in Support/Info.plist (UIApplicationSceneManifest → CarPlay role).
@MainActor
@objc(EnergiCANCarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CPInterfaceController?
    private var timer: Timer?

    /// One tab's list and what it showed last.
    private final class TabState {
        let tab: CarPlayItems.Tab
        let template: CPListTemplate
        var page: CarPlayPage?
        var cardRow: CPListImageRowItem?
        /// CPListImageRowItemCardElement on iOS 26 (held as AnyObject so the class builds for iOS 17).
        var cardElements: [String: (card: CarPlayPage.Card, element: AnyObject)] = [:]
        var rows: [String: CPListItem] = [:]
        var lastPush: TimeInterval = 0
        var button: String?
        init(tab: CarPlayItems.Tab, template: CPListTemplate) {
            self.tab = tab
            self.template = template
        }
    }
    private var tabs: [TabState] = []
    private var shownTabs: [CarPlayItems.Tab] = []
    private var cardsOn = false
    /// Things that happen rather than numbers that drift: a change here shows at once.
    private struct Events: Equatable {
        var mode: CarPlayMode
        var blinker: AppModel.Blinker
        var rideMap: Int?
        var regenMap: Int?
        var recording: Bool
        var finishArmed: Bool
        @MainActor init(_ m: AppModel) {
            mode = CarPlayContent.mode(m)
            blinker = m.blinker
            rideMap = m.rideModes.rideMap
            regenMap = m.rideModes.regenMap
            recording = m.rides.active != nil
            finishArmed = CarPlayContent.finishArmed
        }
    }
    private var lastEvents: Events?
    /// Apple's CarPlay Developer Guide: driving task apps must not periodically refresh data items
    /// more than once every 10 seconds.
    private static let refreshInterval: TimeInterval = 10

    private var alert: CPAlertTemplate?
    private var alertKind: AlertKind?
    private var alertShownAt: TimeInterval = 0
    private var lastBatteryMessage: String?
    enum AlertKind { case signal, battery }

    // MARK: Scene

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        // Don't replay a battery alert that already fired before CarPlay connected.
        lastBatteryMessage = AppModel.shared.batteryAlerts.message

        // Crash guard for the gauge cards: the flag is set while they're first shown and cleared
        // a few seconds later. Still set at the next connect means CarPlay went down with them.
        let d = UserDefaults.standard
        if d.bool(forKey: CarPlayItems.cardsGuardKey) {
            d.set(true, forKey: CarPlayItems.cardsBlockedKey)
            d.set(false, forKey: CarPlayItems.cardsGuardKey)
        }
        buildRoot()
        if cardsOn {
            d.set(true, forKey: CarPlayItems.cardsGuardKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                UserDefaults.standard.set(false, forKey: CarPlayItems.cardsGuardKey)
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        timer?.invalidate()
        timer = nil
        interface = nil
        tabs = []
        alert = nil
        alertKind = nil
        lastEvents = nil
    }

    private static var cardsAvailable: Bool {
        if #available(iOS 26.0, *) { return CarPlayItems.cardsWanted && !CarPlayItems.cardsBlocked }
        return false
    }

    /// CarPlay throws an exception for more tabs than it allows the app.
    private static var wantedTabs: [CarPlayItems.Tab] {
        Array(CarPlayItems.tabs.prefix(max(1, CPTabBarTemplate.maximumTabCount)))
    }

    /// Makes the tab bar (or a single list) from the tabs turned on in Settings.
    private func buildRoot() {
        guard let interface else { return }
        shownTabs = Self.wantedTabs
        cardsOn = Self.cardsAvailable
        tabs = shownTabs.map { tab in
            let t = CPListTemplate(title: tab.name, sections: [])
            t.tabTitle = tab.name
            t.tabImage = UIImage(systemName: tab.symbol)
            return TabState(tab: tab, template: t)
        }
        lastEvents = Events(AppModel.shared)
        for s in tabs { fill(s, force: true) }
        let root: CPTemplate = tabs.count > 1
            ? CPTabBarTemplate(templates: tabs.map(\.template))
            : tabs[0].template
        interface.setRootTemplate(root, animated: false, completion: nil)
    }

    // MARK: Refresh

    /// Checks every second, but a tab's numbers change at most every 10 s (refreshInterval). Events
    /// (turn signal, ride mode, charging, connection, ride started or finished) and rows that come
    /// or go show at once.
    private func refresh() {
        let model = AppModel.shared
        if Self.wantedTabs != shownTabs || Self.cardsAvailable != cardsOn {
            buildRoot()
        } else {
            let events = Events(model)
            let urgent = events != lastEvents
            lastEvents = events
            for s in tabs { fill(s, urgent: urgent) }
        }
        updateAlerts(model, now: Date().timeIntervalSince1970)
    }

    private func fill(_ s: TabState, force: Bool = false, urgent: Bool = false) {
        let model = AppModel.shared
        let page = CarPlayContent.page(s.tab, model, cards: cardsOn)
        updateButton(s)
        let now = Date().timeIntervalSince1970
        guard force || page != s.page else { return }
        let reshape = force || page.layout != s.page?.layout
        guard reshape || urgent || now - s.lastPush >= Self.refreshInterval else { return }
        if reshape { rebuild(s, page) } else { update(s, page) }
        s.page = page
        s.lastPush = now
    }

    /// New sections: the card row (if any cards), then the text rows.
    private func rebuild(_ s: TabState, _ page: CarPlayPage) {
        var sections: [CPListSection] = []
        s.cardElements = [:]
        s.cardRow = nil
        if #available(iOS 26.0, *), !page.cards.isEmpty {
            let elements = page.cards.map { card -> CPListImageRowItemCardElement in
                let e = cardElement(card)
                s.cardElements[card.id] = (card, e)
                return e
            }
            let row = CPListImageRowItem(text: nil, cardElements: elements, allowsMultipleLines: true)
            s.cardRow = row
            sections.append(CPListSection(items: [row]))
        }
        s.rows = [:]
        let items = page.rows.map { r -> CPListItem in
            let item = CPListItem(text: r.title, detailText: r.detail)
            if r.tappable {
                item.handler = { [weak self] _, done in
                    MainActor.assumeIsolated {
                        CarPlayContent.rideButtonTapped(AppModel.shared)
                        if let self { for t in self.tabs where t.tab == .journey { self.fill(t, urgent: true) } }
                    }
                    done()
                }
            }
            s.rows[r.id] = item
            return item
        }
        if !items.isEmpty { sections.append(CPListSection(items: items)) }
        s.template.updateSections(sections)
    }

    /// Same shape: change only the text and the cards whose numbers moved.
    private func update(_ s: TabState, _ page: CarPlayPage) {
        let old = Dictionary(uniqueKeysWithValues: (s.page?.rows ?? []).map { ($0.id, $0) })
        for r in page.rows where old[r.id] != r {
            guard let item = s.rows[r.id] else { continue }
            item.setText(r.title)
            item.setDetailText(r.detail)
        }
        if #available(iOS 26.0, *), let row = s.cardRow {
            var changed = false
            let elements: [CPListImageRowItemElement] = page.cards.map { card in
                if let have = s.cardElements[card.id], have.card == card, let e = have.element as? CPListImageRowItemElement { return e }
                changed = true
                let e = cardElement(card)
                s.cardElements[card.id] = (card, e)
                return e
            }
            if changed { row.elements = elements }
        }
    }

    @available(iOS 26.0, *)
    private func cardElement(_ card: CarPlayPage.Card) -> CPListImageRowItemCardElement {
        let size = CPListImageRowItemCardElement.maximumFullHeightImageSize
        let scale = interface?.carTraitCollection.displayScale ?? 2
        let image = card.art.image(size: size.width > 0 ? size : CGSize(width: 160, height: 160), scale: scale)
        return CPListImageRowItemCardElement(image: image, showsImageFullHeight: true,
                                             title: card.title, subtitle: nil,
                                             tintColor: UIColor(white: 0.12, alpha: 1))
    }

    /// Connect while there's a remembered dongle and nothing connected; Disconnect while
    /// connecting or connected. Hidden in a demo and when turned off in Settings.
    private func updateButton(_ s: TabState) {
        let model = AppModel.shared
        let t = model.transport
        var title: String?
        if CarPlayItems.connectButton, model.demo == nil {
            switch t.state {
            case .idle, .unknown: title = t.hasRememberedDevice ? "Connect" : nil
            case .scanning, .connecting, .discovering, .ready: title = "Disconnect"
            case .poweredOff, .unauthorized, .unsupported: title = nil
            }
        }
        guard title != s.button else { return }
        s.button = title
        guard let title else {
            s.template.trailingNavigationBarButtons = []
            return
        }
        s.template.trailingNavigationBarButtons = [CPBarButton(title: title) { _ in
            MainActor.assumeIsolated {
                let t = AppModel.shared.transport
                if title == "Connect" { _ = t.reconnectLast() } else { t.disconnect() }
            }
        }]
    }

    // MARK: Alerts

    private func updateAlerts(_ model: AppModel, now: TimeInterval) {
        // Battery alert: show each new message once, for 8 s.
        let msg = model.batteryAlerts.message
        if let msg, msg != lastBatteryMessage {
            lastBatteryMessage = msg
            present(.battery, title: msg)
        } else if msg == nil {
            lastBatteryMessage = nil
        }
        if alertKind == .battery, now - alertShownAt > 8 { dismissAlert() }

        // Forgotten turn signal: up while the app thinks it's forgotten, gone when it's off.
        let live = model.dashboardStreaming || model.demo != nil
        if live, model.blinkerAlerts.nagging, model.blinker != .off {
            if alertKind == nil { present(.signal, title: signalText(model.blinker)) }
        } else if alertKind == .signal {
            dismissAlert()
        }
    }

    private func signalText(_ b: AppModel.Blinker) -> String {
        switch b {
        case .left: "Left turn signal still on"
        case .right: "Right turn signal still on"
        case .hazard: "Hazard lights on"
        case .off: "Turn signal still on"
        }
    }

    private func present(_ kind: AlertKind, title: String) {
        guard let interface else { return }
        if alert != nil {
            // One alert at a time: a battery alert replaces a signal alert, not the other way round.
            guard kind == .battery else { return }
            dismissAlert()
        }
        let a = CPAlertTemplate(titleVariants: [title], actions: [
            CPAlertAction(title: "OK", style: .default) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissAlert() }
            },
        ])
        alert = a
        alertKind = kind
        alertShownAt = Date().timeIntervalSince1970
        interface.presentTemplate(a, animated: true, completion: nil)
    }

    private func dismissAlert() {
        guard alert != nil else { return }
        alert = nil
        alertKind = nil
        interface?.dismissTemplate(animated: true, completion: nil)
    }
}
#endif
