import Foundation
import Testing
@testable import SemesterCore

let calendar = Calendar.semester

func day(_ text: String) -> Date {
    BackupCodec.day(from: text, calendar: calendar)!
}

func days(_ dates: [Date?]) -> [String] {
    dates.map { $0.map { BackupCodec.dayString($0, calendar: calendar) } ?? "–" }
}

/// WS 26/27: Mo 12.10.2026 – Fr 12.2.2027, Weihnachtspause 24.12.–6.1.
let winter = SemesterCalendar(
    start: day("2026-10-12"),
    end: day("2027-02-12"),
    breaks: [DayRange(start: day("2026-12-24"), end: day("2027-01-06"))],
    calendar: calendar
)

func slotStrings(_ slots: [ScheduledSlot?]) -> [String] {
    slots.map { slot in
        guard let slot else { return "–" }
        return BackupCodec.dayString(slot.date, calendar: calendar) + (slot.time.map { " " + $0.string } ?? "")
    }
}

@Suite struct ScheduleTests {
    @Test func weeklyUntilEndSkipsBreak() {
        let dates = ScheduleGenerator.dates(for: RecurrenceRule(weekdays: [2]), in: winter)
        #expect(days(dates).first == "2026-10-13")
        #expect(days(dates).last == "2027-02-09")
        #expect(!days(dates).contains("2026-12-29"))
        #expect(days(dates).contains("2026-12-22"))
        #expect(days(dates).contains("2027-01-12"))
        #expect(dates.count == 16)
    }

    @Test func countLimitsSlots() {
        #expect(ScheduleGenerator.slots(for: [RecurrenceRule(weekdays: [2])], in: winter, count: 13).count == 13)
    }

    @Test func biweeklyFromStartDate() {
        let rule = RecurrenceRule(weekdays: [4], intervalWeeks: 2, startDate: day("2026-10-19"))
        #expect(days(ScheduleGenerator.dates(for: rule, in: winter)).prefix(3) == ["2026-10-22", "2026-11-05", "2026-11-19"])
    }

    @Test func legacyStartWeekMatchesStartDate() {
        let rule = RecurrenceRule.legacy(weekdays: [4], intervalWeeks: 2, startWeek: 2, in: winter)
        #expect(days(ScheduleGenerator.dates(for: rule, in: winter)).prefix(3) == ["2026-10-22", "2026-11-05", "2026-11-19"])
        #expect(RecurrenceRule.legacy(weekdays: [1], intervalWeeks: 1, startWeek: 1, in: winter).startDate == nil)
    }

    @Test func multipleWeekdaysInOrder() {
        let slots = ScheduleGenerator.slots(for: [RecurrenceRule(weekdays: [4, 1])], in: winter, count: 4)
        #expect(slotStrings(slots) == ["2026-10-12", "2026-10-15", "2026-10-19", "2026-10-22"])
    }

    @Test func semesterStartingMidweekSkipsEarlierDays() {
        let semester = SemesterCalendar(start: day("2026-10-14"), end: day("2027-02-12"), calendar: calendar)
        let slots = ScheduleGenerator.slots(for: [RecurrenceRule(weekdays: [1, 3])], in: semester, count: 3)
        #expect(slotStrings(slots) == ["2026-10-14", "2026-10-19", "2026-10-21"])
    }

    @Test func multipleRulesMergeWithTimes() {
        let rules = [
            RecurrenceRule(weekdays: [1], time: TimeOfDay(hour: 14, minute: 15)),
            RecurrenceRule(weekdays: [3], intervalWeeks: 2, time: TimeOfDay(hour: 13, minute: 0)),
        ]
        #expect(slotStrings(ScheduleGenerator.slots(for: rules, in: winter, count: 5)) == [
            "2026-10-12 14:15", "2026-10-14 13:00", "2026-10-19 14:15", "2026-10-26 14:15", "2026-10-28 13:00",
        ])
    }

    @Test func ruleRangeLimitsDates() {
        let rule = RecurrenceRule(weekdays: [2], startDate: day("2026-10-20"), endDate: day("2026-11-10"))
        #expect(days(ScheduleGenerator.dates(for: rule, in: winter)) == ["2026-10-20", "2026-10-27", "2026-11-03", "2026-11-10"])
    }

    @Test func ruleRangeMayExceedSemester() {
        let rule = RecurrenceRule(weekdays: [2], startDate: day("2027-02-01"), endDate: day("2027-02-26"))
        #expect(days(ScheduleGenerator.dates(for: rule, in: winter)) == ["2027-02-02", "2027-02-09", "2027-02-16", "2027-02-23"])
    }

    @Test func sameDayKeepsDifferentTimesAndDropsDuplicates() {
        let rules = [
            RecurrenceRule(weekdays: [4], time: TimeOfDay(hour: 10, minute: 0)),
            RecurrenceRule(weekdays: [4], time: TimeOfDay(hour: 14, minute: 30)),
            RecurrenceRule(weekdays: [4], time: TimeOfDay(hour: 10, minute: 0)),
        ]
        #expect(slotStrings(ScheduleGenerator.slots(for: rules, in: winter, count: 3)) == [
            "2026-10-15 10:00", "2026-10-15 14:30", "2026-10-22 10:00",
        ])
    }

    @Test func cancelledDayShiftsNumbers() {
        let slots = ScheduleGenerator.slots(for: [RecurrenceRule(weekdays: [2])], in: winter,
                                            excluding: [day("2026-10-27")], count: 3)
        #expect(slotStrings(slots) == ["2026-10-13", "2026-10-20", "2026-11-03"])
    }

    @Test func emptyRuleGivesNoDates() {
        #expect(ScheduleGenerator.dates(for: RecurrenceRule(weekdays: []), in: winter).isEmpty)
        #expect(ScheduleGenerator.slots(for: [RecurrenceRule(weekdays: [1])], in: winter, count: 0).isEmpty)
        #expect(ScheduleGenerator.slots(for: [], in: winter).isEmpty)
    }

    @Test func lectureWeeks() {
        #expect(winter.lectureWeek(of: day("2026-10-12")) == 1)
        #expect(winter.lectureWeek(of: day("2026-10-18")) == 1)
        #expect(winter.lectureWeek(of: day("2026-10-19")) == 2)
        #expect(winter.weekCount == 18)
    }

    @Test func plannerKinds() {
        #expect(ChannelPlanner.slots(kind: .unscheduled, rules: [], count: 3, in: winter) == [nil, nil, nil])

        let manual = ChannelPlanner.slots(kind: .deadlines, rules: [], count: nil,
                                          manualDates: [day("2026-11-20"), day("2026-11-06")], in: winter)
        #expect(slotStrings(manual) == ["2026-11-06", "2026-11-20"])

        let rhythm = [RecurrenceRule(weekdays: [5], intervalWeeks: 2, startDate: day("2026-10-30"), time: TimeOfDay(hour: 23, minute: 59))]
        let generated = ChannelPlanner.slots(kind: .deadlines, rules: rhythm, count: 3, in: winter)
        #expect(slotStrings(generated) == ["2026-10-30 23:59", "2026-11-13 23:59", "2026-11-27 23:59"])
    }

    @Test func timeParsing() {
        #expect(TimeOfDay(string: "09:05")?.minutes == 545)
        #expect(TimeOfDay(string: "24:00") == nil)
        #expect(TimeOfDay(minutes: 855).string == "14:15")
    }
}

@Suite struct ReleaseTests {
    @Test func sundaysEndLectureWeeksAndSkipFullBreakWeeks() {
        let days = days(ReleasePlanner.releaseDays(in: winter))
        #expect(days.first == "2026-10-18")
        #expect(days.contains("2026-12-27"))   // 21.–23.12. sind Vorlesungstage
        #expect(!days.contains("2027-01-03"))  // Woche komplett in der Pause
        #expect(days.contains("2027-01-10"))   // 7. und 8.1. sind Vorlesungstage
        #expect(days.last == "2027-02-14")
        #expect(days.count == 17)
    }

    @Test func perWeekAndStartWeek() {
        let slots = ReleasePlanner.slots(count: 5, perWeek: 2, startWeek: 2, in: winter)
        #expect(slotStrings(slots) == ["2026-10-25", "2026-10-25", "2026-11-01", "2026-11-01", "2026-11-08"])
    }

    @Test func surplusStaysUndated() {
        let slots = ReleasePlanner.slots(count: 3, perWeek: 1, startWeek: 18, in: winter)
        #expect(slotStrings(slots) == ["2027-02-14", "–", "–"])
        #expect(ReleasePlanner.slots(count: 2, perWeek: 1, startWeek: 40, in: winter) == [nil, nil])
    }

    @Test func everySecondWeek() {
        let days = days(ReleasePlanner.releaseDays(in: winter, intervalWeeks: 2))
        #expect(days == ["2026-10-18", "2026-11-01", "2026-11-15", "2026-11-29", "2026-12-13",
                         "2026-12-27", "2027-01-10", "2027-01-24", "2027-02-07"])
    }

    @Test func everySecondWeekSkipsBreakWeek() {
        // Ab Woche 2 trifft der Rhythmus die Woche 28.12.–3.1., die komplett in der Pause liegt.
        let days = days(ReleasePlanner.releaseDays(in: winter, startWeek: 2, intervalWeeks: 2))
        #expect(days == ["2026-10-25", "2026-11-08", "2026-11-22", "2026-12-06", "2026-12-20",
                         "2027-01-17", "2027-01-31", "2027-02-14"])
        let slots = ChannelPlanner.slots(kind: .unscheduled, rules: [], count: 3, releasePerWeek: 1,
                                         releaseStartWeek: 2, releaseIntervalWeeks: 2, in: winter)
        #expect(slotStrings(slots) == ["2026-10-25", "2026-11-08", "2026-11-22"])
    }

    @Test func plannerUsesReleaseOnlyWhenSet() {
        #expect(ChannelPlanner.slots(kind: .unscheduled, rules: [], count: 2, in: winter) == [nil, nil])
        let released = ChannelPlanner.slots(kind: .unscheduled, rules: [], count: 2, releasePerWeek: 1, in: winter)
        #expect(slotStrings(released) == ["2026-10-18", "2026-10-25"])
    }
}

@Suite struct ReminderTests {
    let six = TimeOfDay(hour: 18, minute: 0)

    @Test func twoAndOneDayBefore() {
        let deadline = DeadlineInfo(id: "a", title: "Num · Abgabe 3", date: day("2026-11-10"), time: TimeOfDay(hour: 23, minute: 59))
        let reminders = ReminderPlanner.reminders(for: [deadline], now: day("2026-11-01"), at: six, calendar: calendar)
        #expect(reminders.map(\.id) == ["a-2", "a-1"])
        #expect(reminders[0].fireDate == calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day("2026-11-08")))
        #expect(reminders[1].body == "Frist morgen, Di 10.11. 23:59. Noch nicht abgehakt.")
    }

    @Test func skipsDoneCancelledAndPast() {
        let deadlines = [
            DeadlineInfo(id: "done", title: "x", date: day("2026-11-10"), isDone: true),
            DeadlineInfo(id: "cancelled", title: "x", date: day("2026-11-10"), isCancelled: true),
            DeadlineInfo(id: "soon", title: "x", date: day("2026-11-10")),
        ]
        // 9.11. 12:00: die Erinnerung „übermorgen“ ist vorbei, „morgen“ kommt noch.
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day("2026-11-09"))!
        #expect(ReminderPlanner.reminders(for: deadlines, now: now, at: six, calendar: calendar).map(\.id) == ["soon-1"])
    }

    @Test func limitsAndSortsChronologically() {
        let deadlines = (1...40).map { DeadlineInfo(id: "\($0)", title: "x", date: day("2026-12-31").addingTimeInterval(Double(-$0) * 86_400)) }
        let reminders = ReminderPlanner.reminders(for: deadlines, now: day("2026-10-01"), at: six, calendar: calendar, limit: 60)
        #expect(reminders.count == 60)
        #expect(reminders.map(\.fireDate) == reminders.map(\.fireDate).sorted())
    }
}

@Suite struct ReconcileTests {
    @Test func keepsStateAndOverriddenDates() {
        let existing = [
            NodeState(index: 1, date: day("2026-10-13"), isDone: true, topic: "Einführung"),
            NodeState(index: 2, date: day("2026-10-30"), time: TimeOfDay(hour: 8, minute: 0), note: "verschoben", dateOverridden: true),
            NodeState(index: 3, date: day("2026-10-27"), isCancelled: true),
        ]
        let time = TimeOfDay(hour: 11, minute: 30)
        let target = ["2026-10-14", "2026-10-21", "2026-10-28", "2026-11-04"].map { ScheduledSlot(date: day($0), time: time) }
        let result = NodeReconciler.reconcile(existing: existing, targetSlots: target)

        #expect(result.map(\.index) == [1, 2, 3, 4])
        #expect(result[0].isDone && result[0].topic == "Einführung")
        #expect(days([result[0].date]) == ["2026-10-14"])
        #expect(result[0].time == time)
        #expect(days([result[1].date]) == ["2026-10-30"])
        #expect(result[1].time == TimeOfDay(hour: 8, minute: 0))
        #expect(result[2].isCancelled)
        // VL 2 liegt nach dem 28.10.: VL 3 rückt dahinter, für VL 4 ist unter den Sollterminen keiner mehr frei.
        #expect(days([result[2].date]) == ["2026-11-04"])
        #expect(!result[3].isDone && result[3].date == nil)

        // Mit weiteren freien Terminen bekommt VL 4 den nächsten.
        let more = target + [ScheduledSlot(date: day("2026-11-11"), time: time)]
        let pushed = NodeReconciler.reconcile(existing: existing, targetSlots: target, availableSlots: more)
        #expect(days(pushed.map(\.date)) == ["2026-10-14", "2026-10-30", "2026-11-04", "2026-11-11"])
    }

    @Test func movingEarlierPullsNothingAndRedundantMovesAreCleared() {
        let target = ["2026-10-14", "2026-10-21", "2026-10-28", "2026-11-04"].map { ScheduledSlot(date: day($0)) }
        let existing = [
            NodeState(index: 2, date: day("2026-10-16"), dateOverridden: true),   // vorgezogen
            NodeState(index: 3, date: day("2026-10-28"), dateOverridden: true),   // stünde ohnehin dort
        ]
        let result = NodeReconciler.reconcile(existing: existing, targetSlots: target)
        #expect(days(result.map(\.date)) == ["2026-10-14", "2026-10-16", "2026-10-28", "2026-11-04"])
        #expect(result.map(\.dateOverridden) == [false, true, false, false])
    }

    @Test func dropsSurplusNodes() {
        let existing = (1...5).map { NodeState(index: $0, isDone: true) }
        let result = NodeReconciler.reconcile(existing: existing, targetSlots: [nil, nil])
        #expect(result.map(\.index) == [1, 2])
        #expect(result.allSatisfy { $0.isDone })
    }
}

@Suite struct ProgressTests {
    let today = day("2026-10-25")

    func status(done: Bool = false, cancelled: Bool = false, _ date: String?) -> NodeStatus {
        NodeStatus.of(isDone: done, isCancelled: cancelled, date: date.map(day), today: today, calendar: calendar)
    }

    @Test func statuses() {
        #expect(status("2026-10-20") == .overdue)
        #expect(status("2026-10-25") == .today)
        #expect(status("2026-10-26") == .upcoming)
        #expect(status(nil) == .unscheduled)
        #expect(status(done: true, "2026-10-20") == .done)
        #expect(status(done: true, cancelled: true, "2026-10-20") == .cancelled)
    }

    @Test func graceKeepsReleasedOutOfBacklog() {
        func status(_ today: String, grace: Int = 7) -> NodeStatus {
            NodeStatus.of(isDone: false, isCancelled: false, date: day("2026-10-18"), today: day(today),
                          graceDays: grace, calendar: calendar)
        }
        #expect(status("2026-10-17") == .upcoming)
        #expect(status("2026-10-18") == .available)
        #expect(status("2026-10-25") == .available)
        #expect(status("2026-10-26") == .overdue)
        #expect(status("2026-10-18", grace: 0) == .today)
        #expect(status("2026-10-19", grace: 0) == .overdue)
        #expect(days([NodeStatus.overdueStart(for: day("2026-10-18"), graceDays: 7, calendar: calendar)]) == ["2026-10-26"])
        #expect(days([NodeStatus.overdueStart(for: day("2026-10-18"), calendar: calendar)]) == ["2026-10-19"])
        #expect(ProgressSummary(statuses: [.available, .overdue]).overdue == 1)
    }

    @Test func summaryExcludesCancelled() {
        let summary = ProgressSummary(statuses: [.done, .done, .overdue, .upcoming, .cancelled, .unscheduled])
        #expect(summary.total == 5)
        #expect(summary.done == 2)
        #expect(summary.overdue == 1)
        #expect(summary.percent == 40)
        #expect((summary + summary).total == 10)
        #expect(ProgressSummary().percent == 0)
        #expect(summary.open == 1)
    }

    @Test func openDeadlinesCountAsOpenNotBacklog() {
        let statuses: [NodeStatus] = [.done, .overdue, .today, .upcoming, .upcoming, .cancelled]
        let deadlines = ProgressSummary(statuses: statuses, isDeadline: true)
        #expect(deadlines.overdue == 1)
        #expect(deadlines.pendingDeadlines == 3)
        #expect(deadlines.open == 4)
        #expect(deadlines.percent == 20)
        #expect(ProgressSummary(statuses: statuses).open == 1)
        #expect((deadlines + deadlines).open == 8)
    }

    @Test func formats() {
        #expect(DayFormat.short(day("2026-11-03"), calendar: calendar) == "Di 3.11.")
        #expect(DayFormat.full(day("2027-01-07"), calendar: calendar) == "7.1.2027")
        #expect(DayFormat.weekdays([4, 1, 4]) == "Mo, Do")
        #expect(DayFormat.long(day("2027-02-15"), calendar: calendar) == "Mo 15.2.2027")
        let today = day("2026-11-02")
        #expect(DayFormat.relative(day("2026-11-02"), today: today, calendar: calendar) == "heute")
        #expect(DayFormat.relative(day("2026-11-03"), today: today, calendar: calendar) == "morgen")
        #expect(DayFormat.relative(day("2026-11-01"), today: today, calendar: calendar) == "gestern")
        #expect(DayFormat.relative(day("2026-10-30"), today: today, calendar: calendar) == "vor 3 Tagen")
        #expect(DayFormat.relative(day("2027-02-15"), today: today, calendar: calendar) == "in 105 Tagen")
    }
}

@Suite struct TopicImportTests {
    @Test func cleansPrefixes() {
        let raw = [
            "Datum  Thema",
            "14.10.2026 Di Einführung Turbomaschinen",
            "VL 3: Euler-Gleichung",
            "1. Geschwindigkeitsdreiecke",
            "10:15 - 11:45  Kennzahlen und Ähnlichkeit",
            "Thema",
            "",
            "12",
            "- Verdichter",
        ]
        #expect(TopicAssigner.candidates(from: raw) == [
            "Einführung Turbomaschinen",
            "Euler-Gleichung",
            "Geschwindigkeitsdreiecke",
            "Kennzahlen und Ähnlichkeit",
            "Verdichter",
        ])
    }

    @Test func keepsWordsThatStartLikeWeekdays() {
        #expect(TopicAssigner.candidates(from: ["Dimensionsanalyse", "Mollier-Diagramm"]) == ["Dimensionsanalyse", "Mollier-Diagramm"])
    }

    @Test func assignsInOrderWithSkips() {
        let result = TopicAssigner.assign(["A", "", "C", "D", "E"], to: [1, 2, 3, 4, 5], startingAt: 2)
        #expect(result == [2: "A", 4: "C", 5: "D"])
    }

    @Test func groupsFragmentsIntoRows() {
        let fragments = [
            TextFragment(text: "Euler", rect: CGRect(x: 0.4, y: 0.80, width: 0.2, height: 0.03)),
            TextFragment(text: "14.10.", rect: CGRect(x: 0.1, y: 0.805, width: 0.1, height: 0.03)),
            TextFragment(text: "Verdichter", rect: CGRect(x: 0.4, y: 0.70, width: 0.2, height: 0.03)),
        ]
        #expect(TextExtractor.groupIntoLines(fragments) == ["14.10.  Euler", "Verdichter"])
    }
}

@Suite struct BackupTests {
    @Test func roundTrip() throws {
        let channel = ChannelDTO(name: "VL", kind: .regular, weekdays: [2], count: 13,
                                 nodes: [NodeDTO(NodeState(index: 1, date: day("2026-10-13"), isDone: true, topic: "Intro"))])
        let file = BackupFile(semesters: [
            SemesterDTO(name: "WS 26/27", start: winter.start, end: winter.end, breaks: winter.breaks, isActive: true,
                        subjects: [SubjectDTO(name: "Turbo", channels: [channel], todos: [TodoDTO(text: "FoSa drucken")])]),
        ])
        let data = try BackupCodec.encode(file, calendar: calendar)
        #expect(String(decoding: data, as: UTF8.self).contains("\"2026-10-13\""))

        let decoded = try BackupCodec.decode(data, calendar: calendar)
        let node = try #require(decoded.semesters.first?.subjects.first?.channels?.first?.nodes?.first)
        #expect(node.topic == "Intro" && node.isDone == true)
        #expect(decoded.semesters.first?.start == winter.start)
        #expect(decoded.semesters.first?.breaks == winter.breaks)
    }

    @Test func setupGeneratesNodesAndMarksDone() throws {
        let json = """
        {"format": "semester-progress", "version": 1, "semesters": [{
          "name": "WS 26/27", "start": "2026-10-12", "end": "2027-02-12",
          "subjects": [{"name": "Turbo", "channels": [
            {"name": "VL", "kind": "regular", "weekdays": [2], "count": 4, "done": [1]},
            {"name": "Abgabe", "kind": "deadlines", "deadlines": ["2026-11-20"]}
          ]}]
        }]}
        """
        let file = try BackupCodec.decode(Data(json.utf8), calendar: calendar)
        let semesterDTO = try #require(file.semesters.first)
        let semester = SemesterCalendar(start: semesterDTO.start, end: semesterDTO.end, calendar: calendar)
        let channels = try #require(semesterDTO.subjects.first?.channels)

        let lecture = channels[0].nodeStates(in: semester)
        #expect(lecture.count == 4)
        #expect(lecture.map(\.isDone) == [true, false, false, false])
        #expect(days(lecture.map(\.date)) == ["2026-10-13", "2026-10-20", "2026-10-27", "2026-11-03"])
        #expect(days(channels[1].nodeStates(in: semester).map(\.date)) == ["2026-11-20"])
    }

    @Test func setupWithRulesAndTimes() throws {
        let json = """
        {"format": "semester-progress", "version": 1, "semesters": [{
          "name": "WS 26/27", "start": "2026-10-12", "end": "2027-02-05",
          "subjects": [{"name": "Num", "notes": "Klausur im Februar", "channels": [
            {"name": "Abgabe", "kind": "deadlines", "count": 3, "cancelledDates": ["2026-11-13"],
             "rules": [{"weekdays": [5], "intervalWeeks": 2, "startDate": "2026-10-30", "time": "23:59"}]}
          ]}]
        }]}
        """
        let file = try BackupCodec.decode(Data(json.utf8), calendar: calendar)
        let dto = try #require(file.semesters.first)
        let semester = SemesterCalendar(start: dto.start, end: dto.end, calendar: calendar)
        let channel = try #require(dto.subjects.first?.channels?.first)
        #expect(dto.subjects.first?.notes == "Klausur im Februar")
        let states = channel.nodeStates(in: semester)
        #expect(days(states.map(\.date)) == ["2026-10-30", "2026-11-27", "2026-12-11"])
        #expect(states.allSatisfy { $0.time == TimeOfDay(hour: 23, minute: 59) })

        let reencoded = try BackupCodec.encode(file, calendar: calendar)
        #expect(String(decoding: reencoded, as: UTF8.self).contains("\"23:59\""))
    }

    @Test func decodesPatchAndBackup() throws {
        let patchJSON = """
        {"format": "semester-progress-patch", "version": 1, "channels": [
          {"course": "ML", "channel": "Lecture", "topics": {"1": "Intro", "3": "Regression", "x": "kaputt"}},
          {"course": "SysT", "channel": "ZÜ", "releasePerWeek": 1, "releaseIntervalWeeks": 2, "releaseGraceDays": 7},
          {"course": "Turbo", "channel": "VL", "cancelledDates": ["2026-12-21", "21.12."], "count": 11}
        ]}
        """
        guard case .patch(let patch) = try BackupCodec.decodeAny(Data(patchJSON.utf8)) else {
            Issue.record("Ergänzung nicht erkannt")
            return
        }
        #expect(patch.semester == nil)
        #expect(patch.channels[0].topicsByIndex == [1: "Intro", 3: "Regression"])
        #expect(patch.channels[1].releasePerWeek == 1)
        #expect(patch.channels[1].releaseIntervalWeeks == 2 && patch.channels[1].releaseGraceDays == 7)
        #expect(patch.channels[0].releaseIntervalWeeks == nil)
        #expect(patch.channels[2].count == 11)
        #expect(patch.channels[2].cancelledDays == [BackupCodec.day(from: "2026-12-21")!])

        let backup = try BackupCodec.encode(BackupFile(semesters: []), calendar: calendar)
        guard case .backup = try BackupCodec.decodeAny(backup, calendar: calendar) else {
            Issue.record("Backup nicht erkannt")
            return
        }
        let examsOnly = #"{"format": "semester-progress-patch", "version": 1, "exams": [{"name": "IT3", "date": "2027-02-10", "tentative": true}]}"#
        guard case .patch(let exams) = try BackupCodec.decodeAny(Data(examsOnly.utf8)) else { Issue.record("Klausuren"); return }
        #expect(exams.channels.isEmpty)
        #expect(exams.exams?.first?.tentative == true && exams.exams?.first?.day == BackupCodec.day(from: "2027-02-10"))

        let roundTrip = try BackupCodec.decodeAny(BackupCodec.encode(PatchFile(channels: [ChannelPatch(course: "A", channel: "B", topics: [2: "X"])])))
        guard case .patch(let decoded) = roundTrip else { Issue.record("Roundtrip"); return }
        #expect(decoded.channels.first?.topicsByIndex == [2: "X"])
    }

    @Test func decodesPatchWithNewCourses() throws {
        let json = """
        {"format": "semester-progress-patch", "version": 1, "courses": [
          {"name": "Versuch", "shortName": "WiVe", "notes": "## Hinweis",
           "channels": [
             {"name": "FDM", "kind": "unscheduled", "count": 2, "nodes": [{"index": 1, "topic": "Einführung"}, {"index": 2}]},
             {"name": "Abgabe", "kind": "deadlines", "deadlines": ["2026-12-01"]}
           ],
           "todos": [{"text": "FDMP"}]}
        ]}
        """
        guard case .patch(let patch) = try BackupCodec.decodeAny(Data(json.utf8), calendar: calendar) else {
            Issue.record("Ergänzung nicht erkannt")
            return
        }
        #expect(patch.channels.isEmpty && patch.exams == nil)
        let course = try #require(patch.courses?.first)
        #expect(course.shortName == "WiVe" && course.notes == "## Hinweis" && course.todos?.map(\.text) == ["FDMP"])
        #expect(course.channels?.map(\.name) == ["FDM", "Abgabe"])
        #expect(course.channels?[0].nodes?.map(\.topic) == ["Einführung", nil])
        #expect(course.channels?[1].deadlines == [BackupCodec.day(from: "2026-12-01", calendar: calendar)!])

        // Daten bleiben beim Schreiben Tage („2026-12-01“), keine Zeitstempel.
        let encoded = try BackupCodec.encode(patch, calendar: calendar)
        #expect(String(decoding: encoded, as: UTF8.self).contains("\"2026-12-01\""))
        guard case .patch(let again) = try BackupCodec.decodeAny(encoded, calendar: calendar) else { Issue.record("Roundtrip"); return }
        #expect(again.courses?.first?.channels?[1].deadlines == course.channels?[1].deadlines)

        let broken = #"{"format": "semester-progress-patch", "version": 1, "courses": [{"name": "X", "channels": [{"name": "A", "kind": "deadlines", "deadlines": ["1.12."]}]}]}"#
        #expect(throws: BackupError.self) { try BackupCodec.decodeAny(Data(broken.utf8), calendar: calendar) }
    }

    @Test func rejectsForeignFiles() {
        #expect(throws: BackupError.self) {
            try BackupCodec.decode(Data(#"{"format": "x", "version": 1, "semesters": []}"#.utf8))
        }
    }
}

@Suite struct ExtraDateTests {
    @Test func extraDatesJoinTheRules() {
        let semester = SemesterCalendar(start: day("2026-10-12"), end: day("2026-11-01"), breaks: [], calendar: calendar)
        let rule = RecurrenceRule(weekdays: [1], time: TimeOfDay(hour: 10, minute: 0))
        let slots = ScheduleGenerator.slots(for: [rule], in: semester, extra: [day("2026-10-21"), day("2026-10-19"), day("2026-11-09")])
        #expect(slots.map(\.date) == ["2026-10-12", "2026-10-19", "2026-10-19", "2026-10-21", "2026-10-26", "2026-11-09"].map(day))
        #expect(slots.allSatisfy { $0.time == TimeOfDay(hour: 10, minute: 0) })
        #expect(ScheduleGenerator.slots(for: [rule], in: semester, extra: [day("2026-10-21")], count: 3).map(\.date)
            == ["2026-10-12", "2026-10-19", "2026-10-21"].map(day))
    }
}

@Suite struct MarkdownTests {
    @Test func parsesNoteBlocks() {
        let note = """
        # Klausur
        Raum MW 2001
        Hilfsmittel: **Formelsammlung**

        - Kapitel 1
          - Unterpunkt
        - [ ] Altklausur 2024
        - [x] FoSa drucken
        1. Erst lesen
        > Tipp vom Tutor
        ---
        ```
        x = 1
        ```
        """
        #expect(Markdown.blocks(note) == [
            .heading(level: 1, text: "Klausur"),
            .paragraph(text: "Raum MW 2001\nHilfsmittel: **Formelsammlung**"),
            .spacer,
            .bullet(indent: 0, text: "Kapitel 1"),
            .bullet(indent: 1, text: "Unterpunkt"),
            .task(indent: 0, isDone: false, text: "Altklausur 2024", line: 6),
            .task(indent: 0, isDone: true, text: "FoSa drucken", line: 7),
            .numbered(indent: 0, number: 1, text: "Erst lesen"),
            .quote(text: "Tipp vom Tutor"),
            .rule,
            .code(text: "x = 1"),
        ])
        #expect(Markdown.blocks("") == [])
        #expect(Markdown.blocks("#kein Titel") == [.paragraph(text: "#kein Titel")])
    }

    @Test func togglesTasks() {
        let note = "Liste\n- [ ] A\n- [x] B"
        #expect(Markdown.toggleTask(in: note, line: 1) == "Liste\n- [x] A\n- [x] B")
        #expect(Markdown.toggleTask(in: note, line: 2) == "Liste\n- [ ] A\n- [ ] B")
        #expect(Markdown.toggleTask(in: note, line: 9) == note)
    }
}

@Suite struct CatchUpTests {
    func days(_ start: String, _ count: Int, minutes: Int = 60) -> [(day: Date, minutes: Int)] {
        (0..<count).map { (calendar.date(byAdding: .day, value: $0, to: day(start))!, minutes) }
    }

    func task(_ group: Int, _ package: Int, _ minutes: Int = 60, from earliest: String = "2026-12-01", due: String, latest: String? = nil, deadline: Bool = false, current: String? = nil) -> CatchUpTask {
        CatchUpTask(group: group, package: package, minutes: minutes, earliest: day(earliest), due: day(due), latest: day(latest ?? due), isDeadline: deadline, current: current.map(day))
    }

    func plan(_ tasks: [CatchUpTask], _ capacity: [(day: Date, minutes: Int)], last: [Int: Date] = [:]) -> CatchUpResult {
        CatchUpPlanner.plan(tasks: tasks, capacity: capacity, lastStudied: last, calendar: calendar)
    }

    @Test func packagesStayTogetherAndCoursesTakeTurns() {
        // Vier Fächer mit je vier Paketen aus Vorlesung (60) und Übung (45), 4 Stunden am Tag.
        let tasks = (0..<4).flatMap { group in (1...4).flatMap { [task(group, $0, 60, due: "2026-12-20"), task(group, $0, 45, due: "2026-12-20")] } }
        let result = plan(tasks, days("2026-12-01", 20, minutes: 240))
        #expect(result.fitsCompletely && result.days.count == 32)
        for index in stride(from: 0, to: 32, by: 2) { #expect(result.days[index] == result.days[index + 1]) }
        let perDay = Dictionary(grouping: result.days.keys, by: { result.days[$0]! })
        #expect(perDay.values.allSatisfy { indices in indices.reduce(0) { $0 + tasks[$1].minutes } <= 276 && Set(indices.map { tasks[$0].group }).count <= 2 })
        // Nach zwei Tagen war jedes Fach einmal dran, und in jedem Fach stimmt die Reihenfolge.
        #expect(Set(result.order.prefix(8).map { tasks[$0].group }) == [0, 1, 2, 3])
        for group in 0..<4 { #expect(result.order.filter { tasks[$0].group == group } == Array(group * 8..<(group * 8 + 8))) }
    }

    @Test func shortThingsFillADayAndLongOnesTakeIt() {
        let tasks = (1...6).map { task(0, $0, 15, due: "2026-12-20") } + [task(1, 1, 200, due: "2026-12-20")]
        let result = plan(tasks, days("2026-12-01", 10, minutes: 90))
        #expect(result.fitsCompletely && Set((0..<6).map { result.days[$0]! }).count == 1)
        #expect(!(0..<6).contains { result.days[$0] == result.days[6] })   // länger als jeder Tag: bekommt einen für sich
    }

    @Test func aSlightlyLongPackageIsNotSplit() {
        // 65 + 45 in 100 Minuten: passt mit der Toleranz ganz, also bleibt es zusammen.
        let result = plan([task(0, 1, 65, due: "2026-12-20"), task(0, 1, 45, due: "2026-12-20")], days("2026-12-01", 10, minutes: 100))
        #expect(result.days[0] == day("2026-12-01") && result.days[1] == day("2026-12-01"))
    }

    @Test func whoWasNotStudiedForLongComesFirst() {
        let tasks = (0..<3).flatMap { group in (1...3).map { task(group, $0, due: "2026-12-20") } }
        let result = plan(tasks, days("2026-12-01", 15), last: [0: day("2026-11-30"), 1: day("2026-11-24"), 2: day("2026-11-29")])
        #expect(result.order.prefix(3).map { tasks[$0].group } == [1, 2, 0])
    }

    @Test func respectsWhenTheLectureHappens() {
        // Die Übung vom Freitag zieht das Paket nach hinten, das nächste Fach füllt die Lücke.
        let tasks = [task(0, 1, due: "2026-12-14"), task(0, 1, from: "2026-12-04", due: "2026-12-14"), task(1, 1, due: "2026-12-14")]
        let result = plan(tasks, days("2026-12-01", 10, minutes: 120))
        #expect(result.days[0] == day("2026-12-04") && result.days[1] == day("2026-12-04") && result.days[2] == day("2026-12-01"))
    }

    @Test func deadlinesPullTheirPackageForward() {
        // Abgabe 2 am 5.12. braucht Vorlesung 2, und die baut auf Vorlesung 1 auf.
        let tasks = [task(0, 1, due: "2027-01-20"), task(0, 2, due: "2027-01-20"), task(0, 2, 30, due: "2026-12-05", deadline: true)]
            + (1...20).map { task(1, $0, due: "2026-12-28") }
        let result = plan(tasks, days("2026-12-01", 40))
        #expect(result.fitsCompletely)
        #expect(result.days[0]! <= result.days[1]! && result.days[1]! <= result.days[2]! && result.days[2]! <= day("2026-12-04"))
        // Steht für sich: Fällig, bevor es den vermeintlichen Stoff gibt.
        let alone = plan([task(0, 5, from: "2026-12-10", due: "2026-12-20"), task(0, 5, 30, due: "2026-12-04", deadline: true)], days("2026-12-01", 20))
        #expect(alone.days[1]! <= day("2026-12-03") && alone.days[0] == day("2026-12-10"))
        // Frist ohne möglichen Tag
        #expect(plan([task(0, 1, due: "2026-11-20", deadline: true)], days("2026-12-01", 5)).unplaced == [0])
    }

    @Test func reportsWhatIsLateAndWhatDoesNotFit() {
        // 5 Sachen, 3 Tage bis zum Wunschtermin, 1 weiterer bis zur Klausur.
        let tasks = (1...5).map { task(0, $0, due: "2026-12-03", latest: "2026-12-04") }
        let result = plan(tasks, days("2026-12-01", 10))
        #expect(result.days.count == 4 && result.late == [3] && result.unplaced == [4])
        #expect(plan(tasks, days("2026-12-01", 10, minutes: 120)).fitsCompletely)
        #expect(plan(tasks, []).unplaced.count == 5)
    }

    @Test func theEarlierExamGoesFirstWhenTight() {
        // Fach 1 hat viel mehr offen, aber Zeit. Fach 0 muss trotzdem vollständig vor seine Klausur.
        let tasks = (1...3).map { task(0, $0, due: "2026-12-03") } + (1...12).map { task(1, $0, due: "2026-12-15") }
        let result = plan(tasks, days("2026-12-01", 15))
        #expect(result.fitsCompletely)
        #expect((0..<3).allSatisfy { result.days[$0]! <= day("2026-12-03") })
    }

    @Test func aFulfilledDayLeavesTheRestAlone() {
        // Ein Tag wie geplant geschafft: Am nächsten Morgen liegt der Rest, wo er lag.
        var tasks = (0..<4).flatMap { group in (1...5).map { task(group, $0, 50 + group * 10, due: "2026-12-2\(group)") } }
        let first = plan(tasks, days("2026-12-01", 25, minutes: 150))
        let done = Set(first.days.filter { $0.value == day("2026-12-01") }.keys)
        for index in tasks.indices { tasks[index].current = first.days[index] }
        let rest = tasks.indices.filter { !done.contains($0) }
        let last = Dictionary(done.map { (tasks[$0].group, day("2026-12-01")) }, uniquingKeysWith: { first, _ in first })
        let second = plan(rest.map { tasks[$0] }, days("2026-12-02", 24, minutes: 150), last: last)
        let moved = rest.enumerated().filter { second.days[$0.offset] != first.days[$0.element] }.count
        #expect(second.fitsCompletely && moved <= rest.count / 4, "\(moved) von \(rest.count) umgezogen")
    }

    @Test func habitsAreLearnedFromWhatWasDone() {
        func entries(_ count: Int, start: String, done: [Int: String] = [:]) -> [StudyHabits.Entry] {
            (1...count).map { StudyHabits.Entry(index: $0, date: calendar.date(byAdding: .day, value: 7 * ($0 - 1), to: day(start)), doneAt: done[$0].map(day)) }
        }
        let lead = entries(12, start: "2026-10-14", done: [3: "2026-11-02", 4: "2026-11-09", 5: "2026-11-20"])
        #expect(StudyHabits.offset(of: entries(12, start: "2026-10-16"), to: lead, isDeadline: false, calendar: calendar) == 0)
        #expect(StudyHabits.offset(of: entries(10, start: "2026-10-28"), to: lead, isDeadline: false, calendar: calendar) == 2)   // beginnt zwei Wochen später
        // Das Datum einer Abgabe sagt nichts, das gemeinsame Abhaken schon.
        #expect(StudyHabits.offset(of: entries(8, start: "2026-11-20"), to: lead, isDeadline: true, calendar: calendar) == nil)
        #expect(StudyHabits.offset(of: entries(8, start: "2026-11-20", done: [2: "2026-11-02", 3: "2026-11-09", 4: "2026-11-21"]), to: lead, isDeadline: true, calendar: calendar) == 1)

        #expect(StudyHabits.usualMinutes(kind: .regular, name: "Lecture") == 75 && StudyHabits.usualMinutes(kind: .regular, name: "ZÜ") == 45)
        #expect(StudyHabits.minutes(usual: 45, observed: []) == 45)
        #expect(StudyHabits.minutes(usual: 45, observed: [15]) == 35 && StudyHabits.minutes(usual: 45, observed: Array(repeating: 15, count: 8)) == 20)
    }

    @Test func oldAmountsStayReadableUntilConverted() throws {
        let old = #"{"isActive":true,"perDay":4,"weekdayAmounts":{"1":5},"dateAmounts":{"2026-12-05":0,"2026-12-06":3},"weekdays":[1,2],"bufferDays":7,"freeDays":[]}"#
        var settings = try JSONDecoder().decode(CatchUpSettings.self, from: Data(old.utf8))
        #expect(settings.legacy?.perDay == 4 && settings.legacy?.weekdays == [1: 5])
        #expect(settings.dateChoices == ["2026-12-05": false, "2026-12-06": true])
        #expect(try JSONDecoder().decode(CatchUpSettings.self, from: JSONEncoder().encode(settings)) == settings)
        settings.dropLegacy()
        #expect(try JSONDecoder().decode(CatchUpSettings.self, from: JSONEncoder().encode(settings)) == settings && settings.legacy == nil)
    }

    @Test func workdaysSkipFreeDaysAndWeekdays() {
        var settings = CatchUpSettings()
        settings.freeDays = [DayRange(start: day("2026-12-24"), end: day("2026-12-26"))]
        #expect(settings.isWorkday(day("2026-12-23"), calendar: calendar))
        #expect(!settings.isWorkday(day("2026-12-25"), calendar: calendar))
        #expect(!settings.isWorkday(day("2026-12-27"), calendar: calendar))   // Sonntag
    }
}
