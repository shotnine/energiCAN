import Foundation

/// Highest cell spread (highest − lowest cell, mV) seen, kept apart for "at rest" and
/// "under load" because voltage sag under load widens the spread without meaning imbalance.
/// A reading only counts if the one before it was at least as high (one-sample glitches are ignored).
///
/// Optionally also the lowest spread: at rest only (sag under load makes it meaningless), best
/// overall and per day. Each log has its own switch: "spreadLog.max" (on) and "spreadLog.min" (off).
@MainActor
final class CellSpreadLog: ObservableObject {
    struct Entry: Codable, Equatable, Identifiable {
        var id: Date { date }
        var mv: Double
        var date: Date
        var soc: Double?
        var powerKW: Double?
        var context: String   // "riding", "charging", "parked"
    }

    struct Store: Codable, Equatable {
        var rest: Entry?
        var load: Entry?
        /// Highest each day, newest first, 60 days.
        var daily: [Entry] = []
        /// Lowest at rest, ever and each day (newest first, 60 days).
        var restMin: Entry?
        var dailyMin: [Entry] = []

        init() {}

        // Records saved before the lowest-spread log have no restMin / dailyMin: keep them.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rest = try c.decodeIfPresent(Entry.self, forKey: .rest)
            load = try c.decodeIfPresent(Entry.self, forKey: .load)
            daily = try c.decodeIfPresent([Entry].self, forKey: .daily) ?? []
            restMin = try c.decodeIfPresent(Entry.self, forKey: .restMin)
            dailyMin = try c.decodeIfPresent([Entry].self, forKey: .dailyMin) ?? []
        }
    }

    static var logMax: Bool { UserDefaults.standard.object(forKey: "spreadLog.max") as? Bool ?? true }
    static var logMin: Bool { UserDefaults.standard.bool(forKey: "spreadLog.min") }

    @Published private(set) var store: Store = CellSpreadLog.load()
    private var lastSampleTime: TimeInterval = 0
    private var prevMv: Double?
    private var prevMinMv: Double?
    private var lastSave: TimeInterval = 0
    private var dirty = false

    var today: Entry? {
        store.daily.first.flatMap { Calendar.current.isDateInToday($0.date) ? $0 : nil }
    }

    var todayMin: Entry? {
        store.dailyMin.first.flatMap { Calendar.current.isDateInToday($0.date) ? $0 : nil }
    }

    /// One new reading of the lowest and highest cell (V). `time` = when the bike sent it.
    func observe(low: Double, high: Double, time: TimeInterval, soc: Double?, powerKW: Double?, context: String) {
        guard time != lastSampleTime else { return }
        lastSampleTime = time
        let mv = (high - low) * 1000
        guard low > 2.0, high < 4.5, mv >= 0, mv < 1000 else { prevMv = nil; prevMinMv = nil; return }   // implausible
        let atRest = abs(powerKW ?? 0) < 2
        let prev = prevMv
        prevMv = mv
        var s = store
        // Highest: the lower of two readings in a row must beat the record.
        if Self.logMax, let prev {
            let sustained = min(mv, prev)
            let e = Entry(mv: sustained.rounded(), date: Date(), soc: soc, powerKW: powerKW, context: context)
            if atRest {
                if sustained > (s.rest?.mv ?? -1) { s.rest = e }
            } else if sustained > (s.load?.mv ?? -1) {
                s.load = e
            }
            if let first = s.daily.first, Calendar.current.isDate(first.date, inSameDayAs: e.date) {
                if sustained > first.mv { s.daily[0] = e }
            } else {
                s.daily.insert(e, at: 0)
                if s.daily.count > 60 { s.daily.removeLast(s.daily.count - 60) }
            }
        }
        // Lowest, at rest only: the higher of two resting readings in a row must beat the record.
        if Self.logMin, atRest {
            if let prevMin = prevMinMv {
                let sustained = max(mv, prevMin)
                let e = Entry(mv: sustained.rounded(), date: Date(), soc: soc, powerKW: powerKW, context: context)
                if sustained < (s.restMin?.mv ?? .infinity) { s.restMin = e }
                if let first = s.dailyMin.first, Calendar.current.isDate(first.date, inSameDayAs: e.date) {
                    if sustained < first.mv { s.dailyMin[0] = e }
                } else {
                    s.dailyMin.insert(e, at: 0)
                    if s.dailyMin.count > 60 { s.dailyMin.removeLast(s.dailyMin.count - 60) }
                }
            }
            prevMinMv = mv
        } else {
            prevMinMv = nil
        }
        if s != store {
            store = s
            dirty = true
        }
        let now = Date().timeIntervalSince1970
        if dirty && now - lastSave > 30 { save(); lastSave = now }
    }

    func reset() {
        store = Store()
        save()
    }

    func save() {
        dirty = false
        if let d = try? JSONEncoder().encode(store) { UserDefaults.standard.set(d, forKey: "cellSpreadLog") }
    }

    private static func load() -> Store {
        guard let d = UserDefaults.standard.data(forKey: "cellSpreadLog"),
              let s = try? JSONDecoder().decode(Store.self, from: d) else { return Store() }
        return s
    }
}
