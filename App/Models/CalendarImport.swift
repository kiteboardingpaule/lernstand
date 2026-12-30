import Foundation
import SemesterCore
import SwiftData

/// Rückweg des Kalender-Abgleichs: Was in der Kalender-App geändert wurde, kommt in den Plan.
extension Semester {
    /// Übernimmt Änderungen an Terminen dieser App. `existing`: wie sie gerade im Kalender stehen.
    ///
    /// Verschieben und Verlängern gibt der Sache diese Uhrzeit, Löschen nimmt sie aus dem Tagesplan (der Node selbst bleibt offen),
    /// Umbenennen gilt für eigene Aufgaben. Klausuren und Fristen ziehen mit auf den neuen Tag, gelöscht werden sie hier nie.
    func applyCalendarEdits(_ edits: [CalendarEdit], snapshot: CalendarSnapshot, today: Date, in context: ModelContext) {
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: today)
        let timed = timedItems(today: today)

        // Erst alles zuordnen, dann ändern: Sonst träfe ein Tausch zweier Tage beim zweiten Schritt schon das Verschobene.
        var moves: [() -> Void] = []
        var touchedDays: Set<String> = []
        for edit in edits {
            let parts = edit.base.key.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { continue }
            switch (parts[0], parts.count) {
            case ("sache", _), ("lernen", 3...):
                guard let item = timed[edit.base.key] ?? edit.base.items.first.flatMap(planItem(withCalendarKey:)) else { continue }
                if parts[0] == "lernen", edit.isDeleted || edit.hasNewTime { touchedDays.insert(parts[1]) }
                moves.append { self.apply(edit, to: item, today: today, in: context) }
            case ("lernen", 2):
                moves.append(blockMove(edit, today: today, in: context))
            case ("termin", _):
                if edit.hasNewTime, let now = edit.now, let move = markMove(edit.base, to: calendar.startOfDay(for: now.start), in: context) { moves.append(move) }
            default:
                continue
            }
        }
        // Einzeln eingetragene Sachen teilen sich die Lernzeit. Bekommt eine davon einen anderen Platz, bleiben die übrigen
        // liegen, wo sie im Kalender stehen, statt sich neu zu verteilen und dabei ebenfalls zu wandern.
        if calendarSync.style == .single {
            let edited = Set(edits.map(\.base.key))
            for entry in snapshot.entries.values where entry.start >= today && !edited.contains(entry.key) {
                let parts = entry.key.split(separator: "/").map(String.init)
                guard parts.count == 3, parts[0] == "lernen", touchedDays.contains(parts[1]), let item = entry.items.first.flatMap(planItem(withCalendarKey:)),
                      item.studyTime == nil, calendar.isDate(item.day, inSameDayAs: entry.start) else { continue }
                item.studyTime = entry.studyTime
            }
        }
        for move in moves { move() }
    }

    /// Ein neuer Termin, den der Nutzer im Kalender der App angelegt hat, wird eine eigene Aufgabe mit dieser Uhrzeit.
    func adoptCalendarEvent(title: String, start: Date, end: Date, today: Date, in context: ModelContext) -> PlanItem? {
        let entry = CalendarEntry(key: "", title: title, notes: "", start: start, end: end, isAllDay: false)
        updateCalendarSync { $0.setOff(false, on: start) }
        return place(.text(title), on: start, at: entry.studyTime, today: today, in: context)
    }

    private func planItem(withCalendarKey key: String) -> PlanItem? { allPlanItems.first { $0.calendarKey == key } }

    private func apply(_ edit: CalendarEdit, to item: PlanItem, today: Date, in context: ModelContext) {
        guard let now = edit.now else {
            item.remove()
            return
        }
        if edit.hasNewTitle, item.isFreeText {
            let text = (now.title.hasPrefix("✓ ") ? String(now.title.dropFirst(2)) : now.title).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { item.text = text }
        }
        if edit.hasNewTime { move(item, to: now.start, at: now.isAllDay ? nil : now.studyTime, today: today, in: context) }
    }

    private func move(_ item: PlanItem, to day: Date, at time: StudyTime?, today: Date, in context: ModelContext) {
        // Wer im Kalender etwas auf den Tag legt, will ihn dort auch sehen.
        updateCalendarSync { $0.setOff(false, on: day) }
        if item.day < today {
            // Von gestern nach vorn gezogen: Hat der Aufholplan den Node schon neu verteilt, zieht dieser Eintrag um.
            guard !item.isLinkedDone else { return }
            if let node = item.node, let course = item.course {
                item.isClosed = true
                place(.candidate(.node(course, node)), on: day, at: time, today: today, in: context)
                return
            }
            if let todo = item.todo {
                item.isClosed = true
                place(.candidate(.todo(todo)), on: day, at: time, today: today, in: context)
                return
            }
            guard !item.isClosed else { return }
        }
        place(.item(item), on: day, at: time, today: today, in: context)
    }

    /// Die Lernzeit eines Tags als ein Termin.
    private func blockMove(_ edit: CalendarEdit, today: Date, in context: ModelContext) -> () -> Void {
        let calendar = Calendar.semester
        let day = calendar.startOfDay(for: edit.base.start)
        let items = day < today
            ? edit.base.items.compactMap(planItem(withCalendarKey:)).filter { !$0.isLinkedDone }
            : (studyBlock(on: day, today: today)?.items ?? []).filter { !$0.isLinkedDone }
        guard let now = edit.now else { return { for item in items { item.remove() } } }
        guard edit.hasNewTime else { return {} }
        let target = calendar.startOfDay(for: now.start)
        // Die eigene Uhrzeit des alten Tags gleich wegnehmen, bevor ein anderer Block dorthin zieht und seine mitbringt.
        if target != day { updateCalendarSync { $0.setTime(nil, on: day) } }
        return {
            self.updateCalendarSync { $0.setOff(false, on: target); $0.setManual(false, on: target) }
            if target != day {
                for item in items {
                    let share = item.share
                    self.move(item, to: target, at: nil, today: today, in: context)
                    if item.day == target { item.share = share }
                }
            }
            // Ganztägig hat keine Lernzeit; wird ein Termin erst im Kalender ganztägig, bleibt die alte.
            if !now.isAllDay, !edit.base.isAllDay { self.updateCalendarSync { $0.setTime(now.studyTime, on: target) } }
        }
    }

    /// Klausur, Hausaufgabe oder Frist auf einen anderen Tag; `nil`, wenn sie nicht mehr zu finden ist oder am selben Tag bleibt.
    private func markMove(_ base: CalendarEntry, to day: Date, in context: ModelContext) -> (() -> Void)? {
        guard !Calendar.semester.isDate(base.start, inSameDayAs: day) else { return nil }
        if let exam = allExams.first(where: { $0.calendarMark.key() == base.key }) {
            return { exam.date = day }
        }
        if let todo = openHomework.first(where: { $0.calendarMark?.key() == base.key }) {
            return { todo.dueDate = day }
        }
        for course in visibleCourses {
            for channel in course.visibleChannels where channel.kind == .deadlines {
                if let node = channel.sortedNodes.first(where: { $0.isOpen && $0.calendarMark(in: course)?.key() == base.key }) {
                    return { channel.move(node, to: day, in: context) }
                }
            }
        }
        return nil
    }
}

extension CalendarEntry {
    /// Uhrzeit und Länge, auf die Minute wie im Kalender; länger als ein Tag geht nicht.
    var studyTime: StudyTime {
        let parts = Calendar.semester.dateComponents([.hour, .minute], from: start)
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        return StudyTime(start: TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0), minutes: min(max(minutes, 5), 24 * 60))
    }
}
