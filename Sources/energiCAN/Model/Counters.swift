import Foundation
import UserNotifications

/// A named distance counter kept from the bike's odometer: trips, chain, tyres, service…
/// Because it's the odometer difference, it keeps counting while the app is closed.
/// Distances are stored in km.
struct OdoCounter: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Odometer reading that counts as zero. Nil until the first odometer reading arrives.
    var startKm: Double?
    /// Distance to add when created part-way (e.g. tyres already 1 200 km old), applied once the start is known.
    var initialKm: Double = 0
    /// Remind every this many km (0 = off).
    var remindEveryKm: Double = 0
    /// How many reminders have fired (reminder n is due at n × remindEveryKm).
    var remindedSteps = 0
    var created = Date()

    func distance(_ odo: Double?) -> Double? {
        guard let odo, let s = startKm else { return startKm == nil ? initialKm : nil }
        return max(0, odo - s)
    }

    /// Distance to the next reminder, if reminders are on.
    func toNextReminder(_ odo: Double?) -> Double? {
        guard remindEveryKm > 0, let d = distance(odo) else { return nil }
        let next = Double(Int(d / remindEveryKm) + 1) * remindEveryKm
        return next - d
    }

    static let suggestions = ["Trip A", "Trip B", "Chain", "Front tyre", "Rear tyre", "Brake pads", "Service"]
}

@MainActor
final class CounterStore: ObservableObject {
    @Published var counters: [OdoCounter] = CounterStore.load() {
        didSet { save() }
    }
    /// Shown on the ride screen until tapped.
    @Published var dueMessage: String?

    /// Last odometer seen, so counters show sensible values while the bike is off.
    private(set) var lastOdoKm: Double? = UserDefaults.standard.object(forKey: "lastOdoKm") as? Double
    private var lastSavedOdo: Double = 0

    // MARK: Editing

    func add(name: String, alreadyKm: Double, remindEveryKm: Double) {
        var c = OdoCounter(name: name, initialKm: alreadyKm, remindEveryKm: remindEveryKm)
        if let odo = lastOdoKm { c.startKm = odo - alreadyKm }
        c.remindedSteps = remindEveryKm > 0 ? Int(alreadyKm / remindEveryKm) : 0
        counters.append(c)
        if remindEveryKm > 0 { Self.askNotificationPermission() }
    }

    func update(_ c: OdoCounter) {
        guard let i = counters.firstIndex(where: { $0.id == c.id }) else { return }
        var c = c
        if c.remindEveryKm > 0 {
            if counters[i].remindEveryKm != c.remindEveryKm, let d = c.distance(lastOdoKm) {
                c.remindedSteps = Int(d / c.remindEveryKm)
            }
            Self.askNotificationPermission()
        }
        counters[i] = c
    }

    /// Sets a counter's distance (0 = reset).
    func set(_ id: UUID, toKm km: Double) {
        guard let i = counters.firstIndex(where: { $0.id == id }) else { return }
        if let odo = lastOdoKm { counters[i].startKm = odo - km } else { counters[i].startKm = nil; counters[i].initialKm = km }
        counters[i].remindedSteps = counters[i].remindEveryKm > 0 ? Int(km / counters[i].remindEveryKm) : 0
    }

    func delete(_ id: UUID) { counters.removeAll { $0.id == id } }

    func move(from: IndexSet, to: Int) { counters.move(fromOffsets: from, toOffset: to) }

    // MARK: Odometer updates (not called in demo mode)

    func observe(odo: Double) {
        guard odo > 0 else { return }
        lastOdoKm = odo
        if abs(odo - lastSavedOdo) >= 0.1 {
            lastSavedOdo = odo
            UserDefaults.standard.set(odo, forKey: "lastOdoKm")
        }
        var list = counters
        var changed = false
        for i in list.indices {
            if list[i].startKm == nil {
                list[i].startKm = odo - list[i].initialKm
                changed = true
            }
            let c = list[i]
            guard c.remindEveryKm > 0, let d = c.distance(odo) else { continue }
            let steps = Int(d / c.remindEveryKm)
            if steps > c.remindedSteps {
                list[i].remindedSteps = steps
                changed = true
                remind(c, distanceKm: d)
            }
        }
        if changed { counters = list }
    }

    private func remind(_ c: OdoCounter, distanceKm: Double) {
        let miles = UserDefaults.standard.bool(forKey: "useMiles")
        let dist = miles ? String(format: "%.0f mi", distanceKm / 1.609344) : String(format: "%.0f km", distanceKm)
        let every = miles ? String(format: "%.0f mi", c.remindEveryKm / 1.609344) : String(format: "%.0f km", c.remindEveryKm)
        let text = "\(c.name) is at \(dist) (reminder every \(every))."
        dueMessage = text
        let content = UNMutableNotificationContent()
        content.title = "energiCAN reminder"
        content.body = text
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "counter-\(c.id)-\(Int(distanceKm))", content: content, trigger: nil))
    }

    static func askNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: Persistence

    private func save() {
        if let d = try? JSONEncoder().encode(counters) { UserDefaults.standard.set(d, forKey: "odoCounters") }
    }

    private static func load() -> [OdoCounter] {
        guard let d = UserDefaults.standard.data(forKey: "odoCounters"),
              let c = try? JSONDecoder().decode([OdoCounter].self, from: d) else { return [] }
        return c
    }
}

/// Shows reminder notifications as banners even while the app is open.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
