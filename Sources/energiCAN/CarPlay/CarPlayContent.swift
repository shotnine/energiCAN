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
    }
    var cards: [Card] = []
    var rows: [Row] = []

    /// What decides the list's shape: a change here rebuilds the sections, anything else updates in place.
    var layout: [String] { cards.map { "c:" + $0.id } + rows.map { "r:" + $0.id } }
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

    static func page(_ tab: CarPlayItems.Tab, _ model: AppModel, cards: Bool) -> CarPlayPage {
        guard mode(model) != .offline else {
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
        for item in CarPlayItems.items(tab) where CarPlayItems.isOn(tab, item.id) {
            if item.card {
                guard cards, let art = f.card(tab, item.id) else { continue }
                page.cards.append(.init(id: item.id, title: f.cardTitle(tab, item.id), art: art))
            } else if let detail = f.row(tab, item.id) {
                page.rows.append(.init(id: item.id, title: f.rowTitle(tab, item.id), detail: detail))
            }
        }
        if model.demo != nil { page.rows.append(.init(id: "demo", title: "Demo", detail: "Simulated bike")) }
        if tab == .charge, mode(model) != .charging {
            page.rows.insert(.init(id: "plug", title: "Charging", detail: "Not plugged in"), at: 0)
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
    func temp(_ role: SignalRole) -> String? { s.value(for: role).map { Units.temperature($0, fahrenheit: fahrenheit) } }
    func cons(_ kWhPer100km: Double?) -> String? {
        kWhPer100km.map { String(format: "%.1f kWh/100 \(distUnit)", miles ? $0 * 1.609344 : $0) }
    }

    var soc: Double? { s.value(for: .soc) }
    var batteryText: String? {
        let a = soc.map { "\(Int($0.rounded())) %" }
        let b = model.remainingKWh.map { String(format: "%.1f kWh", $0) }
        let t = [a, b].compactMap { $0 }.joined(separator: " · ")
        return t.isEmpty ? nil : t
    }
    var speed: Double? { model.currentSpeedKmh.map { miles ? $0 / 1.609344 : $0 } }
    var spread: String? {
        guard let lo = s.value(for: .cellMin), let hi = s.value(for: .cellMax) else { return nil }
        return String(format: "%.0f mV", (hi - lo) * 1000)
    }
    var chargeKW: Double? { model.charging.eta?.kW ?? s.value(for: .chargePower) }
    var instant: Double? {
        guard let p = model.currentPowerKW, let v = model.currentSpeedKmh, v > 5 else { return nil }
        return p * 1000 / v / 10
    }
    var socTint: CarPlayArt.Tint { (soc ?? 100) <= 15 ? .hot : (soc ?? 100) <= 30 ? .high : .drive }

    // MARK: Cards

    func cardTitle(_ tab: CarPlayItems.Tab, _ id: String) -> String {
        switch id {
        case "speed": "Speed"
        case "battery": "Battery"
        case "power": tab == .charge ? "Charging" : "Power"
        case "lean": "Lean"
        case "signals": switch model.blinker {
            case .left: "Left signal"
            case .right: "Right signal"
            case .hazard: "Hazards"
            case .off: "Signals"
        }
        case "graph": "Consumption"
        case "avgCard": "Trip average"
        default: id
        }
    }

    func card(_ tab: CarPlayItems.Tab, _ id: String) -> CarPlayArt? {
        switch (tab, id) {
        case (_, "speed"):
            return .number(speed.map { "\(Int($0.rounded()))" } ?? "–", unit: speedUnit, tint: .white)
        case (_, "battery"):
            return .bar(soc.map { $0 / 100 }, value: soc.map { "\(Int($0.rounded()))" } ?? "–", unit: "%", tint: socTint)
        case (.charge, "power"):
            guard charging else { return nil }
            return .bar(chargeKW.map { $0 / (model.charging.state.session == .dc ? 25 : 12) },
                        value: chargeKW.map { String(format: "%.1f", $0) } ?? "–", unit: "kW", tint: .drive)
        case (_, "power"):
            return .power(model.currentPowerKW, driveMax: 110, regenMax: 30, unit: "kW")
        case (_, "lean"):
            return .lean(model.freshTilt?.roll)
        case (_, "signals"):
            let b = model.blinker
            return .signals(left: b == .left || b == .hazard, right: b == .right || b == .hazard)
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
        case "angles": "Lean / pitch"
        case "range": UserDefaults.standard.bool(forKey: "range.conservative") ? "Range (safe)" : "Range"
        case "speedText": "Speed"
        case "batteryText": "Battery"
        case "powerText": (model.currentPowerKW ?? 0) < 0 ? "Regen" : "Power"
        case "tripDist": "Trip"
        case "odometer": "Odometer"
        case "batteryTemp": "Battery temp"
        case "motorTemp": "Motor temp"
        case "spread": "Cell spread"
        case "thisRide": "This ride"
        case "sinceCharge": "Since charge"
        case "lastRide": "Last ride"
        case "avg": "Average"
        case "now": "Now"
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
        case "angles":
            guard let tilt = model.freshTilt else { return nil }
            let side = tilt.roll > 0.5 ? " right" : tilt.roll < -0.5 ? " left" : ""
            return String(format: "%.0f°%@ · pitch %.0f°", abs(tilt.roll), side, tilt.pitch)
        case "range":
            return dist(model.displayRangeKm)
        case "speedText":
            return speed.map { "\(Int($0.rounded())) \(speedUnit)" }
        case "batteryText":
            return batteryText
        case "powerText":
            return model.currentPowerKW.map { String(format: "%.1f kW", abs($0)) }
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
        case "now":
            return cons(instant)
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
