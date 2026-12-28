import Foundation
import Testing
@testable import SemesterCore

@Suite struct BlockPlanTests {
    func minutes(_ total: Int, _ shares: [Int?]) -> [Int] { BlockPlanner.segments(total: total, shares: shares).map(\.minutes) }

    @Test func sharesFillTheBlockWithoutOverflow() {
        #expect(minutes(120, [nil, nil, nil]) == [40, 40, 40])
        #expect(minutes(100, [nil, nil, nil]) == [30, 30, 40])
        #expect(minutes(120, [60, nil, nil]) == [60, 30, 30])
        #expect(minutes(120, [30, 45]) == [30, 45])   // Rest am Ende bleibt frei
        #expect(BlockPlanner.segments(total: 120, shares: [30, 45]).map(\.start) == [0, 30])
        // Block kürzer gezogen: alle schrumpfen im Verhältnis und füllen ihn genau.
        #expect(minutes(60, [60, 60]) == [30, 30])
        for total in [15, 40, 65, 90, 127, 300] {
            for shares: [Int?] in [[90, 30, 10], [nil, 200, nil], [5, 5, 5, 300], [nil], [500]] where total >= 5 * shares.count {
                let result = minutes(total, shares)
                #expect(result.allSatisfy { $0 >= 5 } && result.reduce(0, +) <= total, "\(total) \(shares) \(result)")
                if shares.contains(where: { $0 == nil }) || shares.compactMap({ $0 }).reduce(0, +) >= total { #expect(result.reduce(0, +) == total) }
            }
        }
        #expect(minutes(15, Array(repeating: nil, count: 8)).reduce(0, +) == 15)
        #expect(minutes(60, []).isEmpty)
    }

    @Test func movingAnEdgeOnlyTouchesNeighbours() {
        let segments = BlockPlanner.segments(total: 120, shares: [40, 40, 40])
        #expect(BlockPlanner.movingEdge(0, by: 12, in: segments, total: 120) == [50, 30, 40])
        #expect(BlockPlanner.movingEdge(0, by: 500, in: segments, total: 120) == [75, 5, 40])
        #expect(BlockPlanner.movingEdge(1, by: -500, in: segments, total: 120) == [40, 5, 75])
        #expect(BlockPlanner.movingEdge(2, by: -15, in: segments, total: 120) == [40, 40, 25])   // Puffer am Ende
        #expect(BlockPlanner.movingEdge(2, by: 90, in: segments, total: 120) == [40, 40, 40])
        #expect(BlockPlanner.movingEdge(7, by: 5, in: segments, total: 120) == [40, 40, 40])
        #expect(BlockPlanner.position(at: 10, in: segments) == 0 && BlockPlanner.position(at: 61, in: segments) == 2 && BlockPlanner.position(at: 119, in: segments) == 3)
    }

    @Test func dividedBlockStaysOneEntryWithTimesInTheNote() {
        let day = BackupCodec.day(from: "2027-01-13")!
        var items = [StudyItem(subject: "Turbo", title: "VL 5", detail: "Kennfelder"), StudyItem(title: "Bib", isDone: true)]
        let coarse = CalendarPlanner.entries(for: [(day, items)], settings: CalendarSyncSettings())
        #expect(coarse.count == 1 && coarse[0].notes == "○ Turbo VL 5 · Kennfelder\n✓ Bib")
        items[0].share = 75
        let fine = CalendarPlanner.entries(for: [(day, items)], settings: CalendarSyncSettings())
        #expect(fine.count == 1 && fine[0].key == coarse[0].key && fine[0].start == coarse[0].start && fine[0].end == coarse[0].end)
        #expect(fine[0].notes == "○ 16:00 – 17:15  Turbo VL 5 · Kennfelder\n✓ 17:15 – 18:00  Bib")
        var single = CalendarSyncSettings()
        single.style = .single
        #expect(CalendarPlanner.entries(for: [(day, items)], settings: single).map { Int($0.end.timeIntervalSince($0.start) / 60) } == [75, 45])
    }
}
