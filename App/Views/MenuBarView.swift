import AppKit
import SemesterCore
import SwiftData
import SwiftUI

/// Symbol in der Menüleiste mit der Zahl „offen“: Rückstand plus noch laufende Fristen.
struct MenuBarLabel: View {
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]

    // Kein TimelineView hier: Das Symbol wird als Bild gerendert, und eine Zeitleiste
    // stößt dabei endlos neue Updates an. Die Zahl folgt den Datenänderungen und dem Tageswechsel.
    var body: some View {
        let semester = semesters.first(where: \.isActive) ?? semesters.first
        let open = semester?.summary(today: DayClock.shared.today).open ?? 0
        HStack(spacing: 3) {
            Image(systemName: open > 0 ? "graduationcap.fill" : "graduationcap")
            if open > 0 {
                Text("\(open)")
            }
        }
    }
}

/// Inhalt beim Klick auf das Symbol: Hausaufgaben, Klausuren und Fristen ganz oben, dann Tagesplan und Heute, direkt abhakbar.
/// Der Rückstand erscheint nur, wenn im Tagesplan nichts mehr offen ist.
struct MenuBarContent: View {
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]
    @Environment(\.openWindow) private var openWindow
    @Environment(\.modelContext) private var context
    @AppStorage(AppSettings.menuBarCollapsedKey) private var collapsed = ""

    @State private var kept: [PersistentIdentifier: MenuBarSection.Kind] = [:]
    @State private var isPlanningBacklog = false
    @State private var expanded: Set<MenuBarSection.Kind> = []

    static let width: CGFloat = 390

    /// Für die Tests; sonst gilt die aktuelle Zeit.
    var fixedToday: Date?
    /// Für die Tests: Knöpfe der Zeilen auch ohne Mauszeiger.
    var alwaysShowsActions = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { timeline in
            let today = fixedToday ?? timeline.date
            content(today: today)
                .environment(\.today, today)
                .environment(\.studyMode, (semesters.first(where: \.isActive) ?? semesters.first)?.mode ?? .university)
        }
        .frame(width: Self.width)
        // Beim Auf- und Zuklappen wechselt das aktive Fenster: Dann verschwindet, was abgehakt ist.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            kept = [:]
            isPlanningBacklog = false
            expanded = []
        }
    }

    @ViewBuilder
    private func content(today: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let semester = semesters.first(where: \.isActive) ?? semesters.first {
                header(semester, today: today)
                Divider()
                CappedHeight(maxHeight: Self.maxListHeight) {
                    ScrollView {
                        list(semester, today: today)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                Text("Noch nichts angelegt.")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
            Divider()
            HStack {
                Button("Lernstand öffnen") { open(nil) }
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    /// Kopf und Fußzeile bleiben stehen, dazwischen rollt die Liste.
    private static var maxListHeight: CGFloat {
        min(620, max(240, (NSScreen.main?.visibleFrame.height ?? 800) - 200))
    }

    private func header(_ semester: Semester, today: Date) -> some View {
        let summary = semester.summary(today: today)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(semester.name).font(.headline)
                Spacer()
                Text("\(summary.percent) % · \(summary.open) offen")
                    .foregroundStyle(summary.open > 0 ? Color.red : Color.secondary)
                    .monospacedDigit()
            }
            CourseFilterChips(semester: semester, filter: .menuBar)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func list(_ semester: Semester, today: Date) -> some View {
        let filter = PlanFilter.menuBar
        let sections = semester.menuBarSections(today: today, filter: filter, kept: kept, keepsBacklog: isPlanningBacklog)
        VStack(alignment: .leading, spacing: 12) {
            if semester.mode == .school {
                Button { open(.homework) } label: {
                    Label("Hausaufgabe eintragen", systemImage: "plus.circle.fill")
                        .foregroundStyle(Color.homework)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
            }
            if semester.plan(on: today).isEmpty {
                HStack {
                    Label("Für heute ist nichts geplant", systemImage: "list.bullet.clipboard")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Tag planen") { open(.plan) }
                        .buttonStyle(.link)
                }
                .padding(.horizontal, 6)
            }
            if semester.isPlanCleared(on: today), !semester.plan(on: today).isEmpty, !sections.contains(where: { $0.kind == .plan }) {
                Label("Alles Geplante erledigt", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            ForEach(sections) { section in
                sectionView(section, semester: semester, today: today)
            }
            if sections.isEmpty {
                HStack {
                    Label(filter.isActive ? "In dieser Auswahl steht nichts an" : "Nichts offen", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if filter.isActive {
                        Button("Alle zeigen") { withAnimation(.snappy) { filter.showAll() } }
                            .buttonStyle(.link)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
    }

    private func sectionView(_ section: MenuBarSection, semester: Semester, today: Date) -> some View {
        let kind = section.kind
        let isCollapsed = collapsedKinds.contains(kind.rawValue)
        let shown = expanded.contains(kind) ? section.entries : Array(section.entries.prefix(kind.limit))
        let progress = kind == .plan && !PlanFilter.menuBar.isActive ? semester.planProgress(on: today) : nil
        return VStack(alignment: .leading, spacing: 1) {
            Button { withAnimation(.snappy) { toggleCollapsed(kind) } } label: {
                HStack(spacing: 6) {
                    Label(kind.title(in: semester.mode), systemImage: kind.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(kind.color)
                    Spacer()
                    Text(progress.map { "\($0.done) von \($0.total)" } ?? "\(section.entries.count { !$0.isDone })")
                        .font(.callout)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Aufklappen" : "Zuklappen")
            .accessibilityValue(isCollapsed ? "zugeklappt" : "aufgeklappt")
            if !isCollapsed {
                ForEach(shown) { entry in
                    MenuBarRow(entry: entry, semester: semester, alwaysShowsActions: alwaysShowsActions, check: { check(entry, in: kind) },
                               plan: { plan(entry, in: kind, semester: semester, today: today) },
                               open: { open(entry.sidebarItem) })
                }
                if section.entries.count > kind.limit {
                    Button(expanded.contains(kind) ? "Weniger zeigen" : "\(section.entries.count - shown.count) weitere zeigen") {
                        withAnimation(.snappy) { expanded.formSymmetricDifference([kind]) }
                    }
                    .buttonStyle(.link)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private var collapsedKinds: Set<String> { Set(collapsed.split(separator: ",").map(String.init)) }

    private func toggleCollapsed(_ kind: MenuBarSection.Kind) {
        collapsed = collapsedKinds.symmetricDifference([kind.rawValue]).sorted().joined(separator: ",")
    }

    private func check(_ entry: MenuBarEntry, in kind: MenuBarSection.Kind) {
        withAnimation(.snappy) {
            if kept[entry.id] == nil { kept[entry.id] = kind }
            entry.toggle()
        }
    }

    /// Für heute vornehmen oder wieder herausnehmen.
    private func plan(_ entry: MenuBarEntry, in kind: MenuBarSection.Kind, semester: Semester, today: Date) {
        withAnimation(.snappy) {
            switch entry {
            case .exam: break
            case .plan(let item): semester.removeFromPlan(item)
            case .node(_, let node):
                if let item = semester.planItem(for: node, on: today) {
                    semester.removeFromPlan(item)
                } else {
                    if kind == .backlog { isPlanningBacklog = true }
                    semester.addToPlan(node: node, on: today, in: context)
                }
            case .homework(let todo):
                if let item = semester.planItem(for: todo, on: today) {
                    semester.removeFromPlan(item)
                } else {
                    semester.addToPlan(todo: todo, on: today, in: context)
                }
            }
        }
    }

    private func open(_ page: SidebarItem?) {
        if let page { PageLink.shared.page = page }
        openWindow(id: "main")
        NSApp.activate()
    }
}

private extension MenuBarSection.Kind {
    var color: Color {
        switch self {
        case .homework: .homework
        case .exams: .exam
        case .deadlines: .red
        case .plan: .plan
        case .today, .released, .backlog: .secondary
        }
    }
}

private extension MenuBarEntry {
    /// Seite im Hauptfenster, auf der die Sache steht.
    var sidebarItem: SidebarItem {
        switch self {
        case .exam: .exams
        case .homework: .homework
        case .node(let course, _): .course(course)
        case .plan(let item): item.todo?.isHomework == true ? .homework : item.course.map { .course($0) } ?? (item.todo == nil ? .plan : .general)
        }
    }
}

/// Eine Zeile: Klick irgendwo hakt ab, unter dem Mauszeiger erscheinen rechts Planen und Öffnen.
private struct MenuBarRow: View {
    let entry: MenuBarEntry
    let semester: Semester
    let alwaysShowsActions: Bool
    let check: () -> Void
    let plan: () -> Void
    let open: () -> Void

    @Environment(\.today) private var today
    @State private var isUnderMouse = false

    private var isHovered: Bool { isUnderMouse || alwaysShowsActions }

    var body: some View {
        Button(action: isExam ? open : check) {
            row
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(isHovered ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if isHovered, !isExam {
                HStack(spacing: 2) {
                    if !entry.isDone {
                        action(isPlanned ? "minus.circle" : "plus.circle", isPlanned ? "Aus dem Tagesplan nehmen" : "Für heute planen", plan)
                    }
                    action("arrow.up.forward.app", "In Lernstand zeigen", open)
                }
                .padding(.trailing, 4)
            }
        }
        .onHover { isUnderMouse = $0 }
        .help(isExam ? "\(semester.mode.exams) öffnen" : entry.isDone ? "Als offen markieren" : "Abhaken")
        .contextMenu {
            if !isExam {
                Button(entry.isDone ? "Als offen markieren" : "Abhaken", action: check)
                planMenu
                Divider()
            }
            Button("In Lernstand zeigen", action: open)
        }
    }

    @ViewBuilder
    private var planMenu: some View {
        switch entry {
        case .exam: EmptyView()
        case .node(_, let node): PlanMenuButton(node: node)
        case .homework(let todo): PlanMenuButton(todo: todo)
        case .plan(let item):
            if item.isFreeText { Button("Aus dem Tagesplan nehmen", action: plan) } else { PlanMenuButton(node: item.node, todo: item.todo) }
        }
    }

    private var isExam: Bool { if case .exam = entry { true } else { false } }

    private var isPlanned: Bool {
        switch entry {
        case .exam: false
        case .plan: true
        case .node(_, let node): semester.planItem(for: node, on: today) != nil
        case .homework(let todo): semester.planItem(for: todo, on: today) != nil
        }
    }

    private func action(_ systemImage: String, _ help: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private var row: some View {
        switch entry {
        case .exam(let exam):
            ExamRow(exam: exam, isNarrow: true)
        case .node(let course, let node):
            line(node: node, title: node.title, detail: node.subtitle) {
                if node.status(today: today) == .today, !node.isDeadline {
                    if node.trimmedTopic != nil, let time = node.time { Text(time.string).foregroundStyle(.secondary) }
                } else if let date = node.date, node.isOpen {
                    let isUrgent = node.isUrgentDeadline(today: today)
                    Text(DayFormat.relative(date, today: today))
                        .fontWeight(isUrgent ? .semibold : .regular)
                        .foregroundStyle(isUrgent ? Color.red : Color.secondary)
                }
            }
            .accessibilityLabel("\(course.displayShortName) \(node.title)")
        case .homework(let todo):
            line(node: nil, title: todo.text, detail: "") {
                if !todo.isDone, let due = todo.dueDate {
                    let isUrgent = todo.isUrgent(today: today)
                    Text(DayFormat.relative(due, today: today))
                        .fontWeight(isUrgent ? .semibold : .regular)
                        .foregroundStyle(isUrgent ? Color.red : Color.secondary)
                }
            }
        case .plan(let item):
            line(node: item.node, title: item.title, detail: item.detail ?? "") {
                if let hint = item.hint(today: today) {
                    Text(hint.text)
                        .fontWeight(hint.isUrgent ? .semibold : .regular)
                        .foregroundStyle(hint.isUrgent ? Color.red : Color.secondary)
                }
                if let time = item.studyTime ?? semester.blockTime(of: item, today: today) {
                    Text(time.start.string)
                        .foregroundStyle(item.studyTime == nil ? Color.secondary : Color.plan)
                }
            }
        }
    }

    private func line(node: Node?, title: String, detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        let color = entry.course?.color ?? .accentColor
        return HStack(spacing: 8) {
            if let node {
                NodeCircle(status: node.status(today: today), color: color, size: 17, isDeadline: node.isDeadline)
            } else {
                Image(systemName: entry.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(entry.isDone ? color : Color.secondary)
                    .frame(width: 17, height: 17)
            }
            HStack(spacing: 6) {
                if let course = entry.course {
                    Text(course.displayShortName)
                        .fontWeight(.semibold)
                        .foregroundStyle(course.color)
                        .fixedSize()
                }
                Text(title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .strikethrough(entry.isDone)
            .opacity(entry.isDone ? 0.55 : 1)
            Spacer(minLength: 6)
            HStack(spacing: 8) { trailing() }
                .font(.callout)
                .monospacedDigit()
                .fixedSize()
                // Platz für die Knöpfe, die unter dem Mauszeiger an dieser Stelle erscheinen.
                .frame(minWidth: 56, alignment: .trailing)
                .opacity(isHovered ? 0 : 1)
        }
    }
}

/// So hoch wie der Inhalt, aber höchstens `maxHeight`; darüber wird gerollt.
private struct CappedHeight: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
