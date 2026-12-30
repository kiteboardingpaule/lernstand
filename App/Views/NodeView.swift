import SemesterCore
import SwiftData
import SwiftUI

/// Ein Glied der Kette: Kreis zum Abhaken, Titel, Untertitel. Klick auf den Text öffnet den Editor.
struct NodeView: View {
    @Bindable var node: Node
    let color: Color
    let isFirst: Bool
    let isLast: Bool
    var isOutOfOrder = false

    static let width: CGFloat = 76

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var isEditing = false

    var body: some View {
        let status = node.status(today: today)
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                connector(visible: !isFirst, active: status == .done)
                Button { toggle() } label: {
                    NodeCircle(status: status, color: color, isDeadline: node.isDeadline)
                        .overlay(alignment: .topTrailing) {
                            if node.semester?.planItem(for: node, on: today) != nil {
                                PlannedMarker().offset(x: 3, y: -3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(node.isDone ? "Als offen markieren" : "Abhaken")
                .accessibilityLabel("\(node.title) abhaken")
                connector(visible: !isLast, active: status == .done)
            }

            VStack(spacing: 1) {
                Text(node.title)
                    .font(.caption.weight(.semibold))
                    .strikethrough(!node.counts && !node.isDone)
                    .foregroundStyle(status.isRed(isDeadline: node.isDeadline) ? Color.red : Color.primary)
                Text(chainSubtitle)
                    .font(.caption2)
                    .foregroundStyle(isOutOfOrder ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(height: 40, alignment: .top)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .onTapGesture { isEditing = true }
        }
        .frame(width: Self.width)
        .help(tooltip)
        .contextMenu {
            Button(node.isDone ? "Als offen markieren" : "Abhaken") { toggle() }
            PlanMenuButton(node: node)
            SkipMenuButton(node: node)
            if node.isCancelled {
                Button("Findet doch statt") { withAnimation(.snappy) { node.isCancelled = false } }
            } else if let channel = node.channel {
                Button(channel.isExtra(node) ? "Zusatztermin entfernen" : channel.usesShifting ? "Fällt aus (Nummern rücken nach)" : "Ausgefallen") {
                    withAnimation(.snappy) { channel.cancel(node, in: context) }
                }
            }
            Divider()
            Button("Bearbeiten …") { isEditing = true }
        }
        .popover(isPresented: $isEditing, arrowEdge: .bottom) {
            NodeEditor(node: node)
        }
    }

    private func toggle() {
        withAnimation(.snappy) { node.setDone(!node.isDone) }
    }

    /// Uhrzeit immer in der zweiten Zeile, sonst bricht sie je nach Datum mal um und mal nicht.
    private var chainSubtitle: String {
        guard node.trimmedTopic == nil, let date = node.date, let time = node.time else { return node.subtitle }
        return DayFormat.short(date) + "\n" + time.string
    }

    private func connector(visible: Bool, active: Bool) -> some View {
        Rectangle()
            .fill(visible ? (active ? color.opacity(0.7) : Color.secondary.opacity(0.25)) : .clear)
            .frame(height: 2)
            .frame(maxWidth: .infinity)
    }

    private var tooltip: String {
        var lines = [node.title]
        if let topic = node.trimmedTopic { lines.append(topic) }
        if let dateText = node.dateText {
            let isRelease = node.channel?.hasRelease ?? false
            lines.append((isRelease ? "Freigeschaltet ab " : "") + dateText
                + (node.channel?.isExtra(node) == true ? " (Zusatztermin)" : node.dateOverridden ? " (verschoben)" : ""))
            if isRelease, !node.isDone, let start = node.overdueStart {
                lines.append("Zählt ab \(DayFormat.short(start)) zum Rückstand")
            }
        }
        if node.lostItsDate { lines.append("Bis zum Ende ist kein Termin mehr frei") }
        if isOutOfOrder { lines.append("Außer der Reihe: liegt nicht zwischen den Nachbarterminen") }
        if node.isCancelled { lines.append("Ausgefallen") }
        if node.isSkipped { lines.append("Weggelassen: zählt nicht mit") }
        if let note = node.note, !note.isEmpty { lines.append(note) }
        return lines.joined(separator: "\n")
    }
}

/// „Weglassen“ für alles, was für die Klausur nicht nötig ist, und zurück.
struct SkipMenuButton: View {
    let node: Node

    var body: some View {
        if node.isSkipped {
            Button("Doch machen (zählt wieder mit)") { withAnimation(.snappy) { node.isSkipped = false } }
        } else if node.isOpen {
            Button("Weglassen (zählt nicht mehr mit)") { withAnimation(.snappy) { node.skip() } }
        }
    }
}

struct NodeEditor: View {
    @Bindable var node: Node

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @Environment(\.dismiss) private var dismiss
    @State private var allowOutOfOrder = false

    var body: some View {
        Form {
            Section {
                TextField("Thema", text: Binding(
                    get: { node.topic ?? "" },
                    set: { node.topic = $0.isEmpty ? nil : $0 }
                ), prompt: Text("z. B. Euler-Gleichung"))
                TextField("Notiz", text: Binding(
                    get: { node.note ?? "" },
                    set: { node.note = $0.isEmpty ? nil : $0 }
                ), prompt: Text("optional"), axis: .vertical)
                .lineLimit(2...5)
            } header: {
                Text(node.title).font(.headline)
            }

            if let channel = node.channel, channel.kind != .unscheduled {
                let bounds = allowOutOfOrder ? nil : channel.dateBounds(for: node)
                let label = channel.kind == .deadlines ? "Frist" : "Datum"
                Section {
                    if let bounds {
                        DatePicker(label, selection: dateBinding(in: channel), in: bounds, displayedComponents: .date)
                    } else {
                        DatePicker(label, selection: dateBinding(in: channel), displayedComponents: .date)
                    }
                    Toggle("Außer der Reihe verschieben", isOn: $allowOutOfOrder)
                        .help("Erlaubt ein Datum vor dem vorherigen oder nach dem nächsten Termin.")
                    if node.dateOverridden, !channel.isExtra(node) {
                        Button("Auf geplanten Termin zurücksetzen") {
                            node.dateOverridden = false
                            channel.rebuildNodes(in: context)
                        }
                    }
                } footer: {
                    if !allowOutOfOrder, channel.dateBounds(for: node) != nil {
                        Text("Verschieben geht bis zum vorherigen bzw. nächsten Termin." + (channel.usesRules ? " Landet er auf dem Tag des nächsten, rücken die folgenden nach." : ""))
                    }
                }
            }

            Section {
                Toggle("Erledigt", isOn: Binding(get: { node.isDone }, set: { node.setDone($0) }))
                PlanMenuButton(node: node)
                SkipMenuButton(node: node)
                if let channel = node.channel, channel.usesShifting, !node.isCancelled {
                    Button(channel.isExtra(node) ? "Zusatztermin entfernen" : "Fällt aus, Nummern rücken nach") {
                        dismiss()
                        withAnimation(.snappy) { channel.cancel(node, in: context) }
                    }
                } else {
                    Toggle("Ausgefallen", isOn: $node.isCancelled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func dateBinding(in channel: Channel) -> Binding<Date> {
        Binding(
            get: { node.date ?? today },
            set: { newValue in
                // Nach hinten verschoben, rücken die folgenden Termine gleich mit.
                channel.move(node, to: newValue, in: context)
            }
        )
    }
}

/// Ausgefallener Tag in der Kette; Klick auf den Kreis nimmt den Ausfall zurück.
struct CancelledSlotView: View {
    let date: Date
    let isFirst: Bool
    let isLast: Bool
    let onRestore: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                connector(visible: !isFirst)
                Button(action: onRestore) {
                    NodeCircle(status: .cancelled, color: .secondary, size: 18)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Findet doch statt: Nummern rücken zurück")
                connector(visible: !isLast)
            }
            VStack(spacing: 1) {
                Text("Ausfall")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(DayFormat.short(date))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .strikethrough()
            }
            .frame(height: 40, alignment: .top)
        }
        .frame(width: NodeView.width)
        .contextMenu {
            Button("Findet doch statt", action: onRestore)
        }
    }

    private func connector(visible: Bool) -> some View {
        Rectangle()
            .fill(visible ? Color.secondary.opacity(0.25) : .clear)
            .frame(height: 2)
            .frame(maxWidth: .infinity)
    }
}
