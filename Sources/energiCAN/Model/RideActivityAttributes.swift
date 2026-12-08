import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// What the Lock Screen / Dynamic Island Live Activity shows. Shared with the widget extension
/// (Sources/energiCANWidget links to this file), so keep it free of app-only types.
struct RideActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Range in the rider's unit (km or mi), already rounded.
        var range: Int?
        var miles: Bool
        /// "safe" when it's the app's conservative estimate, "bike" for the bike's own figure.
        var rangeKind: String
        var soc: Int?
        /// Energy left, kWh (nil when the rider hid it).
        var kWh: Double?
        var charging: Bool
        /// "left", "right" or "hazard" while a turn signal is on (nil when off or hidden).
        var signal: String? = nil
        /// While charging (and the rider wants it): the % the charge stops at, when it's expected
        /// to get there, and the charge power. chargeTarget set = show the charge view.
        var chargeTarget: Int? = nil
        var chargeEnd: Date? = nil
        var chargeKW: Double? = nil
        var updated: Date
    }
}
#endif
