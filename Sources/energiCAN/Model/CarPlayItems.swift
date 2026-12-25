import Foundation

/// Everything the CarPlay screen can show, with the switch for each in Settings → CarPlay screen.
/// Stored as `carplay.<tab>.<id>` booleans; an item that was never switched uses its default.
enum CarPlayItems {
    enum Tab: String, CaseIterable, Identifiable {
        case ride, trip, charge
        var id: String { rawValue }
        var name: String {
            switch self {
            case .ride: "Ride"
            case .trip: "Trip"
            case .charge: "Charge"
            }
        }
        /// SF Symbol for the tab bar.
        var symbol: String {
            switch self {
            case .ride: "gauge.with.dots.needle.67percent"
            case .trip: "point.topleft.down.to.point.bottomright.curvepath"
            case .charge: "bolt.car"
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let name: String
        var on = true
        /// A drawn gauge card rather than a text row.
        var card = false
    }

    static func items(_ tab: Tab) -> [Item] {
        switch tab {
        case .ride: [
            Item(id: "speed", name: "Speed gauge", card: true),
            Item(id: "battery", name: "Battery gauge", card: true),
            Item(id: "power", name: "Power / regen gauge", card: true),
            Item(id: "lean", name: "Lean angle gauge", card: true),
            Item(id: "signals", name: "Turn signal arrows", card: true),
            Item(id: "mode", name: "Ride mode and regen"),
            Item(id: "signal", name: "Turn signal (text)", on: false),
            Item(id: "angles", name: "Lean and pitch angles"),
            Item(id: "range", name: "Range"),
            Item(id: "speedText", name: "Speed (text)", on: false),
            Item(id: "batteryText", name: "Battery (text)", on: false),
            Item(id: "powerText", name: "Power (text)", on: false),
            Item(id: "tripDist", name: "Trip distance"),
            Item(id: "odometer", name: "Odometer"),
            Item(id: "batteryTemp", name: "Battery temperature"),
            Item(id: "motorTemp", name: "Motor temperature"),
            Item(id: "spread", name: "Cell spread", on: false),
        ]
        case .trip: [
            Item(id: "graph", name: "Consumption graph", card: true),
            Item(id: "avgCard", name: "Average consumption gauge", card: true),
            Item(id: "tripDist", name: "Trip distance"),
            Item(id: "thisRide", name: "This ride"),
            Item(id: "sinceCharge", name: "Since charge"),
            Item(id: "lastRide", name: "Last ride", on: false),
            Item(id: "avg", name: "Average consumption"),
            Item(id: "now", name: "Consumption now"),
            Item(id: "rideTime", name: "Ride time (recorded ride)"),
            Item(id: "topSpeed", name: "Top speed (recorded ride)"),
            Item(id: "avgSpeed", name: "Average speed (recorded ride)"),
            Item(id: "odometer", name: "Odometer"),
        ]
        case .charge: [
            Item(id: "battery", name: "Battery gauge", card: true),
            Item(id: "power", name: "Charging power gauge", card: true),
            Item(id: "session", name: "AC / DC and power"),
            Item(id: "batteryText", name: "Battery (text)"),
            Item(id: "eta", name: "Finish time"),
            Item(id: "batteryTemp", name: "Battery temperature"),
            Item(id: "spread", name: "Cell spread"),
        ]
        }
    }

    static func key(_ tab: Tab, _ id: String) -> String { "carplay.\(tab.rawValue).\(id)" }

    static func isOn(_ tab: Tab, _ id: String) -> Bool {
        let d = UserDefaults.standard
        if let v = d.object(forKey: key(tab, id)) as? Bool { return v }
        return items(tab).first { $0.id == id }?.on ?? false
    }

    static func tabKey(_ tab: Tab) -> String { "carplay.tab.\(tab.rawValue)" }

    /// The tabs shown, in order. At least Ride, so the screen is never empty.
    static var tabs: [Tab] {
        let d = UserDefaults.standard
        let on = Tab.allCases.filter { d.object(forKey: tabKey($0)) as? Bool ?? true }
        return on.isEmpty ? [.ride] : on
    }

    /// Connect / Disconnect button at the top right of every tab.
    static let connectButtonKey = "carplay.connectButton"
    static var connectButton: Bool { UserDefaults.standard.object(forKey: connectButtonKey) as? Bool ?? true }

    /// Gauges are drawn images in CarPlay list cards (iOS 26). Apple doesn't say whether driving-task
    /// apps may use them, so if CarPlay ever goes down while they're being set up the next connect
    /// turns them off by itself (`cardsBlocked`), and this switch turns them off by hand.
    static let cardsKey = "carplay.cards"
    static let cardsGuardKey = "carplay.cardsSettingUp"
    static let cardsBlockedKey = "carplay.cardsBlocked"
    static var cardsWanted: Bool { UserDefaults.standard.object(forKey: cardsKey) as? Bool ?? true }
    static var cardsBlocked: Bool { UserDefaults.standard.bool(forKey: cardsBlockedKey) }
}
