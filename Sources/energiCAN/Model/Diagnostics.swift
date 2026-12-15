import Foundation

/// Read-only diagnostic requests. Nothing here writes to or clears anything on the bike.
@MainActor
final class Diagnostics: ObservableObject {
    struct DTC: Identifiable, Hashable {
        var id: String { code + status }
        let code: String
        let status: String
        let source: String
    }

    struct DongleCheck: Identifiable {
        let id = UUID()
        let name: String
        let passed: Bool?
        let detail: String
    }

    @Published private(set) var dtcs: [DTC] = []
    @Published private(set) var checks: [DongleCheck] = []
    @Published private(set) var running = false
    @Published var message: String?

    // UDS target. The bike's diagnostic addressing isn't publicly documented,
    // so these are editable. 7DF/7E8 are the standard OBD-II defaults.
    @Published var requestHeader: String = UserDefaults.standard.string(forKey: "diag.header") ?? "7DF" {
        didSet { UserDefaults.standard.set(requestHeader, forKey: "diag.header") }
    }
    @Published var extendedAddress: String = UserDefaults.standard.string(forKey: "diag.cea") ?? "" {
        didSet { UserDefaults.standard.set(extendedAddress, forKey: "diag.cea") }
    }

    private let elm: ELM327
    private let frames: FrameStore

    init(elm: ELM327, frames: FrameStore) {
        self.elm = elm
        self.frames = frames
    }

    // MARK: - Dongle quality test

    /// Checks the things that matter for this bike: real ELM version, ATCEA support,
    /// and whether monitoring keeps up without BUFFER FULL.
    func runDongleCheck() async {
        running = true
        checks = []
        defer { running = false }
        await elm.stopMonitor()

        let ati = (try? await elm.command("ATI").joined(separator: " ")) ?? ""
        let version = ati.range(of: #"v?(\d+\.\d+)"#, options: .regularExpression).map { String(ati[$0]) } ?? "?"
        let num = Double(version.trimmingCharacters(in: CharacterSet(charactersIn: "v"))) ?? 0
        let isSTN = ati.uppercased().contains("STN")
        checks.append(DongleCheck(
            name: "Version (ATI)",
            passed: isSTN || (num >= 1.4 && num < 2.0) ? true : (num >= 2.0 ? nil : false),
            detail: ati.isEmpty ? "No reply" :
                ati + (num >= 2.0 ? " (versions labelled 2.x are often clones; check the next items)" : "")
        ))

        let at1 = (try? await elm.command("AT@1").joined(separator: " ")) ?? ""
        checks.append(DongleCheck(name: "Device description (AT@1)",
                                  passed: at1.isEmpty || at1 == "?" ? false : true,
                                  detail: at1.isEmpty ? "No reply" : at1))

        let cea = (try? await elm.command("ATCEA F1")) ?? []
        let ceaOK = cea.contains("OK")
        checks.append(DongleCheck(name: "CAN extended addressing (ATCEA F1)", passed: ceaOK,
                                  detail: ceaOK ? "Supported" : "Not supported (reply: \(cea.joined(separator: " ")))"))
        _ = try? await elm.command("ATCEA")  // turn it back off

        // 3-second monitor test on ID 200.
        frames.clear()
        do {
            try await elm.startMonitor(filter: CANFilter(id: "200", mask: ""))
            try await Task.sleep(nanoseconds: 3_000_000_000)
            frames.publish()
            let count: Int = frames.entries.first(where: { $0.id == 0x200 })?.count ?? 0
            let overflows = elm.overflowCount
            await elm.stopMonitor()
            let pass = count > 0 && overflows == 0
            checks.append(DongleCheck(
                name: "Monitor 0x200 for 3 s (ignition on)",
                passed: pass,
                detail: "\(count) frames, \(overflows) × BUFFER FULL" +
                    (count == 0 ? " · is the ignition on?" : "")
            ))
        } catch {
            checks.append(DongleCheck(name: "Monitor test", passed: false, detail: error.localizedDescription))
        }
    }

    // MARK: - Fault codes

    /// Standard OBD-II Mode 03 (stored DTCs).
    func readOBDCodes() async {
        await withISOTP {
            switch FaultCode.stored(from: try await elm.command("03", timeout: 6)) {
            case .silent:
                // Silence isn't the same as "no codes", so don't report it that way.
                throw Self.failure("The bike didn't answer. Check the key is on, and that the request header is 7DF with no extended address.")
            case .refused(let nrc):
                throw Self.failure(String(format: "The bike refused the request (code %02X).", nrc))
            case .codes(let codes, let missing):
                if missing > 0 { note = "The reply was cut short: \(missing) more codes didn't arrive. Try again." }
                return codes.map { DTC(code: $0, status: "stored", source: "OBD 03") }
            }
        }
    }

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "Diagnostics", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }

    /// Added under a successful read, such as a list that was cut short.
    private var note: String?

    /// UDS ReadDTCInformation, reportDTCByStatusMask (19 02 FF).
    func readUDSCodes() async {
        await withISOTP {
            let lines = try await elm.command("1902FF", timeout: 6)
            let bytes = Self.payload(from: lines)
            var out: [DTC] = []
            if let idx = Self.find([0x59, 0x02], in: bytes) {
                var i = idx + 3   // 59 02 <availabilityMask>
                while i + 3 < bytes.count {
                    let code = String(format: "%02X%02X%02X", bytes[i], bytes[i + 1], bytes[i + 2])
                    out.append(DTC(code: code, status: Self.udsStatus(bytes[i + 3]), source: "UDS 19 02"))
                    i += 4
                }
            } else if let neg = Self.find([0x7F, 0x19], in: bytes), neg + 2 < bytes.count {
                throw NSError(domain: "UDS", code: Int(bytes[neg + 2]), userInfo: [
                    NSLocalizedDescriptionKey: String(format: "ECU refused the request (NRC 0x%02X)", bytes[neg + 2]),
                ])
            }
            return out
        }
    }

    private func withISOTP(_ body: () async throws -> [DTC]) async {
        message = nil
        note = nil
        dtcs = []
        do {
            let result = try await request(body)
            dtcs = result
            message = note ?? (result.isEmpty ? "The bike reports no stored fault codes." : nil)
        } catch {
            message = error.localizedDescription
        }
    }

    /// Pauses the stream, sets up ISO-TP to the diagnostic target, runs `body`, and puts the
    /// monitor settings back. The dashboard stream restarts by itself afterwards.
    private func request<T>(_ body: () async throws -> T) async throws -> T {
        running = true
        defer { running = false }
        await elm.stopMonitor()
        func restore() async {
            _ = try? await elm.command("ATCEA")
            _ = try? await elm.command("ATH1")
            _ = try? await elm.command("ATCAF0")
        }
        do {
            try await elm.expectOK("ATCAF1")   // let the adapter handle ISO-TP framing
            try await elm.expectOK("ATH0")
            try await elm.expectOK("ATSH \(requestHeader)")
            let cea = extendedAddress.trimmingCharacters(in: .whitespaces)
            if !cea.isEmpty { try await elm.expectOK("ATCEA \(cea)") }
            let result = try await body()
            await restore()
            return result
        } catch {
            await restore()
            throw error
        }
    }

    // MARK: - VIN

    /// Asks the bike for its VIN the way Energica's own tool does: controller A9, sent on 7C0,
    /// replies on 7E0 from tester address F1. Falls back to OBD-II 09 02 and UDS 22 F190. Read-only.
    func readVIN() async throws -> String {
        running = true
        defer { running = false }
        // The bike often misses the first try, so ask up to 3 times and keep only a VIN that
        // passes its check digit (Energica fills it in; a garbled read won't).
        var energica: Error = Self.failure("The bike didn't send its VIN. Check the key is on, or type the VIN in.")
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
            do {
                let vin = try await readEnergicaVIN()
                if Self.checkDigitOK(vin) { return vin }
                energica = Self.failure("The VIN came back garbled (\(vin)). Try again, or type the VIN in.")
            } catch { energica = error }
        }
        let generic = try? await request { () async throws -> String in
            for (cmd, prefix) in [("0902", [UInt8(0x49), 0x02]), ("22F190", [0x62, 0xF1, 0x90])] {
                let lines = (try? await elm.command(cmd, timeout: 4)) ?? []
                if let vin = Self.vin(from: Self.payload(from: lines), after: prefix) { return vin }
            }
            throw Self.failure("")
        }
        running = true
        if let generic { return generic }
        throw energica
    }

    /// `10 81` (standard session), `1A 90` (VIN), then flow control `30 FF 00` so the rest follows.
    /// The bike numbers its continuation frames from 0, so the reply is put together here.
    private func readEnergicaVIN() async throws -> String {
        await elm.stopMonitor()
        _ = try? await elm.command("ATCEA")
        _ = try? await elm.command("ATH1")
        func frame(_ b: [UInt8]) -> ELM327.TXFrame {
            ELM327.TXFrame(id: 0x7C0, data: [0xA9] + b + Array(repeating: 0, count: 7 - b.count))
        }
        let replies = try await elm.transmit([
            frame([0x02, 0x10, 0x81]),
            frame([0x02, 0x1A, 0x90]),
            frame([0x30, 0xFF, 0x00]),
        ], listen: 0x7E0, waitMs: 300)
        _ = try? await elm.command("ATCAF0")
        switch Self.energicaVIN(from: replies.filter { $0.id == 0x7E0 }.map(\.data)) {
        case .vin(let v): return v
        case .refused(let nrc): throw Self.failure(String(format: "The bike refused the VIN request (code %02X). Type the VIN in instead.", nrc))
        case .incomplete: throw Self.failure("The VIN reply was cut short. Try again, or type the VIN in.")
        case .silent: throw Self.failure("The bike didn't send its VIN. Check the key is on, or type the VIN in.")
        }
    }

    /// ISO 3779 check digit in position 9, plus the Energica prefix.
    nonisolated static func checkDigitOK(_ vin: String) -> Bool {
        let c = Array(vin.uppercased())
        guard c.count == 17, vin.uppercased().hasPrefix("ZNN") else { return false }
        func value(_ ch: Character) -> Int? {
            if let d = ch.wholeNumberValue { return d }
            let table = "A1B2C3D4E5F6G7H8J1K2L3M4N5P7R9S2T3U4V5W6X7Y8Z9"
            guard let i = table.firstIndex(of: ch), ch.isLetter else { return nil }
            return table[table.index(after: i)].wholeNumberValue
        }
        let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        var sum = 0
        for (ch, w) in zip(c, weights) {
            guard let v = value(ch) else { return false }
            sum += v * w
        }
        let r = sum % 11
        return c[8] == (r == 10 ? "X" : Character(String(r)))
    }

    enum VINReply: Equatable { case vin(String), refused(UInt8), incomplete, silent }

    /// Puts together the `5A 90` reply from 7E0 frames (each starts with F1, the tester address).
    nonisolated static func energicaVIN(from frames: [[UInt8]]) -> VINReply {
        var payload: [UInt8] = []
        var total = 0
        var nextSeq: UInt8?
        for d in frames where d.count >= 3 && d[0] == 0xF1 {
            let pci = d[1] >> 4
            switch pci {
            case 0:  // single frame
                let n = Int(d[1] & 0x0F)
                let body = Array(d[2..<min(d.count, 2 + n)])
                if body.count >= 3, body[0] == 0x7F, body[1] == 0x1A { return .refused(body[2]) }
                if body.first == 0x5A, body.count >= 2, body[1] == 0x90 { payload = body; total = body.count }
            case 1:  // first frame
                total = Int(d[1] & 0x0F) << 8 | Int(d[2])
                payload = Array(d[3...])
                nextSeq = nil
            case 2 where total > 0:  // consecutive frame, numbered from 0 here (1 elsewhere)
                let seq = d[1] & 0x0F
                if let n = nextSeq, seq != n { return .incomplete }
                nextSeq = (seq + 1) & 0x0F
                payload += d[2...]
            default: break
            }
        }
        guard total > 0 else { return .silent }
        guard payload.count >= total else { return .incomplete }
        payload = Array(payload.prefix(total))
        guard payload.starts(with: [0x5A, 0x90]) else { return .silent }
        let text = String(decoding: payload.dropFirst(2).filter { (0x30...0x5A).contains($0) }, as: UTF8.self)
        guard text.count >= 17 else { return .incomplete }
        return .vin(String(text.prefix(17)))
    }

    /// The 17 VIN characters after a reply's prefix (Mode 09 adds a count byte, 01, first).
    nonisolated static func vin(from bytes: [UInt8], after prefix: [UInt8]) -> String? {
        guard let i = find(prefix, in: bytes) else { return nil }
        var rest = Array(bytes[(i + prefix.count)...])
        if prefix.first == 0x49, rest.first == 0x01, rest.count >= 18 { rest.removeFirst() }
        let text = String(decoding: rest.filter { (0x30...0x5A).contains($0) }, as: UTF8.self)
        guard text.count >= 17 else { return nil }
        let vin = String(text.prefix(17))
        return vin.allSatisfy({ $0.isLetter || $0.isNumber }) ? vin : nil
    }

    // MARK: - Parsing helpers

    /// Joins ELM ISO-TP output into bytes. Handles "0: 59 02 ..." multi-frame lines
    /// and drops the leading length line.
    nonisolated static func payload(from lines: [String]) -> [UInt8] {
        var bytes: [UInt8] = []
        for raw in lines {
            var line = raw.replacingOccurrences(of: " ", with: "")
            if line == "NODATA" || line.contains("ERROR") || line == "?" || line.hasPrefix("SEARCHING") { continue }
            if let colon = line.firstIndex(of: ":") { line = String(line[line.index(after: colon)...]) }
            else if line.count == 3 { continue }   // multi-frame total length
            var i = line.startIndex
            while let j = line.index(i, offsetBy: 2, limitedBy: line.endIndex), i < line.endIndex {
                if let b = UInt8(line[i..<j], radix: 16) { bytes.append(b) }
                i = j
            }
        }
        return bytes
    }

    nonisolated static func find(_ pattern: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= pattern.count else { return nil }
        for i in 0...(bytes.count - pattern.count) where Array(bytes[i..<(i + pattern.count)]) == pattern {
            return i
        }
        return nil
    }

    static func udsStatus(_ s: UInt8) -> String {
        var parts: [String] = []
        if s & 0x01 != 0 { parts.append("failing now") }
        if s & 0x08 != 0 { parts.append("confirmed") }
        if s & 0x04 != 0 { parts.append("pending") }
        if s & 0x80 != 0 { parts.append("warning lamp") }
        return parts.isEmpty ? String(format: "status 0x%02X", s) : parts.joined(separator: ", ")
    }
}
