import SemesterCore
import SwiftData
import SwiftUI

extension PlanCandidate {
    var course: Course? {
        switch self {
        case .node(let course, _): course
        case .todo(let todo): todo.course
        }
    }

    /// „VL 7“ oder der Text des Todos.
    var name: String {
        switch self {
        case .node(_, let node): node.title
        case .todo(let todo): todo.text
        }
    }

    var topic: String? { if case .node(_, let node) = self { node.topicDetail } else { nil } }

    /// „Num VL 7“
    var fullName: String { [course?.displayShortName, name].compactMap { $0 }.joined(separator: " ") }

    /// Jedes Wort der Suche kommt in Fach, Name oder Thema vor.
    func matches(_ query: String) -> Bool {
        let text = [course?.displayShortName, course?.name, name, topic].compactMap { $0 }.joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

extension Semester {
    /// Alles Offene einmal, in der Reihenfolge der Vorschläge.
    func openCandidates(today: Date) -> [PlanCandidate] {
        var seen: Set<PersistentIdentifier> = []
        return planSuggestions(today: today).flatMap(\.candidates).filter { seen.insert($0.id).inserted }
    }
}

/// Leiste neben der Woche: Offenes zum Reinziehen, oben das schon Vorgenommene ohne Uhrzeit.
struct PlanPool: View {
    let semester: Semester
    let days: [Date]

    @Environment(\.today) private var today
    @Environment(\.modelContext) private var context
    @State private var query = ""
    @State private var picker = SuggestionPicker()

    private static let limit = 6

    var body: some View {
        let filter = PlanFilter.shared
        let start = Calendar.semester.startOfDay(for: today)
        let loose = semester.calendarDays(today: today).filter { days.contains($0.day) && $0.day >= start }
            .flatMap(\.items).filter { $0.studyTime == nil && !$0.isLinkedDone && filter.allows($0.course) && (query.isEmpty || matches($0)) }
        let looseIDs = Set(loose.compactMap { $0.node?.persistentModelID ?? $0.todo?.persistentModelID })
        let groups = filter.apply(to: semester.planSuggestions(today: today), courses: semester.visibleCourses).compactMap { group -> PlanSuggestionGroup? in
            let candidates = group.candidates.filter { !looseIDs.contains($0.id) && (query.isEmpty || $0.matches(query)) }
            return candidates.isEmpty ? nil : PlanSuggestionGroup(title: group.title, systemImage: group.systemImage, candidates: candidates)
        }
        // Alles Sichtbare von oben nach unten, für ⇧-Klick und gemeinsames Ziehen.
        let shown = groups.map { group in (group: group, candidates: query.isEmpty ? picker.visible(group, limit: Self.limit) : group.candidates) }
        let rows: [(id: PersistentIdentifier, source: PlanSource)] = loose.map { ($0.persistentModelID, .item($0)) } + shown.flatMap(\.candidates).map { ($0.id, .candidate($0)) }
        let picked = rows.filter { picker.selection.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Einplanen").font(.headline)
                    Text("Zieh etwas auf eine Uhrzeit. Mit ⌘ oder ⇧ geklickt, ziehst du mehrere zusammen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                CatchUpOffer(semester: semester)
                TextField("Suchen", text: $query)
                    .textFieldStyle(.roundedBorder)
                PlanFilterBar(semester: semester)
                if !loose.isEmpty {
                    section("Aus dem Tagesplan (\(loose.count))", systemImage: "list.bullet.clipboard") {
                        ForEach(loose) { item in
                            PoolRow(course: item.course, title: item.title, detail: DayFormat.short(item.day), source: .item(item),
                                    fullName: [item.course?.displayShortName, item.title].compactMap { $0 }.joined(separator: " "),
                                    id: item.persistentModelID, rows: rows, picker: picker)
                        }
                    }
                }
                ForEach(shown, id: \.group.id) { group, candidates in
                    section("\(group.title) (\(group.candidates.count))", systemImage: group.systemImage) {
                        ForEach(candidates, id: \.listID) { candidate in
                            PoolRow(course: candidate.course, title: candidate.name,
                                    detail: semester.plannedDay(for: candidate, from: today).map { "geplant " + DayFormat.short($0) } ?? candidate.topic,
                                    source: .candidate(candidate), fullName: candidate.fullName, id: candidate.id, rows: rows, picker: picker)
                        }
                        if group.candidates.count > Self.limit, query.isEmpty {
                            Button(picker.expanded.contains(group.id) ? "Weniger zeigen" : "Alle \(group.candidates.count) zeigen") {
                                withAnimation(.snappy) { picker.toggleExpanded(group) }
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }
                    }
                }
                if loose.isEmpty, groups.isEmpty {
                    Text(!query.isEmpty ? "Nichts gefunden." : filter.isActive ? "In diesen Fächern ist nichts offen." : "Nichts Offenes mehr.").foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onExitCommand { picker.selection.select(only: nil) }
        .safeAreaInset(edge: .bottom) {
            SelectionBar(count: picked.count) { withAnimation(.snappy) { picker.selection.select(only: nil) } } actions: {
                Menu("Vornehmen für") {
                    ForEach(days.filter { $0 >= start }, id: \.self) { day in
                        Button(DayFormat.short(day)) {
                            withAnimation(.snappy) {
                                semester.place(picked.map(\.source), on: day, at: nil, today: today, in: context)
                                picker.selection.select(only: nil)
                            }
                        }
                    }
                }
                .fixedSize()
                .disabled(days.allSatisfy { $0 < start })
                .help("Ohne feste Uhrzeit, in die Lernzeit des Tags")
            }
        }
    }

    private func matches(_ item: PlanItem) -> Bool {
        let text = [item.course?.displayShortName, item.course?.name, item.title, item.detail].compactMap { $0 }.joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }

    private func section(_ title: String, systemImage: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

/// Eine Zeile zum Ziehen.
private struct PoolRow: View {
    let course: Course?
    let title: String
    let detail: String?
    let source: PlanSource
    let fullName: String
    let id: PersistentIdentifier
    let rows: [(id: PersistentIdentifier, source: PlanSource)]
    let picker: SuggestionPicker

    @State private var isHovered = false

    var body: some View {
        let color = course?.color ?? .plan
        let isSelected = picker.selection.contains(id)
        let together = isSelected ? rows.filter { picker.selection.contains($0.id) } : []
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    if let course { Text(course.displayShortName).fontWeight(.semibold).foregroundStyle(color).fixedSize() }
                    Text(title).fontWeight(.medium).lineLimit(1)
                }
                if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 2)
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary).opacity(isHovered ? 1 : 0)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? Color.accentColor.opacity(0.3) : Color.secondary.opacity(isHovered ? 0.18 : 0.08)))
        .onClick { picker.selection.select(only: isSelected && picker.selection.count == 1 ? nil : id) } command: { picker.selection.toggle(id) } shift: { picker.selection.extend(to: id, in: rows.map(\.id)) }
        .onHover { isHovered = $0 }
        .pointerStyle(.grabIdle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onDrag {
            guard together.count > 1 else { return PlanDrag.begin(source, title: fullName) }
            return PlanDrag.begin(.many(together.map(\.source)), title: "\(together.count) Sachen")
        } preview: {
            Text(together.count > 1 ? "\(together.count) Sachen" : fullName)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.35)))
        }
        .help("Auf eine Uhrzeit ziehen, oder auf den Tag oben für „ohne Uhrzeit“")
    }
}

/// Solange der Aufholplan nicht eingetragen ist: gleich hier anbieten.
struct CatchUpOffer: View {
    let semester: Semester

    @Environment(\.today) private var today
    @Environment(\.modelContext) private var context

    var body: some View {
        let settings = semester.catchUp
        if !settings.isActive {
            let preview = semester.catchUpPreview(today: today, start: Semester.catchUpStart(today: today), settings: settings)
            if !preview.assignments.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Oder automatisch: Der \(semester.mode.catchUp) verteilt \(counted(preview.assignments.count, "offene Sache", "offene Sachen")) bis zu den \(semester.mode.exams).")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("\(semester.mode.catchUp) eintragen") { withAnimation(.snappy) { semester.applyCatchUp(preview, today: today, in: context) } }
                        .help("Lässt sich auf der Seite \(semester.mode.catchUp) wieder herausnehmen")
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.plan.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.plan.opacity(0.35)))
            }
        }
    }
}

/// Nach dem Aufziehen: tippen und mit ↩ eine eigene Aufgabe anlegen, oder etwas Offenes anklicken.
struct NewPlanEntry: View {
    let semester: Semester
    let day: Date
    let slot: GridSlot
    let choose: (PlanSource) -> Void

    @Environment(\.today) private var today
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        // Ohne Suchtext gilt der Filter der Leiste, beim Tippen wird überall gesucht.
        let candidates = text.isEmpty
            ? PlanFilter.shared.apply(to: semester.planSuggestions(today: today), courses: semester.visibleCourses).flatMap(\.candidates)
            : semester.openCandidates(today: today).filter { $0.matches(text) }
        VStack(alignment: .leading, spacing: 10) {
            Text("\(DayFormat.short(day)), \(WeekItem.timeText(slot))")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            TextField("Was steht an?", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .focused($isFocused)
                .onSubmit {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { choose(.text(clean)) }
                }
            if !candidates.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(candidates.prefix(40), id: \.listID) { candidate in
                            Button { choose(.candidate(candidate)) } label: {
                                HStack(spacing: 6) {
                                    if let course = candidate.course {
                                        Text(course.displayShortName).fontWeight(.semibold).foregroundStyle(course.color)
                                    }
                                    Text(candidate.name).fontWeight(.medium)
                                    if let topic = candidate.topic { Text(topic).foregroundStyle(.secondary) }
                                    Spacer(minLength: 0)
                                }
                                .lineLimit(1)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 190)
            }
            Text(text.isEmpty ? "Tippen für etwas Eigenes oder aus der Liste wählen." : "↩ legt „\(text)“ als eigene Aufgabe an.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { isFocused = true }
    }
}

/// Eine Sache mit eigener Uhrzeit: Name, von – bis, abhaken, entfernen.
struct PlanItemEditor: View {
    let semester: Semester
    @Bindable var item: PlanItem
    let close: () -> Void

    @Environment(\.today) private var today

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let course = item.course { Text(course.displayShortName).font(.headline).foregroundStyle(course.color) }
                if item.isFreeText {
                    TextField("Aufgabe", text: $item.text).textFieldStyle(.roundedBorder).onSubmit(close)
                } else {
                    Text(item.title).font(.headline).lineLimit(2)
                }
            }
            if let topic = item.node?.topicDetail { Text(topic).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 8) {
                Text(DayFormat.long(item.day))
                if let time = item.studyTime {
                    TimeRangeFields(time: Binding(get: { item.studyTime ?? time }, set: { item.studyTime = $0 }))
                }
            }
            .monospacedDigit()
            Toggle("Erledigt", isOn: Binding(get: { item.isLinkedDone }, set: { _ in withAnimation(.snappy) { item.toggle() } }))
                .toggleStyle(.checkbox)
            HStack {
                if item.studyTime != nil {
                    Button("Ohne feste Uhrzeit") {
                        close()
                        withAnimation(.snappy) { item.studyTime = nil }
                    }
                    .help("Kommt zurück in die Lernzeit des Tags")
                }
                Spacer()
                Button("Entfernen", role: .destructive) {
                    close()
                    withAnimation(.snappy) { semester.removeFromPlan(item) }
                }
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}
