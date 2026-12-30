import Foundation
import SemesterCore
import SwiftData

// Hausaufgaben sind Todos mit Fälligkeit, Themengebiete sind Nodes ohne Termin. So gelten Tagesplan, Kalender, Lernplan,
// Verlauf, Sicherung und ⌘Z für sie ohne Weiteres, und beim Umschalten zwischen Uni und Schule bleibt alles, wo es ist.

// MARK: - Hausaufgaben

extension TodoItem {
    func daysLeft(today: Date) -> Int? {
        guard let dueDate else { return nil }
        let calendar = Calendar.semester
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: dueDate)).day
    }

    func isOverdue(today: Date) -> Bool { !isDone && (daysLeft(today: today) ?? 0) < 0 }

    /// Bis morgen fällig oder schon zu spät.
    func isUrgent(today: Date) -> Bool { !isDone && (daysLeft(today: today) ?? .max) <= 1 }

    /// Fach wechseln. Ohne Fach hängt es direkt am Semester; beides zugleich stünde doppelt da.
    func move(to course: Course?, in semester: Semester) {
        self.course = course
        self.semester = course == nil ? semester : nil
    }
}

extension Course {
    /// Todos ohne die Hausaufgaben.
    var plainTodos: [TodoItem] { sortedTodos.filter { !$0.isHomework } }

    var homework: [TodoItem] { Self.sortedByDue(sortedTodos.filter(\.isHomework)) }

    static func sortedByDue(_ todos: [TodoItem]) -> [TodoItem] {
        todos.sorted { ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt) }
    }

    /// Offene Hausaufgaben zählen wie Fristen: sofort zu „offen“, nach dem Termin zum Rückstand. Der Prozentring bleibt davon frei.
    static func homeworkSummary(_ homework: [TodoItem], today: Date) -> ProgressSummary {
        var summary = ProgressSummary()
        for todo in homework where todo.isHomework && !todo.isDone {
            if todo.isOverdue(today: today) { summary.overdue += 1 } else { summary.pendingDeadlines += 1 }
        }
        return summary
    }

    /// Nächste Unterrichtstage nach heute, ohne Ferien; leer ohne Stundenplan.
    func nextLessons(after today: Date, count: Int = 2) -> [Date] {
        guard let semester else { return [] }
        return LessonPlanner.next(after: today, weekdays: Set(lessonWeekdays), count: count, breaks: semester.breaks)
    }
}

extension Semester {
    /// Alle Hausaufgaben sichtbarer Fächer und die ohne Fach, nach Fälligkeit; ohne Termin am Ende.
    var allHomework: [TodoItem] {
        Course.sortedByDue((visibleCourses.flatMap(\.sortedTodos) + sortedGeneralTodos).filter(\.isHomework))
    }

    var openHomework: [TodoItem] { allHomework.filter { !$0.isDone } }

    func homework(on day: Date) -> [TodoItem] {
        allHomework.filter { $0.dueDate.map { Calendar.semester.isDate($0, inSameDayAs: day) } ?? false }
    }

    /// In der Schule immer, sonst solange welche da sind: Beim Umschalten soll nichts verschwinden.
    var showsHomework: Bool { mode == .school || !allHomework.isEmpty }

    var showsDeadlines: Bool {
        mode == .university || visibleCourses.contains { course in course.visibleChannels.contains { $0.kind == .deadlines } }
    }

    /// Besteht der Fortschritt nur aus Themengebieten?
    var hasOnlyTopics: Bool {
        visibleCourses.allSatisfy { course in course.visibleChannels.allSatisfy { $0.isTopicList || $0.sortedNodes.isEmpty } }
    }

    /// Vorgeschlagener Termin: die nächste Stunde des Fachs, ohne Stundenplan der nächste Schultag.
    func suggestedDueDate(for course: Course?, today: Date) -> Date {
        course?.nextLessons(after: today, count: 1).first
            ?? LessonPlanner.next(after: today, weekdays: [1, 2, 3, 4, 5], count: 1, breaks: breaks).first
            ?? Calendar.semester.date(byAdding: .day, value: 1, to: Calendar.semester.startOfDay(for: today))!
    }

    @discardableResult
    func addHomework(_ text: String, course: Course?, due: Date?, in context: ModelContext) -> TodoItem? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let siblings = course?.sortedTodos ?? sortedGeneralTodos
        let todo = TodoItem(text: text, sortOrder: (siblings.last?.sortOrder ?? -1) + 1)
        todo.isHomework = true
        todo.dueDate = due.map { Calendar.semester.startOfDay(for: $0) }
        context.insert(todo)
        todo.move(to: course, in: self)
        return todo
    }

    /// Vorgaben für ein neu angelegtes Schuljahr. Beim Umschalten eines vorhandenen Zeitraums bleiben alle Einstellungen, wie sie sind.
    func applySchoolDefaults() {
        var catchUp = catchUp
        catchUp.bufferDays = 2
        self.catchUp = catchUp
        var sync = calendarSync
        for weekday in 1...7 { sync.weekdays[weekday] = StudyTime(start: TimeOfDay(hour: weekday >= 6 ? 10 : 16, minute: 0), minutes: 60) }
        sync.includesExams = true
        sync.includesDeadlines = true
        calendarSync = sync
    }

    static let commonSubjects = ["Mathe", "Deutsch", "Englisch", "Französisch", "Latein", "Spanisch", "Physik", "Chemie", "Biologie", "Informatik",
                                 "Geschichte", "Geographie", "Politik", "Wirtschaft", "Religion", "Ethik", "Kunst", "Musik", "Sport"]

    /// Neue Fächer ans Ende, jedes in einer noch freien Farbe. Schon vorhandene werden übergangen.
    @discardableResult
    func addCourses(named names: [String], in context: ModelContext) -> [Course] {
        names.compactMap { name in
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !sortedCourses.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
            let course = Course(name: name, colorHex: nextCourseColor, sortOrder: nextCourseSortOrder)
            context.insert(course)
            course.semester = self
            return course
        }
    }
}

// MARK: - Themengebiete

extension Course {
    var topicLists: [Channel] { sortedChannels.filter(\.isTopicList) }

    /// Themengebiete, die (noch) zu keiner Prüfung gehören.
    var looseTopics: [Node] {
        visibleChannels.filter(\.isTopicList).flatMap(\.sortedNodes).filter { $0.liveExam == nil }
    }

    /// Der Kanal für Themengebiete; angelegt, sobald das erste dazukommt.
    private func topicList(in context: ModelContext) -> Channel {
        if let existing = visibleChannels.first(where: \.isTopicList) { return existing }
        let channel = Channel(name: "Themen", kind: .unscheduled, sortOrder: nextChannelSortOrder)
        channel.isTopicList = true
        channel.plannedCount = 0
        context.insert(channel)
        channel.course = self
        return channel
    }

    /// Eins je Zeile, damit sich eine ganze Liste einfügen lässt. Aufzählungszeichen am Anfang fallen weg.
    @discardableResult
    func addTopics(_ text: String, exam: Exam?, in context: ModelContext) -> [Node] {
        let names = Self.topicNames(in: text)
        guard !names.isEmpty else { return [] }
        let channel = topicList(in: context)
        return names.map { name in
            let node = Node(index: (channel.sortedNodes.last?.index ?? 0) + 1)
            context.insert(node)
            node.channel = channel
            node.topic = name
            node.exam = exam
            channel.plannedCount = channel.sortedNodes.count
            return node
        }
    }

    static func topicNames(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { line in
            var line = line.trimmingCharacters(in: .whitespaces)
            for bullet in ["- [ ]", "- ", "* ", "• ", "– "] where line.hasPrefix(bullet) { line.removeFirst(bullet.count); break }
            return line.trimmingCharacters(in: .whitespaces)
        }.filter { !["", "-", "*", "•", "–"].contains($0) }
    }

    /// Gehört ein Thema jetzt zu diesem Fach, zieht es mit Haken und Plänen um.
    func adopt(_ topic: Node, in context: ModelContext) {
        guard let old = topic.channel, old.course !== self else { return }
        let target = topicList(in: context)
        topic.index = (target.sortedNodes.last?.index ?? 0) + 1
        topic.channel = target
        target.renumberTopics()
        old.renumberTopics()
    }
}

extension Channel {
    /// Lückenlos ab 1, sonst gingen Themen beim nächsten Verteilen der Nummern verloren.
    func renumberTopics() {
        let nodes = sortedNodes
        for (offset, node) in nodes.enumerated() where node.index != offset + 1 { node.index = offset + 1 }
        plannedCount = nodes.count
    }
}

extension Node {
    var isTopic: Bool { channel?.isTopicList == true }

    func removeTopic() {
        guard let channel, channel.isTopicList else { return }
        remove()
        channel.renumberTopics()
    }

    /// Thema als Zusatz neben dem Titel; bei Themengebieten ist es schon der Titel.
    var topicDetail: String? { isTopic ? nil : trimmedTopic }
}

extension Semester {
    /// Welche Arten von Prüfungen es gerade gibt und wie viele, in fester Reihenfolge.
    var examKinds: [(kind: ExamKind, count: Int)] {
        let counts = Dictionary(grouping: allExams, by: \.kind).mapValues(\.count)
        return ExamKind.allCases.compactMap { kind in counts[kind].map { (kind: kind, count: $0) } }
    }
}

extension Exam {
    /// „3 von 7 Themen“; `nil` ohne Themengebiete.
    var topicProgress: DayPlanProgress? {
        let topics = liveTopics.filter { $0.counts || $0.isDone }
        return topics.isEmpty ? nil : DayPlanProgress(done: topics.filter(\.isDone).count, total: topics.count)
    }
}
