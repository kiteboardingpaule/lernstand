import Foundation
import SemesterCore
import SwiftData

/// Wendet eine Ergänzung (neue Fächer, Ausfälle, Anzahl, Freigaben, Themen, Klausuren) an.
enum PatchApplier {
    struct Result {
        var courses = 0
        var releases = 0
        var topics = 0
        var cancellations = 0
        /// Kanäle, deren Anzahl sich geändert hat.
        var counts = 0
        var exams = 0
        var homework = 0
        var exam = (one: "Klausur", many: "Klausuren")
        /// „Fach · Kanal“ oder Klausuren, die nicht zugeordnet werden konnten.
        var missing: [String] = []

        var summary: String {
            let done = [(courses, "neues Fach", "neue Fächer"), (topics, "Thema", "Themen"),
                        (releases, "Freigabe-Rhythmus", "Freigabe-Rhythmen"), (cancellations, "Ausfall", "Ausfälle"),
                        (counts, "geänderte Anzahl", "geänderte Anzahlen"), (exams, exam.one, exam.many),
                        (homework, "Hausaufgabe", "Hausaufgaben")]
                .filter { $0.0 > 0 }
                .map { counted($0.0, $0.1, $0.2) }
            var parts = [done.isEmpty ? "Nichts Neues übernommen." : "Übernommen: " + done.joined(separator: ", ") + "."]
            if !missing.isEmpty { parts.append("Nicht gefunden: " + missing.joined(separator: ", ") + ".") }
            return parts.joined(separator: " ")
        }
    }

    /// Ziel ist das Semester mit dem Namen aus der Datei, sonst das übergebene (aktive).
    static func apply(_ patch: PatchFile, to fallback: Semester?, in context: ModelContext) -> Result {
        let semesters = context.liveSemesters()
        let semester = patch.semester.flatMap { name in semesters.first { matches($0.name, name) } } ?? fallback
        var result = Result()
        guard let semester else {
            result.missing = (patch.courses ?? []).map(\.name)
                + patch.channels.map { "\($0.course) · \($0.channel)" }
                + (patch.exams ?? []).map { "Klausur \($0.course ?? $0.name ?? $0.date)" }
                + (patch.homework ?? []).map { "Hausaufgabe „\($0.text)“" }
            return result
        }
        result.exam = (semester.mode.exam, semester.mode.exams)

        // Neue Fächer zuerst, damit Kanäle und Klausuren derselben Datei sie schon finden.
        for subject in patch.courses ?? [] {
            applyCourse(subject, to: semester, result: &result, in: context)
        }

        for entry in patch.channels {
            guard let course = semester.sortedCourses.first(where: { matches($0.name, entry.course) || matches($0.shortName, entry.course) }),
                  let channel = course.sortedChannels.first(where: { matches($0.name, entry.channel) }) else {
                result.missing.append("\(entry.course) · \(entry.channel)")
                continue
            }

            // Ausfälle und Anzahl zuerst, damit die Nummern der Themen schon stimmen.
            if channel.usesRules {
                applySchedule(entry, to: channel, result: &result, in: context)
            }

            // Freigaben gibt es nur bei Kanälen ohne Termin.
            let touchesRelease = entry.releasePerWeek != nil || entry.releaseIntervalWeeks != nil || entry.releaseGraceDays != nil
            if touchesRelease, channel.kind == .unscheduled {
                if let perWeek = entry.releasePerWeek {
                    channel.releasePerWeek = max(0, perWeek)
                    channel.releaseStartWeek = max(1, entry.releaseStartWeek ?? 1)
                }
                if let interval = entry.releaseIntervalWeeks { channel.releaseIntervalWeeks = max(1, interval) }
                if let grace = entry.releaseGraceDays { channel.releaseGraceDays = max(0, grace) }
                channel.rebuildNodes(in: context)
                result.releases += 1
            }

            let topics = entry.topicsByIndex
            for node in channel.sortedNodes where node.trimmedTopic == nil {
                guard let topic = topics[node.index]?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty else { continue }
                node.topic = topic
                result.topics += 1
            }
        }
        for entry in patch.exams ?? [] {
            applyExam(entry, to: semester, result: &result, in: context)
        }
        for entry in patch.homework ?? [] {
            applyHomework(entry, to: semester, result: &result, in: context)
        }
        return result
    }

    /// Neues Fach ans Ende anlegen; gibt es eins mit dem Namen oder Kurznamen schon, bleibt alles.
    /// Ohne Farbe bekommt es die erste Palettenfarbe, die noch kein Fach hat.
    private static func applyCourse(_ subject: SubjectDTO, to semester: Semester, result: inout Result, in context: ModelContext) {
        let courses = semester.sortedCourses
        let names = [subject.name, subject.shortName].compactMap { $0 }
        let exists = courses.contains { course in names.contains { matches(course.name, $0) || matches(course.shortName, $0) } }
        guard !subject.name.trimmingCharacters(in: .whitespaces).isEmpty, !exists else { return }
        let color = subject.color ?? semester.nextCourseColor
        let sortOrder = (courses.map(\.sortOrder).max() ?? -1) + 1
        BackupMapper.insertCourse(subject, sortOrder: sortOrder, colorHex: color, into: semester, context: context)
        result.courses += 1
    }

    /// Neue Klausur anlegen; gibt es am selben Tag schon eine zum selben Fach (oder Namen), bleibt alles.
    private static func applyExam(_ entry: ExamPatch, to semester: Semester, result: inout Result, in context: ModelContext) {
        let kind = entry.kind.flatMap { ExamKind(named: $0) } ?? .exam
        let label = "\(kind.name) \(entry.course ?? entry.name ?? entry.date)"
        guard let day = entry.day else {
            result.missing.append(label + " (Datum „\(entry.date)“)")
            return
        }
        var course: Course?
        if let name = entry.course {
            guard let found = semester.sortedCourses.first(where: { matches($0.name, name) || matches($0.shortName, name) }) else {
                result.missing.append(label)
                return
            }
            course = found
        }
        let title = entry.name ?? course?.name ?? ""
        guard !title.isEmpty else { return }
        let exists = semester.allExams.contains { exam in
            Calendar.semester.isDate(exam.date, inSameDayAs: day) && (course.map { exam.liveCourse === $0 } ?? matches(exam.title, title))
        }
        guard !exists else { return }
        let exam = semester.addExam(title: title, date: day, course: course, kind: kind, in: context)
        result.topics += course?.addTopics((entry.topics ?? []).joined(separator: "\n"), exam: exam, in: context).count ?? 0
        exam.isTentative = entry.tentative ?? false
        exam.note = entry.note ?? ""
        result.exams += 1
    }

    /// Neue Hausaufgabe; steht sie zum selben Tag schon da, bleibt alles.
    private static func applyHomework(_ entry: HomeworkPatch, to semester: Semester, result: inout Result, in context: ModelContext) {
        let label = "Hausaufgabe „\(entry.text)“"
        let day = entry.due.flatMap { BackupCodec.day(from: $0) }
        if let due = entry.due, day == nil {
            result.missing.append(label + " (Datum „\(due)“)")
            return
        }
        var course: Course?
        if let name = entry.course {
            guard let found = semester.sortedCourses.first(where: { matches($0.name, name) || matches($0.shortName, name) }) else {
                result.missing.append(label + " (\(name))")
                return
            }
            course = found
        }
        let due = day ?? semester.suggestedDueDate(for: course, today: .now)
        let exists = (course?.homework ?? semester.sortedGeneralTodos.filter(\.isHomework)).contains { matches($0.text, entry.text) && $0.dueDate == due }
        guard !exists, semester.addHomework(entry.text, course: course, due: due, in: context) != nil else { return }
        result.homework += 1
    }

    /// Neue Ausfälle eintragen (Nummern rücken nach oder der Node wird markiert) und die Anzahl setzen.
    private static func applySchedule(_ entry: ChannelPatch, to channel: Channel, result: inout Result, in context: ModelContext) {
        let calendar = Calendar.semester
        var changed = false
        for day in entry.cancelledDays {
            if channel.usesShifting {
                guard !channel.cancelledDates.contains(where: { calendar.isDate($0, inSameDayAs: day) }) else { continue }
                channel.cancelledDates.append(day)
            } else {
                guard let node = channel.sortedNodes.first(where: { !$0.isCancelled && $0.date.map { calendar.isDate($0, inSameDayAs: day) } == true }) else { continue }
                node.isCancelled = true
            }
            result.cancellations += 1
            changed = true
        }
        if let count = entry.count, count > 0, channel.plannedCount != count {
            channel.plannedCount = count
            result.counts += 1
            changed = true
        }
        if changed { channel.rebuildNodes(in: context) }
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.trimmingCharacters(in: .whitespaces)
        return !a.isEmpty && a.caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }
}
