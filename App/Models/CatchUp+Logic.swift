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
    /// Geschätzte Dauer.
    let minutes: Int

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

    /// In der Schule hat ein Fach mehrere Prüfungen, jede mit ihren Themen.
    var id: String { "\(course.persistentModelID.hashValue)-\(exam?.persistentModelID.hashValue ?? 0)" }
    var lastDay: Date? { entries.compactMap(\.day).max() }
}

/// Was zusammen drankommt: die Vorlesung mit ihrer Übung und Abgabe.
struct CatchUpPackage: Identifiable {
    let course: Course
    var nodes: [Node]
    var minutes: Int

    var id: String { nodes.map { "\($0.persistentModelID.hashValue)" }.joined(separator: "-") }
}

struct CatchUpDay: Identifiable {
    let day: Date
    let packages: [CatchUpPackage]
    var id: Date { day }
    var minutes: Int { packages.reduce(0) { $0 + $1.minutes } }
}

/// Ergebnis der Verteilung, noch nicht eingetragen.
struct CatchUpPreview {
    /// Erster Tag, auf den verteilt wird.
    let start: Date
    let courses: [CatchUpCourse]
    /// Um so viele Minuten je Lerntag müsste die Lernzeit wachsen, damit alles rechtzeitig aufgeht. Negativ: So viel kürzer reicht auch.
    /// `nil`, wenn auch lange Tage nicht helfen.
    let extraMinutes: Int?
    /// Alles, was der Aufholplan verteilt (ohne selbst Geplantes), in der Reihenfolge des Plans.
    let assignments: [(node: Node, day: Date, minutes: Int)]
    /// Dasselbe nach Tagen und Paketen, zum Anzeigen.
    let days: [CatchUpDay]

    var openCount: Int { courses.reduce(0) { $0 + $1.entries.count } }
    var openMinutes: Int { courses.flatMap(\.entries).reduce(0) { $0 + $1.minutes } }
    var unplacedCount: Int { courses.reduce(0) { $0 + $1.entries.filter { $0.day == nil }.count } }
    var lateCount: Int { courses.reduce(0) { $0 + $1.entries.filter(\.isLate).count } }
    var lastDay: Date? { courses.compactMap(\.lastDay).max() }
}

extension Semester {
    /// Länger wird kein Tag vorgeschlagen.
    static let longestDay = 600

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

    /// Früher galt „4 Sachen am Tag“, jetzt die Lernzeit. Wo noch keine eigene eingestellt ist, wird sie so lang, wie die Menge gedauert hätte.
    @discardableResult
    func convertLegacyAmounts() -> Bool {
        var settings = catchUp
        guard let legacy = settings.legacy else { return false }
        let lengths = visibleCourses.flatMap { course in course.visibleChannels.flatMap { channel in Array(repeating: channel.estimatedMinutes, count: channel.sortedNodes.filter(\.isOpen).count) } }
        let average = lengths.isEmpty ? 60 : Double(lengths.reduce(0, +)) / Double(lengths.count)
        updateCalendarSync { sync in
            for weekday in settings.weekdays where sync.weekdays[weekday] == nil {
                let minutes = min(max(Int((Double(legacy.weekdays[weekday] ?? legacy.perDay) * average / 15).rounded()) * 15, 30), Self.longestDay)
                sync.weekdays[weekday] = StudyTime(start: CalendarSyncSettings.standardTime(weekday: weekday).start, minutes: minutes).endingBy(23 * 60)
            }
        }
        settings.dropLegacy()
        catchUp = settings
        return true
    }

    /// Lernzeit an dem Tag; 0, wenn dann nicht gelernt wird. `extra` kommt an Tagen ohne eigene Zeit dazu.
    func studyMinutes(on day: Date, extra: Int = 0, catchUp: CatchUpSettings, sync: CalendarSyncSettings) -> Int {
        guard catchUp.learns(on: day) else { return 0 }
        let minutes = sync.time(on: day).minutes
        return extra == 0 || sync.hasOwnTime(on: day) ? minutes : min(max(minutes + extra, 30), max(Self.longestDay, minutes))
    }

    /// An jedem Lerntag der Woche so viel länger (oder kürzer) lernen.
    func extendStudyTime(by extra: Int) {
        let learning = catchUp.weekdays
        updateCalendarSync { sync in
            for weekday in learning {
                var time = sync.time(weekday: weekday)
                time.minutes = min(max(time.minutes + extra, 30), max(Self.longestDay, time.minutes))
                sync.weekdays[weekday] = time.endingBy(23 * 60)
            }
        }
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
        var currentDays: [PersistentIdentifier: Date] = [:]
        var used: [Date: Int] = [:]
        let sync = calendarSync
        // Je Kanal nur einmal schätzen: Die Vorschau entsteht bei jedem Zeichnen der Seite neu.
        var estimates: [PersistentIdentifier: Int] = [:]
        func estimate(_ node: Node?, fallback: Int = 45) -> Int {
            guard let channel = node?.channel else { return fallback }
            if let known = estimates[channel.persistentModelID] { return known }
            let minutes = channel.estimatedMinutes
            estimates[channel.persistentModelID] = minutes
            return minutes
        }
        for item in allPlanItems where item.day >= today && !item.isClosed {
            let isFixed = !item.isAuto || item.isLinkedDone || item.day < start
            guard isFixed else {
                if let node = item.node { currentDays[node.persistentModelID] = calendar.startOfDay(for: item.day) }
                continue
            }
            used[calendar.startOfDay(for: item.day), default: 0] += item.durationMinutes ?? estimate(item.node)
            if let node = item.node, fixedDays[node.persistentModelID].map({ $0.day > item.day }) ?? true {
                fixedDays[node.persistentModelID] = (item.day, !item.isAuto)
            }
        }

        struct Subject { let course: Course; let exam: Exam?; let due: Date; let latest: Date; let nodes: [Node] }
        let subjects: [Subject] = visibleCourses.flatMap { course in
            course.catchUpGroups(today: today).map { exam, nodes in
                // Ganz ohne Klausur gilt das Ende der Vorlesungszeit.
                let end = calendar.startOfDay(for: endDate)
                let latest = exam.map { shifted(calendar.startOfDay(for: $0.date), -1) } ?? end
                let due = exam == nil ? end : max(today, shifted(latest, -settings.bufferDays))
                return Subject(course: course, exam: exam, due: due, latest: latest, nodes: nodes)
            }
        }

        var tasks: [CatchUpTask] = []
        var taskNodes: [Node] = []
        var lastStudied: [Int: Date] = [:]
        let learningDays = settings.weekdays.map { sync.time(weekday: $0).minutes }
        let averageDay = max(30, learningDays.isEmpty ? 60 : learningDays.reduce(0, +) / learningDays.count)
        for (group, subject) in subjects.enumerated() {
            // Themen einer Prüfung kommen erst in den letzten Wochen davor dran, bei viel Stoff entsprechend früher:
            // Im Januar für den Test im März zu lernen, bringt nichts.
            let topicMinutes = subject.nodes.filter(\.isTopic).reduce(0) { $0 + estimate($1) }
            let topicStart = shifted(subject.latest, -max(14, settings.bufferDays + 7 + 3 * topicMinutes / averageDay))
            let packages = subject.course.packageNumbers()
            lastStudied[group] = subject.course.visibleChannels.flatMap(\.sortedNodes).filter(\.isDone).compactMap(\.doneAt).max()
            // Im Paket erst die Vorlesung, dann die Übung, auch wenn die Übung früher in der Woche lag.
            func rank(_ node: Node) -> (Int, Int, Int) { (packages[node.persistentModelID] ?? node.index, node.channel?.sortOrder ?? 0, node.index) }
            for node in subject.nodes.sorted(by: { rank($0) < rank($1) }) where fixedDays[node.persistentModelID] == nil {
                let date = node.date.map { calendar.startOfDay(for: $0) }
                let package = packages[node.persistentModelID] ?? node.index
                let minutes = estimate(node)
                let current = currentDays[node.persistentModelID]
                if node.isDeadline, let date {
                    // Schon abgelaufen: so bald wie möglich, statt sich hinten anzustellen.
                    let isExpired = date < start
                    // Allein, also ohne offenen Stoff davor, lohnt sie sich erst in den letzten zwei Wochen.
                    tasks.append(CatchUpTask(group: group, package: package, minutes: minutes, earliest: isExpired ? start : max(start, shifted(date, -14)),
                                             due: isExpired ? start : date, latest: isExpired ? max(start, subject.latest) : date,
                                             isDeadline: true, current: current))
                } else {
                    // Hat ein Termin sein Datum verloren (z. B. nach Ausfällen), kommt der Stoff nach dem davor.
                    let earliest = max(start, date ?? (node.lostItsDate ? node.channel?.lastDate(before: node.index) : nil) ?? (node.isTopic && subject.exam != nil ? topicStart : start))
                    // Kommt die Vorlesung selbst erst kurz vor der Klausur, ist das kein Verzug.
                    let due = min(subject.latest, max(subject.due, shifted(earliest, 2)))
                    tasks.append(CatchUpTask(group: group, package: package, minutes: minutes, earliest: earliest, due: due, latest: subject.latest, current: current))
                }
                taskNodes.append(node)
            }
        }

        let horizon = tasks.map(\.latest).max() ?? start
        let dayCount = max(0, (calendar.dateComponents([.day], from: start, to: horizon).day ?? 0) + 1)
        let horizonDays = (0..<dayCount).map { shifted(start, $0) }.filter { settings.learns(on: $0) }
        func result(extra: Int) -> CatchUpResult {
            CatchUpPlanner.plan(tasks: tasks, capacity: horizonDays.map { ($0, studyMinutes(on: $0, extra: extra, catchUp: settings, sync: sync) - (used[$0] ?? 0)) },
                                lastStudied: lastStudied)
        }
        let plan = result(extra: 0)
        let shortest = settings.weekdays.map { sync.time(weekday: $0).minutes }.min() ?? 0
        let extraMinutes = tasks.isEmpty ? 0 : Self.neededExtra(fits: plan.fitsCompletely, shortest: shortest) { result(extra: $0).fitsCompletely }

        let taskIndex = Dictionary(taskNodes.enumerated().map { ($1.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        let since = shifted(today, -20)
        let courses = subjects.map { subject -> CatchUpCourse in
            let entries = subject.nodes.map { node -> CatchUpEntry in
                if let fixed = fixedDays[node.persistentModelID] {
                    return CatchUpEntry(node: node, day: fixed.day, isLate: fixed.day > subject.due && !node.isDeadline, isManual: fixed.isManual,
                                        minutes: estimate(node))
                }
                let index = taskIndex[node.persistentModelID]!
                return CatchUpEntry(node: node, day: plan.days[index], isLate: plan.late.contains(index), isManual: false, minutes: tasks[index].minutes)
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

        let assignments = plan.order.compactMap { index in plan.days[index].map { (node: taskNodes[index], day: $0, minutes: tasks[index].minutes) } }
        var days: [CatchUpDay] = []
        for (day, indices) in Dictionary(grouping: plan.order, by: { plan.days[$0]! }).sorted(by: { $0.key < $1.key }) {
            var packages: [CatchUpPackage] = []
            var last: (group: Int, package: Int)?
            for index in indices {
                let task = tasks[index]
                if let last, last == (task.group, task.package) {
                    packages[packages.count - 1].nodes.append(taskNodes[index])
                    packages[packages.count - 1].minutes += task.minutes
                } else {
                    packages.append(CatchUpPackage(course: subjects[task.group].course, nodes: [taskNodes[index]], minutes: task.minutes))
                }
                last = (task.group, task.package)
            }
            days.append(CatchUpDay(day: day, packages: packages))
        }
        return CatchUpPreview(start: start, courses: courses, extraMinutes: extraMinutes, assignments: assignments, days: days)
    }

    /// Kleinste Änderung der Lernzeit in halben Stunden, mit der alles aufgeht. Mehr Zeit schadet nie, deshalb reicht Halbieren.
    /// `shortest`: kürzeste Lernzeit; unter eine halbe Stunde geht der Vorschlag nicht.
    private static func neededExtra(fits: Bool, shortest: Int, check: (Int) -> Bool) -> Int? {
        let steps = longestDay / 30
        // Bei `high` geht es auf, bei `low` nicht.
        var (low, high) = fits ? (-max(0, (shortest - 30) / 30) - 1, 0) : (0, steps)
        if !fits, !check(high * 30) { return nil }
        while high - low > 1 {
            let middle = (low + high) / 2
            if check(middle * 30) { high = middle } else { low = middle }
        }
        return high * 30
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
                    // Neuer Tag, neuer Vorschlag für die Länge (unten).
                    // Uhrzeit und Länge galten nur für den alten Tag.
                    item.studyTime = nil
                    item.share = nil
                }
            } else {
                item = PlanItem(day: assignment.day, sortOrder: 0)
                context.insert(item)
                item.semester = self
                item.node = assignment.node
                item.isAuto = true
            }
            // Im Kalender so lang wie geschätzt, statt die Lernzeit durch die Anzahl zu teilen.
            if item.studyTime == nil, item.share == nil { item.share = assignment.minutes }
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
        convertLegacyAmounts()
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

    /// Offenes je Prüfung: Themengebiete für ihre eigene, alles andere für die nächste.
    /// Was nur zu einer vergangenen Prüfung gehört, fällt weg; ist an der Uni die Klausur vorbei, das ganze Fach.
    func catchUpGroups(today: Date) -> [(exam: Exam?, nodes: [Node])] {
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: today)
        let exams = sortedExams
        let upcoming = exams.filter { calendar.startOfDay(for: $0.date) > today }
        var rest: [Node] = []
        var byExam: [PersistentIdentifier: [Node]] = [:]
        for node in catchUpNodes {
            if let exam = node.liveExam {
                byExam[exam.persistentModelID, default: []].append(node)
            } else if let next = upcoming.first {
                byExam[next.persistentModelID, default: []].append(node)
            } else if exams.isEmpty || semester?.mode == .school {
                rest.append(node)
            }
        }
        return upcoming.compactMap { exam in byExam[exam.persistentModelID].map { (exam: exam, nodes: $0) } } + (rest.isEmpty ? [] : [(exam: nil, nodes: rest)])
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

extension Channel {
    /// So lange dauert hier eine Sache: üblich nach Art des Kanals, mit der Zeit nach dem, was der Nutzer selbst einteilt.
    /// Eigene Vorschläge des Aufholplans zählen nicht mit, sonst bestätigte er sich selbst.
    var estimatedMinutes: Int {
        let observed = (nodes ?? []).flatMap { $0.planItems ?? [] }.filter { $0.isPresent && !$0.isAuto }.compactMap(\.durationMinutes)
        return StudyHabits.minutes(usual: StudyHabits.usualMinutes(kind: kind, name: name), observed: observed)
    }

    /// Letzter bekannter Termin vor der Nummer.
    func lastDate(before index: Int) -> Date? {
        sortedNodes.filter { $0.index < index }.compactMap(\.date).max()
    }
}

extension Course {
    /// Node → Nummer seines Pakets. Führend ist der erste Kanal ohne Fristen (meist die Vorlesung), die anderen ordnen sich ihm zu.
    func packageNumbers() -> [PersistentIdentifier: Int] {
        func entries(_ channel: Channel) -> [StudyHabits.Entry] {
            channel.sortedNodes.map { StudyHabits.Entry(index: $0.index, date: $0.date, doneAt: $0.isDone ? $0.doneAt : nil) }
        }
        var result: [PersistentIdentifier: Int] = [:]
        // Jedes Themengebiet steht für sich und kommt nach dem laufenden Stoff.
        for node in visibleChannels.filter(\.isTopicList).flatMap(\.sortedNodes) { result[node.persistentModelID] = 100_000 + node.index }
        let channels = visibleChannels.filter { !$0.isTopicList }
        guard let lead = channels.first(where: { $0.kind != .deadlines }) ?? channels.first else { return result }
        let leadEntries = entries(lead)
        for channel in channels {
            let nodes = channel.sortedNodes
            let offset = channel === lead ? 0 : StudyHabits.offset(of: entries(channel), to: leadEntries, isDeadline: channel.kind == .deadlines)
            for node in nodes {
                if let offset {
                    result[node.persistentModelID] = node.index + offset
                } else if channel.kind == .unscheduled, nodes.count != leadEntries.count {
                    // Ohne jeden Anhaltspunkt gleichmäßig über das Semester.
                    result[node.persistentModelID] = max(1, Int((Double(node.index * leadEntries.count) / Double(max(nodes.count, 1))).rounded()))
                } else {
                    result[node.persistentModelID] = node.index
                }
            }
        }
        return result
    }
}
