import SemesterCore
import SwiftData
import SwiftUI

/// Farbe für Klausuren überall in der App.
extension Color {
    static let exam = Color.indigo
}

/// Eine Klausur in einer Zeile: Fach, Datum, wie lange noch.
struct ExamRow: View {
    let exam: Exam
    /// Für das schmale Fenster an der Menüleiste: Kurzname und engere Spalten.
    var isNarrow = false

    @Environment(\.today) private var today
    @Environment(\.studyMode) private var studyMode

    var body: some View {
        // Wird es eng, fällt zuerst der Stand der Themen weg, dann das Datum: „in 9 Tagen“ sagt dasselbe.
        ViewThatFits(in: .horizontal) {
            if !isNarrow, exam.topicProgress != nil { row(showsTopics: true) }
            row(showsTopics: false)
            row(showsTopics: false, showsDate: false)
        }
        .help([exam.displayName, exam.kind.name, DayFormat.full(exam.date), exam.note].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private func row(showsTopics: Bool, showsDate: Bool = true) -> some View {
        HStack(spacing: isNarrow ? 8 : 10) {
            Circle()
                .fill(exam.color)
                .frame(width: 9, height: 9)
                .frame(width: isNarrow ? 16 : 9)
            Text(isNarrow ? exam.displayShortName : exam.displayName)
                .fontWeight(.medium)
                .lineLimit(1)
            if studyMode == .school || exam.kind != .exam {
                Text(exam.kind.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if exam.liveCourse?.isHidden == true {
                // Neben dem Namen, damit die Datumsspalte gerade bleibt.
                Image(systemName: "eye.slash")
                    .foregroundStyle(.secondary)
                    .help("Fach ausgeblendet: steht nicht in der Übersicht")
            }
            if exam.isTentative {
                TentativeBadge()
            }
            if !isNarrow { ExamGradeBadge(exam: exam) }
            Spacer(minLength: 8)
            if showsTopics, let progress = exam.topicProgress {
                Label("\(progress.done)/\(progress.total)", systemImage: "text.book.closed")
                    .labelIconToTitleSpacing(4)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
                    .help("\(progress.done) von \(progress.total) \(progress.total == 1 ? "Thema" : "Themen") gelernt")
            }
            if showsDate {
                Text(DayFormat.short(exam.date))
                    .monospacedDigit()
                    .fixedSize()
            }
            Text(DayFormat.relative(exam.date, today: today))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: isNarrow ? 72 : 90, alignment: .trailing)
                .fixedSize()
        }
    }
}

/// Eine Frist zum Abhaken, mit Datum und wie lange noch. Abgelaufene und bald fällige
/// (bis 3 Tage) sind rot hervorgehoben.
struct DeadlineRow: View {
    let node: Node
    let course: Course

    @Environment(\.today) private var today

    var body: some View {
        let status = node.status(today: today)
        HStack(spacing: 10) {
            Button {
                withAnimation(.snappy) { node.setDone(!node.isDone) }
            } label: {
                NodeCircle(status: status, color: course.color, size: 18, isDeadline: true)
            }
            .buttonStyle(.plain)
            .help(node.isDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(course.displayShortName) \(node.title) abhaken")
            Text("\(course.displayShortName) · \(node.title)")
                .fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize()
            if let topic = node.topicDetail {
                Text(topic)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let date = node.date, let dateText = node.dateText {
                Text(dateText)
                    .monospacedDigit()
                    .fixedSize()
                let isUrgent = node.isUrgentDeadline(today: today)
                Text(DayFormat.relative(date, today: today))
                    .monospacedDigit()
                    .fontWeight(isUrgent ? .semibold : .regular)
                    .foregroundStyle(isUrgent ? Color.red : Color.secondary)
                    .frame(minWidth: 90, alignment: .trailing)
                    .fixedSize()
            }
        }
        .contextMenu {
            Button(node.isDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { node.setDone(!node.isDone) } }
            PlanMenuButton(node: node)
        }
    }
}

/// Seite „Klausuren“ bzw. „Prüfungen“: alle Termine, anlegen, bearbeiten, löschen.
struct ExamsView: View {
    let semester: Semester

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    /// Nur diese Arten; leer = alle. Gilt, bis die Seite verlassen wird.
    @State private var chosenKinds: Set<ExamKind> = []

    init(semester: Semester, kinds: Set<ExamKind> = []) {
        self.semester = semester
        _chosenKinds = State(initialValue: kinds)
    }

    var body: some View {
        let start = Calendar.semester.startOfDay(for: today)
        let kinds = semester.examKinds
        // Gibt es eine gewählte Art nicht mehr, zählt sie nicht: Sonst bliebe die Seite ohne Grund leer.
        let filter = chosenKinds.intersection(kinds.map(\.kind))
        let exams = semester.allExams.filter { filter.isEmpty || filter.contains($0.kind) }
        let upcoming = exams.filter { $0.date >= start }
        let past = exams.filter { $0.date < start }
        let mode = semester.mode
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(mode.exams)
                        .font(.title.bold())
                    Spacer()
                    Button { presentSheet(.newExam(semester, nil)) } label: {
                        Label(mode.exam, systemImage: "plus")
                    }
                }
                Text(mode == .school
                     ? "Klausuren, Kurzarbeiten, Stegreifaufgaben, Kurztests und Referate. Trag ein, was drankommt, und hak ab, was du kannst. Der Lernplan verteilt den Rest auf die Tage davor."
                     : "Klick auf eine Klausur zum Bearbeiten. Klausuren stehen in der Übersicht und im Menüleisten-Symbol ganz oben.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if kinds.count > 1 {
                    ExamKindFilter(kinds: kinds, selection: $chosenKinds, active: filter)
                }

                if exams.isEmpty {
                    Text("Noch keine \(mode.exams) eingetragen.")
                        .foregroundStyle(.secondary)
                }
                if !upcoming.isEmpty {
                    list(upcoming, title: "Anstehend")
                }
                if !past.isEmpty {
                    list(past, title: "Vorbei")
                        .opacity(0.6)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(semester.mode.exams)
        // Neu Eingetragenes soll man sehen, auch wenn gerade nach einer anderen Art gefiltert ist.
        .onChange(of: semester.allExams.count) { old, new in if new > old { withAnimation(.snappy) { chosenKinds = [] } } }
    }

    private func list(_ exams: [Exam], title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title, systemImage: "graduationcap")
            ForEach(exams) { exam in
                if (semester.mode == .school && title == "Anstehend") || !exam.liveTopics.isEmpty {
                    ExamCard(exam: exam)
                } else {
                    ExamRow(exam: exam)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
                    .contentShape(Rectangle())
                    .onTapGesture { presentSheet(.editExam(exam)) }
                    .contextMenu {
                        Button("Bearbeiten …") { presentSheet(.editExam(exam)) }
                        ExamGradeButton(exam: exam)
                        Button("Löschen", role: .destructive) { withAnimation(.snappy) { exam.remove() } }
                    }
                    if !exam.note.isEmpty {
                        Text(MarkdownInline.attributed(exam.note))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 29)
                    }
                }
            }
        }
    }
}

/// Arten von Prüfungen zum An- und Abwählen, mit Anzahl; mehrere lassen sich zusammen zeigen.
private struct ExamKindFilter: View {
    let kinds: [(kind: ExamKind, count: Int)]
    @Binding var selection: Set<ExamKind>
    let active: Set<ExamKind>

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            chip("Alle", systemImage: nil, isOn: active.isEmpty) { selection = [] }
            ForEach(kinds, id: \.kind) { item in
                chip("\(item.count == 1 ? item.kind.name : item.kind.pluralName) \(item.count)", systemImage: item.kind.systemImage, isOn: active.contains(item.kind)) {
                    selection = active.symmetricDifference([item.kind])
                }
            }
        }
    }

    private func chip(_ title: String, systemImage: String?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2), action) } label: {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage).font(.caption) }
                Text(title)
            }
            .font(.callout)
            .foregroundStyle(isOn ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.exam.opacity(isOn ? 0.4 : 0.1)))
            .overlay(Capsule().strokeBorder(Color.exam.opacity(isOn ? 0.95 : 0.3)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Seite „Fristen“: alle Fristen aus allen Fächern, offene zuerst.
struct DeadlinesView: View {
    let semester: Semester

    @Environment(\.today) private var today
    @State private var showsDone = false

    var body: some View {
        let all = semester.allDeadlines(today: today)
        let open = all.filter { !$0.node.isDone }
        let done = all.filter { $0.node.isDone }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Fristen")
                    .font(.title.bold())
                Text("Alle Abgaben aus allen Fächern. Offene Fristen zählen sofort zu „offen“, zum Rückstand erst nach Ablauf.")
                    .foregroundStyle(.secondary)

                if open.isEmpty {
                    Label("Keine offenen Fristen", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(open, id: \.node.persistentModelID) { item in
                            DeadlineRow(node: item.node, course: item.course)
                        }
                    }
                }

                if !done.isEmpty {
                    DisclosureGroup("Erledigt (\(done.count))", isExpanded: $showsDone) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(done, id: \.node.persistentModelID) { item in
                                DeadlineRow(node: item.node, course: item.course)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Fristen")
    }
}
