import Foundation
import Testing
@testable import SemesterCore

@Suite struct CalendarEditsTests {
    let today = BackupCodec.day(from: "2027-01-13")!

    func entry(_ key: String, _ day: String, _ hour: Int, title: String = "Turbo VL 5", notes: String = "", minutes: Int = 60, alarm: Int? = nil, items: [String] = []) -> CalendarEntry {
        let start = Calendar.semester.date(bySettingHour: hour, minute: 0, second: 0, of: BackupCodec.day(from: day)!)!
        return CalendarEntry(key: key, title: title, notes: notes, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false, alarmMinutes: alarm, items: items)
    }

    func snapshot(_ entries: [CalendarEntry]) -> CalendarSnapshot { CalendarSnapshot(calendarID: "a", since: today, entries: entries) }

    @Test func onlyTheUsersChangesCount() {
        let base = [entry("sache/1", "2027-01-14", 9), entry("sache/2", "2027-01-15", 9)]
        func edits(_ existing: [CalendarEntry], _ desired: [CalendarEntry]) -> [CalendarEdit] {
            CalendarPlanner.edits(existing: existing, snapshot: snapshot(base), desired: desired, today: today)
        }
        #expect(edits(base, base).isEmpty)
        // In der App verschoben, im Kalender noch der alte Stand: keine Änderung des Nutzers.
        #expect(edits(base, [entry("sache/1", "2027-01-20", 9), base[1]]).isEmpty)
        // Der Server rundet Sekunden.
        var rounded = base[0]
        rounded.start += 20
        #expect(edits([rounded, base[1]], base).isEmpty)

        let moved = entry("sache/1", "2027-01-16", 18, minutes: 90)
        #expect(edits([moved, base[1]], base) == [CalendarEdit(base: base[0], now: moved)])
        // Beides geändert: Der Kalender gilt. Schon übernommen: nichts mehr zu tun.
        #expect(edits([moved, base[1]], [entry("sache/1", "2027-01-20", 9), base[1]]).count == 1)
        #expect(edits([moved, base[1]], [moved, base[1]]).isEmpty)
        // Gelöscht, aber nur wenn die App ihn noch will.
        #expect(edits([base[1]], base) == [CalendarEdit(base: base[0], now: nil)])
        #expect(edits([base[1]], [base[1]]).isEmpty)
        // In die Vergangenheit gezogen zählt nicht und ist auch kein Löschen.
        #expect(edits([entry("sache/1", "2027-01-10", 9), base[1]], base).isEmpty)
    }

    @Test func pastEventsStayKnownAndCanMoveForward() {
        let old = entry("sache/1", "2027-01-12", 9)
        let known = snapshot([old, entry("sache/9", "2026-10-20", 9)]).updated(with: [entry("sache/2", "2027-01-14", 9)], today: today)
        #expect(Set(known.entries.keys) == ["sache/1", "sache/2"])   // zu Altes fällt heraus
        #expect(CalendarPlanner.edits(existing: [entry("sache/2", "2027-01-14", 9)], snapshot: known, desired: [entry("sache/2", "2027-01-14", 9)], today: today).isEmpty)
        let moved = entry("sache/1", "2027-01-14", 11)
        #expect(CalendarPlanner.edits(existing: [moved, entry("sache/2", "2027-01-14", 9)], snapshot: known, desired: [entry("sache/2", "2027-01-14", 9)], today: today).map(\.now) == [moved])
        // Die App hat die Sache von gestern auf morgen gelegt: kein Löschen, obwohl im Kalender ab heute noch nichts steht.
        #expect(CalendarPlanner.edits(existing: [old], snapshot: known, desired: [moved], today: today).isEmpty)
    }

    @Test func aWipedCalendarDeletesNothing() {
        let base = (14...21).map { entry("lernen/2027-01-\($0)", "2027-01-\($0)", 9) }
        func deleted(_ existing: [CalendarEntry]) -> Int {
            CalendarPlanner.edits(existing: existing, snapshot: snapshot(base), desired: base, today: today).filter(\.isDeleted).count
        }
        #expect(deleted([]) == 0 && deleted(Array(base.prefix(4))) == 0)
        #expect(deleted(Array(base.dropFirst(3))) == 3)
    }

    @Test func ownNotesAndAlarmsStayUntilTheAppHasNews() {
        let base = entry("sache/1", "2027-01-14", 9, notes: "Kennfelder", alarm: 10)
        let now = entry("sache/1", "2027-01-14", 9, notes: "Kennfelder, Raum 3", alarm: 30)
        func kept(_ desired: CalendarEntry, _ now: CalendarEntry, _ base: CalendarEntry) -> CalendarEntry {
            CalendarPlanner.keepingOwnDetails([desired], existing: [now], snapshot: snapshot([base]))[0]
        }
        #expect(kept(base, now, base) == now)
        let news = entry("sache/1", "2027-01-14", 9, notes: "Verdichter", alarm: 5)
        #expect(kept(news, now, base) == news)
        // Die Liste im Lernblock gehört der App.
        let block = entry("lernen/2027-01-14", "2027-01-14", 9, notes: "○ VL 5")
        #expect(kept(block, entry("lernen/2027-01-14", "2027-01-14", 9, notes: "weg"), block).notes == "○ VL 5")
    }

    @Test func newKeysKeepTheEventAndTheRightDuplicateStays() {
        let base = [entry("lernen/2027-01-14/1", "2027-01-14", 9, items: ["1"]), entry("lernen/2027-01-14/2", "2027-01-14", 10, items: ["2"])]
        let desired = [entry("sache/2", "2027-01-14", 15, items: ["2"]), entry("sache/1", "2027-01-14", 9, items: ["1"]), entry("sache/3", "2027-01-15", 9, items: ["3"])]
        #expect(CalendarPlanner.renames(existing: Set(base.map(\.key)), snapshot: snapshot(base), desired: desired)
            == ["lernen/2027-01-14/1": "sache/1", "lernen/2027-01-14/2": "sache/2"])
        #expect(CalendarPlanner.renames(existing: Set(base.map(\.key)), snapshot: snapshot(base), desired: base).isEmpty)
        // Kopie vor dem Original: Das Original bleibt.
        let changes = CalendarPlanner.changes(existing: [(id: 1, entry: entry("sache/1", "2027-01-13", 9)), (id: 2, entry: desired[1])], desired: [desired[1]])
        #expect(changes.delete == [1] && changes.update.isEmpty && changes.create.isEmpty)
    }

    @Test func snapshotSurvivesStorage() throws {
        let known = snapshot([entry("sache/1", "2027-01-14", 9, notes: "ä", alarm: 5, items: ["1"])])
        #expect(try JSONDecoder().decode(CalendarSnapshot.self, from: JSONEncoder().encode(known)) == known)
    }
}
