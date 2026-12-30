import Foundation
import SemesterCore
import SwiftData

extension Semester {
    var calendarSync: CalendarSyncSettings {
        get { (try? JSONDecoder().decode(CalendarSyncSettings.self, from: calendarSyncData)) ?? CalendarSyncSettings() }
        set { calendarSyncData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// Alles, was ab heute im Kalender stehen soll. Vergangenes bleibt dort, wie es war.
    func calendarEntries(today: Date, settings: CalendarSyncSettings? = nil) -> [CalendarEntry] {
        let settings = settings ?? calendarSync
        let today = Calendar.semester.startOfDay(for: today)
        let days = calendarDays(today: today).map { (day: $0.day, items: $0.items.map(\.studyItem)) }

        var marks: [CalendarMark] = []
        if settings.includesExams {
            marks += allExams.filter { $0.date >= today && !($0.liveCourse?.isHidden ?? false) }
                .map(\.calendarMark)
        }
        if settings.includesDeadlines {
            marks += visibleCourses.flatMap { course in
                course.visibleChannels.flatMap(\.sortedNodes).filter { $0.isDeadline && $0.isOpen && ($0.date ?? .distantPast) >= today }
                    .compactMap { $0.calendarMark(in: course) }
            }
            marks += openHomework.filter { ($0.dueDate ?? .distantPast) >= today }.compactMap(\.calendarMark)
        }
        return CalendarPlanner.entries(for: days, marks: marks, settings: settings)
    }
}

extension Semester {
    /// Was ab heute je Tag vorgenommen ist, in der Reihenfolge des Tagesplans.
    func calendarDays(today: Date) -> [(day: Date, items: [PlanItem])] {
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: today)
        return Dictionary(grouping: allPlanItems.filter { item in
            guard !item.isClosed, item.day >= today else { return false }
            // Heute zeigt der Termin auch, was schon geschafft ist. An späteren Tagen ist Erledigtes hinfällig.
            return !item.isLinkedDone || calendar.isDate(item.day, inSameDayAs: today)
        }) { calendar.startOfDay(for: $0.day) }
            .sorted { $0.key < $1.key }
            .map { (day: $0.key, items: $0.value.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }) }
    }

    /// Sachen mit eigener Uhrzeit nach dem Schlüssel ihres Termins, bei gleicher Kennung nummeriert wie in `CalendarPlanner.entries`.
    func timedItems(today: Date) -> [String: PlanItem] {
        var used: [String: Int] = [:]
        var result: [String: PlanItem] = [:]
        for item in calendarDays(today: today).flatMap(\.items) where item.studyTime != nil {
            let base = "sache/\(item.calendarKey)"
            used[base, default: 0] += 1
            result[used[base]! == 1 ? base : "\(base)-\(used[base]!)"] = item
        }
        return result
    }

    /// Von Hand auf einen Tag legen, mit eigener Uhrzeit oder (`time: nil`) in die Lernzeit des Tags.
    /// Ist die Sache schon für einen Tag ab heute vorgenommen, zieht sie um, statt doppelt dazustehen.
    @discardableResult
    func place(_ source: PlanSource, on day: Date, at time: StudyTime?, today: Date, in context: ModelContext) -> PlanItem? {
        let calendar = Calendar.semester
        let day = calendar.startOfDay(for: day)
        let placed: PlanItem?
        switch source {
        case .item(let item):
            placed = item
        case .text(let text):
            placed = addToPlan(text: text, on: day, in: context)
        case .many(let sources):
            return place(sources, on: day, at: time, today: today, in: context).first
        case .candidate(let candidate):
            placed = openPlanItem(for: candidate, from: today) ?? {
                switch candidate {
                case .node(_, let node): addToPlan(node: node, on: day, in: context)
                case .todo(let todo): addToPlan(todo: todo, on: day, in: context)
                }
            }()
        }
        guard let placed else { return nil }
        if !calendar.isDate(placed.day, inSameDayAs: day) {
            // Steht dasselbe dort schon, bleibt nur der gezogene Eintrag.
            for other in plan(on: day) where other !== placed && !other.isFreeText && other.hasSameLink(as: placed) { other.remove() }
            placed.sortOrder = (plan(on: day).last?.sortOrder ?? -1) + 1
            placed.day = day
            placed.share = nil
        }
        // Von Hand gelegt: Der Aufholplan lässt es dort liegen.
        placed.isAuto = false
        // Wer schon in der Lernzeit steht und dort bleibt, behält seine Länge.
        if time != nil || placed.studyTime != nil { placed.studyTime = time }
        return placed
    }

    /// Mehrere auf einmal. Mit Uhrzeit liegen sie nacheinander, jede so lang wie geschätzt; was nicht mehr auf den Tag passt, kommt ohne Uhrzeit dazu.
    @discardableResult
    func place(_ sources: [PlanSource], on day: Date, at time: StudyTime?, today: Date, in context: ModelContext) -> [PlanItem] {
        var start = time?.start.minutes
        return sources.compactMap { source in
            var own: StudyTime?
            if let begin = start {
                let minutes = source.estimatedMinutes
                if begin + minutes <= 24 * 60 {
                    own = StudyTime(start: TimeOfDay(minutes: begin), minutes: minutes)
                    start = begin + minutes
                } else {
                    start = nil
                }
            }
            return place(source, on: day, at: own, today: today, in: context)
        }
    }

    /// Die Lernzeit eines Tags mit allem, was keine eigene Uhrzeit hat, verschieben oder anders lang machen.
    func moveStudyBlock(from day: Date, to target: Date, time: StudyTime, today: Date, in context: ModelContext) {
        let calendar = Calendar.semester
        if !calendar.isDate(day, inSameDayAs: target) {
            let items = calendarDays(today: today).first { calendar.isDate($0.day, inSameDayAs: day) }?.items ?? []
            for item in items where item.studyTime == nil && !item.isLinkedDone {
                let share = item.share
                place(.item(item), on: target, at: nil, today: today, in: context)
                item.share = share
            }
            updateCalendarSync { $0.setTime(nil, on: day) }
        }
        // Wer die Lernzeit auf einen Tag legt, will sie dort auch sehen.
        updateCalendarSync { $0.setTime(time, on: target); $0.setManual(false, on: target) }
    }

    /// Gibt es an dem Tag etwas, das `clearDay` aus dem Kalender nehmen würde?
    func canClear(_ day: Date, today: Date) -> Bool {
        let isManual = calendarSync.isManual(day)
        return calendarDays(today: today).first { Calendar.semester.isDate($0.day, inSameDayAs: day) }?.items
            .contains { !$0.isLinkedDone && ($0.studyTime != nil || !isManual) } ?? false
    }

    /// Leert den Tag im Kalender: Alles Offene bleibt im Tagesplan, verliert aber seine Uhrzeit, und die Lernzeit füllt sich nicht mehr von selbst.
    /// Erledigtes bleibt stehen, wo es war.
    func clearDay(_ day: Date, today: Date) {
        guard let items = calendarDays(today: today).first(where: { Calendar.semester.isDate($0.day, inSameDayAs: day) })?.items else { return }
        if calendarSync.style != .allDay, let block = studyBlock(on: day, today: today) {
            for (index, item) in block.items.enumerated() where item.isLinkedDone { item.studyTime = block.studyTime(at: index) }
        }
        for item in items where !item.isLinkedDone {
            // Die Länge bleibt gemerkt und gilt wieder, wenn die Sache auf eine Uhrzeit gezogen wird.
            guard let time = item.studyTime else { continue }
            item.studyTime = nil
            item.share = time.minutes
        }
        updateCalendarSync { $0.setManual(true, on: day) }
    }

    /// Die Lernzeit eines Tags ab heute mit ihrem Inhalt; `nil`, wenn nichts darin steht.
    func studyBlock(on day: Date, today: Date) -> StudyBlock? {
        guard !calendarSync.isManual(day), let items = calendarDays(today: today).first(where: { Calendar.semester.isDate($0.day, inSameDayAs: day) })?.items.filter({ $0.studyTime == nil }),
              !items.isEmpty else { return nil }
        return StudyBlock(day: Calendar.semester.startOfDay(for: day), time: calendarSync.time(on: day), items: items)
    }

    /// Reihenfolge im Lernblock. Was eine eigene Uhrzeit hat, behält seinen Platz im Tagesplan.
    func reorder(_ block: StudyBlock, to items: [PlanItem]) {
        let places = block.items.map(\.sortOrder).sorted()
        // Gleiche Nummern kommen aus älteren Daten vor; dann neu durchzählen.
        let slots = Set(places).count == places.count ? places : Array(places[0]..<(places[0] + places.count))
        for (item, order) in zip(items, slots) where item.sortOrder != order { item.sortOrder = order }
    }

    /// In den Lernblock legen, an die Stelle bei `minute` (ab Mitternacht).
    func place(_ source: PlanSource, into block: StudyBlock, at minute: Int, today: Date, in context: ModelContext) {
        let others = block.items
        let items = place(source.all, on: block.day, at: nil, today: today, in: context)
        guard !items.isEmpty else { return }
        let rest = others.filter { other in !items.contains { $0 === other } }
        guard let now = studyBlock(on: block.day, today: today), !rest.isEmpty else { return }
        let segments = BlockPlanner.segments(total: block.time.minutes, shares: rest.map(\.share))
        var order = rest
        order.insert(contentsOf: items, at: BlockPlanner.position(at: Double(minute - block.time.start.minutes), in: segments))
        reorder(now, to: order)
    }

    private func openPlanItem(for candidate: PlanCandidate, from today: Date) -> PlanItem? {
        let start = Calendar.semester.startOfDay(for: today)
        return allPlanItems.filter { item in
            guard item.day >= start, !item.isClosed, !item.isLinkedDone else { return false }
            switch candidate {
            case .node(_, let node): return item.node === node
            case .todo(let todo): return item.todo === todo
            }
        }.min { $0.day < $1.day }
    }
}

extension Exam {
    var calendarMark: CalendarMark {
        CalendarMark(title: "\(kind.name): \(title)" + (isTentative ? " (voraussichtlich)" : ""), day: date, notes: note)
    }
}

extension Node {
    /// Frist im Kalender; `nil` ohne Datum.
    func calendarMark(in course: Course) -> CalendarMark? {
        date.map { CalendarMark(title: "Frist: \(course.displayShortName) \(title)", day: $0, time: time, notes: topicDetail ?? "") }
    }
}

extension TodoItem {
    /// Hausaufgabe im Kalender an dem Tag, zu dem sie fertig sein soll; `nil` ohne Termin.
    var calendarMark: CalendarMark? {
        guard isHomework else { return nil }
        return dueDate.map { CalendarMark(title: "Hausaufgabe: " + [course?.displayShortName, text].compactMap { $0 }.joined(separator: " "), day: $0) }
    }
}

/// Die Lernzeit eines Tags: im Kalender ein Termin, in der App auf Wunsch fein eingeteilt.
struct StudyBlock {
    let day: Date
    let time: StudyTime
    let items: [PlanItem]

    /// Grob heißt: Niemand hat eine eigene Länge.
    var isDivided: Bool { items.contains { $0.share != nil } }

    var segments: [BlockSegment] { BlockPlanner.segments(total: time.minutes, shares: items.map(\.share)) }

    /// Zeit am Ende, die keiner Sache gehört.
    var freeMinutes: Int { time.minutes - (segments.last?.end ?? 0) }

    func setShares(_ minutes: [Int?]) {
        for (item, share) in zip(items, minutes) where item.share != share { item.share = share }
    }

    /// Fein: jede Sache bekommt den Abschnitt, den sie gerade hat. Grob: alle Längen weg.
    func divide(_ isDivided: Bool) {
        setShares(isDivided ? segments.map(\.minutes) : items.map { _ in nil })
    }

    func divideEvenly() {
        setShares(BlockPlanner.segments(total: time.minutes, shares: items.map { _ in nil }).map(\.minutes))
    }

    /// Uhrzeit eines Abschnitts.
    func studyTime(at index: Int) -> StudyTime? {
        guard segments.indices.contains(index) else { return nil }
        return StudyTime(start: TimeOfDay(minutes: (time.start.minutes + segments[index].start) % (24 * 60)), minutes: segments[index].minutes)
    }
}

/// Was sich auf einen Tag legen lässt.
enum PlanSource {
    case item(PlanItem)
    case candidate(PlanCandidate)
    case text(String)
    case many([PlanSource])

    var all: [PlanSource] { if case .many(let sources) = self { sources } else { [self] } }

    var estimatedMinutes: Int {
        switch self {
        case .item(let item): item.studyTime?.minutes ?? item.share ?? item.node?.channel?.estimatedMinutes ?? 45
        case .candidate(.node(_, let node)): node.channel?.estimatedMinutes ?? 45
        case .candidate(.todo), .text: 45
        case .many(let sources): sources.reduce(0) { $0 + $1.estimatedMinutes }
        }
    }
}

extension PlanItem {
    var studyTime: StudyTime? {
        get { startMinutes.map { StudyTime(start: TimeOfDay(minutes: $0), minutes: durationMinutes ?? 60) } }
        set {
            startMinutes = newValue?.start.minutes
            durationMinutes = newValue?.minutes
        }
    }

    /// Länge in der fein eingeteilten Lernzeit; gilt nur ohne eigene Uhrzeit.
    var share: Int? {
        get { startMinutes == nil ? durationMinutes : nil }
        set { if startMinutes == nil { durationMinutes = newValue } }
    }

    /// Bleibt gleich, wenn der Eintrag umzieht, damit im Kalender derselbe Termin wandert.
    /// Mikrosekunden, weil der Aufholplan viele Einträge in derselben Millisekunde anlegt.
    var calendarKey: String { String(Int((createdAt.timeIntervalSinceReferenceDate * 1_000_000).rounded())) }

    var studyItem: StudyItem {
        StudyItem(subject: course?.displayShortName, title: title, detail: node?.topicDetail, isDone: isLinkedDone, time: studyTime, key: calendarKey, share: share)
    }
}
