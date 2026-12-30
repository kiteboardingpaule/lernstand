import SemesterCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Woche mit Uhrzeiten, bedient wie der Kalender von Apple: aufziehen legt an, ziehen verschiebt, am Rand ziehen
/// ändert die Dauer. Aus der Leiste rechts lässt sich alles Offene auf eine Uhrzeit ziehen.
struct WeekView: View {
    let semester: Semester
    @Binding var selectedDay: Date
    /// Öffnet den Tag in der Monatsansicht.
    let openDay: (Date) -> Void

    @Environment(\.today) private var today
    @Environment(\.modelContext) private var context
    @AppStorage("weekShowsPool") private var showsPool = true
    @AppStorage(AppSettings.weekStartsOnSundayKey) private var startsOnSunday = false

    @State private var editedDay: Date?
    @State private var dropDay: Date?
    @State private var zoom: WeekZoom

    static let axisWidth: CGFloat = 46

    init(semester: Semester, selectedDay: Binding<Date>, zoom: WeekZoom? = nil, openDay: @escaping (Date) -> Void) {
        self.semester = semester
        _selectedDay = selectedDay
        _zoom = State(initialValue: zoom ?? WeekZoom())
        self.openDay = openDay
    }

    var body: some View {
        let calendar = Calendar.semester
        let first = calendar.startOfDisplayedWeek(for: selectedDay, startingOnSunday: startsOnSunday)
        let days = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: first)! }
        let items = WeekItem.items(for: semester, days: days, today: today)

        VStack(alignment: .leading, spacing: 0) {
            navigation(first: first, last: days[6])
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            if CalendarSync.shared.permission != .granted {
                CalendarAccessHint()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        Color.clear.frame(width: Self.axisWidth, height: 1)
                        ForEach(Array(days.enumerated()), id: \.element) { index, day in
                            dayHeader(day, allDay: items.filter { $0.slot.column == index && $0.isAllDay })
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, 12)
                    Divider()
                    WeekGrid(semester: semester, days: days, items: items.filter { !$0.isAllDay }, zoom: zoom, openDay: openDay)
                }
                if showsPool {
                    Divider()
                    PlanPool(semester: semester, days: days)
                        .frame(width: 250)
                }
            }
        }
    }

    // MARK: Kopf

    private func navigation(first: Date, last: Date) -> some View {
        HStack(spacing: 10) {
            Text("\(DayFormat.short(first)) bis \(DayFormat.long(last))")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Spacer()
            ZoomControls(zoom: zoom)
            CalendarFilterMenu()
            Button { shift(-7) } label: { Image(systemName: "chevron.left") }.help("Vorige Woche")
            Button("Heute") { selectedDay = Calendar.semester.startOfDay(for: today) }
            Button { shift(7) } label: { Image(systemName: "chevron.right") }.help("Nächste Woche")
            Button { withAnimation(.snappy) { showsPool.toggle() } } label: { Image(systemName: "sidebar.right") }
                .help(showsPool ? "Leiste zum Einplanen ausblenden" : "Leiste zum Einplanen einblenden")
                .accessibilityLabel("Leiste zum Einplanen")
        }
        .buttonStyle(.borderless)
    }

    private func shift(_ days: Int) {
        selectedDay = Calendar.semester.date(byAdding: .day, value: days, to: selectedDay) ?? selectedDay
    }

    private func clear(_ day: Date) {
        withAnimation(.snappy) {
            semester.clearDay(day, today: today)
            showsPool = true   // Von dort kommt gleich alles zurück.
        }
    }

    private func isPast(_ day: Date) -> Bool { day < Calendar.semester.startOfDay(for: today) }

    private func dayHeader(_ day: Date, allDay: [WeekItem]) -> some View {
        let isToday = Calendar.semester.isDate(day, inSameDayAs: today)
        let settings = semester.calendarSync
        let hasOwn = settings.hasOwnTime(on: day) || settings.isOff(day) || settings.isManual(day) || semester.catchUp.hasOwnChoice(on: day)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Button { editedDay = day } label: {
                    HStack(spacing: 4) {
                        Text(DayFormat.short(day))
                            .fontWeight(isToday ? .bold : .medium)
                            .foregroundStyle(isToday ? Color.accentColor : isPast(day) ? Color.secondary : Color.primary)
                            .lineLimit(1)
                            .fixedSize()
                        if !isPast(day) {
                            Image(systemName: hasOwn ? "slider.horizontal.3" : "ellipsis")
                                .font(.caption)
                                .foregroundStyle(hasOwn ? Color.plan : Color.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isPast(day) ? "Tag ansehen" : "Lernzeit und \(semester.mode.catchUp) für diesen Tag. Hierher gezogen, kommt etwas ohne feste Uhrzeit in den Tagesplan.")
                .popover(isPresented: Binding(get: { editedDay == day }, set: { if !$0, editedDay == day { editedDay = nil } }), arrowEdge: .bottom) {
                    DayPopover(semester: semester, day: day, openDay: openDay) { editedDay = nil }
                        .environment(\.today, today)
                }
                if semester.canClear(day, today: today) {
                    Button { clear(day) } label: {
                        // In schmalen Spalten nur das Symbol.
                        ViewThatFits(in: .horizontal) {
                            Label("Leeren", systemImage: "eraser").labelStyle(.titleAndIcon).fixedSize()
                            Image(systemName: "eraser")
                        }
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.plan.opacity(0.25)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Tag leeren: Alles Offene bleibt im Tagesplan, und du ziehst es rechts aus „Einplanen“ dorthin, wo es passt. ⌘Z macht es rückgängig.")
                    .accessibilityLabel("\(DayFormat.short(day)) leeren")
                }
                Spacer(minLength: 0)
            }
            .frame(height: 20)
            ForEach(allDay.prefix(3)) { item in
                Text(item.title)
                    .font(.caption)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(item.color.opacity(0.25)))
                    .help(item.tooltip)
            }
            if allDay.count > 3 {
                Text("+\(allDay.count - 3) weitere").font(.caption2).foregroundStyle(.secondary)
                    .help(allDay.dropFirst(3).map(\.title).joined(separator: "\n"))
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 5).fill(dropDay == day ? Color.plan.opacity(0.25) : .clear))
        .onDrop(of: [PlanDrag.type], delegate: DayDropDelegate(isAllowed: !isPast(day), isTargeted: { dropDay = $0 ? day : (dropDay == day ? nil : dropDay) }) { source in
            withAnimation(.snappy) { _ = semester.place(source, on: day, at: nil, today: today, in: context) }
        })
    }

}

/// Einstellungen und Inhalt eines Tags, am Tageskopf und am Lernblock.
struct DayPopover: View {
    let semester: Semester
    let day: Date
    let openDay: (Date) -> Void
    let close: () -> Void

    @Environment(\.today) private var today

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(DayFormat.long(day)).font(.headline)
                Spacer()
                Button("Tag öffnen") {
                    close()
                    openDay(day)
                }
                .buttonStyle(.link)
            }
            if day < Calendar.semester.startOfDay(for: today) {
                Text("Der Tag ist vorbei.").foregroundStyle(.secondary)
            } else {
                if let block = semester.studyBlock(on: day, today: today) {
                    StudyBlockEditor(semester: semester, block: block)
                    Divider()
                }
                DayArrangement(semester: semester, day: day)
                DayStudySettings(semester: semester, day: day)
            }
        }
        .padding(16)
        .frame(width: 430)
    }
}

/// Abschnitt im fein eingeteilten Lernblock.
struct WeekSection: Identifiable {
    let id: PersistentIdentifier
    let title: String
    let time: String
    let top: CGFloat
    let height: CGFloat
    let color: Color
    let isDone: Bool
}

/// Die Fläche eines Termins.
struct WeekBlock: View {
    let item: WeekItem
    let slot: GridSlot
    let height: CGFloat
    let isDragged: Bool
    var isSelected = false
    var sections: [WeekSection] = []

    var body: some View {
        Group { if sections.isEmpty { plain } else { divided } }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(item.color, lineWidth: 2)
                }
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Links der orange Rand des Blocks, daneben ein Feld je Sache.
    private var divided: some View {
        ZStack(alignment: .topLeading) {
            Color.plan.opacity(isDragged || isSelected ? 0.45 : 0.14)
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 1) {
                    if section.height >= 11 {
                        Text(section.title).fontWeight(.semibold).strikethrough(section.isDone).lineLimit(1)
                    }
                    // Herangezoomt ist Platz für die genaue Zeit.
                    if section.height >= 32 {
                        Text(section.time).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .font(section.height >= 15 ? .caption : .system(size: 9))
                .padding(.leading, 5)
                .frame(maxWidth: .infinity, minHeight: max(2, section.height - 1.5), maxHeight: max(2, section.height - 1.5), alignment: .topLeading)
                .background(section.color.opacity(section.isDone ? 0.18 : 0.38))
                .clipShape(RoundedRectangle(cornerRadius: 2.5))
                .help("\(section.title)\n\(section.time)")
                .offset(y: section.top + 0.5)
            }
            .padding(.leading, 6)
            .padding(.trailing, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(Color.plan).frame(width: 3) }
        .overlay(alignment: .topTrailing) {
            if isDragged {
                Text(item.timeText(slot)).font(.caption2.weight(.semibold)).monospacedDigit().padding(3).background(.regularMaterial, in: .rect(cornerRadius: 3)).padding(2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .opacity(item.isFaded ? 0.5 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.35 : 0), radius: 6, y: 2)
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(item.title)
                .font(.caption.weight(.semibold))
                .strikethrough(item.isDone)
                .lineLimit(height > 40 ? 2 : 1)
            if height > 34 || isDragged {
                Text(item.timeText(slot)).font(.caption2).monospacedDigit().foregroundStyle(isDragged ? .primary : .secondary).lineLimit(1)
            }
            if height > 70, !item.notes.isEmpty {
                Text(item.notes).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, 3)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(item.color.opacity(isDragged || isSelected ? 0.55 : item.isMovable ? 0.3 : 0.16))
        .overlay(alignment: .leading) { Rectangle().fill(item.color).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .opacity(item.isFaded ? 0.5 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.35 : 0), radius: 6, y: 2)
    }
}

/// Termin, Lernzeit oder eine Sache mit eigener Uhrzeit in der Wochenansicht.
struct WeekItem: Identifiable {
    enum Content {
        case item(PlanItem)
        /// Die Lernzeit des Tags mit allem ohne eigene Uhrzeit.
        case studyBlock(StudyBlock)
        /// Aus anderen Kalendern oder Klausur und Frist: nur ansehen.
        case other
    }

    let id: String
    let title: String
    let notes: String
    let slot: GridSlot
    let isAllDay: Bool
    let color: Color
    let source: String
    let content: Content
    var isDone = false
    /// Der Tag erscheint nicht im Kalender.
    var isFaded = false

    var isMovable: Bool { if case .other = content { false } else { !isAllDay } }

    /// Für die Verteilung nebeneinander.
    var interval: DateInterval {
        DateInterval(start: Date(timeIntervalSinceReferenceDate: Double(slot.start * 60)), duration: Double(max(1, slot.minutes) * 60))
    }

    static func timeText(_ slot: GridSlot) -> String {
        func text(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60 % 24, minutes % 60) }
        return "\(text(slot.start)) – \(text(slot.end))"
    }

    func timeText(_ slot: GridSlot) -> String { isAllDay ? "ganztägig" : Self.timeText(slot) }

    var tooltip: String { [title, timeText(slot), notes, source].filter { !$0.isEmpty }.joined(separator: "\n") }

    @MainActor
    static func items(for semester: Semester, days: [Date], today: Date) -> [WeekItem] {
        let calendar = Calendar.semester
        let start = calendar.startOfDay(for: today)
        let end = calendar.date(byAdding: .day, value: 1, to: days[6])!
        // Ab heute gilt der Plan der App, auch wenn der Abgleich aus ist. Davor zeigt der Kalender, was drinstand.
        let foreign = CalendarSync.shared.events(from: days[0], to: end).filter { !$0.isOwn || $0.start < start }
        var result: [WeekItem] = []
        for (column, day) in days.enumerated() {
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            for event in foreign where event.start < next && (event.isAllDay ? event.end >= day : event.end > day || event.start == day) {
                let from = event.start <= day ? 0 : minutes(event.start)
                let to = event.end >= next ? 24 * 60 : minutes(event.end)
                result.append(WeekItem(id: "\(event.id)-\(column)", title: event.title, notes: "", slot: GridSlot(column: column, start: from, minutes: max(1, to - from)),
                                       isAllDay: event.isAllDay, color: event.color, source: event.calendarName, content: .other))
            }
        }

        var settings = semester.calendarSync
        let offDates = settings.offDates
        settings.offDates = []   // Hier trotzdem zeigen, nur blasser.
        let timed = semester.timedItems(today: today)
        var untimed: [String: PlanItem] = [:]
        for (day, items) in semester.calendarDays(today: today) where day >= days[0] && day < end {
            for (index, item) in items.filter({ $0.studyTime == nil }).enumerated() { untimed["lernen/\(BackupCodec.dayString(day))/\(index + 1)"] = item }
        }
        for entry in semester.calendarEntries(today: today, settings: settings) where entry.start >= days[0] && entry.start < end {
            guard let column = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: entry.start) }) else { continue }
            let from = entry.isAllDay ? 0 : minutes(entry.start)
            let length = entry.isAllDay ? 60 : min(Int(entry.end.timeIntervalSince(entry.start) / 60), 24 * 60 - from)
            let item = timed[entry.key] ?? untimed[entry.key]
            let isStudy = entry.key.hasPrefix("lernen/")
            let block = isStudy && item == nil ? semester.studyBlock(on: days[column], today: today) : nil
            let content: Content = if let item { .item(item) } else if let block { .studyBlock(block) } else { .other }
            let color: Color = if let item { item.course?.color ?? .plan } else if isStudy { .plan } else { Self.markColor(entry.title) }
            result.append(WeekItem(id: entry.key, title: entry.title, notes: entry.notes, slot: GridSlot(column: column, start: from, minutes: length),
                                   isAllDay: entry.isAllDay, color: color, source: CalendarSync.calendarName, content: content,
                                   isDone: item?.isLinkedDone ?? false, isFaded: offDates.contains(BackupCodec.dayString(days[column]))))
        }
        return result
    }

    private static func markColor(_ title: String) -> Color {
        if ExamKind.allCases.contains(where: { title.hasPrefix($0.name + ":") }) { return .exam }
        return title.hasPrefix("Hausaufgabe:") ? .homework : .red
    }

    private static func minutes(_ date: Date) -> Int {
        let parts = Calendar.semester.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

// MARK: - Ziehen aus der Leiste

/// Was gerade aus der Leiste gezogen wird. Steht hier statt in den Daten des Ziehens, damit die Vorschau es schon unterwegs kennt.
@MainActor
struct PlanDrag {
    let source: PlanSource
    let title: String

    static let type = UTType.json
    static var current: PlanDrag?

    static func begin(_ source: PlanSource, title: String) -> NSItemProvider {
        current = PlanDrag(source: source, title: title)
        return NSItemProvider(item: Data("{}".utf8) as NSData, typeIdentifier: type.identifier)
    }
}

/// Ablegen auf einer Uhrzeit, mit Vorschau unter dem Mauszeiger.
struct GridDropDelegate: DropDelegate {
    let columnWidth: CGFloat
    let hourHeight: CGFloat
    let step: Int
    let firstOpen: Int
    @Binding var slot: GridSlot?
    @Binding var isInBlock: Bool
    /// Platz des Lernblocks an dieser Stelle.
    let block: (Int, Double) -> GridSlot?
    /// `minute` nur beim Ablegen im Lernblock.
    let place: (PlanSource, GridSlot, Int?) -> Void

    private func target(_ info: DropInfo) -> (slot: GridSlot, minute: Int?)? {
        let column = Int(info.location.x / max(columnWidth, 1))
        guard (firstOpen..<7).contains(column) else { return nil }
        let minute = Double(info.location.y / hourHeight) * 60
        if let block = block(column, minute) { return (block, Int(minute)) }
        // Der Mauszeiger sitzt knapp unter der Oberkante.
        let length = min(max(PlanDrag.current?.source.estimatedMinutes ?? 60, 10), 24 * 60)
        return (.placed(column: column, at: minute - Double(8 / hourHeight) * 60, minutes: length, step: step), nil)
    }

    func validateDrop(info: DropInfo) -> Bool { PlanDrag.current != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = target(info)
        if slot != next?.slot { slot = next?.slot }
        if isInBlock != (next?.minute != nil) { isInBlock = next?.minute != nil }
        return DropProposal(operation: next == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { slot = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            slot = nil
            PlanDrag.current = nil
        }
        guard let target = target(info), let drag = PlanDrag.current else { return false }
        place(drag.source, target.slot, target.minute)
        return true
    }
}

/// Ablegen auf einem ganzen Tag, ohne Uhrzeit.
struct DayDropDelegate: DropDelegate {
    let isAllowed: Bool
    let isTargeted: (Bool) -> Void
    let place: (PlanSource) -> Void

    func validateDrop(info: DropInfo) -> Bool { isAllowed && PlanDrag.current != nil }
    func dropEntered(info: DropInfo) { isTargeted(true) }
    func dropExited(info: DropInfo) { isTargeted(false) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            isTargeted(false)
            PlanDrag.current = nil
        }
        guard let drag = PlanDrag.current else { return false }
        place(drag.source)
        return true
    }
}

// MARK: - Kalenderauswahl und Zugriff

/// Welche Kalender die App anzeigt und bei Überschneidungen beachtet.
struct CalendarFilterMenu: View {
    var body: some View {
        let sync = CalendarSync.shared
        let sources = sync.sources
        if !sources.isEmpty {
            Menu {
                ForEach(Dictionary(grouping: sources, by: \.account).sorted { $0.key < $1.key }, id: \.key) { account, calendars in
                    Section(account) {
                        ForEach(calendars) { source in
                            Toggle(source.name, isOn: Binding(
                                get: { !sync.hiddenCalendars.contains(source.id) },
                                set: { isOn in if isOn { sync.hiddenCalendars.remove(source.id) } else { sync.hiddenCalendars.insert(source.id) } }
                            ))
                        }
                    }
                }
            } label: {
                Label("Kalender", systemImage: "line.3.horizontal.decrease.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Welche Kalender hier erscheinen und bei Überschneidungen zählen")
        }
    }
}

/// Hinweis, solange die App die Kalender nicht lesen darf.
struct CalendarAccessHint: View {
    var body: some View {
        let sync = CalendarSync.shared
        HStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(.orange)
            Text(sync.permission == .denied ? "macOS lässt die App nicht an deine Kalender, deshalb fehlen deine Termine."
                 : "Deine Termine erscheinen hier, sobald du den Zugriff auf den Kalender erlaubst.")
            Spacer(minLength: 8)
            if sync.permission == .denied {
                Button("Systemeinstellungen öffnen") { sync.openPrivacySettings() }
            } else {
                Button("Erlauben …") { Task { await sync.requestAccess() } }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.35)))
    }
}
