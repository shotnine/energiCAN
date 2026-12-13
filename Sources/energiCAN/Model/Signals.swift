import Foundation

/// What a signal means to the app. Roles drive the dashboard, battery and ride screens.
enum SignalRole: String, Codable, CaseIterable, Identifiable {
    case none
    case soc, packVoltage, packCurrent, power
    case cellMin, cellMax, batteryTemp, motorTemp
    case speed, odometer, chargePower
    case batteryTempLow, cellAvg, cellMinIndex, cellMaxIndex, range, consumption
    case residualEnergy, mainsVoltage
    case dashSpeed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "Other"
        case .soc: "State of charge"
        case .packVoltage: "Pack voltage"
        case .packCurrent: "Pack current"
        case .power: "Power"
        case .cellMin: "Lowest cell voltage"
        case .cellMax: "Highest cell voltage"
        case .batteryTemp: "Battery temperature"
        case .motorTemp: "Motor temperature"
        case .speed: "Speed"
        case .odometer: "Odometer"
        case .chargePower: "Charge power"
        case .batteryTempLow: "Battery temperature (low)"
        case .cellAvg: "Average cell voltage"
        case .cellMinIndex: "Lowest cell number"
        case .cellMaxIndex: "Highest cell number"
        case .range: "Range"
        case .consumption: "Consumption"
        case .residualEnergy: "Remaining energy"
        case .mainsVoltage: "Mains voltage"
        case .dashSpeed: "Speed (dashboard)"
        }
    }

    var defaultUnit: String {
        switch self {
        case .none: ""
        case .soc: "%"
        case .packVoltage, .cellMin, .cellMax, .cellAvg: "V"
        case .batteryTempLow: "°C"
        case .cellMinIndex, .cellMaxIndex: ""
        case .range: "km"
        case .consumption: "kWh/100km"
        case .residualEnergy: "kWh"
        case .mainsVoltage: "V"
        case .packCurrent: "A"
        case .power, .chargePower: "kW"
        case .batteryTemp, .motorTemp: "°C"
        case .speed, .dashSpeed: "km/h"
        case .odometer: "km"
        }
    }
}

/// How to pull one value out of a CAN frame: value = raw × scale + offset.
struct SignalDef: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String = "New signal"
    var canID: String = "000"
    var startByte: Int = 0
    var length: Int = 1          // bytes, 1...4
    var bigEndian: Bool = true
    var signed: Bool = false
    var scale: Double = 1
    var offset: Double = 0
    var unit: String = ""
    var decimals: Int = 1
    var role: SignalRole = .none
    var verified: Bool = false   // set when you've confirmed it against the bike's display
    var notes: String = ""
    /// Sub-byte fields: after assembling the bytes into an integer, shift right by
    /// `bitShift` and keep the low `bitLength` bits (0 = keep all).
    var bitShift: Int = 0
    var bitLength: Int = 0

    var numericID: UInt32? { UInt32(canID.trimmingCharacters(in: .whitespaces), radix: 16) }

    func decode(_ data: [UInt8]) -> Double? {
        let len = min(max(length, 1), 4)
        guard startByte >= 0, startByte + len <= data.count else { return nil }
        let bytes = Array(data[startByte..<(startByte + len)])
        var raw: UInt64 = 0
        for b in (bigEndian ? bytes : bytes.reversed()) {
            raw = (raw << 8) | UInt64(b)
        }
        var width = len * 8
        if bitShift > 0, bitShift < width {
            raw >>= UInt64(bitShift)
            width -= bitShift
        }
        if bitLength > 0, bitLength < width {
            raw &= (UInt64(1) << UInt64(bitLength)) - 1
            width = bitLength
        }
        var value: Double
        if signed {
            let signBit = UInt64(1) << UInt64(width - 1)
            let full = Int64(1) << Int64(width)
            value = (raw & signBit) != 0 ? Double(Int64(raw) - full) : Double(raw)
        } else {
            value = Double(raw)
        }
        value = value * scale + offset
        return value
    }

    func format(_ v: Double) -> String {
        String(format: "%.\(max(0, min(decimals, 4)))f", v)
    }

    /// Value and unit for display, converted to °F and miles when asked.
    func display(_ v: Double, fahrenheit: Bool, miles: Bool = false) -> (value: String, unit: String) {
        if fahrenheit && unit == "°C" { return (format(v * 9 / 5 + 32), "°F") }
        if miles && unit == "km" { return (format(v / 1.609344), "mi") }
        if miles && unit == "km/h" { return (format(v / 1.609344), "mph") }
        return (format(v), unit)
    }

    /// Whether tapping this value can flip its units.
    var hasSwitchableUnit: Bool { ["°C", "km", "km/h"].contains(unit) }
    var isTemperature: Bool { unit == "°C" }

    func displayString(_ v: Double, fahrenheit: Bool, miles: Bool = false) -> String {
        let d = display(v, fahrenheit: fahrenheit, miles: miles)
        return d.unit.isEmpty ? d.value : d.value + " " + d.unit
    }
}

// Tolerant decoding: any field missing from an imported signals.json takes its default.
extension SignalDef {
    private enum CodingKeys: String, CodingKey {
        case id, name, canID, startByte, length, bigEndian, signed, scale, offset
        case unit, decimals, role, verified, notes, bitShift, bitLength
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var d = SignalDef()
        d.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        d.name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        d.canID = try c.decode(String.self, forKey: .canID)
        d.startByte = try c.decodeIfPresent(Int.self, forKey: .startByte) ?? d.startByte
        d.length = try c.decodeIfPresent(Int.self, forKey: .length) ?? d.length
        d.bigEndian = try c.decodeIfPresent(Bool.self, forKey: .bigEndian) ?? d.bigEndian
        d.signed = try c.decodeIfPresent(Bool.self, forKey: .signed) ?? d.signed
        d.scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? d.scale
        d.offset = try c.decodeIfPresent(Double.self, forKey: .offset) ?? d.offset
        d.unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? d.unit
        d.decimals = try c.decodeIfPresent(Int.self, forKey: .decimals) ?? d.decimals
        d.role = (try? c.decodeIfPresent(SignalRole.self, forKey: .role)) ?? SignalRole.none
        d.verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? d.verified
        d.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? d.notes
        d.bitShift = try c.decodeIfPresent(Int.self, forKey: .bitShift) ?? d.bitShift
        d.bitLength = try c.decodeIfPresent(Int.self, forKey: .bitLength) ?? d.bitLength
        self = d
    }
}

struct SignalMapFile: Codable {
    var version = 1
    var bus = "500k 11-bit"
    var source: String?
    var signals: [SignalDef]

    init(signals: [SignalDef], source: String? = nil) {
        self.signals = signals
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        bus = try c.decodeIfPresent(String.self, forKey: .bus) ?? "500k 11-bit"
        source = try c.decodeIfPresent(String.self, forKey: .source)
        signals = try c.decode([SignalDef].self, forKey: .signals)
    }
}

/// Stores the signal map (Documents/signals.json) and the latest decoded values.
@MainActor
final class SignalStore: ObservableObject {
    struct Reading: Equatable {
        var value: Double
        var time: TimeInterval
    }

    @Published var signals: [SignalDef] = [] {
        didSet { rebuildIndex(); save() }
    }
    @Published private(set) var readings: [UUID: Reading] = [:]

    private var live: [UUID: Reading] = [:]
    private var index: [UInt32: [SignalDef]] = [:]

    static var fileURL: URL {
        URL.documentsDirectory.appending(path: "signals.json")
    }

    init() {
        load()
        // Bring an older copy of the starter map up to date with new roles.
        if !signals.isEmpty { try? loadStarterMap(addMissing: false) }
    }

    // MARK: Decoding

    func ingest(_ f: CANFrame) {
        guard let defs = index[f.id] else { return }
        for d in defs {
            if let v = d.decode(f.data) {
                live[d.id] = Reading(value: v, time: f.time)
            }
        }
    }

    func publish() {
        if live != readings { readings = live }
    }

    /// The value for a role. State of charge has the "SOC offset" setting added, so the app can
    /// match the bike's dash; `rawValue(for:)` gives what the bike sent.
    func value(for role: SignalRole) -> Double? {
        guard let v = rawValue(for: role) else { return nil }
        return role == .soc ? Self.adjustedSOC(v) : v
    }

    /// The value only if it arrived within the last `maxAge` seconds (nil when stale or missing).
    func freshValue(for role: SignalRole, maxAge: TimeInterval) -> Double? {
        guard let def = signals.first(where: { $0.role == role }), let r = readings[def.id],
              Date().timeIntervalSince1970 - r.time <= maxAge else { return nil }
        return role == .soc ? Self.adjustedSOC(r.value) : r.value
    }

    func rawValue(for role: SignalRole) -> Double? {
        guard let def = signals.first(where: { $0.role == role }) else { return nil }
        return readings[def.id]?.value
    }

    /// Settings → Battery %: added to the BMS state of charge (whole %, may be negative).
    static let socOffsetKey = "soc.offset"
    static var socOffset: Double { Double(UserDefaults.standard.integer(forKey: socOffsetKey)) }
    /// Experimental: a bottom reserve (whole %, 0 = off) the dash seems to hide. The dash then reads
    /// (BMS − reserve) ÷ (100 − reserve) × 100, so the gap grows as the battery empties. One tester's
    /// readings (BMS → dash: 84 → 83, 85 → 84, 43 → 40) fit 5 %. Applied before the fixed correction.
    static let socReserveKey = "soc.reserve"
    static var socReserve: Double { Double(min(max(UserDefaults.standard.integer(forKey: socReserveKey), 0), 10)) }
    static func adjustedSOC(_ raw: Double) -> Double {
        let r = socReserve
        let scaled = r > 0 ? (raw - r) / (100 - r) * 100 : raw
        return min(max(scaled + socOffset, 0), 100)
    }
    /// Short text for the corrections in use ("None", "+2 %", "reserve 5 %", "reserve 5 % −1 %").
    static var correctionLabel: String {
        let o = Int(socOffset), r = Int(socReserve)
        let off = o == 0 ? nil : o > 0 ? "+\(o) %" : "\(o) %"
        let res = r == 0 ? nil : "reserve \(r) %"
        let parts = [res, off].compactMap { $0 }
        return parts.isEmpty ? "None" : parts.joined(separator: ", ")
    }

    func value(named name: String) -> Double? {
        guard let def = signals.first(where: { $0.name == name }) else { return nil }
        return readings[def.id]?.value
    }

    func definition(for role: SignalRole) -> SignalDef? {
        signals.first { $0.role == role }
    }

    /// Every CAN ID the map uses, for building a receive filter.
    var mappedIDs: [UInt32] {
        Array(Set(signals.compactMap(\.numericID))).sorted()
    }

    // MARK: Persistence

    func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let file = try? JSONDecoder().decode(SignalMapFile.self, from: data)
        else { return }
        signals = file.signals
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(SignalMapFile(signals: signals)) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

    func importMap(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(SignalMapFile.self, from: data)
        signals = file.signals
    }

    /// The bundled starter map for the Energica Eva Ribelle (facts from the cool-eva project).
    static var starterMapURL: URL? {
        #if SWIFT_PACKAGE
        Bundle.module.url(forResource: "energica-starter-signals", withExtension: "json")
        #else
        Bundle.main.url(forResource: "energica-starter-signals", withExtension: "json")
        #endif
    }

    /// Adds the starter signals. Existing signals with the same name are left alone.
    func loadStarterMap(addMissing: Bool = true) throws {
        guard let url = Self.starterMapURL else { return }
        let file = try JSONDecoder().decode(SignalMapFile.self, from: Data(contentsOf: url))
        var updated = signals
        for s in file.signals {
            if let i = updated.firstIndex(where: { $0.name == s.name }) {
                // Give older copies of starter signals their new role, without touching edits.
                if updated[i].role == .none, s.role != .none { updated[i].role = s.role }
            } else if addMissing {
                updated.append(s)
            }
        }
        signals = updated
    }

    func upsert(_ def: SignalDef) {
        if let i = signals.firstIndex(where: { $0.id == def.id }) {
            signals[i] = def
        } else {
            signals.append(def)
        }
    }

    private func rebuildIndex() {
        var idx: [UInt32: [SignalDef]] = [:]
        for s in signals {
            if let id = s.numericID { idx[id, default: []].append(s) }
        }
        index = idx
        live = live.filter { key, _ in signals.contains { $0.id == key } }
    }
}
