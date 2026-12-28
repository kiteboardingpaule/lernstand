import SwiftData
import SwiftUI

struct TodoListView: View {
    let todos: [TodoItem]
    let onAdd: (String) -> Void

    @State private var showDone = false

    var body: some View {
        let open = todos.filter { !$0.isDone }
        let done = todos.filter(\.isDone)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(open) { TodoRow(todo: $0) }
            NewTodoField(onAdd: onAdd)
            if !done.isEmpty {
                DisclosureGroup("Erledigt (\(done.count))", isExpanded: $showDone) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(done) { TodoRow(todo: $0) }
                    }
                    .padding(.top, 4)
                }
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
        }
    }
}

private struct NewTodoField: View {
    let onAdd: (String) -> Void

    @State private var newText = ""
    @FocusState private var isAdding: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle")
                .foregroundStyle(.secondary)
            TextField("Neues Todo", text: $newText)
                .textFieldStyle(.plain)
                .focused($isAdding)
                .onSubmit(add)
        }
        .padding(.vertical, 2)
    }

    private func add() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onAdd(text)
        newText = ""
        isAdding = true
    }
}

/// Alle Todos des Semesters: erst die allgemeinen, dann Fach für Fach wie in der Seitenleiste. Erledigtes steht gesammelt darunter.
struct AllTodosView: View {
    let semester: Semester
    let openCourse: (Course) -> Void

    @Environment(\.modelContext) private var context
    @State private var showDone = false

    var body: some View {
        let groups = semester.todoGroups
        let done = groups.filter { !$0.done.isEmpty }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups.filter { $0.course == nil || !$0.open.isEmpty }) { group in
                VStack(alignment: .leading, spacing: 6) {
                    header(group)
                    ForEach(group.open) { TodoRow(todo: $0) }
                    // Neues kommt zu den allgemeinen; für ein Fach auf dessen Seite.
                    if group.course == nil { NewTodoField { semester.addGeneralTodo($0, in: context) } }
                }
            }
            if !done.isEmpty {
                DisclosureGroup("Erledigt (\(done.reduce(0) { $0 + $1.done.count }))", isExpanded: $showDone) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(done) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                header(group)
                                ForEach(group.done) { TodoRow(todo: $0) }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func header(_ group: TodoGroup) -> some View {
        if let course = group.course {
            Button { openCourse(course) } label: {
                HStack(spacing: 6) {
                    Circle().fill(course.color).frame(width: 8, height: 8)
                    Text(group.name).font(.callout.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zum Fach")
        } else {
            HStack(spacing: 6) {
                Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                Text(group.name).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TodoRow: View {
    @Bindable var todo: TodoItem

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                withAnimation(.snappy) { todo.setDone(!todo.isDone) }
            } label: {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isDone ? Color.accentColor : Color.secondary)
                    .font(.body)
            }
            .buttonStyle(.plain)
            .help(todo.isDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(todo.text) abhaken")

            // Lange Todos brechen um, statt abgeschnitten zu werden.
            TextField("Todo", text: $todo.text, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .strikethrough(todo.isDone)
                .foregroundStyle(todo.isDone ? .secondary : .primary)

            if todo.owningSemester?.planItem(for: todo, on: today) != nil {
                PlannedMarker()
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }

            Button { delete() } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0)
            .help("Löschen")
        }
        .padding(.vertical, 2)
        .onHover { isHovering = $0 }
        .contextMenu {
            PlanMenuButton(todo: todo)
            Divider()
            Button("Löschen", role: .destructive) { delete() }
        }
    }

    private func delete() {
        withAnimation(.snappy) { todo.remove() }
    }
}

/// Todos links, Freitext rechts; bei schmalem Fenster untereinander.
struct TodosAndNotes<Todos: View>: View {
    @Binding var notes: String
    var notesMinHeight: CGFloat = 120
    @ViewBuilder let todos: Todos

    var body: some View {
        // Feste Wunschbreite: Sonst entscheidet das längste Todo, ob die Notizen daneben passen.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 28) {
                todoColumn.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .topLeading)
                NotesEditor(text: $notes, minHeight: notesMinHeight).frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 24) {
                todoColumn
                NotesEditor(text: $notes, minHeight: notesMinHeight)
            }
        }
    }

    private var todoColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Todos", systemImage: "checklist")
            todos
        }
    }
}

/// Notizfeld: zeigt Markdown formatiert an; „Bearbeiten“ oder Doppelklick öffnet den Text.
struct NotesEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 120

    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    private var showsEditor: Bool { isEditing || text.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "Notizen", systemImage: "note.text")
                Spacer()
                if !text.isEmpty {
                    Button(isEditing ? "Fertig" : "Bearbeiten") {
                        isEditing.toggle()
                        isFocused = isEditing
                    }
                    .buttonStyle(.link)
                    .help("Markdown: # Überschrift, **fett**, *kursiv*, - Liste, - [ ] Aufgabe, `Code`, Links")
                }
            }
            Group {
                if showsEditor {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .focused($isFocused)
                        .padding(8)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("Freitext mit Markdown, z. B. **fett**, - Liste, - [ ] Aufgabe …")
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .allowsHitTesting(false)
                            }
                        }
                } else {
                    MarkdownView(text: $text)
                        .padding(12)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            isEditing = true
                            isFocused = true
                        }
                }
            }
            // Beim Schreiben etwas mehr Platz, sonst scrollt man schon nach wenigen Zeilen.
            .frame(minHeight: isEditing ? max(minHeight, 200) : minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        }
        // Beim Klick ins leere Feld bleibt der Editor offen, auch wenn schon Text drinsteht.
        .onChange(of: isFocused) { _, focused in
            if focused { isEditing = true } else { isEditing = false }
        }
    }
}

/// Seite „Todos“ mit den allgemeinen Notizen.
struct GeneralTodosView: View {
    @Bindable var semester: Semester
    @Binding var selection: SidebarItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Todos")
                    .font(.title.bold())
                Text("Alles auf einen Blick: Allgemeines wie Anmeldungen und Teams, dann die Todos deiner Fächer.")
                    .foregroundStyle(.secondary)
                TodosAndNotes(notes: $semester.generalNotes) {
                    AllTodosView(semester: semester) { selection = .course($0) }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Todos")
    }
}
