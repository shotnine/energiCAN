import Foundation
import UserNotifications

/// "Battery at X %" alerts, each optionally switching ride mode and/or regen.
struct BatteryAlert: Codable, Identifiable, Equatable {
    var id = UUID()
    var pct: Int
    /// Ride map to switch to (RideModes numbering), nil = leave it.
    var rideMap: Int?
    var regenMap: Int?
    /// Already alerted on this discharge; re-armed once the charge is back above pct + 3.
    var fired = false
}

@MainActor
final class BatteryAlertStore: ObservableObject {
    @Published var alerts: [BatteryAlert] = BatteryAlertStore.load() {
        didSet { save() }
    }
    @Published var message: String?

    /// Mode changes waiting until the bike allows them (e.g. stopped, if changes while moving are off).
    private var pendingRide: Int?
    private var pendingRegen: Int?
    private var pendingSince: TimeInterval = 0

    func add() {
        let used = Set(alerts.map(\.pct))
        let pct = [20, 30, 10, 40, 15, 25, 50].first { !used.contains($0) } ?? 20
        alerts.append(BatteryAlert(pct: pct))
        alerts.sort { $0.pct > $1.pct }
        CounterStore.askNotificationPermission()
    }

    /// Called from the refresh loop.
    func evaluate(soc: Double?, charging: Bool, model: AppModel) {
        applyPending(model: model)
        guard let soc, !alerts.isEmpty else { return }
        var list = alerts
        var crossed: [Int] = []
        for i in list.indices {
            if charging || soc > Double(list[i].pct) + 3 {
                list[i].fired = false
            } else if !list[i].fired && soc <= Double(list[i].pct) {
                list[i].fired = true
                crossed.append(i)
            }
        }
        if list != alerts { alerts = list }
        // If several thresholds were crossed at once (e.g. on connecting), act on the lowest.
        guard let i = crossed.min(by: { list[$0].pct < list[$1].pct }) else { return }
        fire(list[i], soc: soc, model: model)
    }

    private func fire(_ a: BatteryAlert, soc: Double, model: AppModel) {
        var text = "Battery at \(Int(soc.rounded())) %."
        if a.rideMap != nil || a.regenMap != nil {
            if model.modes.available {
                let parts = [a.rideMap.flatMap { RideModes(rideMap: $0).rideName },
                             a.regenMap.flatMap { RideModes(regenMap: $0).regenName }.map { "regen \($0)" }]
                    .compactMap { $0 }
                text += " Switching to \(parts.joined(separator: ", "))."
                pendingRide = a.rideMap
                pendingRegen = a.regenMap
                pendingSince = Date().timeIntervalSince1970
            } else {
                text += " (Mode change skipped: ride mode controls are off.)"
            }
        }
        message = text
        let content = UNMutableNotificationContent()
        content.title = "energiCAN battery"
        content.body = text
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "battery-\(a.pct)", content: content, trigger: nil))
    }

    private func applyPending(model: AppModel) {
        guard pendingRide != nil || pendingRegen != nil else { return }
        let modes = model.modes!
        // Give up after 30 minutes (e.g. never stopped, or controls turned off).
        guard modes.available, Date().timeIntervalSince1970 - pendingSince < 1800 else {
            pendingRide = nil; pendingRegen = nil; return
        }
        guard !modes.working, model.dashboardStreaming || model.demo != nil else { return }
        guard modes.allowWhileMoving || modes.parked else { return }
        if let r = pendingRide {
            pendingRide = nil
            if model.rideModes.rideMap != r { Task { await modes.setRide(r) } ; return }
        }
        if let g = pendingRegen {
            pendingRegen = nil
            if model.rideModes.regenMap != g { Task { await modes.setRegen(g) } }
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(alerts) { UserDefaults.standard.set(d, forKey: "batteryAlerts") }
    }

    private static func load() -> [BatteryAlert] {
        guard let d = UserDefaults.standard.data(forKey: "batteryAlerts"),
              let a = try? JSONDecoder().decode([BatteryAlert].self, from: d) else { return [] }
        return a
    }
}
