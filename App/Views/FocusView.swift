import SemesterCore
import SwiftData
import SwiftUI

/// Fokus-Modus: die vorgenommenen Sachen und Termine eines Tags nacheinander abarbeiten.
/// Rückstand und alles andere bleiben ausgeblendet.
struct FocusView: View {
    let semester: Semester
    let day: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.today) private var today
    @State private var currentID: PersistentIdentifier?
    @State private var skipped: Set<PersistentIdentifier> = []
    @State private var startedAt = Date.now
    @State private var doneInSession = 0

    var body: some View {
        let items = semester.focusItems(on: day)
        let done = items.filter(\.isDone).count
        let current = currentItem(in: items)
        VStack(spacing: 0) {
            header(done: done, total: items.count)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                Group {
                    if items.isEmpty {
                        emptyState
                    } else if let current {
                        card(for: current, items: items)
                    } else {
                        finished(total: items.count)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(28)
                Divider()
                queue(items, current: current)
                    .frame(width: 280)
            }
        }
        .frame(minWidth: 700, idealWidth: 860, minHeight: 460, idealHeight: 560)
        .onAppear { startedAt = .now }
    }

    // MARK: Teile

    private func header(done: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "scope")
                    .font(.title2)
                    .foregroundStyle(Color.plan)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Fokus")
                        .font(.title2.bold())
                    Text(Calendar.semester.isDate(day, inSameDayAs: today) ? "Heute, \(DayFormat.full(day))" : DayFormat.full(day))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(done) von \(total) erledigt")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Button("Beenden") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            PlanBar(fraction: total == 0 ? 0 : Double(done) / Double(total))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func card(for item: FocusItem, items: [FocusItem]) -> some View {
        let color = item.course?.color ?? Color.plan
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                if let course = item.course {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(course.name)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(isTodo(item) ? "Allgemein" : "Eigene Aufgabe")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(kindLabel(item))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(.separator))
            }

            Text(item.title)
                .font(.system(size: 34, weight: .bold))
                .lineLimit(3)

            if let node = item.node {
                if let topic = node.topicDetail {
                    Text(topic)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    if let dateText = node.dateText {
                        Label(dateText, systemImage: node.isDeadline ? "flag" : "calendar")
                            .foregroundStyle(node.isDeadline ? Color.red : Color.secondary)
                    }
                    if let hint = hintText(node) {
                        Text(hint.text)
                            .fontWeight(hint.isUrgent ? .semibold : .regular)
                            .foregroundStyle(hint.isUrgent ? Color.red : Color.secondary)
                    }
                }
                if let note = node.note, !note.isEmpty {
                    Text(MarkdownInline.attributed(note))
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                Button {
                    withAnimation(.snappy) { complete(item, items: items) }
                } label: {
                    Label("Erledigt", systemImage: "checkmark")
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
                .tint(color)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

                Button {
                    withAnimation(.snappy) { skip(item, items: items) }
                } label: {
                    Label("Später", systemImage: "arrow.uturn.forward")
                }
                .controlSize(.large)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("Überspringen und ans Ende stellen (→)")

                Spacer(minLength: 0)
                // Nur, wenn Platz ist; umbrechen sähe unruhig aus.
                ViewThatFits(in: .horizontal) {
                    Text("↩ erledigt · → später · esc beenden").fixedSize()
                    Text("↩ · → · esc").fixedSize()
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help("↩ erledigt · → später · esc beenden")
            }
        }
    }

    private func finished(total: Int) -> some View {
        let minutes = max(1, Int(Date.now.timeIntervalSince(startedAt) / 60))
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.checkedOff)
            Text("Alles erledigt")
                .font(.largeTitle.bold())
            Text((doneInSession > 0 ? "\(doneInSession) in dieser Runde abgehakt, in \(minutes) min. " : "")
                 + "Der Tag ist geschafft (\(counted(total, "Eintrag", "Einträge"))).")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Fertig") { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Für diesen Tag ist nichts gesetzt.")
                .font(.title3.weight(.semibold))
            Text("Nimm dir im Kalender oder im Tagesplan etwas vor, dann kannst du es hier abarbeiten.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func queue(_ items: [FocusItem], current: FocusItem?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Reihenfolge")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                ForEach(items) { item in
                    let isCurrent = item.id == current?.id
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.snappy) { item.setDone(!item.isDone) }
                        } label: {
                            Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.isDone ? (item.course?.color ?? Color.plan) : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.course.map { "\($0.displayShortName) · \(item.title)" } ?? item.title)
                                .fontWeight(isCurrent ? .semibold : .regular)
                                .lineLimit(1)
                            if case .appointment = item {
                                Text("Termin des Tags")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                        Spacer(minLength: 0)
                        if skipped.contains(item.id), !item.isDone {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Später")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(isCurrent ? Color.plan.opacity(0.14) : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !item.isDone else { return }
                        skipped.remove(item.id)
                        currentID = item.id
                    }
                }
            }
            .padding(12)
        }
        .background(.background.secondary)
    }

    // MARK: Ablauf

    /// Das gewählte, sonst das erste Offene, das nicht auf später geschoben ist, sonst das erste Geschobene.
    private func currentItem(in items: [FocusItem]) -> FocusItem? {
        let open = items.filter { !$0.isDone }
        if let currentID, let chosen = open.first(where: { $0.id == currentID }) { return chosen }
        return open.first { !skipped.contains($0.id) } ?? open.first
    }

    private func complete(_ item: FocusItem, items: [FocusItem]) {
        item.setDone(true)
        doneInSession += 1
        skipped.remove(item.id)
        currentID = next(after: item, in: items)
    }

    private func skip(_ item: FocusItem, items: [FocusItem]) {
        skipped.insert(item.id)
        currentID = next(after: item, in: items)
    }

    /// Das nächste Offene nach `item` in der Reihenfolge; Geschobenes erst, wenn sonst nichts mehr da ist.
    private func next(after item: FocusItem, in items: [FocusItem]) -> PersistentIdentifier? {
        let open = items.filter { !$0.isDone && $0.id != item.id }
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return open.first?.id }
        let ordered = items[(index + 1)...].filter { !$0.isDone } + items[..<index].filter { !$0.isDone }
        if let fresh = ordered.first(where: { !skipped.contains($0.id) }) { return fresh.id }
        if let first = ordered.first {
            // Nur noch Geschobenes übrig: zweite Runde.
            skipped.removeAll()
            return first.id
        }
        return nil
    }

    private func isTodo(_ item: FocusItem) -> Bool {
        if case .plan(let plan) = item { return plan.todo != nil }
        return false
    }

    private func kindLabel(_ item: FocusItem) -> String {
        switch item {
        case .appointment(_, let node): node.isDeadline ? "Frist des Tags" : "Termin des Tags"
        case .plan(let plan): plan.node != nil ? "vorgenommen" : plan.todo?.isHomework == true ? "Hausaufgabe" : plan.todo != nil ? "Todo" : "eigene Aufgabe"
        }
    }

    private func hintText(_ node: Node) -> (text: String, isUrgent: Bool)? {
        guard !node.isDone else { return nil }
        let status = node.status(today: today)
        if node.isDeadline, let date = node.date {
            return ("Frist " + DayFormat.relative(date, today: today), node.isUrgentDeadline(today: today))
        }
        return status == .overdue ? ("im Rückstand", false) : nil
    }
}
