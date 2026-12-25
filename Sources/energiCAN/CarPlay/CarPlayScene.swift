#if canImport(CarPlay)
import CarPlay
import UIKit

/// The CarPlay screen: one information template that shows the ride numbers, switches to the
/// charge numbers while plugged in, and says how to connect when there's no bike data.
/// Alerts (CPAlertTemplate) come up for a forgotten turn signal and for the rider's battery % alerts.
///
/// CarPlay only lets "driving task" apps use Apple's templates (no custom drawing), and it only
/// connects this scene when the app is signed with the com.apple.developer.carplay-driving-task
/// entitlement, which Apple grants on request. Without it this code never runs.
/// The scene is declared in Support/Info.plist (UIApplicationSceneManifest → CarPlay role).
@MainActor
@objc(EnergiCANCarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CPInterfaceController?
    private var info: CPInformationTemplate?
    private var timer: Timer?
    private var lastContent: CarPlayContent?
    private var lastPush: TimeInterval = 0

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
        let content = CarPlayContent.make(AppModel.shared)
        let t = CPInformationTemplate(title: "energiCAN", layout: .twoColumn,
                                      items: content.items, actions: actions(for: content))
        info = t
        lastContent = content
        lastPush = Date().timeIntervalSince1970
        interfaceController.setRootTemplate(t, animated: false, completion: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        timer?.invalidate()
        timer = nil
        interface = nil
        info = nil
        alert = nil
        alertKind = nil
        lastContent = nil
    }

    // MARK: Refresh

    /// Runs every second. The screen changes at most every 2 s (CarPlay throttles template updates),
    /// at once when the screen switches between riding, charging and not connected.
    private func refresh() {
        let model = AppModel.shared
        let content = CarPlayContent.make(model)
        let now = Date().timeIntervalSince1970
        if content != lastContent, let info,
           content.mode != lastContent?.mode || now - lastPush >= 2 {
            info.items = content.items
            if content.mode != lastContent?.mode || content.canConnect != lastContent?.canConnect {
                info.actions = actions(for: content)
            }
            lastContent = content
            lastPush = now
        }
        updateAlerts(model, now: now)
    }

    private func actions(for c: CarPlayContent) -> [CPTextButton] {
        guard c.mode == .offline, c.canConnect else { return [] }
        return [CPTextButton(title: "Connect", textStyle: .confirm) { _ in
            MainActor.assumeIsolated { _ = AppModel.shared.transport.reconnectLast() }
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

/// What the CarPlay information template shows, compared between refreshes so unchanged
/// numbers don't cause an update.
struct CarPlayContent: Equatable {
    enum Mode { case offline, riding, charging }
    var mode: Mode
    var rows: [Row]
    var canConnect = false

    struct Row: Equatable {
        var title: String
        var detail: String
    }

    var items: [CPInformationItem] { rows.map { CPInformationItem(title: $0.title, detail: $0.detail) } }

    @MainActor
    static func make(_ model: AppModel) -> CarPlayContent {
        let d = UserDefaults.standard
        let miles = d.bool(forKey: "useMiles")
        let fahrenheit = d.bool(forKey: "useFahrenheit")
        let s = model.signals
        let live = model.dashboardStreaming || model.demo != nil

        guard live else {
            let t = model.transport
            let status: String = switch t.state {
            case .poweredOff: "Bluetooth is off"
            case .unauthorized: "Bluetooth not allowed"
            case .unsupported: "No Bluetooth"
            case .scanning: "Looking for the dongle…"
            case .connecting, .discovering: "Connecting…"
            case .ready: "Starting…"
            case .unknown, .idle: "Not connected"
            }
            return CarPlayContent(mode: .offline, rows: [
                Row(title: "Bike", detail: status),
                Row(title: "To connect", detail: t.hasRememberedDevice
                    ? "Tap Connect, or open energiCAN on your phone."
                    : "Open energiCAN on your phone and pick your dongle."),
            ], canConnect: t.hasRememberedDevice && (t.state == .idle || t.state == .unknown))
        }

        func temp(_ role: SignalRole) -> String? {
            s.value(for: role).map { Units.temperature($0, fahrenheit: fahrenheit) }
        }
        let soc = s.value(for: .soc).map { "\(Int($0.rounded())) %" }
        let kWh = model.remainingKWh.map { String(format: "%.1f kWh", $0) }
        let battery = [soc, kWh].compactMap { $0 }.joined(separator: " · ")
        let spread: String? = {
            guard let lo = s.value(for: .cellMin), let hi = s.value(for: .cellMax) else { return nil }
            return String(format: "%.0f mV", (hi - lo) * 1000)
        }()

        var rows: [Row] = []
        func add(_ title: String, _ detail: String?) {
            if let detail, !detail.isEmpty { rows.append(Row(title: title, detail: detail)) }
        }

        let session = model.charging.state.session
        if session == .ac || session == .dc {
            let eta = model.charging.eta
            let kW = eta?.kW ?? s.value(for: .chargePower)
            add("Charging", (session == .dc ? "DC" : "AC") + (kW.map { String(format: " · %.1f kW", $0) } ?? ""))
            add("Battery", battery)
            if let eta {
                let f = DateFormatter()
                f.timeStyle = .short
                f.dateStyle = .none
                let h = eta.minutes / 60, m = eta.minutes % 60
                let left = h > 0 ? "\(h) h \(m) min" : "\(m) min"
                add("\(eta.targetPct) % at", "\(f.string(from: eta.finish)) (\(left))")
            }
            add("Battery temp", temp(.batteryTemp))
            add("Cell spread", spread)
            return CarPlayContent(mode: .charging, rows: rows)
        }

        add("Battery", battery)
        if let r = model.displayRangeKm {
            let v = Int((miles ? r / 1.609344 : r).rounded())
            add(d.bool(forKey: "range.conservative") ? "Range (safe)" : "Range", "\(v) \(miles ? "mi" : "km")")
        }
        if let p = model.currentPowerKW {
            add(p < 0 ? "Regen" : "Power", String(format: "%.1f kW", abs(p)))
        }
        add("Battery temp", temp(.batteryTemp))
        add("Motor temp", temp(.motorTemp))
        add("Cell spread", spread)
        if model.demo != nil { add("Demo", "Simulated bike") }
        return CarPlayContent(mode: .riding, rows: rows)
    }
}
#endif
