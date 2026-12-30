import Foundation
import SemesterCore
import SwiftData

/// Eine Zeile im Fenster am Menüleisten-Symbol.
enum MenuBarEntry: Identifiable {
    case exam(Exam)
    case node(Course, Node)
    case homework(TodoItem)
    case plan(PlanItem)

    /// Woran das Häkchen hängt: Dieselbe Frist unter „Fristen“ und im Tagesplan hat dieselbe Kennung.
    var id: PersistentIdentifier {
        switch self {
        case .exam(let exam): exam.persistentModelID
        case .node(_, let node): node.persistentModelID
        case .homework(let todo): todo.persistentModelID
        case .plan(let item): item.node?.persistentModelID ?? item.todo?.persistentModelID ?? item.persistentModelID
        }
    }

    var course: Course? {
        switch self {
        case .exam(let exam): exam.liveCourse
        case .node(let course, _): course
        case .homework(let todo): todo.course
        case .plan(let item): item.course
        }
    }

    var isDone: Bool {
        switch self {
        case .exam: false
        case .node(_, let node): node.isDone
        case .homework(let todo): todo.isDone
        case .plan(let item): item.isLinkedDone
        }
    }

    func toggle() {
        switch self {
        case .exam: break
        case .node(_, let node): node.setDone(!node.isDone)
        case .homework(let todo): todo.setDone(!todo.isDone)
        case .plan(let item): item.toggle()
        }
    }
}

struct MenuBarSection: Identifiable {
    enum Kind: String, CaseIterable {
        case homework, exams, deadlines, plan, today, released, backlog

        func title(in mode: StudyMode) -> String {
            switch self {
            case .homework: "Hausaufgaben"
            case .exams: mode.exams
            case .deadlines: "Fristen"
            case .plan: "Tagesplan"
            case .today: "Heute"
            case .released: "Freigeschaltet"
            case .backlog: "Rückstand"
            }
        }

        var systemImage: String {
            switch self {
            case .homework: "book"
            case .exams: "graduationcap"
            case .deadlines: "flag"
            case .plan: "list.bullet.clipboard"
            case .today: "sun.max"
            case .released: "lock.open"
            case .backlog: "tray.full"
            }
        }

        /// So viele Zeilen stehen da, bevor „weitere“ aufgeklappt wird.
        var limit: Int {
            switch self {
            case .exams: 3
            case .deadlines: 5
            case .homework: 8
            case .plan: 12
            case .today, .released, .backlog: 8
            }
        }
    }

    let kind: Kind
    let entries: [MenuBarEntry]

    var id: Kind { kind }
}

extension Semester {
    /// Ist im Tagesplan nichts (mehr) offen? Nur dann zeigt das Menüleisten-Fenster den Rückstand.
    func isPlanCleared(on day: Date) -> Bool {
        plan(on: day).allSatisfy(\.isLinkedDone)
    }

    /// Inhalt des Menüleisten-Fensters.
    /// - Parameters:
    ///   - kept: Gerade hier Abgehaktes und wo es stand. Es bleibt stehen, damit nichts unter dem Mauszeiger wegrutscht.
    ///   - keepsBacklog: Rückstand auch bei gefülltem Tagesplan, solange gerade daraus geplant wird.
    @MainActor
    func menuBarSections(today: Date, filter: PlanFilter, kept: [PersistentIdentifier: MenuBarSection.Kind] = [:], keepsBacklog: Bool = false) -> [MenuBarSection] {
        let plan = plan(on: today)
        // Geplantes steht schon im Tagesplan.
        let planned = Set(plan.compactMap { $0.node?.persistentModelID })
        func nodes(_ kind: MenuBarSection.Kind, _ status: NodeStatus) -> [MenuBarEntry] {
            entries(today: today) { node, current in
                !node.isDeadline && !planned.contains(node.persistentModelID) && (current == status || kept[node.persistentModelID] == kind)
            }.map { .node($0.course, $0.node) }
        }

        // Ist sie für heute geplant, steht sie trotzdem hier, wie eine Frist.
        let homework = allHomework.filter { !$0.isDone || kept[$0.persistentModelID] != nil }.map(MenuBarEntry.homework)

        let all: [(MenuBarSection.Kind, [MenuBarEntry])] = [
            (.homework, homework),
            (.exams, upcomingExams(today: today).map { .exam($0) }),
            (.deadlines, entries(today: today) { node, _ in
                node.isDeadline && (node.isOpen || kept[node.persistentModelID] != nil)
            }.map { .node($0.course, $0.node) }),
            (.plan, plan.map { .plan($0) }.filter { !$0.isDone || kept[$0.id] != nil }),
            (.today, nodes(.today, .today)),
            (.released, nodes(.released, .available)),
            (.backlog, keepsBacklog || isPlanCleared(on: today) ? nodes(.backlog, .overdue) : []),
        ]
        return all.compactMap { kind, entries in
            let shown = entries.filter { filter.allows($0.course) }
            return shown.isEmpty ? nil : MenuBarSection(kind: kind, entries: shown)
        }
    }
}
