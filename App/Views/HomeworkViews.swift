import SemesterCore
import SwiftData
import SwiftUI

extension Color {
    static let homework = Color.teal
}

/// Seite „Hausaufgaben“: oben eintragen, darunter nach Tagen geordnet abhaken.
struct HomeworkView: View {
    let semester: Semester

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var showsDone = false

    /// Über ein Schuljahr kommen Hunderte zusammen; ältere stehen weiter auf der Seite des Fachs.
    private static let doneLimit = 40

    var body: some View {
        let all = semester.allHomework
        let groups = HomeworkGroup.groups(all.filter { !$0.isDone }, today: today)
        let done = all.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Hausaufgaben")
                        .font(.title.bold())
                    Spacer()
                    Button { presentSheet(.timetable(semester)) } label: {
                        Label("Stundenplan", systemImage: "tablecells")
                    }
                    .help("An welchen Tagen welches Fach dran ist. Daraus schlägt die App vor, bis wann etwas fertig sein muss.")
                    .disabled(semester.visibleCourses.isEmpty)
                }

                HomeworkEntry(semester: semester)
                    .tintedCard(.homework)

                if !semester.visibleCourses.isEmpty, semester.visibleCourses.allSatisfy(\.lessonWeekdays.isEmpty) {
                    HStack {
                        Label("Trag einmal deinen Stundenplan ein, dann steht „bis zur nächsten Stunde“ gleich richtig da.", systemImage: "lightbulb")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Eintragen …") { presentSheet(.timetable(semester)) }
                            .buttonStyle(.link)
                    }
                }

                if groups.isEmpty {
                    Label("Keine offenen Hausaufgaben", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title(today: today))
                            .font(.headline)
                            .foregroundStyle(group.isOverdue ? Color.red : Color.secondary)
                        ForEach(group.todos) { HomeworkRow(todo: $0, showsDate: group.isOverdue) }
                    }
                }

                if !done.isEmpty {
                    DisclosureGroup("Erledigt (\(done.count))", isExpanded: $showsDone) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(done.prefix(Self.doneLimit)) { HomeworkRow(todo: $0) }
                            if done.count > Self.doneLimit {
                                Text("Ältere stehen auf der Seite des Fachs.")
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
        .navigationTitle("Hausaufgaben")
    }
}

/// Hausaufgaben für denselben Tag; alles Überfällige zusammen.
struct HomeworkGroup: Identifiable {
    let day: Date?
    let isOverdue: Bool
    let todos: [TodoItem]

    var id: String { isOverdue ? "overdue" : day.map { BackupCodec.dayString($0) } ?? "none" }

    func title(today: Date) -> String {
        if isOverdue { return "Zu spät" }
        guard let day else { return "Ohne Termin" }
        let relative = DayFormat.relative(day, today: today)
        let days = Calendar.semester.dateComponents([.day], from: Calendar.semester.startOfDay(for: today), to: day).day ?? 0
        return days <= 1 ? "Für \(relative) · \(DayFormat.short(day))" : "Bis \(DayFormat.short(day)) · \(relative)"
    }

    static func groups(_ todos: [TodoItem], today: Date) -> [HomeworkGroup] {
        let overdue = todos.filter { $0.isOverdue(today: today) }
        let rest = todos.filter { !$0.isOverdue(today: today) }
        let days = Dictionary(grouping: rest) { $0.dueDate.map { Calendar.semester.startOfDay(for: $0) } }
        return (overdue.isEmpty ? [] : [HomeworkGroup(day: nil, isOverdue: true, todos: overdue)])
            + days.sorted { ($0.key ?? .distantFuture) < ($1.key ?? .distantFuture) }.map { HomeworkGroup(day: $0.key, isOverdue: false, todos: $0.value) }
    }
}

/// Fach, Aufgabe, bis wann: in einer Zeile eintragen, ↩ legt sie an.
struct HomeworkEntry: View {
    let semester: Semester
    /// Auf der Seite eines Fachs steht es fest.
    var fixedCourse: Course?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var chosenCourse: Course?
    @State private var text = ""
    /// Selbst gewählter Tag; sonst gilt der Vorschlag zum Fach.
    @State private var chosenDue: Date?
    @FocusState private var isFocused: Bool

    private var course: Course? { fixedCourse ?? (chosenCourse?.isPresent == true ? chosenCourse : nil) }
    private var due: Date { chosenDue ?? semester.suggestedDueDate(for: course, today: today) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if fixedCourse == nil {
                    Picker("Fach", selection: Binding(get: { chosenCourse }, set: { choose($0) })) {
                        Text("Ohne Fach").tag(Course?.none)
                        ForEach(semester.visibleCourses) { Text($0.name).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                TextField("Was ist auf?", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit(add)
                Button("Eintragen", action: add)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(DueSuggestion.all(for: course, in: semester, today: today)) { suggestion in
                    DueChip(suggestion: suggestion, isOn: Calendar.semester.isDate(due, inSameDayAs: suggestion.day)) { chosenDue = suggestion.day }
                }
                DatePicker("Bis", selection: Binding(get: { due }, set: { chosenDue = Calendar.semester.startOfDay(for: $0) }), displayedComponents: .date)
                    .labelsHidden()
                    .help("Bis wann?")
            }
        }
    }

    private func choose(_ course: Course?) {
        chosenCourse = course
        chosenDue = nil
        isFocused = true
    }

    private func add() {
        withAnimation(.snappy) {
            guard semester.addHomework(text, course: course, due: due, in: context) != nil else { return }
            text = ""
            chosenDue = nil
        }
        isFocused = true
    }
}

/// „nächste Stunde · Do 7.1.“
struct DueSuggestion: Identifiable {
    let title: String
    let day: Date

    var id: String { title }

    static func all(for course: Course?, in semester: Semester, today: Date) -> [DueSuggestion] {
        let lessons = course?.nextLessons(after: today) ?? []
        if let first = lessons.first {
            return [DueSuggestion(title: "nächste Stunde", day: first)] + lessons.dropFirst().map { DueSuggestion(title: "übernächste", day: $0) }
        }
        let next = semester.suggestedDueDate(for: nil, today: today)
        let week = Calendar.semester.date(byAdding: .day, value: 7, to: Calendar.semester.startOfDay(for: today))!
        return [DueSuggestion(title: "nächster Schultag", day: next)] + (next < week ? [DueSuggestion(title: "in einer Woche", day: week)] : [])
    }
}

private struct DueChip: View {
    let suggestion: DueSuggestion
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(suggestion.title) · \(DayFormat.short(suggestion.day))")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(isOn ? .primary : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.homework.opacity(isOn ? 0.35 : 0.1)))
                .overlay(Capsule().strokeBorder(Color.homework.opacity(isOn ? 0.9 : 0.3)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Eine Hausaufgabe: abhaken, und mit Klick auf den Text ändern.
struct HomeworkRow: View {
    let todo: TodoItem
    var showsCourse = true
    var showsDate = true

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { withAnimation(.snappy) { todo.setDone(!todo.isDone) } } label: {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isDone ? (todo.course?.color ?? .homework) : todo.isOverdue(today: today) ? Color.red : Color.secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .help(todo.isDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(todo.text) abhaken")
            Button { edit() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if showsCourse, let course = todo.course {
                        Text(course.displayShortName).fontWeight(.semibold).foregroundStyle(course.color).fixedSize()
                    }
                    Text(todo.text)
                        .strikethrough(todo.isDone)
                        .foregroundStyle(todo.isDone ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Bearbeiten")
            if todo.owningSemester?.planItem(for: todo, on: today) != nil {
                PlannedMarker()
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            if showsDate, let due = todo.dueDate {
                Text(DayFormat.short(due)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                if !todo.isDone {
                    Text(DayFormat.relative(due, today: today))
                        .fontWeight(todo.isUrgent(today: today) ? .semibold : .regular)
                        .foregroundStyle(todo.isUrgent(today: today) ? Color.red : Color.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 78, alignment: .trailing)
                        .fixedSize()
                }
            }
            Button { delete() } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .opacity(isHovering ? 1 : 0)
                .help("Löschen")
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(todo.isDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { todo.setDone(!todo.isDone) } }
            PlanMenuButton(todo: todo)
            Divider()
            Button("Bearbeiten …") { edit() }
            Button("Löschen", role: .destructive) { delete() }
        }
    }

    private func edit() { presentSheet(.editHomework(todo)) }
    private func delete() { withAnimation(.snappy) { todo.remove() } }
}

/// Kachel in der Übersicht: eintragen und das Nächste abhaken.
struct HomeworkCard: View {
    let semester: Semester
    let showAll: () -> Void

    static let maxRows = 6

    @Environment(\.today) private var today

    var body: some View {
        let open = semester.openHomework
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Hausaufgaben", systemImage: "book")
                    .font(.headline)
                    .foregroundStyle(Color.homework)
                Text(open.isEmpty ? "nichts offen" : "\(open.count) offen")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Alle", action: showAll)
                    .buttonStyle(.link)
            }
            ForEach(open.prefix(Self.maxRows)) { HomeworkRow(todo: $0) }
            if open.count > Self.maxRows {
                Button("+ \(open.count - Self.maxRows) weitere", action: showAll)
                    .buttonStyle(.link)
            }
            HomeworkEntry(semester: semester)
                .padding(.top, 2)
        }
        .tintedCard(.homework)
    }
}

/// Hausaufgaben auf der Seite eines Fachs.
struct CourseHomework: View {
    let course: Course

    @State private var showsDone = false

    var body: some View {
        let homework = course.homework
        let done = homework.filter(\.isDone).reversed()
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Hausaufgaben", systemImage: "book")
            ForEach(homework.filter { !$0.isDone }) { HomeworkRow(todo: $0, showsCourse: false) }
            if let semester = course.semester { HomeworkEntry(semester: semester, fixedCourse: course) }
            if !done.isEmpty {
                DisclosureGroup("Erledigt (\(done.count))", isExpanded: $showsDone) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(done)) { HomeworkRow(todo: $0, showsCourse: false) }
                    }
                    .padding(.top, 6)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}
