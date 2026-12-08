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
                    HStack(spacing: 8) {
                        if s.signalsLeft { SignalGlow(left: true, size: 22) }
                        Label(socText(s), systemImage: s.charging ? "bolt.fill" : "battery.75")
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    .animation(.easeInOut(duration: 0.8), value: s.signal)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        if s.chargeView {
                            VStack(alignment: .trailing, spacing: 0) {
                                if let end = s.chargeEnd {
                                    Text(end, style: .time).font(.title3.weight(.bold).monospacedDigit())
                                    Text("done").font(.caption2).foregroundStyle(.secondary)
                                } else {
                                    Text("–").font(.title3.weight(.bold))
                                    Text("calculating").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(rangeText(s)).font(.title3.weight(.bold).monospacedDigit())
                                Text(s.rangeKind == "safe" ? "safe range" : "range").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        if s.signalsRight { SignalGlow(left: false, size: 22) }
                    }
                    .animation(.easeInOut(duration: 0.8), value: s.signal)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if s.chargeView {
                        ChargeProgress(state: s, compact: true)
                    } else if let k = s.kWh {
                        Text(String(format: "%.1f kWh left", k)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                // Left (or hazard) signal replaces the bolt; right signal replaces the range.
                Group {
                    if s.signalsLeft {
                        SignalGlow(left: true, size: 14)
                    } else {
                        Image(systemName: s.charging ? "bolt.fill" : "bolt.circle").foregroundStyle(.green)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.8), value: s.signal)
            } compactTrailing: {
                Group {
                    if s.signalsRight {
                        SignalGlow(left: false, size: 14)
                    } else {
                        // While charging the battery % says more than the range.
                        Text(s.chargeView ? socText(s) : rangeText(s)).font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(s.chargeView ? .green : .primary)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.8), value: s.signal)
            } minimal: {
                Group {
                    if s.signal == "hazard" {
                        SignalGlow(hazard: true, size: 12)
                    } else if let sig = s.signal {
                        SignalGlow(left: sig == "left", size: 12)
                    } else if s.chargeView {
                        Text(s.soc.map(String.init) ?? "–").font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    } else {
                        Text(s.range.map(String.init) ?? "–").font(.caption2.weight(.bold).monospacedDigit())
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.8), value: s.signal)
            }
        }
    }
}

private struct LockScreenView: View {
    let state: RideActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        if state.chargeView { chargeBody } else { rideBody }
    }

    /// Charging: battery % and finish time up top, the bar to the target underneath.
    private var chargeBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(socText(state))
                        .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                    Text("Charging · \(rangeText(state))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if stale {
                        Text("No data").font(.title3.weight(.bold)).foregroundStyle(.orange)
                    } else if let end = state.chargeEnd {
                        Text(end, style: .time).font(.title2.weight(.bold).monospacedDigit())
                        Text(end, style: .relative).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    } else {
                        Text("–").font(.title2.weight(.bold))
                        Text("Calculating").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ChargeProgress(state: state, compact: false)
        }
        .foregroundStyle(.white)
        .padding(16)
    }

    private var rideBody: some View {
        HStack(alignment: .center, spacing: 18) {
            if state.signalsLeft { SignalGlow(left: true, size: 30) }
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
            if state.signalsRight { SignalGlow(left: false, size: 30) }
        }
        .animation(.easeInOut(duration: 0.8), value: state.signal)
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

/// The bar from 0 to the charge target, with the charge power and target underneath.
private struct ChargeProgress: View {
    let state: RideActivityAttributes.ContentState
    let compact: Bool

    var body: some View {
        let target = Double(state.chargeTarget ?? 100)
        let soc = Double(state.soc ?? 0)
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: min(soc, target), total: max(target, 1))
                .tint(.green)
            HStack {
                if let kw = state.chargeKW {
                    Text(String(format: "%.1f kW", kw))
                }
                Spacer()
                if compact, let end = state.chargeEnd {
                    Text("to \(Int(target))% · ") + Text(end, style: .relative)
                } else {
                    Text("to \(Int(target))%")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

private extension RideActivityAttributes.ContentState {
    /// Charging, and the rider wants the charge view.
    var chargeView: Bool { charging && chargeTarget != nil }

    /// Hazards light both sides.
    var signalsLeft: Bool { signal == "left" || signal == "hazard" }
    var signalsRight: Bool { signal == "right" || signal == "hazard" }
}

/// A turn-signal arrow (or the hazard triangle) sitting in a soft orange glow. Live Activities
/// can't loop animations, so it glows steadily and fades and swells in and out as it changes.
private struct SignalGlow: View {
    var left = true
    var hazard = false
    let size: CGFloat

    var body: some View {
        Image(systemName: hazard ? "exclamationmark.triangle.fill"
                                 : left ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(Color.orange)
            .shadow(color: .orange.opacity(0.9), radius: size * 0.25)
            .shadow(color: .orange.opacity(0.6), radius: size * 0.6)
            .background {
                Circle()
                    .fill(RadialGradient(colors: [.orange.opacity(0.45), .orange.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: size * 1.1))
                    .frame(width: size * 2.2, height: size * 2.2)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.5)))
            .accessibilityLabel(hazard ? "Hazard lights on" : left ? "Left signal on" : "Right signal on")
    }
}
