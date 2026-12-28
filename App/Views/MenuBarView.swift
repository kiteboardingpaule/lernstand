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

/// Inhalt beim Klick auf das Symbol: Klausuren und Fristen ganz oben, dann Heute und Rückstand, direkt abhakbar.
struct MenuBarContent: View {
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]
    @Environment(\.openWindow) private var openWindow

    /// Mehr passt nicht sinnvoll in das kleine Fenster. Der Rückstand bekommt, was die anderen
    /// Abschnitte von `maxRows` übrig lassen, damit „Beenden“ auch auf kleinen Bildschirmen sichtbar bleibt.
    static let maxRows = 22
    static let maxBacklogRows = 12
    static let minBacklogRows = 4
    static let maxDeadlineRows = 6
    static let maxExamRows = 3
    static let maxPlanRows = 8

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { timeline in
            content(today: timeline.date)
                .environment(\.today, timeline.date)
        }
        .frame(width: 360)
    }

    @ViewBuilder
    private func content(today: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let semester = semesters.first(where: \.isActive) ?? semesters.first {
                let summary = semester.summary(today: today)
                HStack {
                    Text(semester.name).font(.headline)
                    Spacer()
                    Text("\(summary.percent) % · \(summary.open) offen")
                        .foregroundStyle(summary.open > 0 ? Color.red : Color.secondary)
                        .monospacedDigit()
                }

                let exams = semester.upcomingExams(today: today)
                if !exams.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Klausuren", systemImage: "graduationcap")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.exam)
                        ForEach(exams.prefix(Self.maxExamRows)) { ExamRow(exam: $0, isNarrow: true) }
                    }
                }

                let deadlines = semester.openDeadlines(today: today)
                if !deadlines.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Fristen", systemImage: "flag")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                        ForEach(deadlines.prefix(Self.maxDeadlineRows), id: \.node.persistentModelID) { item in
                            DeadlineRow(node: item.node, course: item.course, isNarrow: true)
                        }
                    }
                    if deadlines.count > Self.maxDeadlineRows {
                        Text("+ \(deadlines.count - Self.maxDeadlineRows) weitere")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                let plan = semester.plan(on: today)
                let openPlan = plan.filter { !$0.isLinkedDone }
                if !plan.isEmpty {
                    let progress = semester.planProgress(on: today)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Tagesplan", systemImage: "list.bullet.clipboard")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.plan)
                            Spacer()
                            Text("\(progress.done) von \(progress.total)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if openPlan.isEmpty {
                            Label("Alles Geplante erledigt", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(openPlan.prefix(Self.maxPlanRows)) { PlanRow(item: $0, isCompact: true, isNarrow: true) }
                        if openPlan.count > Self.maxPlanRows {
                            Text("+ \(openPlan.count - Self.maxPlanRows) weitere")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Fristen und Geplantes stehen schon oben.
                let planned = Set(plan.compactMap { $0.node?.persistentModelID })
                let todayItems = semester.entries(today: today) { node, status in
                    !node.isDeadline && status == .today && !planned.contains(node.persistentModelID)
                }
                if !todayItems.isEmpty {
                    section("Heute", systemImage: "sun.max", items: todayItems, today: today)
                }

                let released = semester.entries(today: today) { node, status in
                    status == .available && !planned.contains(node.persistentModelID)
                }
                if !released.isEmpty {
                    section("Freigeschaltet", systemImage: "lock.open",
                            items: Array(released.prefix(Self.maxBacklogRows)), today: today)
                }

                let backlog = semester.entries(today: today) { node, status in
                    !node.isDeadline && status == .overdue && !planned.contains(node.persistentModelID)
                }
                let usedRows = min(exams.count, Self.maxExamRows) + min(deadlines.count, Self.maxDeadlineRows)
                    + min(openPlan.count, Self.maxPlanRows) + todayItems.count + min(released.count, Self.maxBacklogRows)
                let backlogRows = max(Self.minBacklogRows, min(Self.maxBacklogRows, Self.maxRows - usedRows))
                if summary.overdue == 0 {
                    Label("Kein Rückstand", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else if !backlog.isEmpty {
                    section("Rückstand", systemImage: "tray.full",
                            items: Array(backlog.prefix(backlogRows)), today: today)
                    if backlog.count > backlogRows {
                        Text("+ \(backlog.count - backlogRows) weitere")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

            } else {
                Text("Noch kein Semester angelegt.")
                    .foregroundStyle(.secondary)
            }

            Divider()
            HStack {
                Button("Semester Progress öffnen") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
    }

    private func section(_ title: String, systemImage: String, items: [(course: Course, node: Node)], today: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items, id: \.node.persistentModelID) { item in
                MenuBarRow(course: item.course, node: item.node, today: today)
            }
        }
    }
}

private struct MenuBarRow: View {
    let course: Course
    let node: Node
    let today: Date

    var body: some View {
        Button {
            withAnimation(.snappy) { node.setDone(!node.isDone) }
        } label: {
            HStack(spacing: 8) {
                NodeCircle(status: node.status(today: today), color: course.color, size: 16, isDeadline: node.isDeadline)
                Text("\(course.displayShortName) · \(node.title)")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(node.subtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(node.isDone ? "Als offen markieren" : "Abhaken")
        .contextMenu { PlanMenuButton(node: node) }
    }
}
