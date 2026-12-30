import SemesterCore
import SwiftData
import SwiftUI

struct OverviewView: View {
    let semester: Semester
    @Binding var selection: SidebarItem?

    @Environment(\.today) private var today

    var body: some View {
        let summary = semester.summary(today: today)
        let courses = semester.visibleCourses
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header(summary)
                if isSchool, courses.isEmpty { SubjectSetupCard(semester: semester) }
                // Ganz oben, was einen Termin hat, dann der Tagesplan und die Todos.
                if isSchool, semester.showsDeadlines {
                    CardPair { homework } second: { exams }
                    deadlines
                } else if isSchool {
                    CardPair { homework } second: { exams }
                } else {
                    CardPair { exams } second: { deadlines }
                    if semester.showsHomework { homework }
                }
                TodayPlanCard(semester: semester) { selection = .plan }
                GeneralTodosCard(semester: semester, openCourse: { selection = .course($0) }) { selection = .general }

                if courses.isEmpty {
                    if !isSchool {
                        Text("Noch keine Fächer. Leg oben rechts mit + eins an oder importier eine Setup-Datei (Ablage → Importieren).")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                        ForEach(courses) { course in
                            CourseCard(course: course, summary: course.summary(today: today)) {
                                selection = .course(course)
                            }
                        }
                    }

                    nodeSection(courses, title: "Heute", systemImage: "sun.max", status: .today)
                    nodeSection(courses, title: "Freigeschaltet", systemImage: "lock.open", status: .available)
                    backlogSection(courses)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Übersicht")
    }

    private var isSchool: Bool { semester.mode == .school }

    private var homework: some View { HomeworkCard(semester: semester) { selection = .homework } }
    private var exams: some View { ExamsCard(semester: semester) { selection = .exams } }
    private var deadlines: some View { DeadlinesCard(semester: semester) { selection = .deadlines } }

    /// „Ferien bis 6.1.“ oder „Ferien in 12 Tagen“, sonst nichts.
    private var holidayText: String? {
        let day = Calendar.semester.startOfDay(for: today)
        if let now = semester.breaks.first(where: { $0.contains(day) }) { return "frei bis \(DayFormat.short(now.end))" }
        return semester.breaks.map(\.start).filter { $0 > day }.min().map { "nächste Ferien \(DayFormat.relative($0, today: today))" }
    }

    private func header(_ summary: ProgressSummary) -> some View {
        let calendar = semester.calendar
        let week = calendar.lectureWeek(of: today)
        let weekText: String
        if isSchool {
            weekText = holidayText ?? DayFormat.long(today)
        } else if week < 1 {
            weekText = "Beginnt am \(DayFormat.full(semester.startDate))"
        } else if week > calendar.weekCount {
            weekText = "Vorlesungszeit vorbei"
        } else {
            weekText = "Woche \(week) von \(calendar.weekCount)"
        }

        return HStack(spacing: 20) {
            // Ohne etwas zum Abhaken stünde dort nur eine Null.
            if !isSchool || summary.total > 0 {
                PercentRing(summary: summary, color: .accentColor, size: 72)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(semester.name)
                    .font(.largeTitle.bold())
                Text("\(weekText) · \(DayFormat.full(semester.startDate)) – \(DayFormat.full(semester.endDate))")
                    .foregroundStyle(.secondary)
                if !isSchool || summary.total > 0 {
                    Text("\(summary.done) von \(summary.total) \(isSchool && semester.hasOnlyTopics ? "Themen gelernt" : "erledigt")")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(spacing: 2) {
                Text("\(summary.overdue)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(summary.overdue > 0 ? Color.red : Color.secondary)
                Text("Rückstand")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Heute dran oder freigeschaltet und noch im Puffer. Fristen stehen oben in ihrer eigenen Kachel.
    @ViewBuilder
    private func nodeSection(_ courses: [Course], title: String, systemImage: String, status: NodeStatus) -> some View {
        let items = courses.flatMap { course in
            course.visibleChannels.flatMap(\.sortedNodes)
                .filter { !$0.isDeadline && $0.status(today: today) == status }
                .map { (course, $0) }
        }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: title, systemImage: systemImage)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(items, id: \.1.persistentModelID) { course, node in
                        NodeChip(node: node, course: course, showsCourse: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func backlogSection(_ courses: [Course]) -> some View {
        let groups = courses.compactMap { course -> (Course, [Node])? in
            let nodes = course.visibleChannels.flatMap(\.sortedNodes)
                .filter { !$0.isDeadline && $0.status(today: today) == .overdue }
                .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            return nodes.isEmpty ? nil : (course, nodes)
        }
        // In der Schule gibt es ihn nur, wenn Kanäle mit Terminen da sind.
        if !isSchool || !groups.isEmpty { backlogList(groups) }
    }

    private func backlogList(_ groups: [(Course, [Node])]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Rückstand", systemImage: "tray.full")
            if groups.isEmpty {
                Text("Alles nachgearbeitet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.0.persistentModelID) { course, nodes in
                VStack(alignment: .leading, spacing: 6) {
                    Button { selection = .course(course) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(course.color).frame(width: 8, height: 8)
                            Text(course.name).font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(nodes) { node in
                            NodeChip(node: node, course: course, showsCourse: false)
                        }
                    }
                }
            }
        }
    }
}

/// Alle Todos und die allgemeinen Notizen, farbig abgesetzt; Todos direkt abhakbar, Notizen direkt bearbeitbar.
private struct GeneralTodosCard: View {
    @Bindable var semester: Semester
    let openCourse: (Course) -> Void
    let showAll: () -> Void

    var body: some View {
        let open = semester.todoGroups.reduce(0) { $0 + $1.open.count }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Todos", systemImage: "checklist")
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
                Text(open == 0 ? "nichts offen" : "\(open) offen")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Öffnen", action: showAll)
                    .buttonStyle(.link)
            }
            TodosAndNotes(notes: $semester.generalNotes, notesMinHeight: 64) {
                AllTodosView(semester: semester, openCourse: openCourse)
            }
        }
        .tintedCard(.accentColor)
    }
}

/// Zwei Kacheln nebeneinander, bei schmalem Fenster untereinander.
private struct CardPair<First: View, Second: View>: View {
    @ViewBuilder let first: First
    @ViewBuilder let second: Second

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                first.frame(idealWidth: 360, maxWidth: .infinity)
                second.frame(idealWidth: 360, maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) {
                first
                second
            }
        }
    }
}

private struct ExamsCard: View {
    let semester: Semester
    let showAll: () -> Void

    static let maxRows = 5

    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet

    var body: some View {
        let exams = semester.upcomingExams(today: today)
        let mode = semester.mode
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(mode.exams, systemImage: "graduationcap")
                    .font(.headline)
                    .foregroundStyle(Color.exam)
                if let next = exams.first {
                    Text("nächste \(DayFormat.relative(next.date, today: today))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Alle", action: showAll)
                    .buttonStyle(.link)
            }
            if exams.isEmpty {
                Text("Keine anstehenden \(mode.exams).")
                    .foregroundStyle(.secondary)
                Button("\(mode.exam) eintragen …") { presentSheet(.newExam(semester, nil)) }
                    .buttonStyle(.link)
            } else {
                ForEach(exams.prefix(Self.maxRows)) { ExamRow(exam: $0) }
                if exams.count > Self.maxRows {
                    Button("+ \(exams.count - Self.maxRows) weitere", action: showAll)
                        .buttonStyle(.link)
                }
                if mode == .school {
                    Button("Prüfung eintragen …") { presentSheet(.newExam(semester, nil)) }
                        .buttonStyle(.link)
                }
            }
        }
        .tintedCard(.exam)
    }
}

private struct DeadlinesCard: View {
    let semester: Semester
    let showAll: () -> Void

    static let maxRows = 6

    @Environment(\.today) private var today

    var body: some View {
        let items = semester.openDeadlines(today: today)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Fristen", systemImage: "flag")
                    .font(.headline)
                    .foregroundStyle(.red)
                Text(items.isEmpty ? "nichts offen" : "\(items.count) offen")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Alle", action: showAll)
                    .buttonStyle(.link)
            }
            if items.isEmpty {
                Text("Keine offenen Fristen.")
                    .foregroundStyle(.secondary)
            }
            ForEach(items.prefix(Self.maxRows), id: \.node.persistentModelID) { item in
                DeadlineRow(node: item.node, course: item.course)
            }
            if items.count > Self.maxRows {
                Button("+ \(items.count - Self.maxRows) weitere", action: showAll)
                    .buttonStyle(.link)
            }
        }
        .tintedCard(.red)
    }
}

private struct CourseCard: View {
    let course: Course
    let summary: ProgressSummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if course.semester?.mode == .school, summary.total == 0 {
                    // Noch keine Themengebiete: ein Ring mit 0 % sähe nach Rückstand aus.
                    Image(systemName: "book.closed.fill").font(.title2).foregroundStyle(course.color).frame(width: 44, height: 44)
                } else {
                    PercentRing(summary: summary, color: course.color, size: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(course.name)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if summary.open > 0 {
                        Text("\(summary.open) offen").foregroundStyle(.red)
                    } else {
                        Text("Nichts offen").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                Spacer(minLength: 0)
            }
            // Platz für zwei Zeilen Name, damit alle Karten gleich hoch sind.
            .frame(minHeight: 54)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(course.name)
    }
}

/// Kompakter, direkt abhakbarer Node für die Übersicht.
private struct NodeChip: View {
    let node: Node
    let course: Course
    let showsCourse: Bool

    @Environment(\.today) private var today

    var body: some View {
        Button {
            withAnimation(.snappy) { node.setDone(!node.isDone) }
        } label: {
            HStack(spacing: 6) {
                NodeCircle(status: node.status(today: today), color: course.color, size: 16, isDeadline: node.isDeadline)
                Text(showsCourse ? "\(course.displayShortName) · \(node.title)" : node.title)
                    .fontWeight(.medium)
                Text(node.subtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(.background.secondary))
            .overlay(Capsule().strokeBorder(.separator))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Abhaken")
        .contextMenu { PlanMenuButton(node: node) }
    }
}
