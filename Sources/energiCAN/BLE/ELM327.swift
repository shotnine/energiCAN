import Foundation

struct CANFrame: Sendable {
    let id: UInt32
    let extended: Bool
    let data: [UInt8]
    let time: TimeInterval

    var idHex: String { CANFrame.format(id: id, extended: extended) }

    static func format(id: UInt32, extended: Bool) -> String {
        extended ? String(format: "%08X", id) : String(format: "%03X", id)
    }

    /// Parses one ELM327 monitor line, printed with ATH1 (headers on) and ATS0 (no spaces).
    /// Standard (11-bit) frames are 3 hex ID digits + data, so the length is odd.
    /// Extended (29-bit) frames are 8 hex ID digits + data, so the length is even.
    static func parse(line raw: String, time: TimeInterval) -> CANFrame? {
        let line = raw.replacingOccurrences(of: " ", with: "")
        guard line.count >= 3, line.allSatisfy(\.isHexDigit) else { return nil }
        let chars = Array(line.utf8)
        let extended = chars.count % 2 == 0
        let idLen = extended ? 8 : 3
        guard chars.count >= idLen else { return nil }
        guard let id = UInt32(String(decoding: chars[0..<idLen], as: UTF8.self), radix: 16) else { return nil }
        var data: [UInt8] = []
        var i = idLen
        while i + 1 < chars.count {
            guard let b = UInt8(String(decoding: chars[i..<(i + 2)], as: UTF8.self), radix: 16) else { return nil }
            data.append(b)
            i += 2
        }
        guard data.count <= 8 else { return nil }
        return CANFrame(id: id, extended: extended, data: data, time: time)
    }
}

/// Receive filter for monitor mode. Narrowing what the dongle forwards is
/// essential: the bike sends ~1300 frames/s, far more than BLE can carry.
struct CANFilter: Equatable, Codable {
    var id: String = ""     // hex, empty = no filter
    var mask: String = ""   // hex, empty = exact ID match

    var isEmpty: Bool { id.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Whether an 11-bit ID gets through this filter.
    func passes(_ canID: UInt32) -> Bool {
        guard let id = UInt32(id.trimmingCharacters(in: .whitespaces), radix: 16) else { return true }
        let m = UInt32(mask.trimmingCharacters(in: .whitespaces), radix: 16) ?? 0x7FF
        return canID & m == id & m
    }

    /// Splits IDs into filters that each let through at most `maxPass` distinct IDs,
    /// so a group never drags in a pile of unrelated high-rate frames.
    static func groups(for ids: [UInt32], maxPass: Int = 4) -> [CANFilter] {
        var out: [CANFilter] = []
        var current: [UInt32] = []
        for id in Set(ids).sorted() {
            let trial = current + [id]
            if current.isEmpty || passCount(trial) <= maxPass {
                current = trial
            } else {
                out.append(.covering(ids: current))
                current = [id]
            }
        }
        if !current.isEmpty { out.append(.covering(ids: current)) }
        return out
    }

    static func passCount(_ ids: [UInt32]) -> Int {
        guard let first = ids.first else { return 0 }
        var differing: UInt32 = 0
        for id in ids { differing |= id ^ first }
        return 1 << (differing & 0x7FF).nonzeroBitCount
    }

    /// One ID/mask that passes every given ID (it may pass a few others too).
    static func covering(ids: [UInt32]) -> CANFilter {
        guard let first = ids.first else { return CANFilter() }
        if ids.count == 1 { return CANFilter(id: String(format: "%03X", first), mask: "") }
        var differing: UInt32 = 0
        for id in ids { differing |= id ^ first }
        let mask = ~differing & 0x7FF
        return CANFilter(id: String(format: "%03X", first & mask), mask: String(format: "%03X", mask))
    }
}

enum ELMError: LocalizedError {
    case notConnected
    case timeout(String)
    case unsupported(String)
    case busError(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: "Dongle is not connected."
        case .timeout(let c): "No reply to \(c)."
        case .unsupported(let c): "Dongle answered '?' to \(c)."
        case .busError(let m): "CAN bus error while sending: \(m)"
        }
    }
}

/// Command / response driver for ELM327-compatible adapters.
@MainActor
final class ELM327: ObservableObject {
    enum Mode: Equatable { case offline, idle, busy, monitoring }

    @Published private(set) var mode: Mode = .offline
    @Published private(set) var adapterInfo: String = ""
    @Published private(set) var initError: String?
    @Published private(set) var overflowCount = 0
    @Published private(set) var terminal: [String] = []
    @Published private(set) var currentFilter = CANFilter()

    /// Called for every monitored frame.
    var onFrame: ((CANFrame) -> Void)?

    let transport: BLETransport

    private var rxBuffer: [UInt8] = []
    private var collected: [String] = []
    private var pending: CheckedContinuation<[String], Error>?
    private var timeoutTask: Task<Void, Never>?
    private var commandInFlight = false
    private var stoppingMonitor = false
    private var wantMonitor = false
    /// Raw-frame mode (ATCAF0) is known to be set, and the filter the adapter holds,
    /// so switching filter groups can skip redundant commands.
    private var rawFramesSet = false
    private var adapterFilter: (id: String, mask: String)?

    init(transport: BLETransport) {
        self.transport = transport
        transport.onData = { [weak self] data in self?.receive(data) }
        transport.onReady = { [weak self] in
            Task { await self?.initialize() }
        }
        transport.onDisconnect = { [weak self] in
            guard let self else { return }
            self.mode = .offline
            self.wantMonitor = false
            self.rawFramesSet = false
            self.adapterFilter = nil
            self.finish(.failure(ELMError.notConnected))
        }
    }

    var isMonitoring: Bool { mode == .monitoring }

    /// Called once the adapter is set up after each (re)connection.
    var onInitialized: (() -> Void)?

    // MARK: - Setup

    func initialize() async {
        initError = nil
        rawFramesSet = false
        adapterFilter = nil
        mode = .busy
        do {
            _ = try? await command("ATZ", timeout: 5)   // reset; slow on clones
            try await expectOK("ATE0")                  // echo off
            try await expectOK("ATL0")                  // no linefeeds
            try await expectOK("ATS0")                  // no spaces (halves BLE traffic)
            try await expectOK("ATH1")                  // show CAN IDs
            try await expectOK("ATSP6")                 // ISO 15765-4 CAN, 11-bit, 500 kbit/s
            _ = try? await command("ATCSM1")            // silent monitoring: never ACK on the bus
            let info = (try? await command("ATI").joined(separator: " ")) ?? ""
            let desc = (try? await command("AT@1").joined(separator: " ")) ?? ""
            adapterInfo = [info, desc].filter { !$0.isEmpty }.joined(separator: " · ")
            mode = .idle
            onInitialized?()
        } catch {
            initError = error.localizedDescription
            mode = .idle
        }
    }

    // MARK: - Commands

    /// Sends one command and returns the reply lines (without the '>' prompt).
    func command(_ cmd: String, timeout: Double = 3) async throws -> [String] {
        guard transport.isReady else { throw ELMError.notConnected }
        if mode == .monitoring { await stopMonitor() }
        while commandInFlight {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // A filter rotation may have restarted monitoring while we waited.
        if mode == .monitoring && !commandInFlight { await stopMonitor() }
        commandInFlight = true
        defer { commandInFlight = false }
        noteStateChange(cmd)

        appendTerminal("> \(cmd)")
        let lines = try await awaitPrompt(timeout: timeout, label: cmd) {
            self.transport.send(cmd + "\r")
        }
        lines.forEach { appendTerminal($0) }
        return lines
    }

    /// Commands that change the CAN formatting or receive filter invalidate what we cached.
    private func noteStateChange(_ cmd: String) {
        let c = cmd.uppercased().replacingOccurrences(of: " ", with: "")
        if c.hasPrefix("ATCAF") { rawFramesSet = c == "ATCAF0" }
        if c.hasPrefix("ATZ") || c.hasPrefix("ATD") || c.hasPrefix("ATWS") {
            rawFramesSet = false
            adapterFilter = nil
        }
        if c.hasPrefix("ATCRA") || c.hasPrefix("ATCF") || c.hasPrefix("ATCM") { adapterFilter = nil }
    }

    @discardableResult
    func expectOK(_ cmd: String) async throws -> [String] {
        let lines = try await command(cmd)
        if lines.contains("?") { throw ELMError.unsupported(cmd) }
        return lines
    }

    // MARK: - Transmit

    struct TXFrame {
        let id: UInt32
        let data: [UInt8]
    }

    /// Sends raw 11-bit CAN frames in order and returns the frames seen on `listenID`
    /// while the adapter waited after each one. This is the only path in the app that
    /// puts anything on the bike's bus. Monitoring is stopped first; the caller restarts it.
    func transmit(_ frames: [TXFrame], listen listenID: UInt32, waitMs: Int = 200) async throws -> [CANFrame] {
        await stopMonitor()
        var replies: [CANFrame] = []
        try await expectOK("ATCAF0")       // send exactly the 8 bytes given, no ISO-TP byte
        _ = try? await command("ATAR")
        // Without a receive filter, the adapter would treat any bus traffic as the reply.
        try await expectOK(String(format: "ATCRA %03X", listenID))
        try await expectOK(String(format: "ATST %02X", max(1, min(255, waitMs / 4))))
        do {
            var header: UInt32?
            for f in frames {
                guard f.id <= 0x7FF, (1...8).contains(f.data.count) else {
                    throw ELMError.unsupported("frame \(f.id)")
                }
                // Skip a repeated header: a flow-control frame has to follow its first frame quickly.
                if header != f.id { try await expectOK(String(format: "ATSH %03X", f.id)); header = f.id }
                let hex = f.data.map { String(format: "%02X", $0) }.joined()
                appendTerminal(String(format: "TX %03X ", f.id) + f.data.hexString)
                let lines = try await command(hex, timeout: 3)
                if lines.contains("?") { throw ELMError.unsupported(hex) }
                if let bad = lines.first(where: { $0.contains("ERROR") || $0.contains("BUS") }) {
                    throw ELMError.busError(bad)
                }
                let now = Date().timeIntervalSince1970
                replies += lines.compactMap { CANFrame.parse(line: $0, time: now) }
            }
        } catch {
            await restoreAfterTransmit()
            throw error
        }
        await restoreAfterTransmit()
        return replies
    }

    private func restoreAfterTransmit() async {
        _ = try? await command("ATST 32")   // default response timeout (~200 ms)
        _ = try? await command("ATCRA")     // clear the receive filter
    }

    /// Sends text typed by the user in the terminal.
    func sendRaw(_ text: String) async {
        do {
            _ = try await command(text, timeout: 6)
        } catch {
            appendTerminal("! \(error.localizedDescription)")
        }
    }

    func clearTerminal() { terminal.removeAll() }

    // MARK: - Monitoring

    func startMonitor(filter: CANFilter) async throws {
        try await startMonitor(filters: [filter])
    }

    /// Monitors several filter groups in turn, `dwell` seconds each. The adapter can
    /// only hold one filter, and letting everything through overflows BLE.
    func startMonitor(filters: [CANFilter], dwell: Double = 0.7) async throws {
        try await startMonitor(schedule: filters.map { ($0, dwell) })
    }

    /// Monitors filter groups in turn, each for its own number of seconds. `skip` is asked before
    /// each step (by index) and can pass over it for now, which keeps the adapter on the current
    /// filter a little longer instead.
    func startMonitor(schedule: [(filter: CANFilter, dwell: Double)], skip: (@MainActor (Int) -> Bool)? = nil) async throws {
        guard let first = schedule.first else { return }
        rotationTask?.cancel()
        rotationTask = nil
        overflowCount = 0
        try await monitorOne(first.filter)
        guard schedule.count > 1 else { return }
        rotationTask = Task { [weak self] in
            var i = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(schedule[i].dwell * 1_000_000_000))
                guard let self, !Task.isCancelled, self.mode == .monitoring else { return }
                i = (i + 1) % schedule.count
                if schedule[i].filter == self.currentFilter { continue }   // same group twice in a row
                if skip?(i) == true { continue }
                do {
                    try await self.monitorOne(schedule[i].filter)
                } catch {
                    self.appendTerminal("! \(error.localizedDescription)")
                    return
                }
            }
        }
    }

    private var rotationTask: Task<Void, Never>?

    private func monitorOne(_ filter: CANFilter) async throws {
        if mode == .monitoring { await endMonitor() }
        if !rawFramesSet { try await expectOK("ATCAF0") }   // raw frames, no ISO-TP formatting
        try await applyFilter(filter)
        // Stopped by the user (or a command) while the filter was being set.
        if Task.isCancelled { return }
        currentFilter = filter
        wantMonitor = true
        beginMonitor()
    }

    func stopMonitor() async {
        rotationTask?.cancel()
        rotationTask = nil
        await endMonitor()
    }

    private func endMonitor() async {
        wantMonitor = false
        guard mode == .monitoring else { return }
        stoppingMonitor = true
        // Any character stops ATMA; the adapter replies "STOPPED" then '>'.
        _ = try? await awaitPrompt(timeout: 2, label: "stop") {
            self.transport.send("\r")
        }
        stoppingMonitor = false
        mode = .idle
    }

    private func beginMonitor() {
        mode = .monitoring
        rxBuffer.removeAll()
        appendTerminal("> ATMA")
        transport.send("ATMA\r")
    }

    private func applyFilter(_ f: CANFilter) async throws {
        guard !f.isEmpty else {
            // Pass everything.
            _ = try? await command("ATCRA")
            _ = try? await command("ATAR")
            adapterFilter = nil
            return
        }
        // Every filter, exact or masked, is a filter + mask pair (an exact ID is mask 7FF), so a
        // switch is two commands and needs no clearing first. Skipped if the adapter already has it.
        let id = f.id.trimmingCharacters(in: .whitespaces).uppercased()
        var mask = f.mask.trimmingCharacters(in: .whitespaces).uppercased()
        if mask.isEmpty { mask = "7FF" }
        if let a = adapterFilter, a.id == id, a.mask == mask { return }
        try await expectOK("ATCF \(id)")
        try await expectOK("ATCM \(mask)")
        adapterFilter = (id, mask)
    }

    // MARK: - Receive path

    private func receive(_ data: Data) {
        for byte in data {
            switch byte {
            case UInt8(ascii: ">"):
                flushLine()
                handlePrompt()
            case UInt8(ascii: "\r"), UInt8(ascii: "\n"):
                flushLine()
            case 0:
                continue
            default:
                rxBuffer.append(byte)
            }
        }
    }

    private func flushLine() {
        guard !rxBuffer.isEmpty else { return }
        let line = String(decoding: rxBuffer, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        rxBuffer.removeAll(keepingCapacity: true)
        guard !line.isEmpty else { return }

        if mode == .monitoring && !stoppingMonitor {
            if let frame = CANFrame.parse(line: line, time: Date().timeIntervalSince1970) {
                onFrame?(frame)
            } else if line.contains("BUFFER FULL") {
                overflowCount += 1
            } else {
                appendTerminal(line)
            }
        } else {
            collected.append(line)
        }
    }

    private func handlePrompt() {
        if mode == .monitoring && !stoppingMonitor {
            // The adapter dropped out of ATMA by itself (usually BUFFER FULL).
            if wantMonitor {
                transport.send("ATMA\r")
            } else {
                mode = .idle
            }
            return
        }
        let lines = collected.filter { $0 != "STOPPED" }
        collected.removeAll()
        finish(.success(lines))
    }

    private func awaitPrompt(
        timeout: Double,
        label: String,
        send: @escaping () -> Void
    ) async throws -> [String] {
        collected.removeAll()
        return try await withCheckedThrowingContinuation { cont in
            self.pending = cont
            send()
            self.timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(ELMError.timeout(label)))
            }
        }
    }

    private func finish(_ result: Result<[String], Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = pending else { return }
        pending = nil
        cont.resume(with: result)
    }

    private func appendTerminal(_ s: String) {
        terminal.append(s)
        if terminal.count > 500 { terminal.removeFirst(terminal.count - 500) }
    }
}
