import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Keeps the Lock Screen / Dynamic Island Live Activity in step with the bike.
///
/// The widget extension that draws it is Sources/energiCANWidget, in both the xtool and App Store
/// builds. It's offered only when Info.plist says Live Activities are supported.
/// Updates go out when a shown number changes, at most every 5 s (turn signals within a second), plus a refresh each minute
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
        let signal: String? = (d.object(forKey: "liveActivity.signals") as? Bool ?? true) ? {
            switch model.blinker {
            case .left: "left"
            case .right: "right"
            case .hazard: "hazard"
            case .off: nil
            }
        }() : nil
        let chargingNow = session == .ac || session == .dc
        let chargeView = chargingNow && (d.object(forKey: "liveActivity.charge") as? Bool ?? true)
        let eta = chargeView ? model.charging.eta : nil
        var chargeEnd = eta.map { Date(timeIntervalSince1970: (($0.finish.timeIntervalSince1970) / 60).rounded() * 60) }
        // Keep the finish time steady unless it moves by 2 minutes or more; the widget's
        // countdown runs by itself, so small drifts aren't worth an update.
        if let old = lastState?.chargeEnd, let new = chargeEnd, abs(old.timeIntervalSince(new)) < 120 { chargeEnd = old }
        var state = RideActivityAttributes.ContentState(
            range: range.map { Int((miles ? $0 / 1.609344 : $0).rounded()) },
            miles: miles,
            rangeKind: d.bool(forKey: "range.conservative") ? "safe" : "bike",
            soc: soc.map { Int($0.rounded()) },
            kWh: showEnergy ? model.remainingKWh.map { ($0 * 10).rounded() / 10 } : nil,
            charging: chargingNow,
            signal: signal,
            chargeTarget: chargeView ? (eta?.targetPct ?? model.charging.state.socLimitPct.flatMap { $0 >= 50 ? $0 : nil } ?? 100) : nil,
            chargeEnd: chargeEnd,
            chargeKW: eta.map { ($0.kW * 2).rounded() / 2 },
            updated: Date())

        if activity == nil {
            // Starting one only works with the app on screen.
            guard !model.inBackground, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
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
        // A turn signal going on or off goes out at once (at most once a second); other changes wait 5 s.
        let signalChanged = prev?.signal != state.signal
        guard (signalChanged && now - lastSent >= 1) || (changed && now - lastSent >= 5) || now - lastSent >= 60 else { return }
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

    /// Takes over a Live Activity left by the previous run (after iOS relaunched the app in the
    /// background) and ends any others.
    func adoptLeftover() {
        #if canImport(ActivityKit)
        let all = Activity<RideActivityAttributes>.activities
        activity = all.first
        lastState = all.first?.content.state
        lastData = Date().timeIntervalSince1970
        for a in all.dropFirst() { Task { await a.end(nil, dismissalPolicy: .immediate) } }
        #endif
    }

    /// Ends every energiCAN Live Activity, including ones left by an earlier run of the app,
    /// and waits (up to 2 s) until they're gone. Used when quitting, when iOS terminates the
    /// app (swiped away while connected) and at launch to clear leftovers.
    func endAllNow() {
        #if canImport(ActivityKit)
        activity = nil
        lastState = nil
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for a in Activity<RideActivityAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        #endif
    }
}
