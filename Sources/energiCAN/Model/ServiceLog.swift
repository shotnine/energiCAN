import Foundation

/// One service or repair the rider recorded.
struct ServiceEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    /// Odometer at the service, km (nil = not noted).
    var km: Double?
    var kind = ServiceLog.kinds[0]
    var by = ""
    var notes = ""
}

/// Settings → Service history: kept in Documents/service-history.json, on this phone only.
@MainActor
final class ServiceLog: ObservableObject {
    static let shared = ServiceLog()

    nonisolated static let kinds = ["Scheduled service", "Tyres", "Brake pads", "Brake fluid", "Coolant", "Chain or belt",
                        "Software update", "Recall or warranty work", "Repair", "Other"]

    @Published private(set) var entries: [ServiceEntry] = []

    private static var url: URL { URL.documentsDirectory.appending(path: "service-history.json") }

    init() {
        if let d = try? Data(contentsOf: Self.url), let e = try? JSONDecoder().decode([ServiceEntry].self, from: d) {
            entries = e.sorted { $0.date > $1.date }
        }
    }

    func save(_ e: ServiceEntry) {
        if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e } else { entries.append(e) }
        entries.sort { $0.date > $1.date }
        write()
    }

    func delete(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        write()
    }

    private func write() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: Self.url, options: .atomic) }
    }

    // MARK: - Sharing

    struct Bike { var model = "", year = 0, vin = "" }

    nonisolated static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    nonisolated static func distance(_ km: Double?, miles: Bool) -> String {
        guard let km else { return "" }
        return String(format: "%.0f %@", miles ? km / 1.609344 : km, miles ? "mi" : "km")
    }

    /// A readable summary, newest first.
    nonisolated static func text(_ entries: [ServiceEntry], bike: Bike, miles: Bool) -> String {
        var head = "Service history"
        let name = [bike.model, bike.year > 0 ? String(bike.year) : ""].filter { !$0.isEmpty }.joined(separator: " ")
        if !name.isEmpty { head += ": Energica \(name)" }
        var lines = [head]
        if !bike.vin.isEmpty { lines.append("VIN \(bike.vin)") }
        for e in entries {
            var l = "\n\(day(e.date)) · \(e.kind)"
            if e.km != nil { l += " · \(distance(e.km, miles: miles))" }
            if !e.by.isEmpty { l += "\nBy: \(e.by)" }
            if !e.notes.isEmpty { l += "\n\(e.notes)" }
            lines.append(l)
        }
        return lines.joined(separator: "\n")
    }

    /// A spreadsheet, newest first.
    nonisolated static func csv(_ entries: [ServiceEntry], miles: Bool) -> String {
        func cell(_ s: String) -> String {
            s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        let unit = miles ? "mi" : "km"
        var rows = ["Date,Service,Odometer (\(unit)),Done by,Notes"]
        for e in entries {
            let odo = e.km.map { String(format: "%.0f", miles ? $0 / 1.609344 : $0) } ?? ""
            rows.append([day(e.date), e.kind, odo, e.by, e.notes].map(cell).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}
