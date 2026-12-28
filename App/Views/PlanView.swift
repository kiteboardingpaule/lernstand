import SemesterCore
import SwiftData
import SwiftUI

extension Color {
    /// Farbe des Tagesplans überall in der App.
    static let plan = Color.orange
}

/// Seite „Tagesplan“: was heute drankommt, in eigener Reihenfolge, mit Fortschritt, Liegengebliebenem und Vorschlägen.
struct DayPlanView: View {
    let semester: Semester
    @Binding var selection: SidebarItem?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var newText = ""
    @State private var collapsedGroups: Set<String> = ["Freigeschaltet", "Als Nächstes (ohne Termin)", "Todos"]
    @FocusState private var isAdding: Bool

    var body: some View {
        let items = semester.plan(on: today)
        let leftovers = semester.leftoverPlanItems(today: today)
        let groups = semester.planSuggestions(today: today)
        VStack(spacing: 0) {
            PlanHeader(semester: semester)
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 12)
            List {
                Section {
                    if items.isEmpty {
                        Text("Noch nichts geplant. Übernimm unten Vorschläge oder trag eine eigene Aufgabe ein.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items) { item in
                        PlanRow(item: item) { selection = .course($0) }
                    }
                    .onMove { semester.movePlan(on: today, fromOffsets: $0, toOffset: $1) }
                    addField
                } header: {
                    Text("Heute, \(DayFormat.full(today))")
                } footer: {
                    if items.count > 1 {
                        ListFootnote("Reihenfolge per Ziehen ändern oder per Rechtsklick nach oben und unten schieben.")
                    }
                }

                if !leftovers.isEmpty {
                    Section {
                        ForEach(leftovers) { LeftoverRow(item: $0) }
                    } header: {
                        HStack {
                            Text("Liegen geblieben")
                            Spacer()
                            Button("Alle auf heute") {
                                withAnimation(.snappy) {
                                    for item in leftovers { semester.carryOver(item, to: today, in: context) }
                                }
                            }
                            .buttonStyle(.link)
                            Button("Alle verwerfen") {
                                withAnimation(.snappy) {
                                    for item in leftovers { semester.dismissLeftover(item, today: today) }
                                }
                            }
                            .buttonStyle(.link)
                        }
                    }
                }

                Section("Vorschläge") {
                    if groups.isEmpty {
                        Text("Nichts Offenes mehr.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(groups) { group in
                        DisclosureGroup(isExpanded: expansion(for: group.title)) {
                            SuggestionRows(semester: semester, group: group, day: today)
                        } label: {
                            Label("\(group.title) (\(group.candidates.count))", systemImage: group.systemImage)
                                .fontWeight(.medium)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .navigationTitle("Tagesplan")
    }

    private var addField: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
            TextField("Eigene Aufgabe für heute", text: $newText)
                .textFieldStyle(.plain)
                .focused($isAdding)
                .onSubmit(addText)
        }
        .padding(.vertical, 2)
    }

    private func addText() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(.snappy) { _ = semester.addToPlan(text: text, on: today, in: context) }
        newText = ""
        isAdding = true
    }

    private func expansion(for title: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedGroups.contains(title) },
            set: { expanded in
                if expanded { collapsedGroups.remove(title) } else { collapsedGroups.insert(title) }
            }
        )
    }
}

/// Ring mit der Quote von heute, Zahlen und der Verlauf der letzten 7 Tage.
private struct PlanHeader: View {
    let semester: Semester

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        let progress = semester.planProgress(on: today)
        let checkedOff = semester.checkedOffCount(on: today)
        let history = semester.planHistory(days: 7, today: today)
        let week = history.reduce(DayPlanProgress()) { DayPlanProgress(done: $0.done + $1.plan.done, total: $0.total + $1.plan.total) }
        // Wird es enger, fällt erst die Wochenquote im Text weg (die Säulen zeigen sie), dann der Verlauf.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                ring(progress)
                texts(progress, checkedOff: checkedOff, week: week).fixedSize()
                Spacer(minLength: 12)
                PlanHistoryView(records: history)
                focusButton
            }
            HStack(spacing: 20) {
                ring(progress)
                texts(progress, checkedOff: checkedOff, week: DayPlanProgress()).fixedSize()
                Spacer(minLength: 12)
                PlanHistoryView(records: history)
                    .help("7 Tage: \(week.done) von \(week.total) geschafft (\(week.percent) %)")
                focusButton
            }
            HStack(spacing: 16) {
                ring(progress)
                texts(progress, checkedOff: checkedOff, week: week)
                Spacer(minLength: 8)
                focusButton
            }
        }
    }

    private func ring(_ progress: DayPlanProgress) -> some View {
        ZStack {
            ProgressRing(fraction: progress.fraction, color: .plan, lineWidth: 6)
            Text("\(progress.done)/\(progress.total)")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 60, height: 60)
    }

    private func texts(_ progress: DayPlanProgress, checkedOff: Int, week: DayPlanProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tagesplan")
                .font(.title.bold())
            Text(progress.total == 0
                 ? "Heute noch nichts geplant"
                 : progress.remaining == 0 ? "Alles Geplante erledigt" : "\(progress.done) von \(progress.total) erledigt, \(progress.remaining) offen")
                .foregroundStyle(.secondary)
            Text("Heute \(checkedOff) abgehakt"
                 + (week.total > 0 ? " · 7 Tage: \(week.done) von \(week.total) geschafft (\(week.percent) %)" : ""))
                .foregroundStyle(.secondary)
                .help("Abgehakt zählt alles von heute, geplant oder nicht. Die 7 Tage zeigen, wie viel vom Geplanten am geplanten Tag oder früher erledigt war.")
        }
    }

    private var focusButton: some View {
        Button {
            presentSheet(.focus(semester, Calendar.semester.startOfDay(for: today)))
        } label: {
            Label("Fokus", systemImage: "scope")
        }
        .controlSize(.large)
        .fixedSize()
        .disabled(semester.focusItems(on: today).isEmpty)
        .help("Vorgenommenes und Termine von heute nacheinander abarbeiten, ohne Rückstand")
    }
}

/// Sieben kleine Säulen: Höhe = geplant, gefüllt = erledigt.
struct PlanHistoryView: View {
    let records: [DayRecord]

    @Environment(\.today) private var today

    static let height: CGFloat = 46

    var body: some View {
        let maxPlanned = max(records.map(\.plan.total).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(records) { record in
                let isToday = Calendar.semester.isDate(record.day, inSameDayAs: today)
                VStack(spacing: 3) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.secondary.opacity(0.12))
                            .frame(height: Self.height)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.plan.opacity(0.25))
                            .frame(height: Self.height * CGFloat(record.plan.total) / CGFloat(maxPlanned))
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.plan)
                            .frame(height: Self.height * CGFloat(record.plan.done) / CGFloat(maxPlanned))
                    }
                    .frame(width: 16)
                    Text(String(DayFormat.short(record.day).prefix(2)))
                        .fixedSize()
                        .font(.caption2.weight(isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? .primary : .secondary)
                }
                .help("\(DayFormat.short(record.day)): \(record.plan.done) von \(record.plan.total) geplant erledigt · \(record.checkedOff) abgehakt")
            }
        }
    }
}

/// Ein Eintrag im Tagesplan: abhaken, Fach und Titel, Hinweis wie „Frist morgen“.
struct PlanRow: View {
    @Bindable var item: PlanItem
    var isCompact = false
    /// Für das schmale Fenster an der Menüleiste.
    var isNarrow = false
    var openCourse: ((Course) -> Void)?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today

    var body: some View {
        HStack(spacing: isNarrow ? 8 : 10) {
            Button {
                withAnimation(.snappy) { item.toggle() }
            } label: {
                checkbox
            }
            .buttonStyle(.plain)
            .help(item.isLinkedDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(item.title) abhaken")

            label
            Spacer(minLength: 8)
            if let time = item.studyTime {
                Text(time.start.string)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Color.plan)
                    .fixedSize()
                    .help("Eigene Uhrzeit, \(DayFormat.duration(minutes: time.minutes))")
            } else if let time = item.semester?.blockTime(of: item, today: today) {
                Text(time.start.string)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("Im Lernblock, \(DayFormat.duration(minutes: time.minutes))")
            }
            if item.isAuto, !isNarrow {
                Image(systemName: "flag.checkered")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Vom Aufholplan verteilt")
            }
            if let hint = item.hint(today: today) {
                Text(hint.text)
                    .font(.callout)
                    .fontWeight(hint.isUrgent ? .semibold : .regular)
                    .foregroundStyle(hint.isUrgent ? Color.red : Color.secondary)
                    .fixedSize()
            }
            if !isCompact {
                Button { remove() } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Aus dem Tagesplan nehmen")
                .accessibilityLabel("\(item.title) aus dem Plan nehmen")
            }
        }
        .padding(.vertical, isCompact ? 0 : 3)
        .contextMenu {
            Button(item.isLinkedDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { item.toggle() } }
            Divider()
            Button("Ganz nach oben") { move(by: nil) }
            Button("Nach oben") { move(by: -1) }
            Button("Nach unten") { move(by: 1) }
            if let course = item.course, let openCourse {
                Divider()
                Button("Zu „\(course.name)“") { openCourse(course) }
            }
            Divider()
            Button("Aus dem Tagesplan nehmen") { remove() }
        }
    }

    @ViewBuilder
    private var checkbox: some View {
        if let node = item.node {
            NodeCircle(status: node.status(today: today), color: item.course?.color ?? .accentColor, size: isNarrow ? 16 : 18, isDeadline: node.isDeadline)
        } else {
            Image(systemName: item.isLinkedDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: isNarrow ? 15 : 17))
                .foregroundStyle(item.isLinkedDone ? (item.course?.color ?? Color.plan) : Color.secondary)
                .frame(width: isNarrow ? 16 : 18, height: isNarrow ? 16 : 18)
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if let course = item.course {
                Text(course.displayShortName)
                    .fontWeight(.semibold)
                    .foregroundStyle(course.color)
                    .fixedSize()
            } else if item.todo != nil {
                Text("Allgemein")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
            }
            if item.isFreeText, !isCompact {
                TextField("Aufgabe", text: $item.text)
                    .textFieldStyle(.plain)
            } else {
                Text(item.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
            if let detail = item.detail {
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .strikethrough(item.isLinkedDone)
        .opacity(item.isLinkedDone ? 0.6 : 1)
    }

    private func move(by offset: Int?) {
        withAnimation(.snappy) { item.semester?.movePlanItem(item, by: offset) }
    }

    private func remove() {
        withAnimation(.snappy) { item.semester?.removeFromPlan(item) }
    }
}

/// Von einem früheren Tag übrig: auf heute übernehmen oder verwerfen.
private struct LeftoverRow: View {
    let item: PlanItem

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            if let course = item.course {
                Text(course.displayShortName)
                    .fontWeight(.semibold)
                    .foregroundStyle(course.color)
            }
            Text(item.title)
                .fontWeight(.medium)
                .lineLimit(1)
            if let detail = item.detail {
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("geplant " + DayFormat.relative(item.day, today: today))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            Button("Auf heute") {
                withAnimation(.snappy) { item.semester?.carryOver(item, to: today, in: context) }
            }
            .controlSize(.small)
            Button {
                withAnimation(.snappy) { item.semester?.dismissLeftover(item, today: today) }
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Verwerfen: nicht mehr anbieten")
        }
    }
}

/// Vorschlag zum Einplanen; Klick nimmt ihn ans Ende des Plans.
struct SuggestionRow: View {
    let candidate: PlanCandidate
    /// Schon für einen anderen Tag vorgenommen.
    var plannedOn: Date?
    let add: () -> Void

    @Environment(\.today) private var today

    var body: some View {
        Button(action: add) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.plan)
                switch candidate {
                case .node(let course, let node):
                    NodeCircle(status: node.status(today: today), color: course.color, size: 14, isDeadline: node.isDeadline)
                    Text(course.displayShortName)
                        .fontWeight(.semibold)
                        .foregroundStyle(course.color)
                    Text(node.title)
                        .fontWeight(.medium)
                    Text(node.subtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    plannedHint
                    if let date = node.date {
                        Text(DayFormat.relative(date, today: today))
                            .font(.callout)
                            .foregroundStyle(node.status(today: today) == .overdue ? Color.red : Color.secondary)
                            .fixedSize()
                    }
                case .todo(let todo):
                    Image(systemName: "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text(todo.course?.displayShortName ?? "Allgemein")
                        .fontWeight(.semibold)
                        .foregroundStyle(todo.course?.color ?? Color.accentColor)
                    Text(todo.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    plannedHint
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(plannedOn.map { "Schon für \(DayFormat.short($0)) vorgenommen; Klick nimmt es zusätzlich hier auf" } ?? "Vornehmen")
    }

    @ViewBuilder
    private var plannedHint: some View {
        if let plannedOn {
            Text("vorgenommen " + DayFormat.short(plannedOn))
                .font(.callout)
                .foregroundStyle(Color.plan)
                .fixedSize()
        }
    }
}

/// Kachel in der Übersicht: der Plan von heute zum Abhaken, ohne Umsortieren.
struct TodayPlanCard: View {
    let semester: Semester
    let showAll: () -> Void

    static let maxRows = 8

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        let items = semester.plan(on: today)
        let progress = semester.planProgress(on: today)
        let leftovers = semester.leftoverPlanItems(today: today).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Tagesplan", systemImage: "list.bullet.clipboard")
                    .font(.headline)
                    .foregroundStyle(Color.plan)
                Text(items.isEmpty ? "noch nichts geplant" : "\(progress.done) von \(progress.total) erledigt")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if !semester.focusItems(on: today).isEmpty {
                    Button("Fokus") { presentSheet(.focus(semester, Calendar.semester.startOfDay(for: today))) }
                        .buttonStyle(.link)
                        .help("Vorgenommenes und Termine von heute nacheinander abarbeiten")
                }
                Button(items.isEmpty ? "Tag planen" : "Planen und sortieren", action: showAll)
                    .buttonStyle(.link)
            }
            if items.isEmpty {
                Text("Leg fest, was du heute abarbeitest: Termine, Fristen, Todos oder eigene Aufgaben, in deiner Reihenfolge.")
                    .foregroundStyle(.secondary)
            } else {
                PlanBar(fraction: progress.fraction)
                ForEach(items.prefix(Self.maxRows)) { PlanRow(item: $0, isCompact: true) }
                if items.count > Self.maxRows {
                    Button("+ \(items.count - Self.maxRows) weitere", action: showAll)
                        .buttonStyle(.link)
                }
            }
            if leftovers > 0 {
                Button(counted(leftovers, "Eintrag", "Einträge") + " von früher liegen geblieben", action: showAll)
                    .buttonStyle(.link)
            }
        }
        .tintedCard(.plan)
    }
}

/// Menüpunkte zum Planen für heute und morgen, für einen Node oder ein Todo.
struct PlanMenuButton: View {
    var node: Node?
    var todo: TodoItem?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today

    var body: some View {
        if let semester = node?.semester ?? todo?.owningSemester {
            let start = Calendar.semester.startOfDay(for: today)
            button(semester, day: start, add: "Für heute planen", remove: "Aus dem Tagesplan nehmen")
            if let tomorrow = Calendar.semester.date(byAdding: .day, value: 1, to: start) {
                button(semester, day: tomorrow, add: "Für morgen planen", remove: "Aus dem Plan für morgen nehmen")
            }
        }
    }

    @ViewBuilder
    private func button(_ semester: Semester, day: Date, add: String, remove: String) -> some View {
        let existing = node.flatMap { semester.planItem(for: $0, on: day) } ?? todo.flatMap { semester.planItem(for: $0, on: day) }
        if let existing {
            Button(remove) {
                withAnimation(.snappy) { semester.removeFromPlan(existing) }
            }
        } else if !(node?.isDone ?? todo?.isDone ?? true) {
            Button(add) {
                withAnimation(.snappy) { _ = semester.addToPlan(node: node, todo: todo, on: day, in: context) }
            }
        }
    }
}

/// Vorschläge einer Gruppe zum Einplanen für `day`; lange Gruppen sind erst einmal gekürzt.
struct SuggestionRows: View {
    let semester: Semester
    let group: PlanSuggestionGroup
    let day: Date

    static let limit = 8

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var showsAll = false

    var body: some View {
        ForEach(showsAll ? group.candidates : Array(group.candidates.prefix(Self.limit)), id: \.listID) { candidate in
            SuggestionRow(candidate: candidate,
                          plannedOn: semester.plannedDay(for: candidate, from: today, excluding: day)) {
                withAnimation(.snappy) { semester.add(candidate, on: day, in: context) }
            }
            // Auf einen Tag im Monat ziehen.
            .onDrag { PlanDrag.begin(.candidate(candidate), title: candidate.fullName) }
        }
        if group.candidates.count > Self.limit {
            Button(showsAll ? "Weniger zeigen" : "Alle \(group.candidates.count) zeigen") {
                withAnimation(.snappy) { showsAll.toggle() }
            }
            .buttonStyle(.link)
        }
    }
}

/// Erklärung unter einem Listenabschnitt: normal gesetzt und umbrechend, nicht fett wie die Überschriften.
struct ListFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout.weight(.regular))
            .foregroundStyle(.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Kleiner Punkt an Nodes und Todos, die heute im Tagesplan stehen.
struct PlannedMarker: View {
    var body: some View {
        Circle()
            .fill(Color.plan)
            .frame(width: 7, height: 7)
            .help("Im Tagesplan für heute")
    }
}

/// Schmaler Balken in der Farbe des Tagesplans (ProgressView bleibt im inaktiven Fenster grau).
struct PlanBar: View {
    var fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.plan.opacity(0.18))
                Capsule()
                    .fill(Color.plan)
                    .frame(width: geometry.size.width * max(0, min(1, fraction)))
            }
        }
        .frame(height: 6)
        .animation(.snappy, value: fraction)
    }
}
