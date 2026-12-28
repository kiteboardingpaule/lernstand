import Foundation

/// Ein Abschnitt im Lernblock: Minuten ab dessen Beginn.
public struct BlockSegment: Equatable, Sendable {
    public var start: Int
    public var minutes: Int
    public var end: Int { start + minutes }

    public init(start: Int, minutes: Int) {
        self.start = start
        self.minutes = minutes
    }
}

/// Teilt einen Lernblock auf seine Sachen auf, nacheinander und in 5-Minuten-Schritten.
public enum BlockPlanner {
    public static let step = 5

    /// `shares`: gewünschte Minuten je Sache, `nil` = teilt sich gleichmäßig, was übrig ist.
    /// Es läuft nie über das Ende hinaus: Reicht die Zeit nicht, schrumpfen alle im Verhältnis.
    /// Haben alle eine eigene Länge und bleibt Zeit, ist der Rest am Ende frei.
    public static func segments(total: Int, shares: [Int?]) -> [BlockSegment] {
        guard !shares.isEmpty, total > 0 else { return [] }
        guard total >= step * shares.count else {
            // Mehr Sachen als 5-Minuten-Stücke: gleichmäßig, so gut es geht.
            return laid(shares.indices.map { total * ($0 + 1) / shares.count - total * $0 / shares.count })
        }
        let open = shares.filter { $0 == nil }.count
        let wanted = shares.compactMap { $0 }.map { max(step, $0) }
        let room = total - open * step
        let fixed = wanted.reduce(0, +) > room ? shrunk(wanted, to: room) : wanted
        let rest = total - fixed.reduce(0, +)
        // Gleiche Stücke; das letzte ohne eigene Länge nimmt, was beim Runden übrig bleibt.
        let even = open == 0 ? 0 : max(step, rest / open / step * step)
        var nextFixed = fixed.makeIterator()
        var seen = 0
        return laid(shares.map { share in
            if share != nil { return nextFixed.next()! }
            seen += 1
            return seen == open ? rest - even * (open - 1) : even
        })
    }

    private static func laid(_ minutes: [Int]) -> [BlockSegment] {
        var start = 0
        return minutes.map { length in
            defer { start += length }
            return BlockSegment(start: start, minutes: length)
        }
    }

    /// Im Verhältnis kleiner, jedes mindestens 5 Minuten, zusammen genau `total`.
    private static func shrunk(_ minutes: [Int], to total: Int) -> [Int] {
        guard !minutes.isEmpty else { return [] }
        let extra = total - step * minutes.count
        let weights = minutes.map { $0 - step }
        let sum = max(1, weights.reduce(0, +))
        var weight = 0
        var last = 0
        return minutes.indices.map { index in
            weight += weights[index]
            let edge = index == minutes.count - 1 ? extra : Int((Double(extra * weight) / Double(sum) / Double(step)).rounded()) * step
            defer { last = edge }
            return step + edge - last
        }
    }

    /// Zieht die Linie unter Abschnitt `index`: Er wird länger, der nächste kürzer. Unter dem letzten wird Zeit frei oder belegt.
    /// Danach hat jede Sache eine feste Länge.
    public static func movingEdge(_ index: Int, by delta: Double, in segments: [BlockSegment], total: Int) -> [Int] {
        var minutes = segments.map(\.minutes)
        guard segments.indices.contains(index) else { return minutes }
        let isLast = index == segments.count - 1
        let lowest = segments[index].start + step
        let highest = isLast ? total : segments[index + 1].end - step
        guard lowest <= highest else { return minutes }
        let edge = min(max(Int(((Double(segments[index].end) + delta) / Double(step)).rounded()) * step, lowest), highest)
        minutes[index] = edge - segments[index].start
        if !isLast { minutes[index + 1] = segments[index + 1].end - edge }
        return minutes
    }

    /// An welche Stelle eine Sache rückt, wenn ihre Mitte bei `minute` losgelassen wird. `segments` ohne sie selbst.
    public static func position(at minute: Double, in segments: [BlockSegment]) -> Int {
        segments.filter { Double($0.start) + Double($0.minutes) / 2 < minute }.count
    }
}
