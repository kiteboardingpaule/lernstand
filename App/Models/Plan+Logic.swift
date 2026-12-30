import Foundation
import SemesterCore
import SwiftData
import SwiftUI

extension TodoItem {
    func setDone(_ done: Bool) {
        isDone = done
        doneAt = done ? .now : nil
    }
}

/// Fortschritt eines Tagesplans: erledigt von geplant.
struct DayPlanProgress: Equatable {
    var done = 0
    var total = 0

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var percent: Int { Int((fraction * 100).rounded()) }
    var remaining: Int { total - done }
}

/// Ein Tag im Verlauf.
struct DayRecord: Identifiable, Equatable {
    let day: Date
    /// Geplant und davon am selben Tag erledigt.
    let plan: DayPlanProgress
    /// Alles, was an dem Tag abgehakt wurde, geplant oder nicht.
    let checkedOff: Int

    var id: Date { day }
}

/// Etwas, das sich für heute einplanen lässt.
enum PlanCandidate: Identifiable {
    case node(Course, Node)
    case todo(TodoItem)

    var id: PersistentIdentifier {
        switch self {
        case .node(_, let node): node.persistentModelID
        case .todo(let todo): todo.persistentModelID
        }
    }
}

struct PlanSuggestionGroup: Identifiable {
    let title: String
    let systemImage: String
    let candidates: [PlanCandidate]

    var id: String { title }
}

extension PlanItem {
    /// Fach des Nodes oder Todos; `nil` bei eigenen Aufgaben und allgemeinen Todos.
    var course: Course? { node?.channel?.course ?? todo?.course }

    var isFreeText: Bool { node == nil && todo == nil }

    /// „VL 5“, der Todo-Text oder die eigene Aufgabe.
    var title: String {
        if let node { return node.title }
        if let todo { return todo.text }
        return text
    }

    /// Thema oder Datum des Nodes.
    var detail: String? {
        guard let subtitle = node?.subtitle, !subtitle.isEmpty else { return nil }
        return subtitle
    }

    /// Ist das Verknüpfte gerade abgehakt, egal an welchem Tag?
    var isLinkedDone: Bool { node?.isDone ?? todo?.isDone ?? isDone }

    /// An seinem Tag oder schon davor erledigt. Wird ein Node erst später abgehakt, bleibt der alte Tag unerledigt.
    var isCompleted: Bool {
        if isFreeText { return isDone }
        guard isLinkedDone else { return false }
        guard let doneAt = node?.doneAt ?? todo?.doneAt else { return true }
        let calendar = Calendar.semester
        return calendar.startOfDay(for: doneAt) <= calendar.startOfDay(for: day)
    }

    func toggle() {
        if let node {
            node.setDone(!node.isDone)
        } else if let todo {
            todo.setDone(!todo.isDone)
        } else {
            isDone.toggle()
        }
    }

    /// Kurzer Hinweis rechts: „Frist morgen“, „Rückstand“, „heute“ …
    func hint(today: Date) -> (text: String, isUrgent: Bool)? {
        if let todo, todo.isHomework, !todo.isDone, let due = todo.dueDate {
            return (todo.isOverdue(today: today) ? "zu spät" : "für " + DayFormat.relative(due, today: today), todo.isUrgent(today: today))
        }
        guard let node, node.isOpen else { return nil }
        let status = node.status(today: today)
        if node.isDeadline, let date = node.date {
            return ("Frist " + DayFormat.relative(date, today: today), node.isUrgentDeadline(today: today))
        }
        switch status {
        case .overdue: return ("Rückstand", true)
        case .today: return ("heute dran", false)
        case .available: return ("freigeschaltet", false)
        case .upcoming: return node.date.map { ("ab " + DayFormat.short($0), false) }
        default: return nil
        }
    }

    /// Gleicher Node oder gleiches Todo; eigene Aufgaben sind nur mit sich selbst gleich.
    func hasSameLink(as other: PlanItem) -> Bool {
        if let node, let otherNode = other.node { return node.persistentModelID == otherNode.persistentModelID }
        if let todo, let otherTodo = other.todo { return todo.persistentModelID == otherTodo.persistentModelID }
        return persistentModelID == other.persistentModelID
    }
}

extension Semester {
    var allPlanItems: [PlanItem] {
        (planItems ?? []).filter(\.isAttached)
    }

    /// Der Plan eines Tags in der festgelegten Reihenfolge.
    func plan(on day: Date) -> [PlanItem] {
        let calendar = Calendar.semester
        return allPlanItems
            .filter { calendar.isDate($0.day, inSameDayAs: day) }
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    func planProgress(on day: Date) -> DayPlanProgress {
        let items = plan(on: day)
        return DayPlanProgress(done: items.filter(\.isCompleted).count, total: items.count)
    }

    // Über die Relation statt über alle Pläne: Das wird für jeden Node der Fachseite gefragt.
    func planItem(for node: Node, on day: Date) -> PlanItem? {
        (node.planItems ?? []).first { $0.isAttached && Calendar.semester.isDate($0.day, inSameDayAs: day) }
    }

    func planItem(for todo: TodoItem, on day: Date) -> PlanItem? {
        (todo.planItems ?? []).first { $0.isAttached && Calendar.semester.isDate($0.day, inSameDayAs: day) }
    }

    /// Ans Ende des Tagesplans; ist der Node oder das Todo schon drin, bleibt es beim vorhandenen Eintrag.
    @discardableResult
    func addToPlan(node: Node? = nil, todo: TodoItem? = nil, text: String? = nil, on day: Date, in context: ModelContext) -> PlanItem? {
        if let node {
            // Selbst geplant geht vor: Der Aufholplan gibt den Node ab.
            let start = Calendar.semester.startOfDay(for: day)
            for item in node.planItems ?? [] where item.isAttached && item.isAuto && !item.isLinkedDone && !item.isClosed {
                if item.day == start { item.isAuto = false } else { item.remove() }
            }
            if let existing = planItem(for: node, on: day) { return existing }
        }
        if let todo, let existing = planItem(for: todo, on: day) { return existing }
        let cleanText = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard node != nil || todo != nil || !cleanText.isEmpty else { return nil }
        let item = PlanItem(day: Calendar.semester.startOfDay(for: day), sortOrder: (plan(on: day).last?.sortOrder ?? -1) + 1)
        context.insert(item)
        item.semester = self
        item.node = node
        item.todo = todo
        item.text = node == nil && todo == nil ? cleanText : ""
        return item
    }

    func add(_ candidate: PlanCandidate, on day: Date, in context: ModelContext) {
        switch candidate {
        case .node(_, let node): addToPlan(node: node, on: day, in: context)
        case .todo(let todo): addToPlan(todo: todo, on: day, in: context)
        }
    }

    func removeFromPlan(_ item: PlanItem) {
        let day = item.day
        item.remove()
        renumberPlan(plan(on: day))
    }

    /// Reihenfolge per Ziehen.
    func movePlan(on day: Date, fromOffsets source: IndexSet, toOffset destination: Int) {
        var items = plan(on: day)
        items.move(fromOffsets: source, toOffset: destination)
        renumberPlan(items)
    }

    /// Um `offset` Plätze nach oben (negativ) oder unten; `nil` = ganz nach oben.
    func movePlanItem(_ item: PlanItem, by offset: Int?) {
        var items = plan(on: item.day)
        guard let index = items.firstIndex(where: { $0.persistentModelID == item.persistentModelID }) else { return }
        let target = offset.map { max(0, min(items.count - 1, index + $0)) } ?? 0
        guard target != index else { return }
        items.remove(at: index)
        items.insert(item, at: target)
        renumberPlan(items)
    }

    private func renumberPlan(_ items: [PlanItem]) {
        for (index, item) in items.enumerated() where item.sortOrder != index { item.sortOrder = index }
    }

    /// Von früheren Tagen: dort nicht erledigt, jetzt noch offen und nicht schon für heute geplant.
    /// Je Node oder Todo nur der jüngste Eintrag.
    func leftoverPlanItems(today: Date) -> [PlanItem] {
        let start = Calendar.semester.startOfDay(for: today)
        let todays = plan(on: today)
        var result: [PlanItem] = []
        let candidates = allPlanItems
            .filter { $0.day < start && !$0.isClosed && !$0.isCompleted && !$0.isLinkedDone }
            .sorted { ($0.day, $0.sortOrder) > ($1.day, $1.sortOrder) }
        for item in candidates {
            if !item.isFreeText, todays.contains(where: item.hasSameLink) { continue }
            if result.contains(where: item.hasSameLink) { continue }
            result.append(item)
        }
        return result.sorted { ($0.day, $0.sortOrder) < ($1.day, $1.sortOrder) }
    }

    /// Liegen gebliebenes auf heute übernehmen; der alte Tag bleibt als nicht geschafft im Verlauf.
    func carryOver(_ item: PlanItem, to today: Date, in context: ModelContext) {
        addToPlan(node: item.node, todo: item.todo, text: item.isFreeText ? item.text : nil, on: today, in: context)
        close(item, before: today)
    }

    /// Liegen gebliebenes nicht mehr anbieten.
    func dismissLeftover(_ item: PlanItem, today: Date) {
        close(item, before: today)
    }

    private func close(_ item: PlanItem, before today: Date) {
        let start = Calendar.semester.startOfDay(for: today)
        for other in allPlanItems where other.day < start && other.hasSameLink(as: item) {
            other.isClosed = true
        }
        item.isClosed = true
    }

    /// Alles, was an dem Tag abgehakt wurde: Nodes und Todos aller Fächer und eigene Aufgaben.
    func checkedOffCount(on day: Date) -> Int {
        let calendar = Calendar.semester
        func onDay(_ date: Date?) -> Bool { date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        let courses = sortedCourses
        let nodes = courses.flatMap(\.sortedChannels).flatMap(\.sortedNodes).filter { $0.isDone && onDay($0.doneAt) }.count
        let todos = (courses.flatMap(\.sortedTodos) + sortedGeneralTodos).filter { $0.isDone && onDay($0.doneAt) }.count
        let free = plan(on: day).filter { $0.isFreeText && $0.isDone }.count
        return nodes + todos + free
    }

    /// Die letzten `days` Tage bis einschließlich heute, älteste zuerst.
    func planHistory(days: Int = 7, today: Date) -> [DayRecord] {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: start) else { return nil }
            return DayRecord(day: day, plan: planProgress(on: day), checkedOff: checkedOffCount(on: day))
        }
    }

    /// Vorschläge für `day` (Standard: heute), ohne Erledigtes und ohne an dem Tag schon Geplantes.
    /// Status wie „Rückstand“ gelten immer von `today` aus.
    func planSuggestions(today: Date, for day: Date? = nil) -> [PlanSuggestionGroup] {
        let todays = plan(on: day ?? today)
        let plannedNodes = Set(todays.compactMap { $0.node?.persistentModelID })
        let plannedTodos = Set(todays.compactMap { $0.todo?.persistentModelID })
        func nodes(_ items: [(course: Course, node: Node)]) -> [PlanCandidate] {
            items.filter { !plannedNodes.contains($0.node.persistentModelID) }.map { .node($0.course, $0.node) }
        }

        // Themengebiete der nächsten Prüfungen, danach die ohne Prüfung. Was schon vorbei ist, drängt nicht mehr.
        let start = Calendar.semester.startOfDay(for: today)
        let topics: [(course: Course, node: Node)] = visibleCourses.flatMap { course in
            course.visibleChannels.filter(\.isTopicList).flatMap(\.sortedNodes)
                .filter { $0.isOpen && ($0.liveExam?.date ?? .distantFuture) >= start }
                .map { (course: course, node: $0) }
        }
        .sorted { ($0.node.liveExam?.date ?? .distantFuture) < ($1.node.liveExam?.date ?? .distantFuture) }

        // Je Kanal ohne Termin das nächste Offene (das nächste Video, Kapitel …).
        let next: [(course: Course, node: Node)] = visibleCourses.flatMap { course in
            course.visibleChannels.filter { $0.kind == .unscheduled && !$0.isTopicList }.compactMap { channel in
                channel.sortedNodes
                    .first { $0.isOpen && $0.status(today: today) == .unscheduled }
                    .map { (course: course, node: $0) }
            }
        }

        let todos = (visibleCourses.flatMap(\.sortedTodos) + sortedGeneralTodos)
            .filter { !$0.isDone && !$0.isHomework && !plannedTodos.contains($0.persistentModelID) }
            .map(PlanCandidate.todo)
        let homework = openHomework.filter { !plannedTodos.contains($0.persistentModelID) }.map(PlanCandidate.todo)

        let groups = [
            PlanSuggestionGroup(title: "Hausaufgaben", systemImage: "book", candidates: homework),
            PlanSuggestionGroup(title: "Fristen", systemImage: "flag", candidates: nodes(openDeadlines(today: today))),
            PlanSuggestionGroup(title: "Rückstand", systemImage: "tray.full",
                                candidates: nodes(entries(today: today) { node, status in !node.isDeadline && status == .overdue })),
            PlanSuggestionGroup(title: "Heute dran", systemImage: "sun.max",
                                candidates: nodes(entries(today: today) { node, status in !node.isDeadline && status == .today })),
            PlanSuggestionGroup(title: "Freigeschaltet", systemImage: "lock.open",
                                candidates: nodes(entries(today: today) { node, status in !node.isDeadline && status == .available })),
            PlanSuggestionGroup(title: "Themengebiete", systemImage: "text.book.closed", candidates: nodes(topics)),
            PlanSuggestionGroup(title: "Als Nächstes (ohne Termin)", systemImage: "arrow.right.circle", candidates: nodes(next)),
            PlanSuggestionGroup(title: "Todos", systemImage: "checklist", candidates: todos),
        ]
        return groups.filter { !$0.candidates.isEmpty }
    }
}

// MARK: - Kalender, Verlauf und Fokus

/// Was an einem Tag anstand und geschafft wurde.
struct DayStats: Equatable {
    /// Abgehakt an dem Tag, geplant oder nicht.
    var checkedOff = 0
    /// Vorgenommen und davon am Tag erledigt.
    var plan = DayPlanProgress()
    /// Termine aus den Kanälen (ohne Fristen).
    var appointments = 0
    var deadlines = 0
    var openDeadlines = 0
    /// Fällig an dem Tag, auch schon erledigte.
    var homework = 0
    var openHomework = 0
    var exams = 0
}

/// Etwas, das an einem Tag abgehakt wurde.
enum CompletedItem: Identifiable {
    case node(Course, Node)
    case todo(TodoItem)
    case task(PlanItem)

    var id: PersistentIdentifier {
        switch self {
        case .node(_, let node): node.persistentModelID
        case .todo(let todo): todo.persistentModelID
        case .task(let item): item.persistentModelID
        }
    }
}

/// Ein Eintrag im Fokus-Modus: Vorgenommenes in eigener Reihenfolge, danach die Termine des Tags.
enum FocusItem: Identifiable {
    case plan(PlanItem)
    case appointment(Course, Node)

    var id: PersistentIdentifier {
        switch self {
        case .plan(let item): item.persistentModelID
        case .appointment(_, let node): node.persistentModelID
        }
    }

    var isDone: Bool {
        switch self {
        case .plan(let item): item.isLinkedDone
        case .appointment(_, let node): node.isDone
        }
    }

    var course: Course? {
        switch self {
        case .plan(let item): item.course
        case .appointment(let course, _): course
        }
    }

    var node: Node? {
        switch self {
        case .plan(let item): item.node
        case .appointment(_, let node): node
        }
    }

    var title: String {
        switch self {
        case .plan(let item): item.title
        case .appointment(_, let node): node.title
        }
    }

    func setDone(_ done: Bool) {
        switch self {
        case .plan(let item): if item.isLinkedDone != done { item.toggle() }
        case .appointment(_, let node): node.setDone(done)
        }
    }
}

extension Semester {
    /// Kennzahlen je Tag (Mitternacht) von `start` bis `end` einschließlich, in einem Durchgang.
    func dayStats(from start: Date, to end: Date) -> [Date: DayStats] {
        let calendar = Calendar.semester
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var result: [Date: DayStats] = [:]
        func key(_ date: Date?) -> Date? {
            guard let date else { return nil }
            let day = calendar.startOfDay(for: date)
            return day >= first && day <= last ? day : nil
        }

        for course in sortedCourses {
            for channel in course.sortedChannels {
                let counts = !course.isHidden && !channel.isHidden
                for node in channel.sortedNodes {
                    if node.isDone, let day = key(node.doneAt) { result[day, default: DayStats()].checkedOff += 1 }
                    guard counts, node.counts, let day = key(node.date) else { continue }
                    if node.isDeadline {
                        result[day, default: DayStats()].deadlines += 1
                        if !node.isDone { result[day, default: DayStats()].openDeadlines += 1 }
                    } else {
                        result[day, default: DayStats()].appointments += 1
                    }
                }
            }
            for todo in course.sortedTodos where todo.isDone {
                if let day = key(todo.doneAt) { result[day, default: DayStats()].checkedOff += 1 }
            }
        }
        for todo in sortedGeneralTodos where todo.isDone {
            if let day = key(todo.doneAt) { result[day, default: DayStats()].checkedOff += 1 }
        }
        for todo in allHomework {
            guard let day = key(todo.dueDate) else { continue }
            result[day, default: DayStats()].homework += 1
            if !todo.isDone { result[day, default: DayStats()].openHomework += 1 }
        }
        for item in allPlanItems {
            guard let day = key(item.day) else { continue }
            result[day, default: DayStats()].plan.total += 1
            if item.isCompleted { result[day, default: DayStats()].plan.done += 1 }
            if item.isFreeText, item.isDone { result[day, default: DayStats()].checkedOff += 1 }
        }
        for exam in allExams where !(exam.liveCourse?.isHidden ?? false) {
            if let day = key(exam.date) { result[day, default: DayStats()].exams += 1 }
        }
        return result
    }

    /// Tage in Folge bis heute (oder gestern, falls heute noch nichts), an denen etwas abgehakt wurde.
    func checkOffStreak(today: Date) -> Int {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        let from = calendar.date(byAdding: .day, value: -366, to: start)!
        let stats = dayStats(from: from, to: start)
        var day = (stats[start]?.checkedOff ?? 0) > 0 ? start : calendar.date(byAdding: .day, value: -1, to: start)!
        var streak = 0
        while (stats[day]?.checkedOff ?? 0) > 0 {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return streak
    }

    /// Termine eines Tags aus den Kanälen: Fristen zuerst, dann nach Uhrzeit und Fach.
    func appointments(on day: Date) -> [(course: Course, node: Node)] {
        let calendar = Calendar.semester
        return visibleCourses.flatMap { course in
            course.visibleChannels.flatMap(\.sortedNodes)
                .filter { $0.counts && $0.date.map { calendar.isDate($0, inSameDayAs: day) } == true }
                .map { (course: course, node: $0) }
        }
        .sorted { lhs, rhs in
            if lhs.node.isDeadline != rhs.node.isDeadline { return lhs.node.isDeadline }
            let lhsTime = lhs.node.startMinutes ?? -1
            let rhsTime = rhs.node.startMinutes ?? -1
            if lhsTime != rhsTime { return lhsTime < rhsTime }
            return lhs.course.sortOrder < rhs.course.sortOrder
        }
    }

    /// Klausuren an dem Tag, ohne die ausgeblendeter Fächer.
    func exams(on day: Date) -> [Exam] {
        allExams.filter { Calendar.semester.isDate($0.date, inSameDayAs: day) && !($0.liveCourse?.isHidden ?? false) }
    }

    /// Was an dem Tag abgehakt wurde, in der Reihenfolge des Abhakens.
    func completedItems(on day: Date) -> [CompletedItem] {
        let calendar = Calendar.semester
        func onDay(_ date: Date?) -> Bool { date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        var items: [(Date, CompletedItem)] = []
        for course in sortedCourses {
            for node in course.sortedChannels.flatMap(\.sortedNodes) where node.isDone && onDay(node.doneAt) {
                items.append((node.doneAt!, .node(course, node)))
            }
        }
        for todo in sortedCourses.flatMap(\.sortedTodos) + sortedGeneralTodos where todo.isDone && onDay(todo.doneAt) {
            items.append((todo.doneAt!, .todo(todo)))
        }
        for item in plan(on: day) where item.isFreeText && item.isDone {
            items.append((item.createdAt, .task(item)))
        }
        return items.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Nächster Tag ab heute, für den der Node oder das Todo vorgenommen ist (außer `excluding`).
    func plannedDay(for candidate: PlanCandidate, from today: Date, excluding day: Date? = nil) -> Date? {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        return allPlanItems
            .filter { item in
                guard item.day >= start, !item.isCompleted else { return false }
                if let day, calendar.isDate(item.day, inSameDayAs: day) { return false }
                switch candidate {
                case .node(_, let node): return item.node?.persistentModelID == node.persistentModelID
                case .todo(let todo): return item.todo?.persistentModelID == todo.persistentModelID
                }
            }
            .map(\.day)
            .min()
    }

    /// Fokus: erst das Vorgenommene in eigener Reihenfolge, dann die übrigen Termine des Tags.
    func focusItems(on day: Date) -> [FocusItem] {
        let planned = plan(on: day)
        let plannedNodes = Set(planned.compactMap { $0.node?.persistentModelID })
        let rest = appointments(on: day).filter { !plannedNodes.contains($0.node.persistentModelID) }
        return planned.map(FocusItem.plan) + rest.map { FocusItem.appointment($0.course, $0.node) }
    }
}
