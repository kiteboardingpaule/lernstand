import Foundation
import Testing
@testable import SemesterCore

@Suite struct LessonPlannerTests {
    func day(_ text: String) -> Date { BackupCodec.day(from: text)! }

    @Test func skipsTodayAndHolidays() {
        let breaks = [DayRange(start: day("2026-12-24"), end: day("2027-01-06"))]
        func next(_ from: String, _ weekdays: Set<Int>, _ count: Int = 2) -> [Date] {
            LessonPlanner.next(after: day(from), weekdays: weekdays, count: count, breaks: breaks)
        }
        // Montag und Mittwoch, gefragt am Montag: erst Mittwoch, dann der nächste Montag.
        #expect(next("2026-11-09", [1, 3]) == ["2026-11-11", "2026-11-16"].map(day))
        #expect(next("2026-12-22", [2, 4]) == ["2027-01-07", "2027-01-12"].map(day))
        #expect(next("2026-11-09", []).isEmpty && next("2026-11-09", [1], 0).isEmpty)
    }

    @Test func oldFilesStillDecodeAndNewFieldsAreOptional() throws {
        let json = """
        {"format": "semester-progress", "version": 1, "semesters": [{"name": "WS", "start": "2026-10-12", "end": "2027-02-05",
          "subjects": [{"name": "Num", "todos": [{"text": "A"}]}], "exams": [{"name": "Num", "date": "2027-02-10"}]}]}
        """
        let semester = try #require(try BackupCodec.decode(Data(json.utf8)).semesters.first)
        #expect(semester.mode == nil && semester.exams?.first?.kind == nil && semester.subjects[0].lessons == nil)
        #expect(semester.subjects[0].todos?.first?.homework == nil)
    }
}
