import Foundation
import SemesterCore
import SwiftData

extension Node {
    /// Zählt mit: weder ausgefallen noch bewusst weggelassen.
    var counts: Bool { !isCancelled && !isSkipped }

    var isOpen: Bool { !isDone && counts }

    /// Bewusst weglassen, auch aus allen künftigen Plänen.
    func skip() {
        isSkipped = true
        let today = Calendar.semester.startOfDay(for: .now)
        for item in planItems ?? [] where item.isAttached && !item.isClosed && !item.isCompleted {
            // Vergangene Tage behalten ihren Eintrag im Verlauf.
            if item.day >= today { item.remove() } else { item.isClosed = true }
        }
    }
}

/// Wie es um ein Fach bis zur Klausur steht.
enum CatchUpStatus: Equatable {
    /// Passt, und das Tempo der letzten Wochen reicht.
    case fits
    /// Passt in den Plan, ist aber mehr als zuletzt geschafft wurde.
    case faster
    /// Einiges landet in der Zeit zum Wiederholen.
    case tight(Int)
    /// So viel passt bis zur Klausur gar nicht.
    case tooMuch(Int)
}

struct CatchUpEntry: Identifiable {
    let node: Node
    /// Tag im Plan; `nil`, wenn es nicht passt.
    let day: Date?
    let isLate: Bool
    /// Vom Nutzer selbst auf den Tag gelegt, nicht vom Aufholplan.
    let isManual: Bool

    var id: PersistentIdentifier { node.persistentModelID }
}

struct CatchUpCourse: Identifiable {
    let course: Course
    let exam: Exam?
    /// Bis hierhin soll alles fertig sein.
    let due: Date
    let entries: [CatchUpEntry]
    let neededPerWeek: Double
    let pacePerWeek: Double
    let status: CatchUpStatus

    var id: PersistentIdentifier { course.persistentModelID }
    var lastDay: Date? { entries.compactMap(\.day).max() }
}

/// Ergebnis der Verteilung, noch nicht eingetragen.
struct CatchUpPreview {
    /// Erster Tag, auf den verteilt wird.
    let start: Date
    let courses: [CatchUpCourse]
    /// Kleinstes Pensum, mit dem alles rechtzeitig aufgeht; `nil`, wenn auch das größte nicht reicht.
    let neededPerDay: Int?
    /// Alles, was der Aufholplan verteilt (ohne selbst Geplantes), in der Reihenfolge des Plans.
    let assignments: [(node: Node, day: Date)]

    var openCount: Int { courses.reduce(0) { $0 + $1.entries.count } }
    var unplacedCount: Int { courses.reduce(0) { $0 + $1.entries.filter { $0.day == nil }.count } }
    var lateCount: Int { courses.reduce(0) { $0 + $1.entries.filter(\.isLate).count } }
    var lastDay: Date? { courses.compactMap(\.lastDay).max() }
}

extension Semester {
    static let maxPerDay = 10

    var catchUp: CatchUpSettings {
        get {
            if let stored = try? JSONDecoder().decode(CatchUpSettings.self, from: catchUpData) { return stored }
            var fresh = CatchUpSettings()
            // Vorschlag, sichtbar und löschbar: Weihnachten frei.
            let year = Calendar.semester.component(.year, from: startDate)
            if let start = BackupCodec.day(from: "\(year)-12-24"), let end = BackupCodec.day(from: "\(year)-12-26"), start > startDate, end < endDate {
                fresh.freeDays = [DayRange(start: start, end: end)]
            }
            return fresh
        }
        set { catchUpData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// Abends beginnt der Plan erst morgen: Für heute ist es dann zu spät für ein volles Pensum.
    static func catchUpStart(today: Date, now: Date = .now) -> Date {
        let calendar = Calendar.semester
        let day = calendar.startOfDay(for: today)
        return calendar.component(.hour, from: now) >= 18 ? calendar.date(byAdding: .day, value: 1, to: day)! : day
    }

    /// Verteilt alles Offene bis zu den Klausuren, ohne etwas einzutragen.
    func catchUpPreview(today: Date, start requestedStart: Date? = nil, settings: CatchUpSettings) -> CatchUpPreview {
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: today)
        let start = calendar.startOfDay(for: requestedStart ?? today)
        func shifted(_ date: Date, _ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }

        // Selbst Geplantes und, falls erst morgen begonnen wird, das Heutige bleiben, wo sie sind.
        var fixedDays: [PersistentIdentifier: (day: Date, isManual: Bool)] = [:]
        var used: [Date: Int] = [:]
        for item in allPlanItems where item.day >= today && !item.isClosed {
            let isFixed = !item.isAuto || item.isLinkedDone || item.day < start
            guard isFixed else { continue }
            used[calendar.startOfDay(for: item.day), default: 0] += 1
            if let node = item.node, fixedDays[node.persistentModelID].map({ $0.day > item.day }) ?? true {
                fixedDays[node.persistentModelID] = (item.day, !item.isAuto)
            }
        }

        struct Subject { let course: Course; let exam: Exam?; let due: Date; let latest: Date; let nodes: [Node] }
        let subjects: [Subject] = visibleCourses.compactMap { course in
            let exams = course.sortedExams
            let exam = exams.first { calendar.startOfDay(for: $0.date) > today }
            // Klausur vorbei: nichts mehr aufzuholen. Ganz ohne Klausur gilt das Ende der Vorlesungszeit.
            guard exam != nil || exams.isEmpty else { return nil }
            let end = calendar.startOfDay(for: endDate)
            let latest = exam.map { shifted(calendar.startOfDay(for: $0.date), -1) } ?? end
            let due = exam == nil ? end : max(today, shifted(latest, -settings.bufferDays))
            let nodes = course.catchUpNodes
            return nodes.isEmpty ? nil : Subject(course: course, exam: exam, due: due, latest: latest, nodes: nodes)
        }

        var tasks: [CatchUpTask] = []
        var taskNodes: [Node] = []
        for (group, subject) in subjects.enumerated() {
            for node in subject.nodes where fixedDays[node.persistentModelID] == nil {
                let date = node.date.map { calendar.startOfDay(for: $0) }
                if node.isDeadline, let date {
                    // Schon abgelaufen: so bald wie möglich, statt sich hinten anzustellen.
                    let isExpired = date < start
                    tasks.append(CatchUpTask(group: group, earliest: start, due: isExpired ? start : date,
                                             latest: isExpired ? max(start, subject.latest) : date, isDeadline: true))
                } else {
                    let earliest = max(start, date ?? start)
                    // Kommt die Vorlesung selbst erst kurz vor der Klausur, ist das kein Verzug.
                    let due = min(subject.latest, max(subject.due, shifted(earliest, 2)))
                    tasks.append(CatchUpTask(group: group, earliest: earliest, due: due, latest: subject.latest))
                }
                taskNodes.append(node)
            }
        }

        let horizon = tasks.map(\.latest).max() ?? start
        let dayCount = max(0, (calendar.dateComponents([.day], from: start, to: horizon).day ?? 0) + 1)
        let workdays = (0..<dayCount).map { shifted(start, $0) }.filter { settings.amount(on: $0) > 0 }
        func result(perDay: Int) -> CatchUpResult {
            // Tage mit eigener Menge behalten sie, auch bei der Suche nach dem nötigen Pensum.
            CatchUpPlanner.plan(tasks: tasks, capacity: workdays.map { ($0, settings.amount(on: $0, perDay: perDay) - (used[$0] ?? 0)) })
        }
        let plan = result(perDay: settings.perDay)
        // Mehr Plätze am Tag schaden nie, deshalb reicht die Suche ab der richtigen Seite.
        let neededPerDay = plan.fitsCompletely
            ? (1...max(1, settings.perDay)).first { $0 == settings.perDay || result(perDay: $0).fitsCompletely }
            : ((settings.perDay + 1)...max(settings.perDay + 1, Self.maxPerDay)).first { result(perDay: $0).fitsCompletely }

        let taskIndex = Dictionary(taskNodes.enumerated().map { ($1.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        let since = shifted(today, -20)
        let courses = subjects.map { subject -> CatchUpCourse in
            let entries = subject.nodes.map { node -> CatchUpEntry in
                if let fixed = fixedDays[node.persistentModelID] {
                    return CatchUpEntry(node: node, day: fixed.day, isLate: fixed.day > subject.due && !node.isDeadline, isManual: fixed.isManual)
                }
                let index = taskIndex[node.persistentModelID]!
                return CatchUpEntry(node: node, day: plan.days[index], isLate: plan.late.contains(index), isManual: false)
            }
            let weeks = max(Double(calendar.dateComponents([.day], from: today, to: subject.due).day ?? 0) / 7, 1.0 / 7)
            let needed = Double(entries.count) / weeks
            let recent = subject.course.visibleChannels.flatMap(\.sortedNodes).filter { node in node.isDone && node.doneAt.map { $0 >= since } ?? false }.count
            let pace = Double(recent) / 3
            let unplaced = entries.filter { $0.day == nil }.count
            let late = entries.filter(\.isLate).count
            let status: CatchUpStatus = unplaced > 0 ? .tooMuch(unplaced) : late > 0 ? .tight(late) : needed > pace * 1.25 ? .faster : .fits
            return CatchUpCourse(course: subject.course, exam: subject.exam, due: subject.due, entries: entries,
                                 neededPerWeek: needed, pacePerWeek: pace, status: status)
        }
        .sorted { ($0.due, $0.course.sortOrder) < ($1.due, $1.course.sortOrder) }

        let assignments = plan.days.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            if tasks[lhs.key].isDeadline != tasks[rhs.key].isDeadline { return tasks[lhs.key].isDeadline }
            return lhs.key < rhs.key
        }.map { (node: taskNodes[$0.key], day: $0.value) }
        return CatchUpPreview(start: start, courses: courses, neededPerDay: neededPerDay, assignments: assignments)
    }

    /// Trägt die Verteilung in den Kalender ein. Selbst Geplantes bleibt, automatische Einträge ziehen um.
    func applyCatchUp(_ preview: CatchUpPreview, today: Date, in context: ModelContext) {
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: today)
        closeMissedCatchUp(before: today)

        var movable = Dictionary(grouping: allPlanItems.filter { $0.isAuto && !$0.isLinkedDone && $0.day >= preview.start }) { $0.node?.persistentModelID }
        var ranks: [ObjectIdentifier: Int] = [:]
        for (rank, assignment) in preview.assignments.enumerated() {
            let id = assignment.node.persistentModelID
            let item: PlanItem
            if let existing = movable[id]?.popLast() {
                item = existing
                if item.day != assignment.day {
                    item.day = assignment.day
                    item.share = nil   // Galt nur für den alten Tag.
                }
            } else {
                item = PlanItem(day: assignment.day, sortOrder: 0)
                context.insert(item)
                item.semester = self
                item.node = assignment.node
                item.isAuto = true
            }
            ranks[ObjectIdentifier(item)] = rank
        }
        for item in movable.values.flatMap({ $0 }) { item.remove() }

        // Selbst Geplantes, das liegen blieb und jetzt neu verteilt ist, soll nicht zusätzlich als „liegen geblieben“ dastehen.
        let assigned = Set(preview.assignments.map { $0.node.persistentModelID })
        for item in allPlanItems where !item.isClosed && item.day < today && !item.isCompleted {
            if let id = item.node?.persistentModelID, assigned.contains(id) { item.isClosed = true }
        }

        // Je Tag: erst das selbst Geplante in seiner Reihenfolge, dann das Verteilte.
        for (_, items) in Dictionary(grouping: allPlanItems.filter { $0.day >= preview.start }, by: \.day) {
            let sorted = items.sorted { lhs, rhs in
                (ranks[ObjectIdentifier(lhs)] ?? -1, lhs.sortOrder, lhs.createdAt) < (ranks[ObjectIdentifier(rhs)] ?? -1, rhs.sortOrder, rhs.createdAt)
            }
            for (index, item) in sorted.enumerated() where item.sortOrder != index { item.sortOrder = index }
        }
        var settings = catchUp
        settings.isActive = true
        settings.lastRun = today
        catchUp = settings
    }

    /// Steht im Kalender etwas anderes als in dieser Verteilung?
    func differs(from preview: CatchUpPreview) -> Bool {
        let current = Dictionary(allPlanItems.filter { $0.isAuto && !$0.isLinkedDone && $0.day >= preview.start }
            .compactMap { item in item.node.map { ($0.persistentModelID, item.day) } }, uniquingKeysWith: { first, _ in first })
        let planned = Dictionary(preview.assignments.map { ($0.node.persistentModelID, $0.day) }, uniquingKeysWith: { first, _ in first })
        return current != planned
    }

    /// Automatische Einträge ab heute wieder entfernen; Erledigtes und selbst Geplantes bleibt.
    func removeCatchUp(today: Date) {
        let today = Calendar.semester.startOfDay(for: today)
        closeMissedCatchUp(before: today)
        for item in allPlanItems where item.isAuto && !item.isLinkedDone && item.day >= today { item.remove() }
        var settings = catchUp
        settings.isActive = false
        catchUp = settings
    }

    /// Einmal am Tag: Liegengebliebenes und Neues auf die verbleibenden Tage verteilen.
    @discardableResult
    func refreshCatchUp(today: Date, in context: ModelContext) -> Bool {
        let settings = catchUp
        let day = Calendar.semester.startOfDay(for: today)
        guard settings.isActive, settings.lastRun.map({ $0 < day }) ?? true else { return false }
        applyCatchUp(catchUpPreview(today: day, settings: settings), today: day, in: context)
        return true
    }

    /// Verteiltes, das an seinem Tag nicht geschafft wurde, wird neu verteilt statt als „liegen geblieben“ zu erscheinen.
    /// Im Verlauf bleibt der Tag unerledigt.
    private func closeMissedCatchUp(before today: Date) {
        for item in allPlanItems where item.isAuto && !item.isClosed && item.day < today && !item.isCompleted { item.isClosed = true }
    }
}

extension Course {
    var skippedNodes: [Node] {
        visibleChannels.flatMap(\.sortedNodes).filter { $0.isSkipped && !$0.isDone }
    }

    /// Alles Offene in der Reihenfolge, in der es drankommen soll: nach Datum, Kapitel ohne Termin gleichmäßig dazwischen.
    var catchUpNodes: [Node] {
        guard let semester else { return [] }
        let length = max(1, semester.endDate.timeIntervalSince(semester.startDate))
        return visibleChannels.enumerated().flatMap { position, channel -> [(node: Node, date: Date, channel: Int)] in
            let nodes = channel.sortedNodes
            return nodes.filter(\.isOpen).map { node in
                let share = Double(node.index) / Double(nodes.count + 1)
                return (node, node.date ?? semester.startDate.addingTimeInterval(length * share), position)
            }
        }
        .sorted { ($0.date, $0.channel, $0.node.index) < ($1.date, $1.channel, $1.node.index) }
        .map(\.node)
    }
}
