import Foundation
import Testing
@testable import SemesterCore

@Suite struct GradeTests {
    @Test func readsAndWritesMarks() throws {
        let marks = GradeScale.marks
        #expect(["2", " 2,5", "2.5", "1", "6"].map(marks.parse) == [2, 2.5, 2.5, 1, 6])
        let (plus, minus) = (try #require(marks.parse("2+")), try #require(marks.parse("3-")))
        #expect(abs(plus - 5.0 / 3) < 1e-9 && abs(minus - 10.0 / 3) < 1e-9)
        #expect(marks.parse("1+") == 1 && marks.parse("6-") == 6)
        #expect(["", "0", "7", "2,5+", "+", "zwei", "-2", "1e0", "2 3"].map(marks.parse) == Array(repeating: nil, count: 9))
        #expect(["2", "2+", "2,5", "3-", "1,75"].map { marks.format(marks.parse($0)!) } == ["2", "2+", "2,5", "3−", "1,75"])
        #expect(marks.formatAverage(2.3333) == "2,33" && marks.formatAverage(2) == "2,00")
    }

    @Test func readsPointsAndConverts() {
        let points = GradeScale.points
        #expect(["0", "15", "16", "7,5", "2+"].map(points.parse) == [0, 15, nil, nil, nil])
        #expect([15, 14, 11, 5, 1, 0].map { GradeScale.marks.format(points.convert($0, to: .marks)) } == ["1", "1", "2", "4", "5−", "6"])
        #expect([1, 2, 4, 6].map { GradeScale.marks.convert($0, to: .points) } == [14, 11, 5, 0])
        #expect(points.convert(9, to: .points) == 9)
    }

    @Test func bothHalvesCountEqually() {
        // Eine Klausur wiegt so viel wie alle drei mündlichen Noten zusammen.
        let average = GradeAverage(written: [3], oral: [1, 2, 3], writtenPercent: 50)
        #expect(average.written == 3 && average.oral == 2 && average.total == 2.5)
        #expect(GradeAverage(written: [4], oral: [1], writtenPercent: 75).total == 3.25)
        #expect(GradeAverage(written: [], oral: [1, 2], writtenPercent: 50).total == 1.5)
        #expect(GradeAverage(written: [2], oral: [], writtenPercent: 0).total == 2)
        #expect(GradeAverage(written: [], oral: [], writtenPercent: 50).total == nil)
    }
}
