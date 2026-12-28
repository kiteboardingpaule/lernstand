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

    var topic: String? { if case .node(_, let node) = self { node.trimmedTopic } else { nil } }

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
    @State private var expanded: Set<String> = []

    private static let limit = 6

    var body: some View {
        let start = Calendar.semester.startOfDay(for: today)
        let loose = semester.calendarDays(today: today).filter { days.contains($0.day) && $0.day >= start }
            .flatMap(\.items).filter { $0.studyTime == nil && !$0.isLinkedDone && (query.isEmpty || matches($0)) }
        let looseIDs = Set(loose.compactMap { $0.node?.persistentModelID ?? $0.todo?.persistentModelID })
        let groups = semester.planSuggestions(today: today).compactMap { group -> PlanSuggestionGroup? in
            let candidates = group.candidates.filter { !looseIDs.contains($0.id) && (query.isEmpty || $0.matches(query)) }
            return candidates.isEmpty ? nil : PlanSuggestionGroup(title: group.title, systemImage: group.systemImage, candidates: candidates)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Einplanen").font(.headline)
                    Text("Zieh etwas auf eine Uhrzeit. Oder zieh im Kalender eine freie Stelle auf.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                CatchUpOffer(semester: semester)
                TextField("Suchen", text: $query)
                    .textFieldStyle(.roundedBorder)
                if !loose.isEmpty {
                    section("Ohne Uhrzeit", systemImage: "clock.badge.questionmark") {
                        ForEach(loose) { item in
                            PoolRow(course: item.course, title: item.title, detail: DayFormat.short(item.day), source: .item(item),
                                    fullName: [item.course?.displayShortName, item.title].compactMap { $0 }.joined(separator: " "))
                        }
                    }
                }
                ForEach(groups) { group in
                    let showsAll = expanded.contains(group.title) || !query.isEmpty
                    section("\(group.title) (\(group.candidates.count))", systemImage: group.systemImage) {
                        ForEach(showsAll ? group.candidates : Array(group.candidates.prefix(Self.limit)), id: \.listID) { candidate in
                            PoolRow(course: candidate.course, title: candidate.name,
                                    detail: semester.plannedDay(for: candidate, from: today).map { "geplant " + DayFormat.short($0) } ?? candidate.topic,
                                    source: .candidate(candidate), fullName: candidate.fullName)
                        }
                        if group.candidates.count > Self.limit, query.isEmpty {
                            Button(showsAll ? "Weniger zeigen" : "Alle \(group.candidates.count) zeigen") {
                                withAnimation(.snappy) { if showsAll { expanded.remove(group.title) } else { expanded.insert(group.title) } }
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }
                    }
                }
                if loose.isEmpty, groups.isEmpty {
                    Text(query.isEmpty ? "Nichts Offenes mehr." : "Nichts gefunden.").foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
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

    @State private var isHovered = false

    var body: some View {
        let color = course?.color ?? .plan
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
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(isHovered ? 0.18 : 0.08)))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .pointerStyle(.grabIdle)
        .onDrag { PlanDrag.begin(source, title: fullName) } preview: {
            Text(fullName)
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
                    Text("Oder automatisch: Der Aufholplan verteilt \(counted(preview.assignments.count, "offene Sache", "offene Sachen")) bis zu den Klausuren.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Aufholplan eintragen") { withAnimation(.snappy) { semester.applyCatchUp(preview, today: today, in: context) } }
                        .help("Lässt sich auf der Seite Aufholplan wieder herausnehmen")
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
        let candidates = semester.openCandidates(today: today).filter { text.isEmpty || $0.matches(text) }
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
            if let topic = item.node?.trimmedTopic { Text(topic).foregroundStyle(.secondary).lineLimit(2) }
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
