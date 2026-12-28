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

    var body: some View {
        HStack(spacing: isNarrow ? 8 : 10) {
            Circle()
                .fill(exam.color)
                .frame(width: 9, height: 9)
                .frame(width: isNarrow ? 16 : 9)
            Text(isNarrow ? exam.displayShortName : exam.displayName)
                .fontWeight(.medium)
                .lineLimit(1)
            if exam.liveCourse?.isHidden == true {
                // Neben dem Namen, damit die Datumsspalte gerade bleibt.
                Image(systemName: "eye.slash")
                    .foregroundStyle(.secondary)
                    .help("Fach ausgeblendet: steht nicht in der Übersicht")
            }
            if exam.isTentative {
                Text("voraussichtlich")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(.separator))
                    .fixedSize()
            }
            Spacer(minLength: 8)
            Text(DayFormat.short(exam.date))
                .monospacedDigit()
                .fixedSize()
            Text(DayFormat.relative(exam.date, today: today))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: isNarrow ? 72 : 90, alignment: .trailing)
                .fixedSize()
        }
        .help([exam.displayName, DayFormat.full(exam.date), exam.note].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

/// Eine Frist zum Abhaken, mit Datum und wie lange noch. Abgelaufene und bald fällige
/// (bis 3 Tage) sind rot hervorgehoben.
struct DeadlineRow: View {
    let node: Node
    let course: Course
    /// Für das schmale Fenster an der Menüleiste.
    var isNarrow = false

    @Environment(\.today) private var today

    var body: some View {
        let status = node.status(today: today)
        HStack(spacing: isNarrow ? 8 : 10) {
            Button {
                withAnimation(.snappy) { node.setDone(!node.isDone) }
            } label: {
                NodeCircle(status: status, color: course.color, size: isNarrow ? 16 : 18, isDeadline: true)
            }
            .buttonStyle(.plain)
            .help(node.isDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(course.displayShortName) \(node.title) abhaken")
            Text("\(course.displayShortName) · \(node.title)")
                .fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize()
            if let topic = node.trimmedTopic {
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
                    .frame(minWidth: isNarrow ? 72 : 90, alignment: .trailing)
                    .fixedSize()
            }
        }
        .contextMenu {
            Button(node.isDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { node.setDone(!node.isDone) } }
            PlanMenuButton(node: node)
        }
    }
}

/// Seite „Klausuren“: alle Termine, anlegen, bearbeiten, löschen.
struct ExamsView: View {
    let semester: Semester

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        let start = Calendar.semester.startOfDay(for: today)
        let exams = semester.allExams
        let upcoming = exams.filter { $0.date >= start }
        let past = exams.filter { $0.date < start }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Klausuren")
                        .font(.title.bold())
                    Spacer()
                    Button { presentSheet(.newExam(semester, nil)) } label: {
                        Label("Klausur", systemImage: "plus")
                    }
                }
                Text("Klick auf eine Klausur zum Bearbeiten. Klausuren stehen in der Übersicht und im Menüleisten-Symbol ganz oben.")
                    .foregroundStyle(.secondary)

                if exams.isEmpty {
                    Text("Noch keine Klausuren eingetragen.")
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
        .navigationTitle("Klausuren")
    }

    private func list(_ exams: [Exam], title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title, systemImage: "graduationcap")
            ForEach(exams) { exam in
                ExamRow(exam: exam)
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
                .contentShape(Rectangle())
                .onTapGesture { presentSheet(.editExam(exam)) }
                .contextMenu {
                    Button("Bearbeiten …") { presentSheet(.editExam(exam)) }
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
