import SemesterCore
import SwiftData
import SwiftUI

struct SidebarView: View {
    let semester: Semester
    @Binding var selection: SidebarItem?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.presentSheet) private var presentSheet
    @State private var courseToDelete: Course?
    @AppStorage("sidebarShowsHiddenCourses") private var showsHidden = true

    var body: some View {
        List(selection: $selection) {
            Label("Übersicht", systemImage: "square.grid.2x2")
                .tag(SidebarItem.overview)

            // Was einen Termin hat, ganz oben, vor allem anderen.
            if semester.mode == .school { homeworkLabel }

            let nextExam = semester.upcomingExams(today: today).first
            Label(semester.mode.exams, systemImage: "graduationcap")
                .badge(nextExam.map { Text(DayFormat.relative($0.date, today: today)) })
                .tag(SidebarItem.exams)

            if semester.showsGrades {
                Label("Noten", systemImage: "number.square")
                    .badge(semester.overallAverage.map { Text(semester.gradeScale.formatAverage($0)) })
                    .tag(SidebarItem.grades)
            }

            // Fristen in der Schule und Hausaufgaben an der Uni nur, solange es welche gibt.
            if semester.showsDeadlines {
                Label("Fristen", systemImage: "flag")
                    .badge(semester.openDeadlines(today: today).count)
                    .tag(SidebarItem.deadlines)
            }
            if semester.mode != .school, semester.showsHomework { homeworkLabel }

            let plan = semester.planProgress(on: today)
            Label("Tagesplan", systemImage: "list.bullet.clipboard")
                .badge(plan.total == 0 ? nil : Text("\(plan.done)/\(plan.total)"))
                .tag(SidebarItem.plan)

            Label("Kalender", systemImage: "calendar")
                .tag(SidebarItem.calendar)

            Label(semester.mode.catchUp, systemImage: "flag.checkered")
                .tag(SidebarItem.catchUp)

            Label("Todos", systemImage: "checklist")
                .badge(semester.todoGroups.reduce(0) { $0 + $1.open.count })
                .tag(SidebarItem.general)

            Section("Fächer") {
                ForEach(semester.visibleCourses) { course in
                    CourseRow(course: course, summary: course.summary(today: today))
                        .tag(SidebarItem.course(course))
                        .contextMenu { courseMenu(course) }
                }
                .onMove(perform: move)
            }

            let hidden = semester.hiddenCourses
            if !hidden.isEmpty {
                Section("Ausgeblendet", isExpanded: $showsHidden) {
                    ForEach(hidden) { course in
                        HiddenCourseRow(course: course)
                            .tag(SidebarItem.course(course))
                            .contextMenu { courseMenu(course) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { UpdateBanner() }
        .confirmationDialog("Fach löschen?", isPresented: Binding(get: { courseToDelete != nil }, set: { if !$0 { courseToDelete = nil } }),
                            presenting: courseToDelete) { course in
            Button("„\(course.name)“ löschen", role: .destructive) {
                if selection == .course(course) { selection = .overview }
                withAnimation(.snappy) { course.remove() }
            }
        } message: { _ in
            Text("Alle Kanäle, Häkchen, Todos, Hausaufgaben und Noten des Fachs gehen verloren. Bis zum Beenden der App holt ⌘Z sie zurück.")
        }
    }

    private var homeworkLabel: some View {
        Label("Hausaufgaben", systemImage: "book")
            .badge(semester.openHomework.count)
            .tag(SidebarItem.homework)
    }

    @ViewBuilder
    private func courseMenu(_ course: Course) -> some View {
        Button("Bearbeiten …") { presentSheet(.editCourse(course)) }
        if semester.mode == .school {
            Button("Hausaufgabe eintragen …") { presentSheet(.newHomework(semester, course)) }
            Button("Prüfung eintragen …") { presentSheet(.newExam(semester, course)) }
        }
        Button("Kanal hinzufügen …") { presentSheet(.newChannel(course)) }
        Divider()
        if course.isHidden {
            Button("Einblenden") { withAnimation(.snappy) { course.isHidden = false } }
        } else {
            Button("Ausblenden (zählt nicht mehr mit)") { withAnimation(.snappy) { course.isHidden = true } }
        }
        Divider()
        Button("Löschen …", role: .destructive) { courseToDelete = course }
    }

    /// Verschoben wird nur unter den sichtbaren Fächern; ausgeblendete behalten ihre Reihenfolge dahinter.
    private func move(from source: IndexSet, to destination: Int) {
        var courses = semester.visibleCourses
        courses.move(fromOffsets: source, toOffset: destination)
        for (index, course) in (courses + semester.hiddenCourses).enumerated() { course.sortOrder = index }
    }
}

/// Ausgeblendetes Fach: grau und ohne Zahl, weil es nirgends mitzählt.
private struct HiddenCourseRow: View {
    let course: Course

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.caption)
                .frame(width: 16, height: 16)
            Text(course.name)
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .help("\(course.name)\nAusgeblendet: zählt nicht für Übersicht, offen und Rückstand")
    }
}

private struct CourseRow: View {
    let course: Course
    let summary: ProgressSummary

    var body: some View {
        HStack(spacing: 8) {
            ProgressRing(fraction: summary.fraction, color: course.color, lineWidth: 3)
                .frame(width: 16, height: 16)
            Text(course.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if summary.open > 0 {
                OverdueBadge(count: summary.open)
            }
        }
        .help("\(course.name)\n\(summary.percent) % erledigt · \(summary.open) offen")
    }
}
