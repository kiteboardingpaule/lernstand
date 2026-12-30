import Foundation
import Testing
@testable import SemesterCore

@Suite struct CalendarPlanTests {
    func day(_ text: String) -> Date { BackupCodec.day(from: text)! }
    func at(_ text: String, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.semester.date(bySettingHour: hour, minute: minute, second: 0, of: day(text))!
    }
    func busy(_ text: String, _ from: Int, _ to: Int) -> DateInterval { DateInterval(start: at(text, from), end: at(text, to)) }

    let items = [StudyItem(subject: "Turbo", title: "VL 5", detail: "Kennfelder"), StudyItem(subject: "Turbo", title: "ZÜ 2", isDone: true), StudyItem(title: "Bib")]

    @Test func blockUsesWeekdayTimeAndSingleDayWins() {
        var settings = CalendarSyncSettings()
        // Mi 13.1.2027
        settings.weekdays[3] = StudyTime(start: TimeOfDay(hour: 18, minute: 30), minutes: 90)
        let normal = CalendarPlanner.entries(for: [(day("2027-01-13"), items), (day("2027-01-14"), [])], settings: settings)
        #expect(normal.count == 1)   // leerer Tag: kein Termin
        #expect(normal[0].title == "Lernen: Turbo, Bib")
        #expect(normal[0].notes == "○ Turbo VL 5 · Kennfelder\n✓ Turbo ZÜ 2\n○ Bib")
        #expect(normal[0].start == at("2027-01-13", 18, 30) && normal[0].end == at("2027-01-13", 20))

        settings.setTime(StudyTime(start: TimeOfDay(hour: 9, minute: 0), minutes: 60), on: day("2027-01-13"))
        let moved = CalendarPlanner.entries(for: [(day("2027-01-13"), items), (day("2027-01-20"), items)], settings: settings)
        #expect(moved.map(\.start) == [at("2027-01-13", 9), at("2027-01-20", 18, 30)])   // nur dieser eine Mittwoch
        #expect(moved[0].key == normal[0].key)   // derselbe Termin zieht um

        settings.setOff(true, on: day("2027-01-13"))
        #expect(CalendarPlanner.entries(for: [(day("2027-01-13"), items)], settings: settings).isEmpty)
        // Zurück auf die übliche Zeit gestellt ist keine Ausnahme mehr.
        settings.setTime(settings.time(weekday: 3), on: day("2027-01-13"))
        #expect(settings.dates.isEmpty)
    }

    @Test func singleSplitsTheTimeAndAllDayHasNone() {
        var settings = CalendarSyncSettings()
        settings.style = .single
        settings.alarmMinutes = 10
        settings.weekdays[3] = StudyTime(start: TimeOfDay(hour: 14, minute: 0), minutes: 100)
        let single = CalendarPlanner.entries(for: [(day("2027-01-13"), items)], settings: settings)
        #expect(single.map(\.title) == ["Turbo VL 5", "✓ Turbo ZÜ 2", "Bib"])
        #expect(single.map(\.start) == [at("2027-01-13", 14), at("2027-01-13", 14, 30), at("2027-01-13", 15)])
        #expect(single.last?.end == at("2027-01-13", 15, 40) && single.map(\.alarmMinutes) == [10, nil, nil])
        settings.style = .allDay
        let allDay = CalendarPlanner.entries(for: [(day("2027-01-13"), items)], settings: settings)
        #expect(allDay.count == 1 && allDay[0].isAllDay && allDay[0].alarmMinutes == nil)
    }

    @Test func ownTimeBecomesItsOwnEntry() {
        var timed = items
        timed[0].time = StudyTime(start: TimeOfDay(hour: 9, minute: 15), minutes: 45)
        timed[0].key = "42"
        let settings = CalendarSyncSettings()
        let entries = CalendarPlanner.entries(for: [(day("2027-01-13"), timed)], settings: settings)
        #expect(entries.map(\.key) == ["sache/42", "lernen/2027-01-13"])
        #expect(entries[0].title == "Turbo VL 5" && entries[0].start == at("2027-01-13", 9, 15) && entries[0].end == at("2027-01-13", 10))
        #expect(!entries[1].notes.contains("VL 5"))   // nicht doppelt in der Lernzeit
        // Auf einen anderen Tag gezogen: derselbe Termin, nur geändert.
        let moved = CalendarPlanner.entries(for: [(day("2027-01-14"), [timed[0]])], settings: settings)
        let changes = CalendarPlanner.changes(existing: [(id: 1, entry: entries[0])], desired: moved)
        #expect(changes.update.map(\.id) == [1] && changes.create.isEmpty && changes.delete.isEmpty)
        // Hat alles eine eigene Uhrzeit, gibt es keine Lernzeit mehr.
        #expect(CalendarPlanner.entries(for: [(day("2027-01-13"), [timed[0], timed[0]])], settings: settings).map(\.key) == ["sache/42", "sache/42-2"])
    }

    @Test func draggingSnapsAndStaysInsideTheDay() {
        let slot = GridSlot(column: 2, start: 16 * 60, minutes: 120)
        #expect(slot.moved(columns: 1, minutes: 22, within: 2...6) == GridSlot(column: 3, start: 16 * 60 + 15, minutes: 120))
        #expect(slot.moved(columns: -2, minutes: 0, within: 2...6).column == 2)   // nicht in die Vergangenheit
        #expect(slot.moved(columns: 0, minutes: 900, within: 0...6).end == 24 * 60)
        #expect(slot.moved(columns: 0, minutes: -5000, within: 0...6).start == 0)
        #expect(slot.resizedEnd(by: 40) == GridSlot(column: 2, start: 16 * 60, minutes: 165))
        #expect(slot.resizedEnd(by: -500).minutes == 15)
        #expect(slot.resizedStart(by: -60) == GridSlot(column: 2, start: 15 * 60, minutes: 180))
        #expect(slot.resizedStart(by: 500) == GridSlot(column: 2, start: 17 * 60 + 45, minutes: 15))
    }

    @Test func fineGridSnapsToFiveMinutes() {
        let slot = GridSlot(column: 1, start: 14 * 60 + 10, minutes: 50)
        #expect(slot.moved(columns: 0, minutes: 6, within: 0...6, step: 5).start == 14 * 60 + 15)
        #expect(slot.resizedEnd(by: 8, step: 5).minutes == 60)
        #expect(slot.resizedEnd(by: -500, step: 5).minutes == 5 && slot.resizedStart(by: 500, step: 5).minutes == 5)
        #expect(GridSlot.drawn(column: 0, from: 603, to: 624, step: 5) == GridSlot(column: 0, start: 600, minutes: 25))
        #expect(GridSlot.drawn(column: 0, from: 1439.5, to: 1440, step: 5) == GridSlot(column: 0, start: 1435, minutes: 5))
        // Eine getippte krumme Zeit bleibt, wenn man nur den Tag wechselt, und rastet beim Verschieben ein.
        let typed = GridSlot(column: 1, start: 14 * 60 + 7, minutes: 50)
        #expect(typed.moved(columns: 2, minutes: 2, within: 0...6, step: 5) == GridSlot(column: 3, start: 14 * 60 + 7, minutes: 50))
        #expect(typed.moved(columns: 0, minutes: 5, within: 0...6, step: 5).start == 14 * 60 + 10)
        // In keiner Zoomstufe geht es feiner.
        #expect(stride(from: 24.0, through: 420, by: 4).allSatisfy { [5, 15].contains(GridZoom(hourHeight: $0).step) })
    }

    @Test func zoomKeepsTheTimeUnderThePointer() {
        let zoom = GridZoom()
        #expect(zoom.step == 15 && zoom.labelStep == 60)
        let anchor = 14.5 * zoom.hourHeight   // 14:30, 200 Punkte unter der Oberkante
        let (closer, offset) = zoom.zoomed(by: 3, anchor: anchor, offset: anchor - 200, viewport: 600)
        #expect(closer.hourHeight == 138 && closer.step == 5 && closer.labelStep == 15)
        #expect(abs(14.5 * closer.hourHeight - offset - 200) < 0.001)
        #expect(GridZoom(hourHeight: 420).step == 5 && GridZoom(hourHeight: 420).labelStep == 5)
        // Grenzen, und am Rand rollt nichts ins Leere.
        #expect(zoom.zoomed(by: 100, anchor: 0, offset: 0, viewport: 600).zoom.hourHeight == 420)
        let far = GridZoom(hourHeight: 420).zoomed(by: 0.01, anchor: 9000, offset: 8800, viewport: 600)
        #expect(far.zoom.hourHeight == 24 && far.offset == 0)
        let bottom = zoom.zoomed(by: 0.8, anchor: 1100, offset: 504, viewport: 600)
        #expect(bottom.offset <= 24 * bottom.zoom.hourHeight - 600 + 0.001)
    }

    @Test func drawingWorksInBothDirections() {
        #expect(GridSlot.drawn(column: 0, from: 604, to: 690) == GridSlot(column: 0, start: 600, minutes: 90))
        #expect(GridSlot.drawn(column: 0, from: 700, to: 600) == GridSlot(column: 0, start: 600, minutes: 105))
        #expect(GridSlot.drawn(column: 0, from: 604, to: 606).minutes == 15)
        #expect(GridSlot.drawn(column: 0, from: 1439, to: 2000).end == 1440)
        #expect(GridSlot.placed(column: 1, at: 1435).end == 1440 && GridSlot.placed(column: 1, at: 547).start == 540)
    }

    @Test func marksHaveStableUniqueKeys() {
        let marks = [CalendarMark(title: "Klausur: Turbo", day: day("2027-02-12")),
                     CalendarMark(title: "Frist: Turbo Abgabe 2", day: day("2027-01-15"), time: TimeOfDay(hour: 23, minute: 59)),
                     CalendarMark(title: "Klausur: Turbo", day: day("2027-02-12"))]
        let entries = CalendarPlanner.entries(for: [], marks: marks, settings: CalendarSyncSettings())
        #expect(Set(entries.map(\.key)).count == 3)
        #expect(entries[0].isAllDay && !entries[1].isAllDay)
        #expect(entries[1].end == at("2027-01-15", 23, 59) && entries[1].start == at("2027-01-15", 23, 29))
    }

    @Test func changesMoveCreateAndDelete() {
        let settings = CalendarSyncSettings()
        let before = CalendarPlanner.entries(for: [(day("2027-01-13"), items), (day("2027-01-14"), items), (day("2027-01-15"), items)], settings: settings)
        let first = CalendarPlanner.changes(existing: [(id: Int, entry: CalendarEntry)](), desired: before)
        #expect(first.create.count == 3 && first.update.isEmpty && first.delete.isEmpty)

        var existing = before.enumerated().map { (id: $0.offset, entry: $0.element) }
        #expect(CalendarPlanner.changes(existing: existing, desired: before).isEmpty)   // zweiter Lauf: nichts zu tun

        // Plan umgebaut: Mittwoch weg, Donnerstag anderer Inhalt, Samstag neu.
        let after = CalendarPlanner.entries(for: [(day("2027-01-14"), [items[0]]), (day("2027-01-15"), items), (day("2027-01-16"), items)], settings: settings)
        let changes = CalendarPlanner.changes(existing: existing, desired: after)
        #expect(changes.delete == [0] && changes.update.map(\.id) == [1] && changes.create.map(\.start) == [at("2027-01-16", 10)])

        // Doppelt vorhandene (z. B. nach einem Sync-Konflikt) werden aufgeräumt.
        existing.append((id: 9, entry: before[0]))
        #expect(CalendarPlanner.changes(existing: existing, desired: before).delete == [9])
    }

    @Test func serverQuirksAreNoChange() {
        let entry = CalendarPlanner.entries(for: [(day("2027-01-13"), items)], settings: CalendarSyncSettings())[0]
        var server = entry
        server.notes = entry.notes.replacingOccurrences(of: "\n", with: "\r\n") + "\n"
        server.end = entry.end.addingTimeInterval(1)
        #expect(CalendarPlanner.changes(existing: [(id: 1, entry: server)], desired: [entry]).isEmpty)
        var allDay = entry
        allDay.isAllDay = true
        allDay.start = day("2027-01-13")
        allDay.end = day("2027-01-13")
        var stored = allDay
        stored.end = at("2027-01-13", 23, 59)
        #expect(CalendarPlanner.changes(existing: [(id: 1, entry: stored)], desired: [allDay]).isEmpty)
        // Am iPhone verschoben: Der Plan gilt.
        server.start = entry.start.addingTimeInterval(3600)
        #expect(CalendarPlanner.changes(existing: [(id: 1, entry: server)], desired: [entry]).update.count == 1)
    }

    @Test func findsTheNearestFreeTime() {
        let d = day("2027-01-13")
        let four = TimeOfDay(hour: 16, minute: 0)
        #expect(CalendarPlanner.freeStart(minutes: 120, on: d, busy: [], preferred: four) == four)
        #expect(CalendarPlanner.freeStart(minutes: 120, on: d, busy: [busy("2027-01-13", 15, 17)], preferred: four) == TimeOfDay(hour: 17, minute: 0))
        #expect(CalendarPlanner.freeStart(minutes: 120, on: d, busy: [busy("2027-01-13", 17, 20)], preferred: four) == TimeOfDay(hour: 15, minute: 0))
        #expect(CalendarPlanner.freeStart(minutes: 120, on: d, busy: [busy("2027-01-13", 17, 20)], preferred: four, notBefore: at("2027-01-13", 16)) == TimeOfDay(hour: 20, minute: 0))
        #expect(CalendarPlanner.freeStart(minutes: 120, on: d, busy: [busy("2027-01-13", 0, 23)], preferred: four) == nil)
    }

    @Test func overlappingEventsShareTheWidth() {
        let d = "2027-01-13"
        let lanes = CalendarPlanner.lanes([busy(d, 8, 10), busy(d, 9, 11), busy(d, 10, 12), busy(d, 14, 15)])
        #expect(lanes.map(\.lane) == [0, 1, 0, 0])
        #expect(lanes.map(\.count) == [2, 2, 2, 1])
        #expect(CalendarPlanner.lanes([]).isEmpty)
    }

    @Test func singleDaysOverrideWeekdaysAndFreeTime() {
        var settings = CatchUpSettings()   // Mo–Sa
        settings.setLearns(false, on: day("2027-01-13"))
        settings.setLearns(true, on: day("2027-01-17"))   // Sonntag, sonst frei
        #expect(settings.learns(on: day("2027-01-12")) && !settings.learns(on: day("2027-01-13")))
        #expect(settings.learns(on: day("2027-01-17")) && !settings.learns(on: day("2027-01-24")))
        settings.setLearns(true, on: day("2027-01-13"))
        #expect(!settings.hasOwnChoice(on: day("2027-01-13")))   // gilt ohnehin
        // Lange Lernzeiten beginnen früher, statt über Mitternacht zu laufen.
        #expect(StudyTime(start: TimeOfDay(hour: 16, minute: 0), minutes: 480).endingBy(23 * 60).start.string == "15:00")
        #expect(StudyTime(start: TimeOfDay(hour: 16, minute: 0), minutes: 120).endingBy(23 * 60).start.string == "16:00")
    }

    @Test func settingsFromOlderVersionsStayReadable() throws {
        // So schreibt v25 den Aufholplan, ohne die Mengen pro Tag.
        let old = #"{"isActive":false,"lastRun":819586800,"freeDays":[{"end":820105200,"start":819759600}],"perDay":4,"weekdays":[7,6,4,1,3],"bufferDays":7}"#
        let settings = try JSONDecoder().decode(CatchUpSettings.self, from: Data(old.utf8))
        #expect(settings.legacy?.perDay == 4 && settings.weekdays == [1, 3, 4, 6, 7] && settings.freeDays.count == 1 && settings.legacy?.weekdays.isEmpty == true)
        let sync = try JSONDecoder().decode(CalendarSyncSettings.self, from: Data("{}".utf8))
        #expect(sync == CalendarSyncSettings())
        var full = CalendarSyncSettings()
        full.isEnabled = true
        full.weekdays[2] = StudyTime(start: TimeOfDay(hour: 8, minute: 15), minutes: 45)
        full.setOff(true, on: day("2027-01-13"))
        #expect(try JSONDecoder().decode(CalendarSyncSettings.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test func weeksCanBeShownFromSunday() {
        // 13.1.2027 ist ein Mittwoch, der 17. ein Sonntag.
        func first(_ text: String, _ sunday: Bool) -> Date { Calendar.semester.startOfDisplayedWeek(for: at(text, 15), startingOnSunday: sunday) }
        #expect(first("2027-01-13", false) == day("2027-01-11") && first("2027-01-13", true) == day("2027-01-10"))
        #expect(first("2027-01-17", false) == day("2027-01-11") && first("2027-01-17", true) == day("2027-01-17"))
        #expect(Calendar.displayedWeekdays(startingOnSunday: true) == [7, 1, 2, 3, 4, 5, 6] && Calendar.displayedWeekdays(startingOnSunday: false) == [1, 2, 3, 4, 5, 6, 7])
    }

    @Test func durations() {
        #expect([45, 60, 90, 0].map { DayFormat.duration(minutes: $0) } == ["45 Min.", "1 Std.", "1 Std. 30 Min.", "0 Min."])
    }
}
