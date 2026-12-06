import ActivityKit
import SwiftUI
import WidgetKit

@main
struct EnergicanWidgets: WidgetBundle {
    var body: some Widget { RideActivityWidget() }
}

/// Lock Screen and Dynamic Island view of range, charge and energy left.
struct RideActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivityAttributes.self) { context in
            LockScreenView(state: context.state, stale: context.isStale)
                .activityBackgroundTint(.black.opacity(0.85))
                .activitySystemActionForegroundColor(.green)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(socText(s), systemImage: s.charging ? "bolt.fill" : "battery.75")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(rangeText(s)).font(.title3.weight(.bold).monospacedDigit())
                        Text(s.rangeKind == "safe" ? "safe range" : "range").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let k = s.kWh {
                        Text(String(format: "%.1f kWh left", k)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: s.charging ? "bolt.fill" : "bolt.circle").foregroundStyle(.green)
            } compactTrailing: {
                Text(rangeText(s)).font(.caption.weight(.semibold).monospacedDigit())
            } minimal: {
                Text(s.range.map(String.init) ?? "–").font(.caption2.weight(.bold).monospacedDigit())
            }
        }
    }
}

private struct LockScreenView: View {
    let state: RideActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(systemName: state.charging ? "bolt.fill" : "bolt.circle.fill")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(rangeText(state))
                    .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                Text(state.rangeKind == "safe" ? "Safe range" : "Range")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(socText(state)).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(.green)
                if let k = state.kWh {
                    Text(String(format: "%.1f kWh", k)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(stale ? "No data" : state.updated.formatted(date: .omitted, time: .shortened))
                    .font(.caption2).foregroundStyle(stale ? .orange : .secondary)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}

private func rangeText(_ s: RideActivityAttributes.ContentState) -> String {
    guard let r = s.range else { return "–" }
    return "\(r) \(s.miles ? "mi" : "km")"
}

private func socText(_ s: RideActivityAttributes.ContentState) -> String {
    s.soc.map { "\($0)%" } ?? "–"
}
