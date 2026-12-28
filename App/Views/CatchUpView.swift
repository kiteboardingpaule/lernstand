import SemesterCore
import SwiftData
import SwiftUI

/// Seite „Aufholplan“: Reicht die Zeit bis zu den Klausuren, und was kommt an welchem Tag dran?
struct CatchUpView: View {
    @Bindable var semester: Semester
    @Binding var selection: SidebarItem?

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today
    @State private var expanded: Set<PersistentIdentifier> = []
    @State private var confirmsRemoval = false

    private var start: Date { Semester.catchUpStart(today: today) }

    var body: some View {
        let settings = semester.catchUp
        let preview = semester.catchUpPreview(today: today, start: start, settings: settings)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(settings: settings, preview: preview)
                if preview.openCount == 0 {
                    Label("Bis zu den Klausuren ist nichts mehr offen.", systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                } else {
                    verdict(settings: settings, preview: preview)
                }
                settingsCard(settings)
                if !preview.courses.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Fächer nach Klausur", systemImage: "graduationcap")
                        ForEach(preview.courses) { item in
                            CatchUpCourseCard(item: item, isExpanded: expansion(item.id)) { selection = .course(item.course) }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Aufholplan")
        .confirmationDialog("Aufholplan herausnehmen?", isPresented: $confirmsRemoval) {
            Button("Herausnehmen", role: .destructive) { withAnimation(.snappy) { semester.removeCatchUp(today: today) } }
        } message: {
            Text("Alles, was der Aufholplan ab heute verteilt hat, verschwindet aus dem Tagesplan und aus deinem Kalender. Selbst Geplantes und Erledigtes bleibt.")
        }
    }

    // MARK: Teile

    private func header(settings: CatchUpSettings, preview: CatchUpPreview) -> some View {
        let isOutdated = settings.isActive && semester.differs(from: preview)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Aufholplan")
                    .font(.title.bold())
                Text(!settings.isActive ? "Noch nicht eingetragen. Unten siehst du die Vorschau."
                     : isOutdated ? "Es hat sich etwas geändert. Morgen verteilt die App neu, oder du machst es jetzt."
                     : "Steht im Tagesplan und wird jeden Tag nachgeführt.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if settings.isActive {
                Button("Herausnehmen") { confirmsRemoval = true }
                Button("Neu verteilen") { apply(preview) }
                    .disabled(!isOutdated)
            } else {
                Button("Aufholplan eintragen") { apply(preview) }
                    .buttonStyle(.borderedProminent)
                    .disabled(preview.assignments.isEmpty)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func apply(_ preview: CatchUpPreview) {
        withAnimation(.snappy) { semester.applyCatchUp(preview, today: today, in: context) }
    }

    @ViewBuilder
    private func verdict(settings: CatchUpSettings, preview: CatchUpPreview) -> some View {
        let missing = preview.unplacedCount
        let late = preview.lateCount
        let color: Color = missing > 0 ? .red : late > 0 ? .orange : .green
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(missing > 0 ? "Mit \(settings.perDay) am Tag " + (missing == 1 ? "passt eine Sache" : "passen \(missing) Sachen") + " nicht mehr."
                     : late > 0 ? "Mit \(settings.perDay) am Tag wird es knapp."
                     : "Mit \(settings.perDay) am Tag geht alles auf.")
            } icon: {
                Image(systemName: missing > 0 ? "xmark.octagon.fill" : late > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(color)
            }
            .font(.title3.weight(.semibold))
            Text(detail(settings: settings, preview: preview))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if missing > 0 || late > 0, let needed = preview.neededPerDay {
                Button("Auf \(needed) am Tag stellen") { withAnimation(.snappy) { update { $0.perDay = needed } } }
            }
        }
        .tintedCard(color)
    }

    private func detail(settings: CatchUpSettings, preview: CatchUpPreview) -> String {
        let from = Calendar.semester.isDate(preview.start, inSameDayAs: today) ? "ab heute" : "ab morgen"
        var parts = ["\(counted(preview.openCount, "Sache", "Sachen")) offen, verteilt \(from)." + (preview.lastDay.map { " Am \(DayFormat.short($0)) bist du durch." } ?? "")]
        if preview.lateCount > 0 {
            parts.append("\(preview.lateCount) davon erst in der Zeit, die zum Wiederholen gedacht ist.")
        }
        if let needed = preview.neededPerDay {
            if needed < settings.perDay {
                parts.append("Auch \(needed) am Tag \(needed == 1 ? "würde" : "würden") reichen.")
            } else if needed > settings.perDay {
                parts.append("Ab \(needed) am Tag geht alles auf. Oder du lässt etwas weg.")
            }
        } else {
            // Tage mit eigener Menge bleiben bei der Suche, wie sie sind.
            parts.append(settings.weekdayAmounts.isEmpty && settings.dateAmounts.isEmpty
                ? "Auch \(Semester.maxPerDay) am Tag reichen nicht. Lass weg, was für die Klausur nicht zählt."
                : "Mehr an den übrigen Tagen reicht nicht. Gib den Tagen mit eigener Menge mehr oder lass etwas weg.")
        }
        return parts.joined(separator: " ")
    }

    private func update(_ change: (inout CatchUpSettings) -> Void) { semester.updateCatchUp(change) }

    private func settingsCard(_ settings: CatchUpSettings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SteadyStepper(label: "Menge am Tag", value: Binding(get: { settings.perDay }, set: { value in update { $0.perDay = value } }),
                          range: 1...Semester.maxPerDay, suffix: "am Tag", isStrong: true)
                .help("Selbst Geplantes zählt mit: Hast du dir für einen Tag schon etwas vorgenommen, verteilt die App dort entsprechend weniger.")
            WeekdayPlanTable(semester: semester)
            Text("Einzelne Tage änderst du im Kalender in der Woche: Termin ziehen oder den Tag oben anklicken.")
                .font(.callout)
                .foregroundStyle(.secondary)
            SteadyStepper(label: "Tage zum Wiederholen", value: Binding(get: { settings.bufferDays }, set: { value in update { $0.bufferDays = value } }),
                          range: 0...21, suffix: (settings.bufferDays == 1 ? "Tag" : "Tage") + " zum Wiederholen vor jeder Klausur", isStrong: true)
            FreeDaysEditor(ranges: Binding(get: { settings.freeDays }, set: { value in update { $0.freeDays = value } }), today: today)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private func expansion(_ id: PersistentIdentifier) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) }, set: { isOn in
            withAnimation(.snappy) { if isOn { expanded.insert(id) } else { expanded.remove(id) } }
        })
    }
}

/// Zeiträume ohne Lernen: Weihnachten, Urlaub, Umzug.
private struct FreeDaysEditor: View {
    @Binding var ranges: [DayRange]
    let today: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(ranges.enumerated()), id: \.offset) { index, _ in
                HStack(spacing: 8) {
                    Text("Frei")
                    DatePicker("Von", selection: date(index, \.start), displayedComponents: .date).labelsHidden()
                    Text("bis")
                    DatePicker("Bis", selection: date(index, \.end), displayedComponents: .date).labelsHidden()
                    Button { if ranges.indices.contains(index) { ranges.remove(at: index) } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Wieder zum Lernen nutzen")
                }
            }
            Button("Freie Tage hinzufügen") {
                let day = Calendar.semester.startOfDay(for: today)
                ranges.append(DayRange(start: day, end: day))
            }
            .buttonStyle(.link)
        }
    }

    /// Ende und Anfang ziehen sich gegenseitig mit, damit der Zeitraum gültig bleibt.
    private func date(_ index: Int, _ keyPath: WritableKeyPath<DayRange, Date>) -> Binding<Date> {
        Binding(
            get: { ranges.indices.contains(index) ? ranges[index][keyPath: keyPath] : today },
            set: { value in
                guard ranges.indices.contains(index) else { return }
                var range = ranges[index]
                range[keyPath: keyPath] = Calendar.semester.startOfDay(for: value)
                if range.start > range.end {
                    if keyPath == \DayRange.start { range.end = range.start } else { range.start = range.end }
                }
                ranges[index] = range
            }
        )
    }
}

/// Ein Fach: Ampel, Tempo und aufgeklappt jede Sache mit ihrem Tag.
private struct CatchUpCourseCard: View {
    let item: CatchUpCourse
    @Binding var isExpanded: Bool
    let open: () -> Void

    @Environment(\.today) private var today

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isExpanded.toggle() } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(item.course.color).frame(width: 9, height: 9)
                            Text(item.course.name).font(.headline).lineLimit(1)
                            Spacer(minLength: 8)
                            badge
                        }
                        Text(facts)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { Button("Zum Fach", action: open) }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(item.entries) { row($0) }
                    let skipped = item.course.skippedNodes
                    if !skipped.isEmpty {
                        Text("Weggelassen")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)
                        ForEach(skipped) { node in
                            HStack(spacing: 8) {
                                name(node).strikethrough().foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Button("Doch machen") { withAnimation(.snappy) { node.isSkipped = false } }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(.leading, 20)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private var facts: String {
        func rate(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE"))) }
        let end = item.exam.map { "Klausur \(DayFormat.short($0.date)) (\(DayFormat.relative($0.date, today: today)))" } ?? "ohne Klausur, bis Vorlesungsende"
        var parts = [end, "\(item.entries.count) offen", "nötig \(rate(item.neededPerWeek)) pro Woche, zuletzt \(rate(item.pacePerWeek))"]
        if let last = item.lastDay { parts.append("fertig \(DayFormat.short(last))") }
        return parts.joined(separator: " · ")
    }

    private var badge: some View {
        let (text, symbol, color): (String, String, Color) = switch item.status {
        case .fits: ("im Tempo", "checkmark.circle.fill", .green)
        case .faster: ("mehr Tempo nötig", "hare.fill", .yellow)
        case .tight(let count): ("\(count) knapp", "exclamationmark.triangle.fill", .orange)
        case .tooMuch(let count): ("\(count) zu viel", "xmark.octagon.fill", .red)
        }
        return HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text)
        }
        .font(.callout)
        .fixedSize()
        .help(explanation)
    }

    private var explanation: String {
        switch item.status {
        case .fits: "Passt in den Plan, und dein Tempo der letzten 3 Wochen reicht."
        case .faster: "Passt in den Plan, aber du musst mehr schaffen als in den letzten 3 Wochen."
        case .tight: "Passt nur, wenn du die Zeit zum Wiederholen mit benutzt."
        case .tooMuch: "So viel passt bis zur Klausur nicht mehr in dein Pensum."
        }
    }

    private func row(_ entry: CatchUpEntry) -> some View {
        HStack(spacing: 8) {
            name(entry.node)
            Spacer(minLength: 8)
            Text(entry.day.map { DayFormat.short($0) } ?? "passt nicht")
                .monospacedDigit()
                .foregroundStyle(entry.day == nil ? Color.red : entry.isLate ? Color.orange : Color.secondary)
                .help(entry.isManual ? "Selbst geplant" : entry.isLate ? "In der Zeit zum Wiederholen" : "Vom Aufholplan verteilt")
            if entry.isManual {
                Image(systemName: "hand.point.up.left").foregroundStyle(.secondary).help("Selbst geplant")
            }
            Button("Weglassen") { withAnimation(.snappy) { entry.node.skip() } }
                .controlSize(.small)
                .help("Zählt dann nirgends mehr mit. Zurückholen kannst du es hier unten im Fach.")
        }
    }

    private func name(_ node: Node) -> some View {
        HStack(spacing: 6) {
            Text(node.title).fontWeight(.medium)
            if let topic = node.trimmedTopic { Text(topic).foregroundStyle(.secondary).lineLimit(1) }
            if node.isDeadline, let date = node.dateText { Text("Frist \(date)").foregroundStyle(.red).lineLimit(1) }
        }
    }
}
