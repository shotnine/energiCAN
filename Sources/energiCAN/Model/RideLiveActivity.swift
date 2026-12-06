import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Keeps the Lock Screen / Dynamic Island Live Activity in step with the bike.
///
/// Only the App Store build has the widget extension that draws it (the sideloaded build
/// can't carry one), so it's offered only when Info.plist says Live Activities are supported.
/// Updates go out when a shown number changes, at most every 5 s, plus a refresh each minute
/// so the stale marker doesn't appear while data is flowing.
@MainActor
final class RideLiveActivity {
    static var supported: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true
    }

    #if canImport(ActivityKit)
    private var activity: Activity<RideActivityAttributes>?
    private var lastState: RideActivityAttributes.ContentState?
    private var lastSent: TimeInterval = 0
    private var lastData: TimeInterval = 0
    #endif

    func update(model: AppModel) {
        #if canImport(ActivityKit)
        guard Self.supported else { return }
        let d = UserDefaults.standard
        let enabled = d.bool(forKey: "liveActivity.enabled")
        let now = Date().timeIntervalSince1970
        let range = model.displayRangeKm
        let soc = model.signals.value(for: .soc)
        let live = model.dashboardStreaming || model.demo != nil
        if live && (range != nil || soc != nil) { lastData = now }

        // End it when turned off, or after 3 minutes without bike data.
        guard enabled, now - lastData < 180 else { end(); return }
        guard live, range != nil || soc != nil else { return }

        let miles = d.bool(forKey: "useMiles")
        let showEnergy = d.object(forKey: "liveActivity.energy") as? Bool ?? true
        let session = model.charging.state.session
        var state = RideActivityAttributes.ContentState(
            range: range.map { Int((miles ? $0 / 1.609344 : $0).rounded()) },
            miles: miles,
            rangeKind: d.bool(forKey: "range.conservative") ? "safe" : "bike",
            soc: soc.map { Int($0.rounded()) },
            kWh: showEnergy ? model.remainingKWh.map { ($0 * 10).rounded() / 10 } : nil,
            charging: session == .ac || session == .dc,
            updated: Date())

        if activity == nil {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activity = try? Activity.request(
                attributes: RideActivityAttributes(),
                content: .init(state: state, staleDate: Date().addingTimeInterval(180)))
            lastState = state
            lastSent = now
            return
        }
        // Compare without the timestamp.
        var prev = lastState
        prev?.updated = state.updated
        let changed = prev != state
        guard (changed && now - lastSent >= 5) || now - lastSent >= 60 else { return }
        state.updated = Date()
        lastState = state
        lastSent = now
        let a = activity
        Task { await a?.update(.init(state: state, staleDate: Date().addingTimeInterval(180))) }
        #endif
    }

    func end() {
        #if canImport(ActivityKit)
        guard let a = activity else { return }
        activity = nil
        lastState = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
        #endif
    }
}
