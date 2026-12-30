import Foundation
import SemesterCore
import SwiftData

/// Woher eine Note kommt: jede Art von Prüfung, dazu die mündliche Note aus dem Unterricht.
enum GradeKind: Hashable, CaseIterable, Identifiable {
    case participation
    case exam(ExamKind)

    static let allCases: [GradeKind] = [.participation] + ExamKind.allCases.map(GradeKind.exam)

    init(rawValue: String) {
        self = ExamKind(rawValue: rawValue).map(GradeKind.exam) ?? .participation
    }

    var rawValue: String {
        switch self {
        case .participation: "mitarbeit"
        case .exam(let kind): kind.rawValue
        }
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .participation: "Mündliche Note"
        case .exam(let kind): kind.name
        }
    }

    var systemImage: String {
        switch self {
        case .participation: "hand.raised"
        case .exam(let kind): kind.systemImage
        }
    }
}

extension Grade {
    /// Gehört sie zu einer Prüfung, gilt deren Art und Tag, auch wenn die sich noch ändern.
    var liveExam: Exam? { exam?.isPresent == true ? exam : nil }

    var kind: GradeKind {
        get { liveExam.map { .exam($0.kind) } ?? GradeKind(rawValue: kindRaw) }
        set { kindRaw = newValue.rawValue }
    }

    var shownDate: Date { liveExam?.date ?? date }

    /// Wie eingetragen; angezeigt wird sie in der Skala des Zeitraums.
    var scale: GradeScale { isPoints ? .points : .marks }

    func value(in other: GradeScale) -> Double { scale.convert(value, to: other) }

    func set(_ value: Double, scale: GradeScale) {
        self.value = value
        isPoints = scale == .points
    }

    /// Art und Tag der Prüfung mitschreiben: Wird sie später gelöscht, bleibt die Note vollständig.
    func copyFromExam() {
        guard let exam = liveExam else { return }
        kindRaw = exam.kindRaw
        date = exam.date
    }
}

extension Exam {
    var grade: Grade? { (grades ?? []).first(where: \.isPresent) }

    /// Note eintragen, ändern oder (`nil`) wegnehmen.
    func setGrade(_ value: Double?, scale: GradeScale, in context: ModelContext) {
        guard let value else {
            grade?.remove()
            return
        }
        guard let course = liveCourse else { return }
        let target = grade ?? course.addGrade(value, scale: scale, kind: .exam(kind), date: date, exam: self, in: context)
        target.set(value, scale: scale)
        target.course = course
        target.copyFromExam()
    }
}

extension Course {
    var sortedGrades: [Grade] {
        (grades ?? []).filter(\.isPresent).sorted { ($0.shownDate, $0.createdAt) < ($1.shownDate, $1.createdAt) }
    }

    var gradeWeighting: GradeWeighting {
        get { (try? JSONDecoder().decode(GradeWeighting.self, from: gradeWeightingData)) ?? .standard }
        set {
            guard newValue != gradeWeighting else { return }
            gradeWeightingData = newValue == .standard ? Data() : (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    func isWritten(_ kind: GradeKind) -> Bool { gradeWeighting.writtenKinds.contains(kind.rawValue) }

    func gradeAverage(in scale: GradeScale) -> GradeAverage {
        let weighting = gradeWeighting
        let halves = Dictionary(grouping: sortedGrades) { weighting.writtenKinds.contains($0.kind.rawValue) }.mapValues { $0.map { $0.value(in: scale) } }
        return GradeAverage(written: halves[true] ?? [], oral: halves[false] ?? [], writtenPercent: weighting.writtenPercent)
    }

    /// Vergangene Prüfungen, zu denen noch keine Note eingetragen ist.
    func ungradedExams(today: Date) -> [Exam] {
        let start = Calendar.semester.startOfDay(for: today)
        return sortedExams.filter { $0.date < start && $0.grade == nil }
    }

    @discardableResult
    func addGrade(_ value: Double, scale: GradeScale, kind: GradeKind, date: Date, title: String = "", exam: Exam? = nil, in context: ModelContext) -> Grade {
        let grade = Grade(value: value, date: Calendar.semester.startOfDay(for: date))
        grade.set(value, scale: scale)
        grade.kind = kind
        grade.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        context.insert(grade)
        grade.course = self
        grade.exam = exam
        return grade
    }
}

extension Semester {
    var gradeScale: GradeScale {
        get { GradeScale(rawValue: gradeScaleRaw) ?? .marks }
        set { gradeScaleRaw = newValue.rawValue }
    }

    /// In der Schule immer, an der Uni solange Noten da sind.
    var showsGrades: Bool { mode == .school || visibleCourses.contains { !$0.sortedGrades.isEmpty } }

    /// Mittel der Fachdurchschnitte: Jedes Fach zählt gleich viel, egal wie viele Noten es hat.
    var overallAverage: Double? {
        let averages = visibleCourses.compactMap { $0.gradeAverage(in: gradeScale).total }
        return averages.isEmpty ? nil : averages.reduce(0, +) / Double(averages.count)
    }
}
