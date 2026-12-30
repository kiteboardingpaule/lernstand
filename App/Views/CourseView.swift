import SemesterCore
import SwiftData
import SwiftUI

struct CourseView: View {
    @Bindable var course: Course

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var showsPastExams = false

    var body: some View {
        let summary = course.summary(today: today)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header(summary)

                if showsHomework { CourseHomework(course: course) }

                // Klausuren vor den Kanälen, unter denen wiederum die Fristen vorn stehen.
                ForEach(shownExams) { exam in
                    if isSchool || !exam.liveTopics.isEmpty { ExamCard(exam: exam, showsCourse: false) } else { CourseExamBanner(exam: exam) }
                }
                let past = pastExams
                if !past.isEmpty {
                    DisclosureGroup("Vorbei (\(past.count))", isExpanded: $showsPastExams) {
                        VStack(spacing: 12) { ForEach(past) { ExamCard(exam: $0, showsCourse: false) } }
                            .padding(.top, 6)
                    }
                    .foregroundStyle(.secondary)
                }
                if isSchool || !course.sortedGrades.isEmpty { CourseGradeCard(course: course, showsName: false) }
                if isSchool || !course.looseTopics.isEmpty { LooseTopics(course: course) }

                if course.isHidden {
                    HStack(spacing: 10) {
                        Image(systemName: "eye.slash")
                        Text("Ausgeblendet: Das Fach zählt nicht für Übersicht, offen, Rückstand und Menüleiste.")
                        Spacer()
                        Button("Einblenden") { withAnimation(.snappy) { course.isHidden = false } }
                    }
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
                }

                if course.sortedChannels.isEmpty, !isSchool {
                    emptyChannels
                } else {
                    ForEach(course.displayChannels) { channel in
                        ChannelSection(channel: channel, color: course.color)
                    }
                    let hidden = course.hiddenChannels
                    if !hidden.isEmpty {
                        HiddenChannels(channels: hidden)
                    }
                }

                TodosAndNotes(notes: $course.notes) {
                    TodoListView(todos: course.plainTodos) { text in
                        let todo = TodoItem(text: text, sortOrder: (course.sortedTodos.last?.sortOrder ?? -1) + 1)
                        context.insert(todo)
                        todo.course = course
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(course.name)
    }

    private var isSchool: Bool { course.semester?.mode == .school }
    /// An der Uni nur, solange noch welche aus der Schul-Ansicht da sind.
    private var showsHomework: Bool { isSchool || !course.homework.isEmpty }

    /// In der Schule kommen übers Jahr viele zusammen, Vergangenes steht deshalb zugeklappt darunter.
    private var pastExams: [Exam] {
        isSchool ? course.sortedExams.filter { $0.date < Calendar.semester.startOfDay(for: today) }.reversed() : []
    }

    private var shownExams: [Exam] {
        isSchool ? course.sortedExams.filter { $0.date >= Calendar.semester.startOfDay(for: today) } : course.sortedExams
    }

    private func header(_ summary: ProgressSummary) -> some View {
        HStack(spacing: 16) {
            if isSchool, summary.total == 0 {
                Circle().fill(course.color).frame(width: 20, height: 20)
            } else {
                PercentRing(summary: summary, color: course.color, size: 56)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(course.name)
                    .font(.title.bold())
                HStack(spacing: 6) {
                    if !isSchool || summary.total > 0 {
                        Text("\(summary.done) von \(summary.total) erledigt")
                        if summary.open > 0 { Text("·") }
                    }
                    if summary.open > 0 {
                        Text("\(summary.open) offen").foregroundStyle(.red)
                    }
                    if course.ects > 0 {
                        Text("·")
                        Text("\(course.ects) ECTS")
                    }
                    if isSchool, !course.lessonWeekdays.isEmpty {
                        if summary.total > 0 || summary.open > 0 { Text("·") }
                        Text("Unterricht " + DayFormat.weekdays(course.lessonWeekdays))
                    }
                }
                .foregroundStyle(.secondary)
            }
            Spacer()
            if isSchool, let semester = course.semester {
                Button { presentSheet(.newExam(semester, course)) } label: {
                    Label("Prüfung", systemImage: "plus")
                }
            } else {
                Button { presentSheet(.newChannel(course)) } label: {
                    Label("Kanal", systemImage: "plus")
                }
            }
            Button { presentSheet(.editCourse(course)) } label: {
                Label("Bearbeiten", systemImage: "pencil")
            }
            .labelStyle(.iconOnly)
            .help("Fach bearbeiten")
        }
    }

    private var emptyChannels: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Noch keine Kanäle")
                .font(.headline)
            Text("Leg z. B. „VL“ (Di, wöchentlich) oder „ZÜ“ (Do, 14-tägig) an. Die Termine erzeugt die App aus dem Semesterzeitraum.")
                .foregroundStyle(.secondary)
            Button("Kanal hinzufügen …") { presentSheet(.newChannel(course)) }
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }
}

struct ChannelSection: View {
    let channel: Channel
    let color: Color

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var confirmDelete = false

    var body: some View {
        let nodes = channel.sortedNodes
        let summary = channel.summary(today: today)
        let entries = channel.chainEntries
        let outOfOrder = channel.outOfOrderNodes
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.snappy) { channel.isCollapsed.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(channel.isCollapsed ? 0 : 90))
                        Text(channel.name)
                            .font(.headline)
                        Text(channel.scheduleDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(channel.isCollapsed ? "Ausklappen" : "Einklappen")

                Spacer()
                if channel.isCollapsed {
                    ProgressView(value: summary.fraction)
                        .tint(color)
                        .frame(width: 80)
                }
                Text("\(summary.done)/\(summary.total)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if summary.open > 0 {
                    OverdueBadge(count: summary.open)
                }
                Menu {
                    Button("Bearbeiten …") { presentSheet(.editChannel(channel)) }
                    Button("Themen importieren …") { presentSheet(.importTopics(channel)) }
                    Button("Alles bis heute abhaken") {
                        withAnimation(.snappy) { channel.markDoneUntilToday(today) }
                    }
                    .disabled(summary.overdue == 0 && !nodes.contains { [.today, .available].contains($0.status(today: today)) })
                    Divider()
                    Button("Nur diesen Kanal zeigen") {
                        withAnimation(.snappy) { channel.course?.showOnly(channel) }
                    }
                    Button("Alle Kanäle ausklappen") {
                        withAnimation(.snappy) { channel.course?.sortedChannels.forEach { $0.isCollapsed = false } }
                    }
                    Divider()
                    Button("Ausblenden (zählt nicht mehr mit)") {
                        withAnimation(.snappy) { channel.isHidden = true }
                    }
                    Button("Löschen …", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if !channel.isCollapsed {
                if nodes.isEmpty {
                    HStack(spacing: 12) {
                        AddNodeButton(channel: channel)
                        Text("Keine Termine. Mit + einen eintragen oder im Menü „Bearbeiten“ einen Regeltermin oder eine Anzahl festlegen.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    FlowLayout(spacing: 0, lineSpacing: 14) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { offset, entry in
                            let isFirst = offset == 0
                            let isLast = offset == entries.count - 1
                            switch entry {
                            case .node(let node):
                                NodeView(node: node, color: color, isFirst: isFirst, isLast: isLast,
                                         isOutOfOrder: outOfOrder.contains(node.persistentModelID))
                            case .cancelled(let date):
                                CancelledSlotView(date: date, isFirst: isFirst, isLast: isLast) {
                                    withAnimation(.snappy) { channel.restore(cancelledDate: date, in: context) }
                                }
                            }
                        }
                        AddNodeButton(channel: channel)
                    }
                }
            }
        }
        .confirmationDialog("Kanal „\(channel.name)“ löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { withAnimation(.snappy) { channel.remove() } }
        } message: {
            Text("Alle Häkchen, Themen und Notizen dieses Kanals gehen verloren. Bis zum Beenden der App holt ⌘Z sie zurück.")
        }
    }
}

/// Ausgeblendete Kanäle: eine Zeile je Kanal, ohne Kette. Sie zählen nirgends mit.
private struct HiddenChannels: View {
    let channels: [Channel]

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Ausgeblendet", systemImage: "eye.slash")
            Text("Zählt nicht für Fortschritt, offen und Rückstand.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(channels) { channel in
                let summary = channel.summary(today: today)
                HStack(spacing: 8) {
                    Text(channel.name)
                        .fontWeight(.medium)
                    Text(channel.scheduleDescription)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(summary.done)/\(summary.total)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Einblenden") {
                        withAnimation(.snappy) { channel.isHidden = false }
                    }
                }
                .contextMenu {
                    Button("Einblenden") { withAnimation(.snappy) { channel.isHidden = false } }
                    Button("Bearbeiten …") { presentSheet(.editChannel(channel)) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }
}

/// Klausur des Fachs ganz oben auf der Fachseite.
private struct CourseExamBanner: View {
    let exam: Exam

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(exam.kind.name, systemImage: exam.kind.systemImage)
                .fontWeight(.semibold)
                .foregroundStyle(Color.exam)
            Text(DayFormat.long(exam.date))
                .monospacedDigit()
            Text(DayFormat.relative(exam.date, today: today))
                .foregroundStyle(.secondary)
            if exam.isTentative {
                Text("voraussichtlich")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(.separator))
            }
            if !exam.note.isEmpty {
                Text(MarkdownInline.attributed(exam.note))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Bearbeiten …") { presentSheet(.editExam(exam)) }
                .buttonStyle(.link)
        }
        .tintedCard(.exam)
    }
}

/// Letztes Glied der Kette: schnell einen weiteren Termin (oder Eintrag) anlegen.
struct AddNodeButton: View {
    let channel: Channel

    @State private var isAdding = false

    var body: some View {
        VStack(spacing: 4) {
            Button { isAdding = true } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 24, height: 24)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(channel.kind == .unscheduled ? "Weiteren Eintrag anhängen" : "Neuen Termin eintragen")
            Text(channel.kind == .deadlines ? "Frist" : channel.kind == .unscheduled ? "Eintrag" : "Termin")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(height: 40, alignment: .top)
        }
        .frame(width: NodeView.width)
        .popover(isPresented: $isAdding, arrowEdge: .bottom) {
            AddNodeForm(channel: channel)
        }
    }
}

private struct AddNodeForm: View {
    let channel: Channel

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var topic = ""

    init(channel: Channel) {
        self.channel = channel
        _date = State(initialValue: channel.suggestedNewDate)
    }

    private var hasDate: Bool { channel.kind != .unscheduled }

    /// Welche Nummer der neue Termin bekommt; spätere rücken eins weiter.
    private var newIndex: Int {
        guard hasDate else { return channel.sortedNodes.count + 1 }
        let day = Calendar.semester.startOfDay(for: date)
        return channel.sortedNodes.filter { ($0.date ?? .distantFuture) < day }.count + 1
    }

    var body: some View {
        Form {
            Section {
                if hasDate {
                    DatePicker(channel.kind == .deadlines ? "Frist" : "Datum", selection: $date, displayedComponents: .date)
                }
                TextField("Thema", text: $topic, prompt: Text("optional"))
            } header: {
                Text("Neu: \(channel.name) \(newIndex)")
                    .font(.headline)
            } footer: {
                if hasDate && newIndex <= channel.sortedNodes.count {
                    Text("Die Termine danach rücken eine Nummer weiter. Ihr Datum, Thema und Haken bleiben.")
                } else if channel.kind == .regular {
                    Text("Zusatztermin außerhalb des Rhythmus. Fällt er aus, verschwindet er wieder.")
                }
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Hinzufügen") {
                    withAnimation(.snappy) { _ = channel.addNode(on: hasDate ? date : nil, topic: topic, in: context) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }
}
