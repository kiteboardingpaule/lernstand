import SemesterCore
import SwiftData
import SwiftUI

extension Color {
    /// Einfärbung für „abgehakt“ im Kalender: ein Farbton, mehr = kräftiger.
    static let checkedOff = Color.green
}

/// Seite „Kalender“: als Monat mit Verlauf und dem gewählten Tag daneben, oder als Woche mit Uhrzeiten.
struct CalendarPage: View {
    let semester: Semester
    @Binding var selection: SidebarItem?

    enum Mode: String { case month, week }

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @AppStorage("calendarMode") private var mode = Mode.month
    @State private var month = Calendar.semester.startOfMonth(for: .now)
    @State private var selectedDay = Calendar.semester.startOfDay(for: .now)

    var body: some View {
        GeometryReader { geometry in
            if mode == .week {
                VStack(spacing: 14) {
                    title
                        .padding([.horizontal, .top], 20)
                    WeekView(semester: semester, selectedDay: $selectedDay) { day in
                        selectedDay = day
                        month = Calendar.semester.startOfMonth(for: day)
                        mode = .month
                    }
                }
            } else {
                let isWide = geometry.size.width >= 720
                // Die Tagesliste steht in beiden Fällen an derselben Stelle und bleibt so dieselbe. Tauscht SwiftUI sie aus,
                // während an der Seitenleiste gezogen wird, zeichnet AppKit die entfernte Liste noch einmal, und die App stürzt ab.
                HStack(alignment: .top, spacing: 0) {
                    if isWide {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                title
                                monthPanel
                                summaryPanel
                            }
                            .padding(20)
                        }
                        .frame(width: 350)
                        Divider()
                    }
                    dayDetail(header: isWide ? nil : AnyView(narrowHeader))
                }
            }
        }
        .navigationTitle("Kalender")
        .onChange(of: CalendarLink.shared.day, initial: true) { _, day in
            guard let day else { return }
            mode = .week
            selectedDay = day
            month = Calendar.semester.startOfMonth(for: day)
            CalendarLink.shared.day = nil
        }
        .onChange(of: today) { oldValue, newValue in
            // Blieb die Auswahl auf „heute“, wandert sie über Mitternacht mit.
            if Calendar.semester.isDate(selectedDay, inSameDayAs: oldValue) {
                selectedDay = Calendar.semester.startOfDay(for: newValue)
            }
        }
    }

    /// Schmales Fenster: der Monat steht über dem Tag in derselben Liste, die Zahlen daneben oder darunter.
    private var narrowHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            title
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    monthPanel.frame(width: 320)
                    summaryPanel.frame(width: 260, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 16) {
                    monthPanel.frame(maxWidth: 420)
                    summaryPanel
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var title: some View {
        HStack(spacing: 10) {
            Text("Kalender").font(.title.bold())
            Spacer(minLength: 4)
            Picker("Ansicht", selection: $mode) {
                Text("Monat").tag(Mode.month)
                Text("Woche").tag(Mode.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button { presentSheet(.calendarSync(semester)) } label: { Image(systemName: "gearshape") }
                .help("Lernzeiten einstellen und in den Kalender eintragen")
                .accessibilityLabel("Lernzeiten und Abgleich")
        }
    }

    private var monthPanel: some View {
        MonthPanel(semester: semester, month: $month, selectedDay: $selectedDay)
    }

    private var summaryPanel: some View {
        ProgressSummaryPanel(semester: semester, month: month)
    }

    private func dayDetail(header: AnyView?) -> some View {
        DayDetailView(semester: semester, day: selectedDay, header: header) { selection = .course($0) }
            .id(selectedDay)
    }
}

/// Monatsraster: Fläche = wie viel an dem Tag abgehakt wurde; Punkte = Klausur, Frist, vorgenommen.
private struct MonthPanel: View {
    let semester: Semester
    @Binding var month: Date
    @Binding var selectedDay: Date

    @Environment(\.today) private var today
    @Environment(\.modelContext) private var context
    @State private var dropDay: Date?
    @AppStorage(AppSettings.weekStartsOnSundayKey) private var startsOnSunday = false

    private static let weekdays = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    private static let monthFormat: Date.FormatStyle = .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE"))

    var body: some View {
        let calendar = Calendar.semester
        let days = calendar.gridDays(for: month, startingOnSunday: startsOnSunday)
        let stats = semester.dayStats(from: days.first!, to: days.last!)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(month.formatted(Self.monthFormat))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .help("Voriger Monat")
                Button("Heute") {
                    month = calendar.startOfMonth(for: today)
                    selectedDay = calendar.startOfDay(for: today)
                }
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .help("Nächster Monat")
            }
            .buttonStyle(.borderless)

            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    ForEach(Calendar.displayedWeekdays(startingOnSunday: startsOnSunday), id: \.self) { weekday in
                        Text(Self.weekdays[weekday - 1])
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<days.count / 7, id: \.self) { week in
                    GridRow {
                        ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { day in
                            DayCell(day: day,
                                    stats: stats[day] ?? DayStats(),
                                    isInMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                                    isToday: calendar.isDate(day, inSameDayAs: today),
                                    isPast: day < calendar.startOfDay(for: today),
                                    isSelected: calendar.isDate(day, inSameDayAs: selectedDay))
                                .overlay { RoundedRectangle(cornerRadius: 6).fill(Color.plan.opacity(dropDay == day ? 0.35 : 0)).allowsHitTesting(false) }
                                .onTapGesture { selectedDay = day }
                                .onDrop(of: [PlanDrag.type], delegate: DayDropDelegate(isAllowed: day >= calendar.startOfDay(for: today),
                                                                                        isTargeted: { dropDay = $0 ? day : (dropDay == day ? nil : dropDay) }) { source in
                                    withAnimation(.snappy) { _ = semester.place(source, on: day, at: nil, today: today, in: context) }
                                })
                        }
                    }
                }
            }
            Legend(showsHomework: semester.showsHomework, showsDeadlines: semester.showsDeadlines)
        }
    }

    private func shift(_ months: Int) {
        month = Calendar.semester.date(byAdding: .month, value: months, to: month) ?? month
    }
}

private struct DayCell: View {
    let day: Date
    let stats: DayStats
    let isInMonth: Bool
    let isToday: Bool
    let isPast: Bool
    let isSelected: Bool

    @Environment(\.studyMode) private var studyMode

    var body: some View {
        VStack(spacing: 3) {
            Text("\(Calendar.semester.component(.day, from: day))")
                .font(.callout.weight(isToday ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(.primary)
            HStack(spacing: 3) {
                if stats.exams > 0 { dot(Color.exam) }
                if stats.openDeadlines > 0 { dot(.red) }
                if stats.openHomework > 0 { dot(.homework) }
                if stats.plan.total > 0 { dot(Color.plan) }
            }
            .frame(height: 6)
        }
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.checkedOff.opacity(HeatScale.opacity(for: stats.checkedOff))))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
            } else if isToday {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
            }
        }
        .opacity(isInMonth ? 1 : 0.4)
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .help(tooltip)
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 6, height: 6)
    }

    private var tooltip: String {
        var lines = [DayFormat.full(day)]
        if stats.checkedOff > 0 { lines.append("\(stats.checkedOff) abgehakt") }
        if stats.plan.total > 0 {
            lines.append(isPast ? "Plan: \(stats.plan.done) von \(stats.plan.total) erledigt" : "\(stats.plan.total) vorgenommen")
        }
        if stats.exams > 0 { lines.append(counted(stats.exams, studyMode.exam, studyMode.exams)) }
        if stats.deadlines > 0 { lines.append(counted(stats.deadlines, "Frist", "Fristen") + ", \(stats.openDeadlines) offen") }
        if stats.homework > 0 { lines.append(counted(stats.homework, "Hausaufgabe", "Hausaufgaben") + ", \(stats.openHomework) offen") }
        if stats.appointments > 0 { lines.append(counted(stats.appointments, "Termin", "Termine")) }
        return lines.joined(separator: "\n")
    }
}

/// Stufen für „abgehakt“: 0, 1–2, 3–5, 6–9, ab 10.
enum HeatScale {
    static let steps: [(minimum: Int, label: String)] = [(1, "1"), (3, "3"), (6, "6"), (10, "10+")]

    static func opacity(for count: Int) -> Double {
        switch count {
        case ..<1: 0
        case 1...2: 0.16
        case 3...5: 0.3
        case 6...9: 0.46
        default: 0.62
        }
    }
}

private struct Legend: View {
    let showsHomework: Bool
    let showsDeadlines: Bool

    @Environment(\.studyMode) private var studyMode

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Abgehakt")
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 2)
                ForEach(HeatScale.steps, id: \.minimum) { step in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.checkedOff.opacity(HeatScale.opacity(for: step.minimum)))
                        .frame(width: 14, height: 14)
                    Text(step.label)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }
            }
            HStack(spacing: 12) {
                legendDot(Color.exam, studyMode.exam)
                if showsDeadlines { legendDot(.red, "offene Frist") }
                if showsHomework { legendDot(.homework, "Hausaufgabe") }
                legendDot(Color.plan, "vorgenommen")
            }
        }
        .font(.caption)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
        }
    }
}

/// Zahlen zum Monat und seit Semesterbeginn.
private struct ProgressSummaryPanel: View {
    let semester: Semester
    let month: Date

    @Environment(\.today) private var today

    var body: some View {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        let monthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: month)!
        let monthStats = semester.dayStats(from: month, to: min(monthEnd, start))
        let total = semester.dayStats(from: min(semester.startDate, start), to: start)
        let monthChecked = monthStats.values.reduce(0) { $0 + $1.checkedOff }
        let monthDays = monthStats.values.filter { $0.checkedOff > 0 }.count
        let monthPlan = monthStats.values.reduce(DayPlanProgress()) { DayPlanProgress(done: $0.done + $1.plan.done, total: $0.total + $1.plan.total) }
        let totalChecked = total.values.reduce(0) { $0 + $1.checkedOff }
        let totalDays = total.values.filter { $0.checkedOff > 0 }.count
        let best = monthStats.max { $0.value.checkedOff < $1.value.checkedOff }
        let streak = semester.checkOffStreak(today: today)

        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Fortschritt", systemImage: "chart.bar")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                row(month.formatted(.dateTime.month(.wide).locale(Locale(identifier: "de_DE"))),
                    monthChecked == 0 ? "nichts abgehakt" : "\(monthChecked) abgehakt an \(counted(monthDays, "Tag", "Tagen"))")
                if monthPlan.total > 0 {
                    row("Vorgenommen", "\(monthPlan.done) von \(monthPlan.total) pünktlich (\(monthPlan.percent) %)")
                        .help("Am geplanten Tag oder früher erledigt")
                }
                if let best, best.value.checkedOff > 0 {
                    row("Bester Tag", "\(DayFormat.short(best.key)) mit \(best.value.checkedOff)")
                }
                row("Seit Beginn", "\(totalChecked) abgehakt an \(counted(totalDays, "Tag", "Tagen"))")
                row("Serie", streak == 0 ? "gerade keine" : "\(counted(streak, "Tag", "Tage")) in Folge")
            }
            .font(.callout)
            Text("Häkchen aus dem Einrichten zählen nicht mit; der Verlauf beginnt mit dem ersten echten Abhaken.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}

/// Ein Tag: Klausuren, Termine aus den Kanälen, das Vorgenommene (sortierbar) und was geschafft wurde.
struct DayDetailView: View {
    let semester: Semester
    let day: Date
    /// Steht im schmalen Fenster über dem Tag (der Monat).
    var header: AnyView?
    var openCourse: ((Course) -> Void)?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var newText = ""
    /// Bleibt beim Wechsel des Tags offen: So lassen sich mehrere Tage nacheinander füllen.
    @AppStorage("showsDaySuggestions") private var showsSuggestions = false
    @State private var picker = SuggestionPicker()
    /// Ausgewähltes unter „Vorgenommen“.
    @State private var selectedPlan: Set<PersistentIdentifier> = []
    @FocusState private var isAdding: Bool

    private var isPast: Bool { day < Calendar.semester.startOfDay(for: today) }
    private var isToday: Bool { Calendar.semester.isDate(day, inSameDayAs: today) }

    var body: some View {
        let exams = semester.exams(on: day)
        let appointments = semester.appointments(on: day)
        let items = semester.plan(on: day)
        let progress = semester.planProgress(on: day)
        let completed = isPast || isToday ? semester.completedItems(on: day) : []
        let focusCount = semester.focusItems(on: day).count
        let suggestions = isPast ? [] : semester.planSuggestions(today: today, for: day)
        let groups = PlanFilter.shared.apply(to: suggestions, courses: semester.visibleCourses)
        let visible = showsSuggestions ? groups.flatMap { picker.visible($0, limit: SuggestionRows.limit) } : []
        let selected = items.filter { selectedPlan.contains($0.persistentModelID) }
        List(selection: $selectedPlan) {
            if let header {
                header.listRowSeparator(.hidden)
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))))
                            .font(.title2.bold())
                        Text(summary(progress: progress, completed: completed.count, appointments: appointments.count))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !isPast, focusCount > 0 {
                        Button {
                            presentSheet(.focus(semester, day))
                        } label: {
                            Label("Fokus", systemImage: "scope")
                        }
                        .help("Die vorgenommenen Sachen und Termine dieses Tags nacheinander abarbeiten, ohne Rückstand")
                    }
                }
                .padding(.vertical, 4)
                .listRowSeparator(.hidden)
            }

            if !exams.isEmpty {
                Section(semester.mode.exams) {
                    ForEach(exams) { ExamRow(exam: $0).selectionDisabled() }
                }
            }

            let homework = semester.homework(on: day)
            if !homework.isEmpty {
                Section("Hausaufgaben für diesen Tag") {
                    ForEach(homework) { HomeworkRow(todo: $0, showsDate: false).selectionDisabled() }
                }
            }

            let events = CalendarSync.shared.events(on: day)
            if !events.isEmpty {
                Section("Aus deinem Kalender") {
                    ForEach(events) { CalendarEventRow(event: $0).selectionDisabled() }
                }
            } else if CalendarSync.shared.permission != .granted, !isPast {
                Section("Aus deinem Kalender") { CalendarAccessHint().listRowSeparator(.hidden) }
            }

            // In der Schule gibt es Kanäle mit Terminen selten.
            if semester.mode != .school || !appointments.isEmpty {
                Section {
                    if appointments.isEmpty {
                        Text("Keine Termine an diesem Tag.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(appointments, id: \.node.persistentModelID) { item in
                        AppointmentRow(semester: semester, course: item.course, node: item.node, day: day, canPlan: !isPast)
                            .selectionDisabled()
                    }
                } header: {
                    Text("Termine")
                } footer: {
                    if !appointments.isEmpty, !isPast {
                        ListFootnote("Im Fokus kommen sie nach dem Vorgenommenen dran.")
                    }
                }
            }

            Section {
                if items.isEmpty {
                    Text(isPast ? "Nichts vorgenommen." : "Noch nichts vorgenommen.")
                        .foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    PlanRow(item: item, openCourse: openCourse, selected: selected)
                }
                .onMove { semester.movePlan(on: day, fromOffsets: $0, toOffset: $1) }
                if !isPast {
                    addField
                    DisclosureGroup("Aus Vorschlägen übernehmen", isExpanded: $showsSuggestions) {
                        SuggestionList(semester: semester, day: day, groups: groups, hasSuggestions: !suggestions.isEmpty, picker: picker, visible: visible)
                    }
                    .selectionDisabled()
                }
            } header: {
                HStack {
                    Text(items.isEmpty ? "Vorgenommen" : "Vorgenommen · \(progress.done) von \(progress.total) erledigt")
                    Spacer()
                    DayArrangement(semester: semester, day: day)
                }
            }

            if !isPast {
                Section("Lernzeit") {
                    DayStudySettings(semester: semester, day: day)
                        .padding(.vertical, 4)
                }
            }

            if isPast || isToday {
                Section("Geschafft (\(completed.count))") {
                    if completed.isEmpty {
                        Text(isToday ? "Heute noch nichts abgehakt." : "An diesem Tag nichts abgehakt.")
                            .foregroundStyle(.secondary)
                    }
                    // Eigene Kennungen: Derselbe Node steht womöglich auch oben unter „Termine“.
                    ForEach(completed, id: \.listID) { CompletedRow(item: $0).selectionDisabled() }
                }
            }
        }
        .listStyle(.inset)
        .onDeleteCommand {
            withAnimation(.snappy) { for item in selected { semester.removeFromPlan(item) } }
            selectedPlan = []
        }
        .onExitCommand {
            selectedPlan = []
            picker.selection.select(only: nil)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if selected.count > 1 {
                    SelectionBar(count: selected.count) { selectedPlan = [] } actions: {
                        PlanItemsActions(semester: semester, items: selected) { selectedPlan = [] }
                    }
                }
                SuggestionSelectionBar(semester: semester, day: day, picker: picker, visible: visible)
            }
        }
    }

    private var addField: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
            TextField(isToday ? "Eigene Aufgabe für heute" : "Eigene Aufgabe für diesen Tag", text: $newText)
                .textFieldStyle(.plain)
                .focused($isAdding)
                .onSubmit {
                    let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    withAnimation(.snappy) { _ = semester.addToPlan(text: text, on: day, in: context) }
                    newText = ""
                    isAdding = true
                }
        }
        .padding(.vertical, 2)
    }

    private func summary(progress: DayPlanProgress, completed: Int, appointments: Int) -> String {
        var parts: [String] = [isToday ? "heute" : DayFormat.relative(day, today: today)]
        if appointments > 0 { parts.append(counted(appointments, "Termin", "Termine")) }
        if progress.total > 0 {
            parts.append(isPast || isToday ? "Plan \(progress.done)/\(progress.total)" : "\(progress.total) vorgenommen")
        }
        if isPast || isToday { parts.append("\(completed) abgehakt") }
        return parts.joined(separator: " · ")
    }
}

/// Termin aus einem Kalender des Nutzers, nur zum Ansehen.
private struct CalendarEventRow: View {
    let event: CalendarEvent

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4, height: 18)
            Text(event.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(event.isAllDay ? "ganztägig" : "\(event.start.formatted(.dateTime.hour().minute())) – \(event.end.formatted(.dateTime.hour().minute()))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help(event.calendarName)
    }
}

/// Termin aus einem Kanal: abhaken, und mit einem Klick für diesen Tag vornehmen.
private struct AppointmentRow: View {
    let semester: Semester
    let course: Course
    let node: Node
    let day: Date
    let canPlan: Bool

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today

    var body: some View {
        let planned = semester.planItem(for: node, on: day) != nil
        HStack(spacing: 10) {
            Button {
                withAnimation(.snappy) { node.setDone(!node.isDone) }
            } label: {
                NodeCircle(status: node.status(today: today), color: course.color, size: 18, isDeadline: node.isDeadline)
            }
            .buttonStyle(.plain)
            .help(node.isDone ? "Als offen markieren" : "Abhaken")
            .accessibilityLabel("\(course.displayShortName) \(node.title) abhaken")
            Text(course.displayShortName)
                .fontWeight(.semibold)
                .foregroundStyle(course.color)
            Text(node.title)
                .fontWeight(.medium)
            if let topic = node.topicDetail {
                Text(topic)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let time = node.time {
                Text(node.isDeadline ? "bis \(time.string)" : time.string)
                    .monospacedDigit()
                    .foregroundStyle(node.isDeadline ? Color.red : Color.secondary)
            }
            if planned {
                Label("vorgenommen", systemImage: "checkmark")
                    .labelStyle(.titleOnly)
                    .font(.callout)
                    .foregroundStyle(Color.plan)
            } else if canPlan, !node.isDone {
                Button("Vornehmen") {
                    withAnimation(.snappy) { _ = semester.addToPlan(node: node, on: day, in: context) }
                }
                .controlSize(.small)
                .help("In die Liste „Vorgenommen“ dieses Tags übernehmen und dort einsortieren")
            }
        }
        .strikethrough(node.isDone)
        .contextMenu {
            Button(node.isDone ? "Als offen markieren" : "Abhaken") { node.setDone(!node.isDone) }
            PlanMenuButton(node: node)
        }
    }
}

/// Vorschläge zum Vornehmen für einen bestimmten Tag.
struct SuggestionList: View {
    let semester: Semester
    let day: Date
    let groups: [PlanSuggestionGroup]
    /// Gibt es überhaupt etwas, auch wenn der Filter es verdeckt?
    let hasSuggestions: Bool
    let picker: SuggestionPicker
    let visible: [PlanCandidate]

    var body: some View {
        if hasSuggestions {
            VStack(alignment: .leading, spacing: 6) {
                PlanFilterBar(semester: semester)
                Text("Klick nimmt etwas vor. Mit ⌘ oder ⇧ wählst du mehrere aus.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        if groups.isEmpty {
            Text(hasSuggestions ? "In diesen Fächern ist nichts offen." : "Nichts Offenes mehr.")
                .foregroundStyle(.secondary)
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 6) {
                Label("\(group.title) (\(group.candidates.count))", systemImage: group.systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                SuggestionRows(semester: semester, group: group, day: day, picker: picker, visible: visible)
            }
        }
    }
}

/// Etwas, das an dem Tag abgehakt wurde.
private struct CompletedRow: View {
    let item: CompletedItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.checkedOff)
            switch item {
            case .node(let course, let node):
                Text(course.displayShortName).fontWeight(.semibold).foregroundStyle(course.color)
                Text(node.title).fontWeight(.medium)
                if let topic = node.topicDetail {
                    Text(topic).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let doneAt = node.doneAt { time(doneAt) }
            case .todo(let todo):
                Text(todo.course?.displayShortName ?? "Allgemein")
                    .fontWeight(.semibold)
                    .foregroundStyle(todo.course?.color ?? Color.accentColor)
                Text(todo.text).lineLimit(1)
                Spacer(minLength: 8)
                if let doneAt = todo.doneAt { time(doneAt) }
            case .task(let task):
                Text(task.text).lineLimit(1)
                Spacer(minLength: 8)
            }
        }
    }

    private func time(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.hour().minute()))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

/// Kennung einer Zeile, eindeutig auch dann, wenn derselbe Node in mehreren Abschnitten einer Liste steht.
struct ScopedID: Hashable {
    let scope: String
    let id: PersistentIdentifier
}

extension CompletedItem {
    var listID: ScopedID { ScopedID(scope: "geschafft", id: id) }
}

extension PlanCandidate {
    var listID: ScopedID { ScopedID(scope: "vorschlag", id: id) }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? startOfDay(for: date)
    }

    /// 6 Wochen ab dem Montag oder Sonntag vor dem Monatsersten.
    func gridDays(for month: Date, startingOnSunday: Bool = false) -> [Date] {
        let start = startOfDisplayedWeek(for: startOfMonth(for: month), startingOnSunday: startingOnSunday)
        return (0..<42).map { date(byAdding: .day, value: $0, to: start)! }
    }
}
