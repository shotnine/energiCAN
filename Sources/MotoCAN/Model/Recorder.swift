import Foundation

/// Writes every monitored frame to Documents/Logs/can-<date>.csv.
/// The format is time,id,ext,data(hex), which is easy to load in Python or SavvyCAN-style tools.
@MainActor
final class Recorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var framesWritten = 0
    @Published private(set) var currentFile: URL?

    private var handle: FileHandle?
    private var buffer = ""
    private var pendingCount = 0

    static var logsDirectory: URL {
        let dir = URL.documentsDirectory.appending(path: "Logs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start(note: String = "") {
        guard !isRecording else { return }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let url = Self.logsDirectory.appending(path: "can-\(fmt.string(from: Date())).csv")
        var header = "# energiCAN log\n"
        if !note.isEmpty { header += "# \(note)\n" }
        header += "time,id,ext,data\n"
        FileManager.default.createFile(atPath: url.path(), contents: header.data(using: .utf8))
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        currentFile = url
        framesWritten = 0
        pendingCount = 0
        isRecording = handle != nil
    }

    func record(_ f: CANFrame) {
        guard isRecording else { return }
        buffer += String(format: "%.4f,", f.time)
        buffer += f.idHex
        buffer += f.extended ? ",1," : ",0,"
        for b in f.data { buffer += String(format: "%02X", b) }
        buffer += "\n"
        pendingCount += 1
    }

    /// Called by the refresh timer.
    func flush() {
        guard let handle, !buffer.isEmpty else { return }
        handle.write(Data(buffer.utf8))
        buffer.removeAll(keepingCapacity: true)
        framesWritten += pendingCount
        pendingCount = 0
    }

    func stop() {
        flush()
        try? handle?.close()
        handle = nil
        isRecording = false
    }

    static func allLogs() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: logsDirectory, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey]
        )) ?? []
        return urls.filter { $0.pathExtension == "csv" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
