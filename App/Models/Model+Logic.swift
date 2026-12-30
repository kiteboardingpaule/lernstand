import Foundation
import SemesterCore
import SwiftData
import SwiftUI

extension Semester {
    var calendar: SemesterCalendar {
        SemesterCalendar(start: startDate, end: endDate, breaks: breaks)
    }

    var sortedCourses: [Course] {
        (courses ?? []).filter(\.isPresent).sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// Ohne ausgeblendete Fächer: nur diese zählen für Fortschritt, offen und Rückstand.
    var visibleCourses: [Course] { sortedCourses.filter { !$0.isHidden } }

    var hiddenCourses: [Course] { sortedCourses.filter(\.isHidden) }

    var sortedGeneralTodos: [TodoItem] {
        (generalTodos ?? []).filter(\.isPresent).sorted { $0.sortOrder < $1.sortOrder }
    }

    var allNodes: [Node] {
        visibleCourses.flatMap(\.visibleChannels).flatMap(\.sortedNodes)
    }

    func summary(today: Date) -> ProgressSummary {
        visibleCourses.reduce(Course.homeworkSummary(sortedGeneralTodos, today: today)) { $0 + $1.summary(today: today) }
    }

    /// Nodes mit passendem Status, nach Datum sortiert, jeweils mit ihrem Fach.
    func entries(today: Date, where matches: (Node, NodeStatus) -> Bool) -> [(course: Course, node: Node)] {
        visibleCourses.flatMap { course in
            course.visibleChannels.flatMap(\.sortedNodes)
                .filter { matches($0, $0.status(today: today)) }
                .map { (course: course, node: $0) }
        }
        .sorted { ($0.node.date ?? .distantFuture) < ($1.node.date ?? .distantFuture) }
    }

    /// Alle Klausuren nach Datum, auch die von ausgeblendeten Fächern (für die Klausuren-Seite).
    var allExams: [Exam] {
        (exams ?? []).filter(\.isPresent).sorted { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }
    }

    /// Klausuren ab heute, ohne die ausgeblendeter Fächer.
    func upcomingExams(today: Date) -> [Exam] {
        let start = Calendar.semester.startOfDay(for: today)
        return allExams.filter { $0.date >= start && !($0.liveCourse?.isHidden ?? false) }
    }

    @discardableResult
    func addExam(title: String, date: Date, course: Course?, kind: ExamKind = .exam, in context: ModelContext) -> Exam {
        let exam = Exam(title: title, date: Calendar.semester.startOfDay(for: date))
        exam.kind = kind
        context.insert(exam)
        exam.semester = self
        exam.course = course
        return exam
    }

    /// Alle offenen Fristen nach Datum, abgelaufene zuerst.
    func openDeadlines(today: Date) -> [(course: Course, node: Node)] {
        entries(today: today) { node, _ in node.isDeadline && node.isOpen }
    }

    /// Alle Fristen außer ausgefallenen, auch erledigte (für die Fristen-Seite).
    func allDeadlines(today: Date) -> [(course: Course, node: Node)] {
        entries(today: today) { node, _ in node.isDeadline && node.counts }
    }

    /// Nicht erledigte Fristen von heute bis `days` Tage in die Zukunft.
    func upcomingDeadlines(today: Date, days: Int) -> [(course: Course, node: Node)] {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        let end = calendar.date(byAdding: .day, value: days, to: start)!
        return entries(today: today) { node, status in
            guard node.channel?.kind == .deadlines, let date = node.date, node.isOpen else { return false }
            return date >= start && date <= end
        }
    }

    /// Alle Kanäle neu terminieren, z. B. nach geänderter Vorlesungszeit.
    func rebuildAllChannels(in context: ModelContext) {
        for channel in sortedCourses.flatMap(\.sortedChannels) {
            channel.rebuildNodes(in: context)
        }
    }

    /// Macht dieses Semester zum aktiven und alle anderen inaktiv.
    func activate(in context: ModelContext) {
        for semester in context.liveSemesters() { semester.isActive = semester === self }
    }

    /// Erste Palettenfarbe, die noch kein Fach hat.
    var nextCourseColor: String {
        let used = Set(sortedCourses.map { $0.colorHex.uppercased() })
        return Palette.hexes.first { !used.contains($0.uppercased()) } ?? Palette.color(at: sortedCourses.count)
    }

    var nextCourseSortOrder: Int { (sortedCourses.last?.sortOrder ?? -1) + 1 }

    /// Alle Todos auf einen Blick: erst die allgemeinen, dann die der Fächer in der Reihenfolge der Seitenleiste.
    /// Ausgeblendete Fächer und solche ohne Todos fehlen, ebenso Hausaufgaben: Die haben ihre eigene Seite.
    var todoGroups: [TodoGroup] {
        [TodoGroup(course: nil, todos: sortedGeneralTodos.filter { !$0.isHomework })]
            + visibleCourses.map { TodoGroup(course: $0, todos: $0.plainTodos) }.filter { !$0.todos.isEmpty }
    }

    /// Neues Todo unter „Allgemein“, ans Ende der Liste.
    func addGeneralTodo(_ text: String, in context: ModelContext) {
        let todo = TodoItem(text: text, sortOrder: (sortedGeneralTodos.last?.sortOrder ?? -1) + 1)
        context.insert(todo)
        todo.semester = self
    }
}

extension Course {
    var color: Color { Color(hex: colorHex) ?? .accentColor }

    var displayShortName: String { shortName.isEmpty ? name : shortName }

    var sortedChannels: [Channel] {
        (channels ?? []).filter(\.isPresent).sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// Ohne ausgeblendete Kanäle: nur diese zählen für Fortschritt, offen und Rückstand.
    var visibleChannels: [Channel] { sortedChannels.filter { !$0.isHidden } }

    var hiddenChannels: [Channel] { sortedChannels.filter(\.isHidden) }

    var sortedTodos: [TodoItem] {
        (todos ?? []).filter(\.isPresent).sorted { $0.sortOrder < $1.sortOrder }
    }

    func summary(today: Date) -> ProgressSummary {
        visibleChannels.reduce(Course.homeworkSummary(sortedTodos, today: today)) { $0 + $1.summary(today: today) }
    }

    var openTodoCount: Int { sortedTodos.filter { !$0.isDone }.count }

    var nextChannelSortOrder: Int { (sortedChannels.last?.sortOrder ?? -1) + 1 }

    /// Nur diesen Kanal ausgeklappt lassen.
    func showOnly(_ channel: Channel) {
        for other in sortedChannels { other.isCollapsed = other !== channel }
    }
}

extension Channel {
    var sortedNodes: [Node] {
        (nodes ?? []).filter(\.isPresent).sorted { $0.index < $1.index }
    }

    func summary(today: Date) -> ProgressSummary {
        ProgressSummary(statuses: sortedNodes.map { $0.status(today: today) }, isDeadline: kind == .deadlines)
    }

    /// Fristen ohne Regel werden einzeln eingetragen, alles andere kommt aus den Regeln.
    var usesRules: Bool {
        kind == .regular || (kind == .deadlines && !rules.isEmpty)
    }

    /// Fällt ein Termin aus, rücken die Nummern nach (sonst wird der Node als ausgefallen markiert).
    var usesShifting: Bool { shiftOnCancel && usesRules }

    /// Ausgefallene Tage, die in der Kette als Markierung erscheinen.
    var visibleCancelledDates: [Date] {
        usesShifting ? cancelledDates.sorted() : []
    }

    var hasRelease: Bool { kind == .unscheduled && releasePerWeek > 0 }

    /// Puffer nach der Freigabe; ohne Freigabe-Rhythmus keiner.
    var graceDays: Int { hasRelease ? max(0, releaseGraceDays) : 0 }

    /// „1 pro Woche“ oder „1 alle 2 Wochen“
    var releaseRhythmText: String {
        releaseIntervalWeeks > 1 ? "\(releasePerWeek) alle \(releaseIntervalWeeks) Wochen" : "\(releasePerWeek) pro Woche"
    }

    /// „Mo 14:15, Mi 13:00 (14-tägig)“
    var scheduleDescription: String {
        switch kind {
        case .unscheduled where isTopicList:
            return "für Prüfungen"
        case .unscheduled where hasRelease:
            return "Freigabe sonntags · \(releaseRhythmText)" + (releaseStartWeek > 1 ? " ab Woche \(releaseStartWeek)" : "")
                + (graceDays > 0 ? " · \(graceDays) Tage Puffer" : "")
        case .unscheduled:
            return "ohne Termin"
        case .deadlines where rules.isEmpty:
            return "Fristen"
        case .regular, .deadlines:
            var parts = rules.map(Self.describe).filter { !$0.isEmpty }
            if !extraDates.isEmpty {
                parts.append(extraDates.count == 1 ? "+1 Zusatztermin" : "+\(extraDates.count) Zusatztermine")
            }
            let text = parts.joined(separator: " · ")
            return kind == .deadlines ? "Fristen · " + text : text
        }
    }

    static func describe(_ rule: RecurrenceRule) -> String {
        var text = DayFormat.weekdays(rule.weekdays)
        if let time = rule.time { text += " " + time.string }
        switch rule.intervalWeeks {
        case ...1: break
        case 2: text += " (14-tägig)"
        default: text += " (alle \(rule.intervalWeeks) Wochen)"
        }
        if let start = rule.startDate { text += " ab \(DayFormat.short(start))" }
        if let end = rule.endDate { text += " bis \(DayFormat.short(end))" }
        return text
    }

    /// Termine nach den aktuellen Kanaleinstellungen neu erzeugen. Bei Fristen ohne
    /// Regel werden `manualDeadlines` übernommen, sonst bleiben die vorhandenen Daten.
    func rebuildNodes(manualDeadlines: [Date]? = nil, in context: ModelContext) {
        guard course?.semester != nil, !isTopicList else { return }
        if kind == .deadlines, !usesRules, manualDeadlines == nil {
            // Einzelne Fristen nach Datum nummerieren, jede mit ihrem Haken und Thema.
            setSingleDeadlines(sortedNodes.compactMap { node in node.date.map { (node, $0) } }, in: context)
            return
        }
        apply(reconciledStates(manualDeadlines: manualDeadlines), in: context)
    }

    /// Die Zustände, die `rebuildNodes` herstellen würde.
    func reconciledStates(manualDeadlines: [Date]? = nil) -> [NodeState] {
        let existing = sortedNodes
        var slots = plannedSlots(manualDeadlines: manualDeadlines)
        var available: [ScheduledSlot]?
        if usesRules {
            // Reichen die Termine nicht mehr für die feste Anzahl, bleiben vorhandene Nodes ohne Datum
            // stehen, statt mitsamt Thema und Haken zu verschwinden. Neue werden dafür nicht angelegt.
            if let count = plannedCount, slots.count < min(count, existing.count) {
                slots += Array(repeating: nil, count: min(count, existing.count) - slots.count)
            }
            available = plannedSlots(manualDeadlines: manualDeadlines, capped: false).compactMap { $0 }
        }
        var states = NodeReconciler.reconcile(existing: existing.map(\.state), targetSlots: slots, availableSlots: available)
        if !usesRules {
            // Verschieben gibt es nur bei Terminen aus Regeln.
            for i in states.indices {
                states[i].dateOverridden = false
                states[i].date = slots[i]?.date
                states[i].time = slots[i]?.time
            }
        }
        return states
    }

    /// Solltermine nach den aktuellen Einstellungen, so wie `rebuildNodes` sie verteilt.
    /// `capped: false` liefert bei Regeln alle Termine, ohne die feste Anzahl.
    func plannedSlots(manualDeadlines: [Date]? = nil, capped: Bool = true) -> [ScheduledSlot?] {
        guard let semester = course?.semester else { return [] }
        return ChannelPlanner.slots(
            kind: kind,
            rules: rules,
            count: (usesRules && capped) || kind == .unscheduled ? plannedCount : nil,
            cancelled: usesShifting ? cancelledDates : [],
            extra: usesRules ? extraDates : [],
            manualDates: manualDeadlines ?? sortedNodes.compactMap(\.date),
            releasePerWeek: hasRelease ? releasePerWeek : 0,
            releaseStartWeek: releaseStartWeek,
            releaseIntervalWeeks: releaseIntervalWeeks,
            in: semester.calendar
        )
    }

    /// Neuer Termin (mit Datum) oder, bei Kanälen ohne Termin, ein weiterer Eintrag am Ende.
    /// Die anderen Nodes behalten Datum, Thema, Notiz und Haken; nur die Nummern dahinter rücken weiter.
    @discardableResult
    func addNode(on date: Date?, topic: String?, in context: ModelContext) -> Node? {
        let topic = topic?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTopic = topic?.isEmpty == false ? topic : nil
        guard kind != .unscheduled else {
            plannedCount = max(plannedCount ?? 0, sortedNodes.count) + 1
            rebuildNodes(in: context)
            let node = sortedNodes.last
            if let cleanTopic { node?.topic = cleanTopic }
            return node
        }
        guard let date else { return nil }
        let calendar = Calendar.semester
        let day = calendar.startOfDay(for: date)
        let position: Int
        var manualDates: [Date]?
        if usesRules {
            if usesShifting, let cancelled = cancelledDates.firstIndex(where: { calendar.isDate($0, inSameDayAs: day) }) {
                cancelledDates.remove(at: cancelled)   // Der Ausfall findet doch statt.
            } else {
                extraDates.append(day)
            }
            if let count = plannedCount { plannedCount = count + 1 }
            // Nach den Tagen der Nodes, nicht der Regeltermine: Davor kann etwas verschoben sein.
            position = sortedNodes.filter { ($0.date ?? .distantFuture) < day }.count
        } else {
            let dates = sortedNodes.compactMap(\.date)
            position = dates.filter { $0 < day }.count
            manualDates = dates + [day]
        }
        for node in sortedNodes where node.index > position { node.index += 1 }
        let node = Node(index: position + 1)
        context.insert(node)
        node.channel = self
        node.topic = cleanTopic
        if usesRules {
            // Der gewählte Tag gilt, auch wenn davor noch Regeltermine frei wären (feste Anzahl).
            // Läge der Node ohnehin dort, nimmt das Neuverteilen die Markierung gleich wieder weg.
            node.date = day
            node.time = rules.first?.time
            node.dateOverridden = true
        }
        rebuildNodes(manualDeadlines: manualDates, in: context)
        return node
    }

    /// Einzelne Fristen ohne Regel neu setzen. Haken, Thema und Notiz bleiben an ihrer Frist,
    /// auch wenn davor eine wegfällt oder dazukommt; nummeriert wird nach Datum.
    func setSingleDeadlines(_ deadlines: [(node: Node?, date: Date)], in context: ModelContext) {
        let calendar = Calendar.semester
        let sorted = deadlines
            .map { (node: $0.node, date: calendar.startOfDay(for: $0.date)) }
            .sorted { $0.date < $1.date }
        let kept = Set(sorted.compactMap { $0.node?.persistentModelID })
        for node in sortedNodes where !kept.contains(node.persistentModelID) { node.remove() }
        for (offset, entry) in sorted.enumerated() {
            let node = entry.node ?? Node(index: offset + 1)
            if entry.node == nil {
                context.insert(node)
                node.channel = self
            }
            node.index = offset + 1
            node.date = entry.date
        }
        rebuildNodes(manualDeadlines: sorted.map(\.date), in: context)
    }

    /// Von Hand auf einen anderen Tag legen. Ein Zusatztermin bleibt dabei einer.
    func move(_ node: Node, to date: Date, in context: ModelContext) {
        let calendar = Calendar.semester
        let day = calendar.startOfDay(for: date)
        if isExtra(node), let old = node.date, let index = extraDates.firstIndex(where: { calendar.isDate($0, inSameDayAs: old) }) {
            extraDates[index] = day
        }
        node.date = day
        node.dateOverridden = usesRules
        if usesRules { rebuildNodes(in: context) }
    }

    /// Zusatztermin, also nicht aus den Regeln: lässt sich wieder entfernen.
    func isExtra(_ node: Node) -> Bool {
        guard usesRules, let date = node.date else { return false }
        return extraDates.contains { Calendar.semester.isDate($0, inSameDayAs: date) }
    }

    /// Zusatztermin entfernen; die Nummern dahinter rücken zurück, alles andere bleibt.
    func removeExtra(_ node: Node, in context: ModelContext) {
        let calendar = Calendar.semester
        guard let date = node.date, let extra = extraDates.firstIndex(where: { calendar.isDate($0, inSameDayAs: date) }) else { return }
        extraDates.remove(at: extra)
        if let count = plannedCount { plannedCount = max(0, count - 1) }
        let index = node.index
        node.remove()
        for other in sortedNodes where other.index > index { other.index -= 1 }
        rebuildNodes(in: context)
    }

    /// Vorschlag für einen neuen Termin: nach dem letzten im zuletzt üblichen Abstand.
    var suggestedNewDate: Date {
        let calendar = Calendar.semester
        let dates = sortedNodes.compactMap(\.date).sorted()
        guard let last = dates.last else { return calendar.startOfDay(for: .now) }
        let gap = dates.count > 1 ? calendar.dateComponents([.day], from: dates[dates.count - 2], to: last).day ?? 7 : 7
        return calendar.date(byAdding: .day, value: min(max(gap, 1), 28), to: last)!
    }

    /// Nodes auf genau diese Zustände bringen: aktualisieren, anlegen, überzählige löschen.
    func apply(_ states: [NodeState], in context: ModelContext) {
        var byIndex = Dictionary(sortedNodes.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        for state in states {
            if let node = byIndex.removeValue(forKey: state.index) {
                node.apply(state)
            } else {
                let node = Node(index: state.index)
                context.insert(node)
                node.apply(state)
                node.channel = self
            }
        }
        for leftover in byIndex.values { leftover.remove() }
    }

    /// Termin fällt aus: Nummern rücken nach oder der Node wird als ausgefallen markiert.
    func cancel(_ node: Node, in context: ModelContext) {
        if isExtra(node) {
            // Ein Zusatztermin, der ausfällt, verschwindet einfach wieder.
            removeExtra(node, in: context)
            return
        }
        guard usesShifting else {
            node.isCancelled = true
            return
        }
        // Erst aufräumen: Von Hand gesetzte Daten, die ohnehin stimmen, sollen gleich mitrücken.
        rebuildNodes(in: context)
        guard let shown = node.date else { return }
        let calendar = Calendar.semester
        if node.dateOverridden {
            // Es fällt der Tag aus, an dem der Termin steht. Regeltage zwischen dem vorigen Termin und
            // diesem Tag waren ebenfalls ohne ihn; auch sie fallen weg. Danach rückt er auf den nächsten Termin.
            let previous = sortedNodes.last { $0.index < node.index && $0.date != nil }?.date
            let day = calendar.startOfDay(for: shown)
            let skipped = plannedSlots(capped: false).compactMap { $0?.date }
                .filter { slot in slot <= day && previous.map { slot > calendar.startOfDay(for: $0) } ?? true }
                .filter { slot in !extraDates.contains { calendar.isDate($0, inSameDayAs: slot) } }
            cancelledDates.append(contentsOf: skipped)
            node.dateOverridden = false
        } else {
            cancelledDates.append(shown)
        }
        rebuildNodes(in: context)
    }

    /// Ausgefallener Tag findet doch statt: Nummern rücken wieder zurück.
    func restore(cancelledDate date: Date, in context: ModelContext) {
        let calendar = Calendar.semester
        cancelledDates.removeAll { calendar.isDate($0, inSameDayAs: date) }
        rebuildNodes(in: context)
    }

    /// Glied der Kette: Node oder ausgefallener Tag.
    enum ChainEntry: Identifiable {
        case node(Node)
        case cancelled(Date)

        var id: String {
            switch self {
            case .node(let node): "node-\(node.persistentModelID.hashValue)"
            case .cancelled(let date): "cancelled-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

    /// Nodes immer in Nummernfolge; ausgefallene Tage an ihrer zeitlichen Stelle dazwischen.
    var chainEntries: [ChainEntry] {
        var pending = visibleCancelledDates
        var entries: [ChainEntry] = []
        for node in sortedNodes {
            if let date = node.date {
                while let first = pending.first, first < date {
                    entries.append(.cancelled(first))
                    pending.removeFirst()
                }
            }
            entries.append(.node(node))
        }
        return entries + pending.map(ChainEntry.cancelled)
    }

    /// Erlaubter Bereich, damit ein Node nicht an seinen Nachbarn vorbeirutscht.
    func dateBounds(for node: Node) -> ClosedRange<Date>? {
        let dated = sortedNodes.filter { $0.date != nil && $0 !== node }
        let lower = dated.last { $0.index < node.index }?.date ?? .distantPast
        let upper = dated.first { $0.index > node.index }?.date ?? .distantFuture
        return lower <= upper ? lower...upper : nil
    }

    /// Nodes, die die Reihenfolge brechen. Bei einem Konflikt zählt der von Hand verschobene.
    var outOfOrderNodes: Set<PersistentIdentifier> {
        let dated = sortedNodes.filter { $0.date != nil }
        var result = Set<PersistentIdentifier>()
        for (earlier, later) in zip(dated, dated.dropFirst()) where earlier.date! > later.date! {
            switch (earlier.dateOverridden, later.dateOverridden) {
            case (true, false): result.insert(earlier.persistentModelID)
            case (false, true): result.insert(later.persistentModelID)
            default:
                result.insert(earlier.persistentModelID)
                result.insert(later.persistentModelID)
            }
        }
        return result
    }

    /// Alles, was bis heute stattgefunden hat, als erledigt markieren.
    func markDoneUntilToday(_ today: Date) {
        for node in sortedNodes {
            let status = node.status(today: today)
            if status == .overdue || status == .today || status == .available { node.setDone(true) }
        }
    }
}

extension Node {
    var title: String {
        if isTopic { return trimmedTopic ?? "Thema \(index)" }
        return "\(channel?.name ?? "") \(index)"
    }

    var isDeadline: Bool { channel?.kind == .deadlines }

    /// Offene Frist, die abgelaufen ist oder in höchstens 3 Tagen abläuft.
    func isUrgentDeadline(today: Date) -> Bool {
        guard isDeadline, isOpen, let date else { return false }
        let calendar = Calendar.semester
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)).day ?? 0
        return days <= 3
    }

    func status(today: Date) -> NodeStatus {
        if isSkipped, !isDone { return .skipped }
        return NodeStatus.of(isDone: isDone, isCancelled: isCancelled, date: date, today: today, graceDays: channel?.graceDays ?? 0)
    }

    /// Ab diesem Tag zählt der Node zum Rückstand, solange er offen ist.
    var overdueStart: Date? {
        date.map { NodeStatus.overdueStart(for: $0, graceDays: channel?.graceDays ?? 0) }
    }

    var trimmedTopic: String? {
        guard let topic = topic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty else { return nil }
        return topic
    }

    /// „Di 4.11. 11:30“
    var dateText: String? {
        guard let date else { return nil }
        return DayFormat.short(date) + (time.map { " " + $0.string } ?? "")
    }

    /// Thema, sonst Datum und Uhrzeit; bei Themengebieten die Prüfung.
    var subtitle: String {
        if isTopic { return liveExam.map { "\($0.kind.name) \(DayFormat.short($0.date))" } ?? "" }
        return trimmedTopic ?? dateText ?? (lostItsDate ? "kein Termin" : "")
    }

    /// Kanal mit Regeln, aber im Semester ist kein Termin mehr frei (z. B. nach Ausfällen).
    var lostItsDate: Bool { date == nil && channel?.usesRules == true }

    func setDone(_ done: Bool) {
        isDone = done
        doneAt = done ? .now : nil
        if done {
            isCancelled = false
            isSkipped = false
        }
    }
}

extension Exam {
    /// Name des Fachs, sonst der eigene Titel.
    var displayName: String { liveCourse?.name ?? title }

    var displayShortName: String { liveCourse?.displayShortName ?? title }

    var color: Color { liveCourse?.color ?? .secondary }
}

extension Course {
    var sortedExams: [Exam] {
        (exams ?? []).filter(\.isPresent).sorted { $0.date < $1.date }
    }

    /// Fristen-Kanäle zuerst, sonst in der gewohnten Reihenfolge. Themengebiete stehen bei ihren Prüfungen.
    var displayChannels: [Channel] {
        let visible = visibleChannels.filter { !$0.isTopicList }
        return visible.filter { $0.kind == .deadlines } + visible.filter { $0.kind != .deadlines }
    }
}

/// Todos eines Fachs oder, ohne Fach, die allgemeinen.
struct TodoGroup: Identifiable {
    let course: Course?
    let todos: [TodoItem]

    var id: PersistentIdentifier? { course?.persistentModelID }
    var name: String { course?.name ?? "Allgemein" }
    var open: [TodoItem] { todos.filter { !$0.isDone } }
    var done: [TodoItem] { todos.filter(\.isDone) }
}
