import SemesterCore
import SwiftData
import SwiftUI

/// Welche offenen Sachen beim Einplanen erscheinen und in welcher Reihenfolge. Gilt überall, wo etwas zum Vornehmen angeboten wird.
@MainActor
@Observable
final class PlanFilter {
    static let shared = PlanFilter()
    /// Eigene Auswahl für das Fenster am Menüleisten-Symbol, unabhängig vom Hauptfenster.
    static let menuBar = PlanFilter()

    enum Order: String, CaseIterable {
        case urgency, oldest, newest, course

        var name: String {
            switch self {
            case .urgency: "Nach Dringlichkeit"
            case .oldest: "Älteste zuerst"
            case .newest: "Neueste zuerst"
            case .course: "Nach Fach"
            }
        }
    }

    /// Nur diese Fächer; leer = alle. Bleibt bis zum Beenden der App, damit nicht Tage später etwas unbemerkt fehlt.
    private(set) var courses: Set<PersistentIdentifier> = []
    /// Auch Todos ohne Fach zeigen, wenn nach Fächern gefiltert wird.
    private(set) var includesGeneral = false

    private static let orderKey = "planOrder"
    var order = UserDefaults.standard.string(forKey: orderKey).flatMap(Order.init) ?? .urgency {
        didSet { if !AppSettings.isRunningTests { UserDefaults.standard.set(order.rawValue, forKey: Self.orderKey) } }
    }

    var isActive: Bool { !courses.isEmpty || includesGeneral }

    func toggle(_ course: Course?) {
        guard let id = course?.persistentModelID else { return includesGeneral.toggle() }
        if courses.remove(id) == nil { courses.insert(id) }
    }

    func isShown(_ course: Course?) -> Bool {
        course.map { courses.contains($0.persistentModelID) } ?? includesGeneral
    }

    func showAll() {
        courses = []
        includesGeneral = false
    }

    func allows(_ course: Course?) -> Bool { !isActive || isShown(course) }

    /// Gefiltert und sortiert. Nach Dringlichkeit bleiben die Gruppen (Fristen, Rückstand …), sonst entsteht eine Liste bzw. eine je Fach.
    func apply(to groups: [PlanSuggestionGroup], courses sorted: [Course]) -> [PlanSuggestionGroup] {
        let filtered = groups.compactMap { group -> PlanSuggestionGroup? in
            let candidates = group.candidates.filter { allows($0.course) }
            return candidates.isEmpty ? nil : PlanSuggestionGroup(title: group.title, systemImage: group.systemImage, candidates: candidates)
        }
        guard order != .urgency else { return filtered }
        var seen: Set<PersistentIdentifier> = []
        let all = filtered.flatMap(\.candidates).filter { seen.insert($0.id).inserted }
        switch order {
        case .urgency: return filtered
        case .oldest, .newest:
            // Ohne Datum lässt sich nichts einordnen: immer ans Ende.
            let dated = all.enumerated().filter { $0.element.date != nil }.sorted { lhs, rhs in
                let (left, right) = (lhs.element.date!, rhs.element.date!)
                return left == right ? lhs.offset < rhs.offset : order == .oldest ? left < right : left > right
            }.map(\.element)
            let result = dated + all.filter { $0.date == nil }
            return result.isEmpty ? [] : [PlanSuggestionGroup(title: order.name, systemImage: "calendar", candidates: result)]
        case .course:
            let general = all.filter { $0.course == nil }
            return sorted.compactMap { course in
                let own = all.enumerated().filter { $0.element.course === course }
                    .sorted { ($0.element.date ?? .distantFuture, $0.offset) < ($1.element.date ?? .distantFuture, $1.offset) }.map(\.element)
                return own.isEmpty ? nil : PlanSuggestionGroup(title: course.name, systemImage: "book.closed", candidates: own)
            } + (general.isEmpty ? [] : [PlanSuggestionGroup(title: "Allgemein", systemImage: "checklist", candidates: general)])
        }
    }
}

extension PlanCandidate {
    /// Termin, Frist oder Tag der Prüfung; Todos haben keinen, Hausaufgaben schon.
    var date: Date? {
        switch self {
        case .node(_, let node): node.date ?? (node.isTopic ? node.liveExam?.date : nil)
        case .todo(let todo): todo.dueDate
        }
    }
}

/// Fächer zum An- und Abwählen und die Sortierung.
struct PlanFilterBar: View {
    let semester: Semester

    var body: some View {
        let filter = PlanFilter.shared
        VStack(alignment: .leading, spacing: 8) {
            CourseFilterChips(semester: semester, filter: filter)
            Picker("Sortierung", selection: Binding(get: { filter.order }, set: { order in withAnimation(.snappy) { filter.order = order } })) {
                ForEach(PlanFilter.Order.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Reihenfolge der offenen Sachen")
        }
        .padding(.vertical, 2)
    }
}

/// Fächer zum An- und Abwählen; mehrere lassen sich zusammen zeigen.
struct CourseFilterChips: View {
    let semester: Semester
    let filter: PlanFilter

    var body: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            chip("Alle", color: .secondary, isOn: !filter.isActive, help: "Alle Fächer zeigen") { filter.showAll() }
            ForEach(semester.visibleCourses) { course in
                chip(course.displayShortName, color: course.color, isOn: filter.isShown(course), help: "Nur \(course.name) zeigen; mehrere lassen sich zusammen wählen") { filter.toggle(course) }
            }
            chip("Allgemein", color: .accentColor, isOn: filter.isShown(nil), help: "Todos und Aufgaben ohne Fach") { filter.toggle(nil) }
        }
    }

    private func chip(_ title: String, color: Color, isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2), action) } label: {
            // Platz für die fette Schrift bleibt immer, sonst rutschen die Knöpfe beim Anklicken.
            ZStack {
                Text(title).fontWeight(.semibold).hidden()
                Text(title).fontWeight(isOn ? .semibold : .regular)
            }
                .font(.callout)
                .foregroundStyle(isOn ? .primary : .secondary)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(isOn ? 0.35 : 0.1)))
                .overlay(Capsule().strokeBorder(color.opacity(isOn ? 0.9 : 0.3)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Auswahl und Aufgeklapptes einer Liste mit offenen Sachen.
@MainActor
@Observable
final class SuggestionPicker {
    var selection = MultiSelection<PersistentIdentifier>()
    var expanded: Set<String> = []

    func visible(_ group: PlanSuggestionGroup, limit: Int) -> [PlanCandidate] {
        expanded.contains(group.id) ? group.candidates : Array(group.candidates.prefix(limit))
    }

    func toggleExpanded(_ group: PlanSuggestionGroup) {
        if expanded.remove(group.id) == nil { expanded.insert(group.id) }
    }
}

extension View {
    /// Klick, ⌘-Klick und ⇧-Klick getrennt behandeln.
    func onClick(_ plain: @escaping () -> Void, command: @escaping () -> Void, shift: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: plain)
            .highPriorityGesture(TapGesture().modifiers(.command).onEnded(command))
            .highPriorityGesture(TapGesture().modifiers(.shift).onEnded(shift))
    }
}

/// Unten eingeblendet, solange etwas ausgewählt ist: wie viel, und was sich damit tun lässt.
struct SelectionBar<Actions: View>: View {
    let count: Int
    let clear: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        if count > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { label; Spacer(minLength: 8); actions; clearButton }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { label; Spacer(minLength: 8); clearButton }
                    HStack(spacing: 8) { actions }
                }
            }
            .padding(10)
            // Deckend: Darunter rollt die Liste durch.
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 9))
            .shadow(color: .black.opacity(0.25), radius: 5, y: 1)
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor.opacity(0.5)))
            .padding(10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var label: some View { Text("\(count) ausgewählt").fontWeight(.medium).monospacedDigit().fixedSize() }

    private var clearButton: some View {
        Button(action: clear) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .help("Auswahl aufheben")
            .accessibilityLabel("Auswahl aufheben")
    }
}
