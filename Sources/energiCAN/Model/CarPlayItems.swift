import Foundation

/// Everything the CarPlay screen can show. No live speed, throttle, power or lean: Apple limits driving
/// task apps to one periodic refresh every 10 s ("no real-time engine data"), and at that rate those
/// numbers would be wrong most of the time. The phone's dash has them live.
/// The switch for each item is in Settings → CarPlay screen.
/// Stored as `carplay.<tab>.<id>` booleans; an item that was never switched uses its default.
enum CarPlayItems {
    enum Tab: String, CaseIterable, Identifiable {
        case ride, journey, trip, charge
        var id: String { rawValue }
        var name: String {
            switch self {
            case .ride: "Ride"
            case .journey: "Journey"
            case .trip: "Trip"
            case .charge: "Battery"
            }
        }
        /// SF Symbol for the tab bar.
        var symbol: String {
            switch self {
            case .ride: "gauge.with.dots.needle.67percent"
            case .journey: "flag.checkered"
            case .trip: "point.topleft.down.to.point.bottomright.curvepath"
            case .charge: "battery.100.bolt"
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let name: String
        var on = true
        /// A drawn gauge card rather than a text row.
        var card = false
        /// The text row that says the same as this card, shown instead when cards aren't available.
        var twin: String?
    }

    static func items(_ tab: Tab) -> [Item] {
        switch tab {
        case .ride: [
            Item(id: "signals", name: "Turn signal arrows", card: true, twin: "signal"),
            Item(id: "modeCard", name: "Ride mode card", card: true, twin: "mode"),
            Item(id: "battery", name: "Battery gauge", card: true, twin: "batteryText"),
            Item(id: "rangeCard", name: "Range card", card: true, twin: "range"),
            Item(id: "signal", name: "Turn signal (text)", on: false),
            Item(id: "mode", name: "Ride mode and regen (text)", on: false),
            Item(id: "batteryText", name: "Battery (% and kWh)"),
            Item(id: "range", name: "Range (text)", on: false),
            Item(id: "tripDist", name: "Trip distance"),
            Item(id: "sinceCharge", name: "Since charge"),
            Item(id: "batteryTemp", name: "Battery temperature"),
            Item(id: "motorTemp", name: "Motor temperature"),
            Item(id: "odometer", name: "Odometer"),
        ]
        case .journey: [
            Item(id: "rideDistCard", name: "Distance card", card: true, twin: "rideDist"),
            Item(id: "rideUsedCard", name: "Battery used card", card: true, twin: "rideUsed"),
            Item(id: "rideAvgCard", name: "Average consumption card", card: true, twin: "rideAvg"),
            Item(id: "rideSpeedCard", name: "Average speed card", card: true, twin: "avgSpeed"),
            Item(id: "rideDist", name: "Distance from the start", on: false),
            Item(id: "rideUsed", name: "Battery used (% and kWh)"),
            Item(id: "rideAvg", name: "Average consumption", on: false),
            Item(id: "avgSpeed", name: "Average speed", on: false),
            Item(id: "topSpeed", name: "Top speed"),
            Item(id: "rideThrottle", name: "Average throttle"),
            Item(id: "rideRegen", name: "Energy recovered by regen"),
            Item(id: "rideTime", name: "Ride time"),
            Item(id: "rideButton", name: "Start / Finish ride button"),
        ]
        case .trip: [
            Item(id: "graph", name: "Consumption graph", card: true),
            Item(id: "avgCard", name: "Average consumption gauge", card: true),
            Item(id: "tripDist", name: "Trip distance"),
            Item(id: "thisRide", name: "This ride"),
            Item(id: "sinceCharge", name: "Since charge"),
            Item(id: "lastRide", name: "Last ride", on: false),
            Item(id: "avg", name: "Average consumption"),
            Item(id: "rideTime", name: "Ride time (recorded ride)"),
            Item(id: "topSpeed", name: "Top speed (recorded ride)"),
            Item(id: "avgSpeed", name: "Average speed (recorded ride)"),
            Item(id: "odometer", name: "Odometer"),
        ]
        case .charge: [
            Item(id: "battery", name: "Battery gauge", card: true, twin: "batteryText"),
            Item(id: "energyCard", name: "Energy left card", card: true, twin: "batteryText"),
            Item(id: "power", name: "Charging power gauge", card: true, twin: "session"),
            Item(id: "session", name: "AC / DC and power"),
            Item(id: "eta", name: "Finish time"),
            Item(id: "batteryText", name: "Battery (text)", on: false),
            Item(id: "range", name: "Range"),
            Item(id: "batteryTemp", name: "Battery temperature (high)"),
            Item(id: "batteryTempLow", name: "Battery temperature (low)"),
            Item(id: "motorTemp", name: "Motor temperature"),
            Item(id: "inverterTemp", name: "Inverter temperature"),
            Item(id: "aux12", name: "12 V supply"),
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

    /// On in Settings, or standing in for a card that's on when cards can't be shown.
    static func rowShown(_ tab: Tab, _ id: String, cards: Bool) -> Bool {
        isOn(tab, id) || (!cards && items(tab).contains { $0.twin == id && isOn(tab, $0.id) })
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
