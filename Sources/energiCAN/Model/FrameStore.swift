import Foundation

/// Keeps the latest payload per CAN ID, for the sniffer.
/// Frames arrive up to ~1000/s, so the store updates a private table on every
/// frame and publishes a snapshot to SwiftUI only a few times per second.
@MainActor
final class FrameStore: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let id: UInt32
        var extended: Bool
        var data: [UInt8]
        var previous: [UInt8]
        var count: Int
        var rate: Double
        var lastTime: TimeInterval
        /// When each byte last changed value (for highlighting).
        var changedAt: [TimeInterval]

        var idHex: String { CANFrame.format(id: id, extended: extended) }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var framesPerSecond: Double = 0
    @Published private(set) var totalFrames = 0

    private var table: [UInt32: Entry] = [:]
    private var countsAtLastTick: [UInt32: Int] = [:]
    private var totalAtLastTick = 0
    private var lastTick = Date().timeIntervalSince1970

    func ingest(_ f: CANFrame) {
        pendingTotal += 1
        if var e = table[f.id] {
            var changed = e.changedAt
            if changed.count < f.data.count {
                changed += Array(repeating: f.time, count: f.data.count - changed.count)
            }
            for i in 0..<f.data.count where i >= e.data.count || e.data[i] != f.data[i] {
                changed[i] = f.time
            }
            e.previous = e.data
            e.data = f.data
            e.count += 1
            e.lastTime = f.time
            e.changedAt = changed
            table[f.id] = e
        } else {
            table[f.id] = Entry(
                id: f.id, extended: f.extended, data: f.data, previous: f.data,
                count: 1, rate: 0, lastTime: f.time,
                changedAt: Array(repeating: 0, count: f.data.count)
            )
        }
    }

    private var pendingTotal = 0

    /// Called by the app's refresh timer.
    /// `lists` false skips rebuilding the sorted list the screens show (in the background).
    func publish(lists: Bool = true) {
        let now = Date().timeIntervalSince1970
        let dt = max(0.05, now - lastTick)
        for (id, var e) in table {
            let before = countsAtLastTick[id] ?? 0
            let inst = Double(e.count - before) / dt
            e.rate = e.rate == 0 ? inst : e.rate * 0.7 + inst * 0.3
            table[id] = e
            countsAtLastTick[id] = e.count
        }
        let inst = Double(pendingTotal - totalAtLastTick) / dt
        // Assign only on a change: each assignment redraws every view watching the frame counts.
        var fps = framesPerSecond * 0.7 + inst * 0.3
        if fps < 0.5 && inst == 0 { fps = 0 }
        if fps != framesPerSecond { framesPerSecond = fps }
        totalAtLastTick = pendingTotal
        lastTick = now
        if totalFrames != pendingTotal { totalFrames = pendingTotal }
        guard lists else { return }
        let sorted = table.values.sorted { $0.id < $1.id }
        if sorted != entries { entries = sorted }
    }

    func clear() {
        table.removeAll()
        countsAtLastTick.removeAll()
        pendingTotal = 0
        totalAtLastTick = 0
        entries = []
        totalFrames = 0
        framesPerSecond = 0
    }
}
