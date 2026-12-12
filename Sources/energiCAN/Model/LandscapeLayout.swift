import Foundation

/// The ride screen's blocks in landscape, kept apart from the portrait layout: a left side that stays
/// put and a right side that scrolls. Stored as "left,blocks|right,blocks"; empty = the default.
struct LandscapeLayout: Equatable {
    static let key = "ride.layoutLandscape"
    static let hiddenKey = "ride.layoutHiddenLandscape"
    /// Until something is hidden or shown in landscape, it hides what portrait hides.
    static let sameAsPortrait = "*"
    static let riding: Set<String> = ["modes", "indicators", "speed", "power", "powerBar"]

    var left: [String]
    var right: [String]

    /// `portrait` is every block in portrait order: the starting point, and where new blocks come from.
    init(stored: String, portrait: [String]) {
        let sides = stored.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.split(separator: ",").map(String.init) }
        guard sides.count == 2 else {
            left = portrait.filter(Self.riding.contains)
            right = portrait.filter { !Self.riding.contains($0) && $0 != "battery" }
            if portrait.contains("battery") { right.append("battery") }
            return
        }
        var seen = Set<String>()
        left = sides[0].filter { portrait.contains($0) && seen.insert($0).inserted }
        right = sides[1].filter { portrait.contains($0) && seen.insert($0).inserted }
        for id in portrait where !seen.contains(id) { addRight(id) }
    }

    var stored: String { left.joined(separator: ",") + "|" + right.joined(separator: ",") }

    static func hidden(_ stored: String, portrait: String) -> Set<String> {
        Set((stored == sameAsPortrait ? portrait : stored).split(separator: ",").map(String.init))
    }

    func side(of id: String) -> [String] { left.contains(id) ? left : right }

    /// Up or down within its side.
    mutating func move(_ id: String, by delta: Int) {
        func moved(_ list: [String]) -> [String] {
            guard let i = list.firstIndex(of: id) else { return list }
            var l = list
            l.swapAt(i, min(max(i + delta, 0), l.count - 1))
            return l
        }
        left = moved(left); right = moved(right)
    }

    mutating func switchSide(_ id: String) {
        if let i = left.firstIndex(of: id) { left.remove(at: i); addRight(id) }
        else if let i = right.firstIndex(of: id) { right.remove(at: i); left.append(id) }
    }

    /// Dropped on another block: after it when coming from above on the same side, otherwise before it.
    mutating func drop(_ id: String, onto target: String) {
        guard id != target, left.contains(id) || right.contains(id) else { return }
        let list = side(of: target)
        guard let t = list.firstIndex(of: target) else { return }
        let after = list.firstIndex(of: id).map { $0 < t } ?? false
        left.removeAll { $0 == id }; right.removeAll { $0 == id }
        if let i = left.firstIndex(of: target) { left.insert(id, at: after ? i + 1 : i) }
        else if let i = right.firstIndex(of: target) { right.insert(id, at: after ? i + 1 : i) }
    }

    /// At the bottom right, but above a battery that's pinned there.
    private mutating func addRight(_ id: String) {
        right.insert(id, at: id != "battery" && right.last == "battery" ? right.count - 1 : right.count)
    }

    /// Splits the scrolling rows into at most `count` columns of roughly equal (estimated) height.
    static func columns(_ rows: [[String]], count: Int) -> [[[String]]] {
        func weight(_ row: [String]) -> Double { row[0] == "cells" || row[0] == "spreadLog" ? 3 : 1 }
        let n = max(1, min(count, rows.count))
        let share = rows.map(weight).reduce(0, +) / Double(n)
        var out: [[[String]]] = [[]]
        var height = 0.0
        for (i, r) in rows.enumerated() {
            let w = weight(r), open = n - out.count   // columns still to start
            if !out[out.count - 1].isEmpty, open > 0, height + w / 2 > share || rows.count - i <= open {
                out.append([]); height = 0
            }
            out[out.count - 1].append(r); height += w
        }
        return out
    }
}
