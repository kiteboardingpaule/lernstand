import Foundation
import SemesterCore
import SwiftData

/// Übersetzt zwischen SwiftData-Modellen und dem JSON-Format aus `SemesterCore`.
enum BackupMapper {
    static func export(_ semesters: [Semester]) -> BackupFile {
        BackupFile(semesters: semesters.map { semester in
            var result = SemesterDTO(
                name: semester.name,
                start: semester.startDate,
                end: semester.endDate,
                breaks: semester.breaks,
                isActive: semester.isActive,
                mode: semester.modeRaw == StudyMode.university.rawValue ? nil : semester.modeRaw,
                subjects: semester.sortedCourses.map { export($0, exams: examPositions(semester)) },
                generalTodos: semester.sortedGeneralTodos.map(export),
                generalNotes: semester.generalNotes.isEmpty ? nil : semester.generalNotes,
                exams: semester.allExams.isEmpty ? nil : semester.allExams.map { exam in
                    var dto = ExamDTO(name: exam.title, course: exam.liveCourse?.name, date: exam.date,
                                      tentative: exam.isTentative ? true : nil, note: exam.note.isEmpty ? nil : exam.note)
                    dto.kind = exam.kindRaw == ExamKind.exam.rawValue ? nil : exam.kindRaw
                    return dto
                },
                plan: exportPlan(semester),
                catchUp: semester.catchUpData.isEmpty ? nil : semester.catchUp,
                calendarSync: semester.calendarSyncData.isEmpty ? nil : semester.calendarSync
            )
            result.gradeScale = semester.gradeScaleRaw == GradeScale.marks.rawValue ? nil : semester.gradeScaleRaw
            return result
        })
    }

    /// Stelle jeder Prüfung in der Liste, für die Verweise der Themengebiete.
    private static func examPositions(_ semester: Semester) -> [PersistentIdentifier: Int] {
        Dictionary(uniqueKeysWithValues: semester.allExams.enumerated().map { ($1.persistentModelID, $0) })
    }

    private static func export(_ course: Course, exams: [PersistentIdentifier: Int]) -> SubjectDTO {
        var subject = SubjectDTO(
            name: course.name,
            shortName: course.shortName.isEmpty ? nil : course.shortName,
            color: course.colorHex,
            ects: course.ects > 0 ? course.ects : nil,
            channels: course.sortedChannels.map { channel in
                var result = ChannelDTO(
                    name: channel.name,
                    kind: channel.kind,
                    rules: channel.rules.isEmpty ? nil : channel.rules,
                    count: channel.plannedCount,
                    cancelledDates: channel.cancelledDates.isEmpty ? nil : channel.cancelledDates,
                    extraDates: channel.extraDates.isEmpty ? nil : channel.extraDates,
                    shiftOnCancel: channel.shiftOnCancel,
                    isCollapsed: channel.isCollapsed ? true : nil,
                    hidden: channel.isHidden ? true : nil,
                    releasePerWeek: channel.releasePerWeek > 0 ? channel.releasePerWeek : nil,
                    releaseStartWeek: channel.releasePerWeek > 0 ? channel.releaseStartWeek : nil,
                    releaseIntervalWeeks: channel.releasePerWeek > 0 ? channel.releaseIntervalWeeks : nil,
                    releaseGraceDays: channel.releasePerWeek > 0 ? channel.releaseGraceDays : nil,
                    nodes: channel.sortedNodes.map { node in
                        var dto = NodeDTO(node.state)
                        dto.doneAt = node.isDone ? node.doneAt : nil
                        dto.doneTime = dto.doneAt.map(time)
                        dto.isSkipped = node.isSkipped ? true : nil
                        dto.exam = node.liveExam.flatMap { exams[$0.persistentModelID] }
                        return dto
                    }
                )
                result.topicList = channel.isTopicList ? true : nil
                return result
            },
            todos: course.sortedTodos.map(export),
            notes: course.notes.isEmpty ? nil : course.notes,
            hidden: course.isHidden ? true : nil
        )
        subject.lessons = course.lessonWeekdays.isEmpty ? nil : course.lessonWeekdays
        let grades = course.sortedGrades
        subject.grades = grades.isEmpty ? nil : grades.map { grade in
            GradeDTO(value: grade.value, points: grade.isPoints ? true : nil, kind: grade.kindRaw, title: grade.title.isEmpty ? nil : grade.title,
                     date: grade.date, exam: grade.liveExam.flatMap { exams[$0.persistentModelID] })
        }
        subject.gradeWeighting = course.gradeWeightingData.isEmpty ? nil : course.gradeWeighting
        return subject
    }

    private static func export(_ todo: TodoItem) -> TodoDTO {
        var dto = TodoDTO(text: todo.text, isDone: todo.isDone ? true : nil, doneAt: todo.isDone ? todo.doneAt : nil)
        dto.doneTime = dto.doneAt.map(time)
        dto.homework = todo.isHomework ? true : nil
        dto.due = todo.dueDate
        return dto
    }

    private static func insert(_ dto: TodoDTO, sortOrder: Int, into context: ModelContext) -> TodoItem {
        let todo = TodoItem(text: dto.text, sortOrder: sortOrder)
        todo.isDone = dto.isDone ?? false
        todo.doneAt = todo.isDone ? moment(dto.doneAt, dto.doneTime) : nil
        todo.isHomework = dto.homework ?? false
        todo.dueDate = dto.due
        context.insert(todo)
        return todo
    }

    private static func time(of date: Date) -> TimeOfDay {
        let parts = Calendar.semester.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    /// Tag und Uhrzeit wieder zusammensetzen; ohne Uhrzeit gilt Mitternacht.
    private static func moment(_ day: Date?, _ time: TimeOfDay?) -> Date? {
        guard let day else { return nil }
        return Calendar.semester.date(bySettingHour: time?.hour ?? 0, minute: time?.minute ?? 0, second: 0, of: day) ?? day
    }

    /// Nach Tag und Reihenfolge; Einträge, deren Node oder Todo fehlt, fallen weg.
    private static func exportPlan(_ semester: Semester) -> [PlanDTO]? {
        let items = semester.allPlanItems.sorted { ($0.day, $0.sortOrder, $0.createdAt) < ($1.day, $1.sortOrder, $1.createdAt) }
        let dtos = items.map { item -> PlanDTO in
            var dto = PlanDTO(day: item.day, closed: item.isClosed ? true : nil)
            dto.auto = item.isAuto ? true : nil
            dto.time = item.studyTime
            dto.minutes = item.share
            if let node = item.node {
                dto.course = node.channel?.course?.name
                dto.channel = node.channel?.name
                dto.index = node.index
            } else if let todo = item.todo {
                dto.course = todo.course?.name
                dto.todo = todo.text
                dto.due = todo.dueDate
            } else {
                dto.text = item.text
                dto.done = item.isDone ? true : nil
            }
            return dto
        }
        return dtos.isEmpty ? nil : dtos
    }

    private static func importPlan(_ dtos: [PlanDTO], into semester: Semester, context: ModelContext) {
        let calendar = Calendar.semester
        var nextOrder: [Date: Int] = [:]
        for dto in dtos {
            let course = dto.course.flatMap { name in semester.sortedCourses.first { $0.name == name } }
            var node: Node?
            var todo: TodoItem?
            if let channelName = dto.channel, let index = dto.index {
                node = course?.sortedChannels.first { $0.name == channelName }?.sortedNodes.first { $0.index == index }
                guard node != nil else { continue }
            } else if let text = dto.todo {
                let sameText = (dto.course == nil ? semester.sortedGeneralTodos : course?.sortedTodos ?? []).filter { $0.text == text }
                todo = sameText.first { $0.dueDate == dto.due } ?? sameText.first
                guard todo != nil else { continue }
            } else if (dto.text ?? "").isEmpty {
                continue
            }
            let day = calendar.startOfDay(for: dto.day)
            let item = PlanItem(day: day, sortOrder: nextOrder[day, default: 0])
            nextOrder[day, default: 0] += 1
            context.insert(item)
            item.semester = semester
            item.node = node
            item.todo = todo
            item.text = node == nil && todo == nil ? dto.text ?? "" : ""
            item.isDone = dto.done ?? false
            item.isClosed = dto.closed ?? false
            item.isAuto = dto.auto ?? false
            item.studyTime = dto.time
            if dto.time == nil { item.share = dto.minutes }
        }
    }

    /// Legt die Semester der Datei an. Bei `replacing` wird vorher alles gelöscht.
    @discardableResult
    static func importFile(_ file: BackupFile, into context: ModelContext, replacing: Bool) throws -> [Semester] {
        let existing = context.liveSemesters()
        if replacing {
            for semester in existing { semester.remove() }
        }

        let imported = file.semesters.map { insert($0, into: context) }

        let wantsActive = imported.first { $0.isActive }
        let hasActive = !replacing && existing.contains { $0.isActive }
        if let active = wantsActive ?? (hasActive ? nil : imported.first) {
            active.activate(in: context)
        }
        try context.save()
        return imported
    }

    private static func insert(_ dto: SemesterDTO, into context: ModelContext) -> Semester {
        let semester = Semester(name: dto.name, startDate: dto.start, endDate: dto.end, breaks: dto.breaks ?? [])
        semester.isActive = dto.isActive ?? false
        if let mode = dto.mode { semester.modeRaw = mode }
        if let scale = dto.gradeScale { semester.gradeScaleRaw = scale }
        semester.generalNotes = dto.generalNotes ?? ""
        if let catchUp = dto.catchUp { semester.catchUp = catchUp }
        if let calendarSync = dto.calendarSync { semester.calendarSync = calendarSync }
        context.insert(semester)

        for (courseIndex, subject) in dto.subjects.enumerated() {
            insertCourse(subject, sortOrder: courseIndex, colorHex: subject.color ?? Palette.color(at: courseIndex), into: semester, context: context)
        }

        for (todoIndex, todoDTO) in (dto.generalTodos ?? []).enumerated() {
            insert(todoDTO, sortOrder: todoIndex, into: context).semester = semester
        }

        var exams: [Exam] = []
        for examDTO in dto.exams ?? [] {
            let course = examDTO.course.flatMap { name in semester.sortedCourses.first { $0.name == name } }
            let exam = semester.addExam(title: examDTO.name, date: examDTO.date, course: course, in: context)
            exam.isTentative = examDTO.tentative ?? false
            exam.note = examDTO.note ?? ""
            // Unbekanntes aus einer neueren Version bleibt wörtlich stehen.
            if let kind = examDTO.kind { exam.kindRaw = ExamKind(named: kind)?.rawValue ?? kind }
            course?.addTopics((examDTO.topics ?? []).joined(separator: "\n"), exam: exam, in: context)
            exams.append(exam)
        }
        for (course, subject) in zip(semester.sortedCourses, dto.subjects) {
            for gradeDTO in subject.grades ?? [] {
                let exam = gradeDTO.exam.flatMap { exams.indices.contains($0) ? exams[$0] : nil }
                let grade = course.addGrade(gradeDTO.value, scale: gradeDTO.points == true ? .points : .marks, kind: .participation, date: gradeDTO.date,
                                            title: gradeDTO.title ?? "", exam: exam, in: context)
                if let kind = gradeDTO.kind { grade.kindRaw = ExamKind(named: kind)?.rawValue ?? kind }
            }
            for (channel, channelDTO) in zip(course.sortedChannels, subject.channels ?? []) {
                let links = Dictionary((channelDTO.nodes ?? []).compactMap { node in node.exam.map { (node.index, $0) } }, uniquingKeysWith: { first, _ in first })
                for node in channel.sortedNodes {
                    if let position = links[node.index], exams.indices.contains(position) { node.exam = exams[position] }
                }
            }
        }

        importPlan(dto.plan ?? [], into: semester, context: context)
        semester.convertLegacyAmounts()   // Sicherungen bis Version 32
        return semester
    }

    /// Legt ein Fach mit Kanälen, Nodes und Todos an (Backup und Ergänzungen).
    @discardableResult
    static func insertCourse(_ subject: SubjectDTO, sortOrder: Int, colorHex: String, into semester: Semester, context: ModelContext) -> Course {
        let calendar = semester.calendar
        let course = Course(name: subject.name, colorHex: colorHex, sortOrder: sortOrder)
        course.shortName = subject.shortName ?? ""
        course.ects = subject.ects ?? 0
        if let weighting = subject.gradeWeighting { course.gradeWeighting = weighting }
        course.lessonWeekdays = Set(subject.lessons ?? []).filter { (1...7).contains($0) }.sorted()
        course.notes = subject.notes ?? ""
        course.isHidden = subject.hidden ?? false
        context.insert(course)
        course.semester = semester

        for (channelIndex, channelDTO) in (subject.channels ?? []).enumerated() {
            let channel = Channel(name: channelDTO.name, kind: channelDTO.kind, sortOrder: channelIndex)
            channel.rules = channelDTO.resolvedRules(in: calendar)
            channel.plannedCount = channelDTO.count
            if channelDTO.kind == .unscheduled, channel.plannedCount == nil {
                channel.plannedCount = channelDTO.nodes?.count ?? 0
            }
            channel.cancelledDates = channelDTO.cancelledDates ?? []
            channel.extraDates = channelDTO.extraDates ?? []
            channel.shiftOnCancel = channelDTO.shiftOnCancel ?? AppSettings.defaultShiftOnCancel
            channel.isCollapsed = channelDTO.isCollapsed ?? false
            channel.isTopicList = channelDTO.topicList == true && channelDTO.kind == .unscheduled
            channel.isHidden = channelDTO.hidden ?? false
            channel.releasePerWeek = channelDTO.releasePerWeek ?? 0
            channel.releaseStartWeek = channelDTO.releaseStartWeek ?? 1
            channel.releaseIntervalWeeks = max(1, channelDTO.releaseIntervalWeeks ?? 1)
            channel.releaseGraceDays = max(0, channelDTO.releaseGraceDays ?? 7)
            context.insert(channel)
            channel.course = course
            channel.apply(channelDTO.nodeStates(in: calendar), in: context)
            // Wann abgehakt, steht nur im Backup. Ohne Angabe bleibt es offen, damit der Import
            // nicht als an diesem Tag geschafft im Verlauf steht.
            let details = Dictionary((channelDTO.nodes ?? []).map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
            for node in channel.sortedNodes {
                let dto = details[node.index]
                node.isSkipped = dto?.isSkipped ?? false
                if node.isDone { node.doneAt = moment(dto?.doneAt, dto?.doneTime) }
            }
        }

        for (todoIndex, todoDTO) in (subject.todos ?? []).enumerated() {
            insert(todoDTO, sortOrder: todoIndex, into: context).course = course
        }
        return course
    }
}
