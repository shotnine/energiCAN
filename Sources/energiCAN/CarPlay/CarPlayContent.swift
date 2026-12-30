#if canImport(CarPlay)
import UIKit

/// What one CarPlay tab shows: gauge cards on top, text rows below. Compared between refreshes so
/// unchanged numbers don't cause an update, and so a changed layout rebuilds the list.
struct CarPlayPage: Equatable {
    struct Card: Equatable {
        var id: String
        var title: String
        var art: CarPlayArt
    }
    struct Row: Equatable {
        var id: String
        var title: String
        var detail: String
        /// Tapping it starts or finishes a ride.
        var tappable = false
    }
    var cards: [Card] = []
    var rows: [Row] = []

    /// What decides the list's shape: a change here rebuilds the sections, anything else updates in place.
    var layout: [String] { cards.map { "c:" + $0.id } + rows.map { ($0.tappable ? "b:" : "r:") + $0.id } }
}

enum CarPlayMode: Equatable { case offline, riding, charging }

@MainActor
enum CarPlayContent {
    static func mode(_ model: AppModel) -> CarPlayMode {
        guard model.dashboardStreaming || model.demo != nil else { return .offline }
        let s = model.charging.state.session
        return s == .ac || s == .dc ? .charging : .riding
    }

    /// Text for the dongle's state, for the offline page.
    static func status(_ t: BLETransport) -> String {
        switch t.state {
        case .poweredOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth not allowed"
        case .unsupported: "No Bluetooth"
        case .scanning: "Looking for the dongle…"
        case .connecting, .discovering: "Connecting…"
        case .ready: "Starting…"
        case .unknown, .idle: "Not connected"
        }
    }

    /// Finishing a ride takes two taps: the first arms it until this time.
    private static var finishArmedUntil: TimeInterval = 0
    static var finishArmed: Bool { Date().timeIntervalSince1970 < finishArmedUntil }

    /// The Start / Finish row was tapped.
    static func rideButtonTapped(_ model: AppModel) {
        let soc = model.signals.value(for: .soc)
        if model.rides.active == nil {
            finishArmedUntil = 0
            model.rides.start(soc: soc)
        } else if finishArmed {
            finishArmedUntil = 0
            model.rides.stop(soc: soc)
        } else {
            finishArmedUntil = Date().timeIntervalSince1970 + 10
        }
    }

    static func page(_ tab: CarPlayItems.Tab, _ model: AppModel, cards: Bool) -> CarPlayPage {
        // A recorded ride stays up through a dropped connection.
        guard mode(model) != .offline || (tab == .journey && model.rides.active != nil) else {
            let t = model.transport
            return CarPlayPage(rows: [
                .init(id: "status", title: "Bike", detail: status(t)),
                .init(id: "how", title: "To connect", detail: t.hasRememberedDevice
                      ? (CarPlayItems.connectButton ? "Tap Connect, or open energiCAN on your phone."
                                                     : "Open energiCAN on your phone.")
                      : "Open energiCAN on your phone and pick your dongle."),
            ])
        }
        var page = CarPlayPage()
        let f = Facts(model)
        for item in CarPlayItems.items(tab) {
            if item.card {
                guard cards, CarPlayItems.isOn(tab, item.id), let art = f.card(tab, item.id) else { continue }
                page.cards.append(.init(id: item.id, title: f.cardTitle(tab, item.id), art: art))
            } else if CarPlayItems.rowShown(tab, item.id, cards: cards), let detail = f.row(tab, item.id) {
                page.rows.append(.init(id: item.id, title: f.rowTitle(tab, item.id), detail: detail,
                                       tappable: item.id == "rideButton"))
            }
        }
        if model.demo != nil { page.rows.append(.init(id: "demo", title: "Demo", detail: "Simulated bike")) }
        if tab == .journey, model.rides.active == nil, !CarPlayItems.isOn(tab, "rideButton") {
            page.rows.insert(.init(id: "noRide", title: "No ride recording",
                                   detail: "Start one in energiCAN on your phone."), at: 0)
        }
        if page.cards.isEmpty, page.rows.isEmpty {
            page.rows.append(.init(id: "empty", title: "Nothing to show yet", detail: "Waiting for the bike's data."))
        }
        return page
    }
}

/// The numbers, read once per refresh, formatted the way the phone dash shows them.
@MainActor
private struct Facts {
    let model: AppModel
    let s: SignalStore
    let miles: Bool
    let fahrenheit: Bool
    let odo: Double?

    init(_ model: AppModel) {
        self.model = model
        s = model.signals
        let d = UserDefaults.standard
        miles = d.bool(forKey: "useMiles")
        fahrenheit = d.bool(forKey: "useFahrenheit")
        odo = model.signals.value(for: .odometer)
    }

    var charging: Bool { CarPlayContent.mode(model) == .charging }
    var speedUnit: String { miles ? "mph" : "km/h" }
    var distUnit: String { miles ? "mi" : "km" }

    func dist(_ km: Double?, decimals: Int = 0) -> String? {
        km.map { String(format: "%.\(decimals)f \(distUnit)", miles ? $0 / 1.609344 : $0) }
    }
    /// Values the bike hasn't sent for 3 minutes (a full read-round takes about one) are left out.
    static let maxAge: TimeInterval = 180
    func fresh(_ role: SignalRole) -> Double? { s.freshValue(for: role, maxAge: Self.maxAge) }
    func fresh(named name: String) -> Double? {
        guard let def = s.signals.first(where: { $0.name == name }), let r = s.readings[def.id],
              Date().timeIntervalSince1970 - r.time <= Self.maxAge else { return nil }
        return r.value
    }
    func temp(_ role: SignalRole) -> String? { fresh(role).map { Units.temperature($0, fahrenheit: fahrenheit) } }
    func cons(_ kWhPer100km: Double?) -> String? {
        kWhPer100km.map { String(format: "%.1f kWh/100 \(distUnit)", miles ? $0 * 1.609344 : $0) }
    }

    var soc: Double? { fresh(.soc) }
    var energyLeft: Double? { soc == nil ? nil : model.remainingKWh }
    var rangeKm: Double? { soc == nil ? nil : model.displayRangeKm }
    var batteryText: String? {
        let a = soc.map { "\(Int($0.rounded())) %" }
        let b = energyLeft.map { String(format: "%.1f kWh", $0) }
        let t = [a, b].compactMap { $0 }.joined(separator: " · ")
        return t.isEmpty ? nil : t
    }
    var spread: String? {
        guard let lo = fresh(.cellMin), let hi = fresh(.cellMax) else { return nil }
        return String(format: "%.0f mV", (hi - lo) * 1000)
    }
    var chargeKW: Double? { model.charging.eta?.kW ?? fresh(.chargePower) }
    var ride: Ride? { model.rides.active }
    func pct(_ v: Double?) -> String? { v.map { String(format: "%.0f %%", $0) } }
    /// "12 % · 2.31 kWh" since the ride started, either half on its own if that's all there is.
    var rideUsed: String? {
        let a = pct(ride?.socUsed.map { max(0, $0) }), b = ride?.energyKWh.map { String(format: "%.2f kWh", $0) }
        let t = [a, b].compactMap { $0 }.joined(separator: " · ")
        return t.isEmpty ? nil : t
    }
    var socTint: CarPlayArt.Tint { (soc ?? 100) <= 15 ? .hot : (soc ?? 100) <= 30 ? .high : .drive }

    var rangeTitle: String { UserDefaults.standard.bool(forKey: "range.conservative") ? "Range (safe)" : "Range" }

    // MARK: Cards

    func cardTitle(_ tab: CarPlayItems.Tab, _ id: String) -> String {
        switch id {
        case "battery": "Battery"
        case "power": "Charging"
        case "rangeCard": rangeTitle
        case "signals": switch model.blinker {
            case .left: "Left signal"
            case .right: "Right signal"
            case .hazard: "Hazards"
            case .off: "Signals"
        }
        case "modeCard": "Mode"
        case "energyCard": "Energy left"
        case "rideDistCard": "Distance"
        case "rideUsedCard": "Battery used"
        case "rideAvgCard": "Average use"
        case "rideSpeedCard": "Average speed"
        case "graph": "Consumption"
        case "avgCard": "Trip average"
        default: id
        }
    }

    func card(_ tab: CarPlayItems.Tab, _ id: String) -> CarPlayArt? {
        switch (tab, id) {
        case (_, "battery"):
            return .bar(soc.map { $0 / 100 }, value: soc.map { "\(Int($0.rounded()))" } ?? "–", unit: "%", tint: socTint)
        case (.charge, "power"):
            guard charging else { return nil }
            return .bar(chargeKW.map { $0 / (model.charging.state.session == .dc ? 25 : 12) },
                        value: chargeKW.map { String(format: "%.1f", $0) } ?? "–", unit: "kW", tint: .drive)
        case (_, "rangeCard"):
            return .number(rangeKm.map { "\(Int((miles ? $0 / 1.609344 : $0).rounded()))" } ?? "–", unit: distUnit, tint: .white)
        case (_, "signals"):
            let b = model.blinker
            return .signals(left: b == .left || b == .hazard, right: b == .right || b == .hazard)
        case (_, "modeCard"):
            let m = model.rideModes
            let tint: CarPlayArt.Tint = switch m.rideMap {
            case 1: .high
            case 2: .drive
            case 3: .regen
            default: .white
            }
            return .number(m.rideName ?? "–", unit: m.regenName.map { "Regen \($0)" } ?? "", tint: tint)
        case (_, "energyCard"):
            return .number(energyLeft.map { String(format: "%.1f", $0) } ?? "–", unit: "kWh", tint: socTint)
        case (_, "rideDistCard"):
            guard let r = ride else { return nil }
            return .number(String(format: "%.1f", miles ? r.distanceKm / 1.609344 : r.distanceKm), unit: distUnit, tint: .white)
        case (_, "rideUsedCard"):
            guard let r = ride else { return nil }
            return .number(r.socUsed.map { "\(Int(max(0, $0).rounded()))" } ?? "–", unit: "%", tint: .high)
        case (_, "rideAvgCard"):
            guard let r = ride else { return nil }
            return .number(r.whPerKm.map { String(format: "%.0f", miles ? $0 * 1.609344 : $0) } ?? "–",
                           unit: "Wh/\(distUnit)", tint: .drive)
        case (_, "rideSpeedCard"):
            guard let r = ride else { return nil }
            return .number(r.plausibleAvgMovingSpeedKmh.map { "\(Int((miles ? $0 / 1.609344 : $0).rounded()))" } ?? "–",
                           unit: speedUnit, tint: .white)
        case (_, "graph"):
            return .graph(model.trip.graph.map { miles ? $0 * 1.609344 : $0 }, label: "kWh/100 \(distUnit)")
        case (_, "avgCard"):
            let v = model.trip.avgKWhPer100(odo).map { miles ? $0 * 1.609344 : $0 }
            return .number(v.map { String(format: "%.1f", $0) } ?? "–", unit: "kWh/100 \(distUnit)", tint: .drive)
        default:
            return nil
        }
    }

    // MARK: Rows

    func rowTitle(_ tab: CarPlayItems.Tab, _ id: String) -> String {
        switch id {
        case "mode": "Mode"
        case "signal": "Turn signal"
        case "range": rangeTitle
        case "batteryText": "Battery"
        case "batteryTempLow": "Battery temp (low)"
        case "inverterTemp": "Inverter temp"
        case "aux12": "12 V supply"
        case "rideDist": "Distance"
        case "rideUsed": "Battery used"
        case "rideAvg": "Average consumption"
        case "rideThrottle": "Average throttle"
        case "rideRegen": "Recovered by regen"
        case "rideButton":
            ride == nil ? "Start ride" : CarPlayContent.finishArmed ? "Tap again to finish" : "Finish ride"
        case "tripDist": "Trip"
        case "odometer": "Odometer"
        case "batteryTemp": tab == .charge ? "Battery temp (high)" : "Battery temp"
        case "motorTemp": "Motor temp"
        case "spread": "Cell spread"
        case "thisRide": "This ride"
        case "sinceCharge": "Since charge"
        case "lastRide": "Last ride"
        case "avg": "Average"
        case "rideTime": "Ride time"
        case "topSpeed": "Top speed"
        case "avgSpeed": "Average speed"
        case "session": "Charging"
        case "eta":
            model.charging.eta.map { "\($0.targetPct) % at" } ?? "Finish"
        default: id
        }
    }

    func row(_ tab: CarPlayItems.Tab, _ id: String) -> String? {
        let t = model.trip
        switch id {
        case "mode":
            let m = model.rideModes
            let parts = [m.rideName, m.regenName.map { "regen \($0)" }].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case "signal":
            return switch model.blinker {
            case .off: "Off"
            case .left: "Left"
            case .right: "Right"
            case .hazard: "Hazards"
            }
        case "range":
            return dist(rangeKm)
        case "batteryText":
            return batteryText
        case "batteryTempLow":
            return temp(.batteryTempLow)
        case "inverterTemp":
            return fresh(named: "Inverter IGBT temp").map { Units.temperature($0, fahrenheit: fahrenheit) }
        case "aux12":
            return fresh(named: "12 V supply").map { String(format: "%.1f V", $0) }
        case "rideDist":
            return dist(ride?.distanceKm, decimals: 1)
        case "rideUsed":
            return rideUsed
        case "rideAvg":
            return ride?.whPerKm.map { Units.efficiency($0, miles: miles) }
        case "rideThrottle":
            return pct(ride?.avgThrottlePct)
        case "rideRegen":
            return ride?.regenKWh.map { String(format: "%.2f kWh", $0) }
        case "rideButton":
            return ride == nil ? "Records distance, battery use and averages from here"
                               : "Saves it to Rides on your phone"
        case "tripDist":
            return dist(t.trip(odo), decimals: 1)
        case "odometer":
            return dist(odo)
        case "batteryTemp":
            return temp(.batteryTemp)
        case "motorTemp":
            return temp(.motorTemp)
        case "spread":
            return spread
        case "thisRide":
            return dist(t.thisRide(odo), decimals: 1)
        case "sinceCharge":
            return dist(t.sinceCharge(odo), decimals: 1)
        case "lastRide":
            return dist(t.lastRideKm, decimals: 1)
        case "avg":
            return cons(t.avgKWhPer100(odo))
        case "rideTime":
            guard let r = model.rides.active else { return nil }
            let m = Int(Date().timeIntervalSince(r.start) / 60)
            return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
        case "topSpeed":
            guard let r = model.rides.active, r.maxSpeedKmh > 0 else { return nil }
            return "\(Int((miles ? r.maxSpeedKmh / 1.609344 : r.maxSpeedKmh).rounded())) \(speedUnit)"
        case "avgSpeed":
            guard let v = model.rides.active?.plausibleAvgMovingSpeedKmh else { return nil }
            return "\(Int((miles ? v / 1.609344 : v).rounded())) \(speedUnit)"
        case "session":
            guard charging else { return nil }
            let dc = model.charging.state.session == .dc
            return (dc ? "DC" : "AC") + (chargeKW.map { String(format: " · %.1f kW", $0) } ?? "")
        case "eta":
            guard charging, let eta = model.charging.eta else { return nil }
            let f = DateFormatter()
            f.timeStyle = .short
            f.dateStyle = .none
            let h = eta.minutes / 60, m = eta.minutes % 60
            return "\(f.string(from: eta.finish)) (\(h > 0 ? "\(h) h \(m) min" : "\(m) min"))"
        default:
            return nil
        }
    }
}
#endif
