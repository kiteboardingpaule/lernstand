import SemesterCore
import SwiftData
import SwiftUI

/// Eine Prüfung mit ihren Themengebieten zum Abhaken.
struct ExamCard: View {
    let exam: Exam
    var showsCourse = true

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @Environment(\.studyMode) private var studyMode

    private var isPast: Bool { exam.date < Calendar.semester.startOfDay(for: today) }

    var body: some View {
        let topics = exam.liveTopics
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(exam.kind.name, systemImage: exam.kind.systemImage)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.exam)
                    .fixedSize()
                if showsCourse {
                    Text(exam.displayName).fontWeight(.semibold).foregroundStyle(exam.color).lineLimit(1)
                }
                if exam.isTentative { TentativeBadge() }
                ExamGradeBadge(exam: exam)
                Spacer(minLength: 8)
                Text(DayFormat.long(exam.date)).monospacedDigit().fixedSize()
                Text(DayFormat.relative(exam.date, today: today))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
                Button { presentSheet(.editExam(exam)) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .help("Bearbeiten")
                    .accessibilityLabel("\(exam.displayName) bearbeiten")
            }
            if !exam.note.isEmpty {
                Text(MarkdownInline.attributed(exam.note)).foregroundStyle(.secondary)
            }
            if let progress = exam.topicProgress {
                HStack(spacing: 10) {
                    ProgressView(value: progress.fraction).tint(exam.liveCourse == nil ? .exam : exam.color)
                    Text("\(progress.done) von \(progress.total) \(progress.total == 1 ? "Thema" : "Themen")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            if isPast, exam.grade == nil, studyMode == .school { ExamGradeButton(exam: exam).buttonStyle(.link) }
            TopicRows(topics: topics)
            if let course = exam.liveCourse, !isPast || !topics.isEmpty {
                NewTopicField { course.addTopics($0, exam: exam, in: context) }
            } else if topics.isEmpty, !isPast {
                Text("Mit einem Fach lassen sich hier Themengebiete eintragen.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .tintedCard(.exam)
        .contextMenu {
            Button("Bearbeiten …") { presentSheet(.editExam(exam)) }
            ExamGradeButton(exam: exam)
            Button("Löschen", role: .destructive) { withAnimation(.snappy) { exam.remove() } }
        }
    }
}

struct TentativeBadge: View {
    var body: some View {
        Text("voraussichtlich")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(.separator))
            .fixedSize()
    }
}

struct TopicRows: View {
    let topics: [Node]
    /// Zu welcher Prüfung sie gehören; steht nur da, wo es nicht schon klar ist.
    var showsExam = false

    var body: some View {
        if !topics.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(topics) { TopicRow(node: $0, showsExam: showsExam) }
            }
        }
    }
}

/// Ein Themengebiet: abhaken, umbenennen, einer anderen Prüfung zuordnen.
private struct TopicRow: View {
    @Bindable var node: Node
    let showsExam: Bool

    @Environment(\.today) private var today
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { withAnimation(.snappy) { node.setDone(!node.isDone) } } label: {
                NodeCircle(status: node.status(today: today), color: node.channel?.course?.color ?? .exam, size: 17)
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .help(node.isDone ? "Als offen markieren" : "Kann ich")
            .accessibilityLabel("\(node.title) abhaken")
            TextField("Thema", text: Binding(get: { node.topic ?? "" }, set: { node.topic = $0.isEmpty ? nil : $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .strikethrough(node.isDone || node.isSkipped)
                .foregroundStyle(node.isDone || node.isSkipped ? .secondary : .primary)
            if showsExam, !node.subtitle.isEmpty {
                Text(node.subtitle).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            if node.semester?.planItem(for: node, on: today) != nil {
                PlannedMarker().alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            Button { delete() } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .opacity(isHovering ? 1 : 0)
                .help("Thema löschen")
        }
        .padding(.vertical, 1)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(node.isDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { node.setDone(!node.isDone) } }
            PlanMenuButton(node: node)
            SkipMenuButton(node: node)
            if let exams = node.channel?.course?.sortedExams, !exams.isEmpty {
                Picker("Gehört zu", selection: Binding(get: { node.liveExam }, set: { exam in withAnimation(.snappy) { node.exam = exam } })) {
                    Text("Keiner Prüfung").tag(Exam?.none)
                    ForEach(exams) { Text("\($0.kind.name) \(DayFormat.short($0.date))").tag(Optional($0)) }
                }
            }
            Divider()
            Button("Löschen", role: .destructive) { delete() }
        }
    }

    private func delete() { withAnimation(.snappy) { node.removeTopic() } }
}

/// Neues Themengebiet; eine eingefügte Liste ergibt eins je Zeile.
struct NewTopicField: View {
    let add: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle").foregroundStyle(.secondary)
            TextField("Themengebiet hinzufügen", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit(submit)
                .onChange(of: text) { if text.contains(where: \.isNewline) { submit() } }
                .help("Eine eingefügte Liste ergibt ein Thema je Zeile")
        }
    }

    private func submit() {
        let entered = text
        text = ""
        guard !Course.topicNames(in: entered).isEmpty else { return }
        withAnimation(.snappy) { add(entered) }
        isFocused = true
    }
}

/// Themengebiete ohne Prüfung auf der Seite des Fachs.
struct LooseTopics: View {
    let course: Course

    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: course.sortedExams.isEmpty ? "Themengebiete" : "Weitere Themengebiete", systemImage: "text.book.closed")
            TopicRows(topics: course.looseTopics)
            NewTopicField { course.addTopics($0, exam: nil, in: context) }
            if course.looseTopics.isEmpty {
                Text("Themen für eine Prüfung trägst du direkt bei ihr ein. Hier ist Platz für alles andere.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
