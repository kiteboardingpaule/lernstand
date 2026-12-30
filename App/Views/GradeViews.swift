import SemesterCore
import SwiftData
import SwiftUI

extension Color {
    static let grade = Color.pink
}

/// Seite „Noten“: Durchschnitt je Fach, eintragen und ändern.
struct GradesView: View {
    @Bindable var semester: Semester
    @Binding var selection: SidebarItem?

    var body: some View {
        let courses = semester.visibleCourses
        let scale = semester.gradeScale
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Noten").font(.title.bold())
                        Text("Klausuren zählen zur einen Hälfte, alles Mündliche samt Stegreifaufgaben und Referaten zur anderen. Über „Gewichtung“ stellst du das je Fach um.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let average = semester.overallAverage {
                        VStack(spacing: 2) {
                            Text(scale.formatAverage(average))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("alle Fächer").font(.callout).foregroundStyle(.secondary)
                        }
                        .fixedSize()
                        .help("Mittel der Fachdurchschnitte, jedes Fach zählt gleich viel")
                    }
                }
                Picker("Eintragen als", selection: Binding(get: { scale }, set: { semester.gradeScale = $0 })) {
                    Text("Noten 1 bis 6").tag(GradeScale.marks)
                    Text("Punkte 0 bis 15").tag(GradeScale.points)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Schon Eingetragenes wird nur umgerechnet angezeigt und bleibt gespeichert, wie es war.")

                if courses.isEmpty {
                    Text("Leg zuerst deine Fächer an, dann kannst du hier Noten eintragen.").foregroundStyle(.secondary)
                }
                ForEach(courses) { course in
                    CourseGradeCard(course: course) { selection = .course(course) }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Noten")
    }
}

/// Ein Fach mit Durchschnitt und beiden Hälften. Klick auf eine Note ändert sie.
struct CourseGradeCard: View {
    let course: Course
    var showsName = true
    var open: (() -> Void)?

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        let scale = course.semester?.gradeScale ?? .marks
        let weighting = course.gradeWeighting
        let average = course.gradeAverage(in: scale)
        let grades = course.sortedGrades
        let missing = course.ungradedExams(today: today)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if showsName {
                    Button { open?() } label: {
                        HStack(spacing: 7) {
                            Circle().fill(course.color).frame(width: 10, height: 10)
                            Text(course.name).font(.headline).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Zum Fach")
                } else {
                    SectionHeader(title: "Noten", systemImage: "number.square")
                }
                Text(average.total.map { "Ø " + scale.formatAverage($0) } ?? "noch keine Note")
                    .font(average.total == nil ? .callout : .title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(average.total == nil ? .secondary : .primary)
                    .fixedSize()
                Spacer(minLength: 8)
                Button { presentSheet(.gradeWeighting(course)) } label: { Text("Gewichtung") }
                    .buttonStyle(.link)
                    .help("Was wie viel zählt")
                Button { presentSheet(.newGrade(course, nil)) } label: { Label("Note", systemImage: "plus") }
            }
            HStack(alignment: .top, spacing: 14) {
                GradeHalf(title: "Schriftlich", percent: weighting.writtenPercent, average: average.written, scale: scale,
                          grades: grades.filter { course.isWritten($0.kind) }, missing: missing.filter { course.isWritten(.exam($0.kind)) })
                Divider()
                GradeHalf(title: "Mündlich", percent: 100 - weighting.writtenPercent, average: average.oral, scale: scale,
                          grades: grades.filter { !course.isWritten($0.kind) }, missing: missing.filter { !course.isWritten(.exam($0.kind)) })
            }
            .fixedSize(horizontal: false, vertical: true)
            if let note = note(average) { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private func note(_ average: GradeAverage) -> String? {
        switch (average.written, average.oral) {
        case (nil, .some): "Bisher zählt nur die mündliche Seite, weil schriftlich noch nichts eingetragen ist."
        case (.some, nil): "Bisher zählt nur die schriftliche Seite, weil mündlich noch nichts eingetragen ist."
        default: nil
        }
    }
}

private struct GradeHalf: View {
    let title: String
    let percent: Int
    let average: Double?
    let scale: GradeScale
    let grades: [Grade]
    let missing: [Exam]

    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("\(title) · \(percent) %").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let average { Text("Ø " + scale.formatAverage(average)).monospacedDigit().fixedSize() }
            }
            .font(.callout.weight(.medium))
            .lineLimit(1)
            if grades.isEmpty, missing.isEmpty {
                Text("noch nichts").font(.callout).foregroundStyle(.tertiary)
            }
            ForEach(grades) { GradeRow(grade: $0, scale: scale) }
            ForEach(missing) { exam in
                if let course = exam.liveCourse {
                    Button { presentSheet(.newGrade(course, exam)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle").frame(width: 34)
                            Text("\(exam.kind.name) \(DayFormat.short(exam.date))").lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Note eintragen")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct GradeRow: View {
    let grade: Grade
    let scale: GradeScale

    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        Button { presentSheet(.editGrade(grade)) } label: {
            HStack(spacing: 8) {
                Text(scale.format(grade.value(in: scale)))
                    .font(.body.weight(.bold))
                    .monospacedDigit()
                    .frame(width: 34)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.grade.opacity(0.22)))
                Text(grade.title.isEmpty ? grade.kind.name : grade.title).lineLimit(1)
                Spacer(minLength: 4)
                Text(DayFormat.short(grade.shownDate)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([grade.kind.name, grade.title, DayFormat.full(grade.shownDate)].filter { !$0.isEmpty }.joined(separator: "\n"))
        .contextMenu {
            Button("Bearbeiten …") { presentSheet(.editGrade(grade)) }
            Button("Löschen", role: .destructive) { withAnimation(.snappy) { grade.remove() } }
        }
    }
}

/// Eingetragene Note an der Prüfung.
struct ExamGradeBadge: View {
    let exam: Exam

    var body: some View {
        if let grade = exam.grade, let scale = exam.semester?.gradeScale {
            Text((scale == .marks ? "Note " : "Punkte ") + scale.format(grade.value(in: scale)))
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.grade.opacity(0.25)))
                .fixedSize()
        }
    }
}

/// „Note eintragen …“ bzw. „Note ändern …“; ohne Fach gibt es keine.
struct ExamGradeButton: View {
    let exam: Exam

    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        if let grade = exam.grade {
            Button("Note ändern …") { presentSheet(.editGrade(grade)) }
        } else if let course = exam.liveCourse {
            Button("Note eintragen …") { presentSheet(.newGrade(course, exam)) }
        }
    }
}

struct GradeEditor: View {
    let grade: Grade?
    let course: Course?
    let exam: Exam?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var kind: GradeKind
    @State private var title: String
    @State private var date: Date

    init(grade: Grade?, course: Course?, exam: Exam?, today: Date) {
        self.grade = grade
        self.course = course
        self.exam = exam
        let scale = course?.semester?.gradeScale ?? .marks
        _text = State(initialValue: grade.map { scale.format($0.value(in: scale)) } ?? "")
        _kind = State(initialValue: grade?.kind ?? exam.map { .exam($0.kind) } ?? .participation)
        _title = State(initialValue: grade?.title ?? "")
        _date = State(initialValue: grade?.shownDate ?? exam?.date ?? today)
    }

    private var scale: GradeScale { course?.semester?.gradeScale ?? .marks }
    private var value: Double? { scale.parse(text) }

    var body: some View {
        EditorSheet(title: (grade == nil ? "Neue Note" : "Note bearbeiten") + (course.map { " in \($0.name)" } ?? ""),
                    canSave: value != nil && course != nil, onSave: save, idealHeight: 360) {
            Section {
                TextField(scale == .marks ? "Note" : "Punkte", text: $text, prompt: Text(scale == .marks ? "2, 2+ oder 2,5" : "11"))
                if !text.trimmingCharacters(in: .whitespaces).isEmpty, value == nil {
                    Text(scale == .marks ? "Eine Note von 1 bis 6, auch 2+, 3- oder 2,5." : "Ganze Punkte von 0 bis 15.").foregroundStyle(.red)
                }
                if let exam {
                    LabeledContent("Für", value: "\(exam.kind.name) \(DayFormat.long(exam.date))")
                } else {
                    Picker("Art", selection: $kind) {
                        ForEach(GradeKind.allCases) { Text($0.name).tag($0) }
                    }
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                }
                TextField("Wofür", text: $title, prompt: Text("optional, z. B. Abfrage Vokabeln"))
            } footer: {
                if let course {
                    let weighting = course.gradeWeighting
                    Text(course.isWritten(kind) ? "Zählt zur schriftlichen Seite (\(weighting.writtenPercent) %)." : "Zählt zur mündlichen Seite (\(100 - weighting.writtenPercent) %).")
                }
            }
            if let grade {
                Section {
                    Button("Note löschen", role: .destructive) {
                        withAnimation(.snappy) { grade.remove() }
                        dismiss()
                    }
                }
            }
        }
    }

    private func save() {
        guard let value, let course else { return }
        guard let grade else {
            if let exam {
                exam.setGrade(value, scale: scale, in: context)
                exam.grade?.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                course.addGrade(value, scale: scale, kind: kind, date: date, title: title, in: context)
            }
            return
        }
        // Nur bei geändertem Text: Sonst würde eine umgerechnet angezeigte Note gerundet zurückgeschrieben.
        if text != scale.format(grade.value(in: scale)) { grade.set(value, scale: scale) }
        grade.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if exam == nil {
            grade.kind = kind
            grade.date = Calendar.semester.startOfDay(for: date)
        }
    }
}

/// Was im Fach zur schriftlichen und was zur mündlichen Seite zählt.
struct GradeWeightingSheet: View {
    let course: Course

    @State private var percent: Int
    @State private var written: Set<String>
    @State private var appliesToAll = false

    init(course: Course) {
        self.course = course
        _percent = State(initialValue: course.gradeWeighting.writtenPercent)
        _written = State(initialValue: course.gradeWeighting.writtenKinds)
    }

    var body: some View {
        EditorSheet(title: "Gewichtung in \(course.name)", canSave: true, onSave: save, idealHeight: 640) {
            Section {
                Stepper(value: $percent, in: 0...100, step: 5) {
                    Text("Schriftlich \(percent) %, mündlich \(100 - percent) %").monospacedDigit()
                }
            } footer: {
                Text("Auf jeder Seite zählen alle Noten gleich viel. Eine einzige Klausur wiegt bei 50 % also so viel wie alle mündlichen Noten zusammen.")
            }
            Section {
                ForEach(GradeKind.allCases) { kind in
                    Picker(selection: Binding(get: { written.contains(kind.rawValue) }, set: { isWritten in
                        if isWritten { written.insert(kind.rawValue) } else { written.remove(kind.rawValue) }
                    })) {
                        Text("schriftlich").tag(true)
                        Text("mündlich").tag(false)
                    } label: {
                        Label(kind.name, systemImage: kind.systemImage)
                    }
                }
            } header: {
                Text("Was wohin zählt")
            }
            Section {
                Toggle("Für alle Fächer übernehmen", isOn: $appliesToAll)
                Button("Auf üblich zurücksetzen") {
                    percent = GradeWeighting.standard.writtenPercent
                    written = GradeWeighting.standard.writtenKinds
                }
            }
        }
    }

    private func save() {
        let weighting = GradeWeighting(writtenPercent: percent, writtenKinds: written)
        for target in appliesToAll ? course.semester?.sortedCourses ?? [course] : [course] { target.gradeWeighting = weighting }
    }
}
