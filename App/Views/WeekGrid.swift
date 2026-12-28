import SemesterCore
import SwiftData
import SwiftUI

/// Das Raster der Woche mit den Terminen: aufziehen, verschieben, Dauer ändern, ablegen, zoomen.
struct WeekGrid: View {
    let semester: Semester
    let days: [Date]
    let items: [WeekItem]
    @Bindable var zoom: WeekZoom
    let openDay: (Date) -> Void

    @Environment(\.today) private var today
    @Environment(\.modelContext) private var context

    /// Ein Klick wählt aus, erst der Doppelklick öffnet das Popover.
    @State private var selection = MultiSelection<String>()
    @State private var editedItem: String?
    /// Damit ⌫, ↩ und esc für den ausgewählten Termin gelten.
    @FocusState private var isFocused: Bool
    @State private var draft: GridSlot?
    /// Erst nach dem Loslassen fragt das Popover, was es werden soll.
    @State private var draftIsOpen = false
    @State private var drag: ActiveDrag?
    @State private var dropSlot: GridSlot?
    /// Landet das Gezogene im Lernblock statt auf einer eigenen Uhrzeit?
    @State private var dropsIntoBlock = false

    private static let edge: CGFloat = 7

    struct ActiveDrag: Equatable {
        enum Kind: Equatable {
            case move, start, end
            /// Linie unter einem Abschnitt im fein eingeteilten Lernblock.
            case divider(Int)
        }
        let id: String
        let kind: Kind
        let origin: GridSlot
        var slot: GridSlot
        /// Nur beim Ziehen einer Linie: die neuen Längen.
        var shares: [Int]?
        /// Ziehen alle Ausgewählten mit?
        var isGroup = false
    }

    var body: some View {
        // Erste Spalte, in der sich etwas planen lässt; 7 = ganze Woche vorbei.
        let firstOpen = days.firstIndex { $0 >= Calendar.semester.startOfDay(for: today) } ?? 7
        ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    HourAxis(zoom: zoom.grid)
                    GeometryReader { geometry in
                        let width = geometry.size.width / 7
                        ZStack(alignment: .topLeading) {
                            background(width: width, firstOpen: firstOpen)
                            let lanes = lanes(for: items)
                            ForEach(items) { item in
                                block(item, lane: lanes[item.id] ?? (0, 1), width: width, firstOpen: firstOpen)
                            }
                            if let dropSlot {
                                Group {
                                    if dropsIntoBlock { blockHighlight(dropSlot, width: width) } else { ghost(dropSlot, width: width, title: PlanDrag.current?.title ?? "") }
                                }
                                .offset(x: CGFloat(dropSlot.column) * width + 2, y: y(dropSlot.start))
                                .allowsHitTesting(false)
                                .zIndex(3)
                            }
                            if let draft { draftBlock(draft, width: width) }
                            nowLine(width: width)
                        }
                        .coordinateSpace(.named("week"))
                        .onDrop(of: [PlanDrag.type], delegate: GridDropDelegate(
                            columnWidth: width, hourHeight: zoom.hourHeight, step: zoom.grid.step, firstOpen: firstOpen, slot: $dropSlot, isInBlock: $dropsIntoBlock,
                            block: { column, minute in
                                items.first { item in
                                    guard case .studyBlock = item.content, item.slot.column == column else { return false }
                                    return Double(item.slot.start) <= minute && minute < Double(item.slot.end)
                                }?.slot
                            },
                            place: { source, slot, minute in
                                withAnimation(.snappy) {
                                    if let minute, let block = semester.studyBlock(on: days[slot.column], today: today) {
                                        semester.place(source, into: block, at: minute, today: today, in: context)
                                    } else {
                                        semester.place(source, on: days[slot.column], at: slot.time, today: today, in: context)
                                    }
                                }
                            }))
                    }
                    .frame(height: zoom.hourHeight * 24)
                }
                .padding(.trailing, 12)
        }
        .scrollPosition($zoom.position)
        .onScrollGeometryChange(for: CGPoint.self) { CGPoint(x: $0.containerSize.height, y: $0.contentOffset.y) } action: { _, now in
            zoom.viewport = now.x
            zoom.offset = now.y
        }
        .background { ZoomInput(zoom: zoom) }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onDeleteCommand(perform: removeSelected)
        .onExitCommand { selection.select(only: nil) }
        .onKeyPress(.return) {
            guard selection.count == 1, let id = selection.ids.first else { return .ignored }
            editedItem = id
            return .handled
        }
        .onAppear { zoom.scroll(toMinute: 7 * 60) }
        .overlay(alignment: .bottom) {
            let picked = selectedPlanItems
            if selection.count > 1 {
                SelectionBar(count: selection.count) { select(nil) } actions: {
                    if picked.isEmpty { Text("Ziehen verschiebt sie zusammen").foregroundStyle(.secondary) } else { PlanItemsActions(semester: semester, items: picked) { select(nil) } }
                }
                .frame(maxWidth: 480)
            }
        }
        .onChange(of: days) {
            selection.select(only: nil)
            draft = nil
            draftIsOpen = false
        }
    }

    private func lanes(for items: [WeekItem]) -> [String: (Int, Int)] {
        var result: [String: (Int, Int)] = [:]
        for (_, column) in Dictionary(grouping: items, by: \.slot.column) {
            for (item, lane) in zip(column, CalendarPlanner.lanes(column.map(\.interval))) { result[item.id] = (lane.lane, lane.count) }
        }
        return result
    }

    private func background(width: CGFloat, firstOpen: Int) -> some View {
        HourLines(zoom: zoom.grid, width: width, today: days.firstIndex { Calendar.semester.isDate($0, inSameDayAs: today) })
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("week"))
            .onChanged { value in
                let column = Int(value.startLocation.x / width)
                guard (firstOpen..<7).contains(column) else { return }
                selection.select(only: nil)
                draftIsOpen = false
                draft = .drawn(column: column, from: minutes(value.startLocation.y), to: minutes(value.location.y), step: zoom.grid.step)
            }
            .onEnded { _ in if draft != nil { draftIsOpen = true } })
        .onTapGesture { select(nil) }
        .simultaneousGesture(SpatialTapGesture(count: 2, coordinateSpace: .named("week")).onEnded { value in
            let column = Int(value.location.x / width)
            guard (firstOpen..<7).contains(column) else { return }
            draft = .placed(column: column, at: minutes(value.location.y - 5), step: zoom.grid.step)
            draftIsOpen = true
        })
        .accessibilityLabel("Wochenraster. Auf freier Fläche ziehen legt etwas an.")
    }

    private func minutes(_ y: CGFloat) -> Double { Double(y / zoom.hourHeight) * 60 }
    private func y(_ minutes: Int) -> CGFloat { CGFloat(minutes) / 60 * zoom.hourHeight }

    // MARK: Termine

    private func block(_ item: WeekItem, lane: (Int, Int), width: CGFloat, firstOpen: Int) -> some View {
        let isLeader = drag?.id == item.id
        // Von den Mitgezogenen zeigt jeder schon, wo er landet.
        let active = isLeader || (drag?.isGroup == true && item.isMovable && selection.contains(item.id)) ? drag : nil
        let slot = isLeader || active == nil ? active?.slot ?? item.slot
            : item.slot.offset(columns: active!.slot.column - active!.origin.column, minutes: active!.slot.start - active!.origin.start)
        let height = max(18, y(slot.minutes) - 1)
        // Beim Ziehen über die ganze Spaltenbreite und obenauf.
        let staysInLane = active == nil || active?.shares != nil
        let share = staysInLane ? (width - 3) / CGFloat(lane.1) : width - 3
        let x = CGFloat(slot.column) * width + 2 + (staysInLane ? CGFloat(lane.0) * share : 0)
        let isMoving = active.map { $0.shares == nil } ?? false
        return WeekBlock(item: item, slot: slot, height: height, isDragged: isMoving, isSelected: selection.contains(item.id), sections: sections(of: item, slot: slot, shares: active?.shares))
            .overlay(alignment: .top) { dividers(of: item, shares: active?.shares) }
            .overlay(alignment: .top) { handle(for: item, height: height) }
            .overlay(alignment: .bottom) { handle(for: item, height: height) }
            .frame(width: max(8, share - 2), height: height, alignment: .topLeading)
            .onClick { select(item.id) } command: { toggle(item.id) } shift: { toggle(item.id) }
            // Gleichzeitig statt danach: So wartet der einfache Klick nicht ab, ob noch ein zweiter kommt.
            .simultaneousGesture(TapGesture(count: 2).onEnded { editedItem = item.id })
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("week"))
                .onChanged { value in
                    if !selection.contains(item.id) { select(item.id) }
                    let top = y(item.slot.start)
                    let kind = drag?.id == item.id ? drag!.kind : kind(at: value.startLocation.y - top, height: max(18, y(item.slot.minutes) - 1), item: item)
                    let delta = minutes(value.translation.height)
                    if case .divider(let index) = kind {
                        guard case .studyBlock(let block) = item.content else { return }
                        let shares = BlockPlanner.movingEdge(index, by: delta, in: block.segments, total: block.time.minutes)
                        if drag?.shares != shares { drag = ActiveDrag(id: item.id, kind: kind, origin: item.slot, slot: item.slot, shares: shares) }
                        return
                    }
                    let next: GridSlot = switch kind {
                    case .move:
                        item.slot.moved(columns: Int((value.location.x / width).rounded(.down)) - Int((value.startLocation.x / width).rounded(.down)),
                                        minutes: delta, within: min(firstOpen, 6)...6, step: zoom.grid.step)
                    case .start: item.slot.resizedStart(by: delta, step: zoom.grid.step)
                    case .end: item.slot.resizedEnd(by: delta, step: zoom.grid.step)
                    case .divider: item.slot
                    }
                    let group = kind == .move ? movableSelection : []
                    if group.count > 1 {
                        let offset = GridSlot.groupOffset(of: group.map(\.slot), columns: next.column - item.slot.column, minutes: next.start - item.slot.start, within: min(firstOpen, 6)...6)
                        let slot = item.slot.offset(columns: offset.columns, minutes: offset.minutes)
                        if drag?.slot != slot || drag?.id != item.id { drag = ActiveDrag(id: item.id, kind: kind, origin: item.slot, slot: slot, isGroup: true) }
                        return
                    }
                    if drag?.slot != next || drag?.id != item.id { drag = ActiveDrag(id: item.id, kind: kind, origin: item.slot, slot: next) }
                }
                .onEnded { _ in
                    if let drag, drag.id == item.id {
                        if let shares = drag.shares, case .studyBlock(let block) = item.content {
                            block.setShares(shares)
                        } else if drag.slot != drag.origin {
                            if drag.isGroup {
                                commit(movableSelection, columns: drag.slot.column - drag.origin.column, minutes: drag.slot.start - drag.origin.start)
                            } else {
                                commit(item, to: drag.slot)
                            }
                        }
                    }
                    drag = nil
                }, isEnabled: item.isMovable)
            .popover(isPresented: Binding(get: { editedItem == item.id }, set: { if !$0, editedItem == item.id { editedItem = nil } }), arrowEdge: .trailing) {
                popover(for: item)
            }
            .contextMenu { menu(for: item) }
            .offset(x: x, y: y(slot.start))
            // Der ausgewählte liegt über denen, die er überschneidet.
            .zIndex(active != nil ? 2 : selection.contains(item.id) ? 1 : 0)
            .help(active == nil ? item.tooltip : "")
    }

    private func kind(at y: CGFloat, height: CGFloat, item: WeekItem) -> ActiveDrag.Kind {
        // Sehr kurze Termine lassen sich nur unten ziehen, sonst wären sie nicht mehr zu fassen.
        if y > height - Self.edge { return .end }
        if height > 30, y < Self.edge { return .start }
        if case .studyBlock(let block) = item.content, block.isDivided,
           let index = block.segments.firstIndex(where: { abs(self.y($0.end) - y) <= 4 }) { return .divider(index) }
        return .move
    }

    /// Abschnitte zum Zeichnen; leer, wenn der Block grob ist oder gerade im Ganzen gezogen wird und kürzer wird.
    private func sections(of item: WeekItem, slot: GridSlot, shares: [Int]?) -> [WeekSection] {
        guard case .studyBlock(let block) = item.content, block.isDivided else { return [] }
        let segments = BlockPlanner.segments(total: slot.minutes, shares: shares ?? block.items.map(\.share))
        return zip(block.items, segments).map { planItem, segment in
            WeekSection(id: planItem.persistentModelID, title: [planItem.course?.displayShortName, planItem.title].compactMap { $0 }.joined(separator: " "),
                        time: WeekItem.timeText(GridSlot(column: 0, start: slot.start + segment.start, minutes: segment.minutes)),
                        top: y(segment.start), height: y(segment.minutes), color: planItem.course?.color ?? .plan, isDone: planItem.isLinkedDone)
        }
    }

    /// Nur für den Mauszeiger über den Linien.
    @ViewBuilder
    private func dividers(of item: WeekItem, shares: [Int]?) -> some View {
        if case .studyBlock(let block) = item.content, block.isDivided {
            let segments = BlockPlanner.segments(total: block.time.minutes, shares: shares ?? block.items.map(\.share))
            ZStack(alignment: .top) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    if segment.end < block.time.minutes {
                        Color.clear.frame(height: 8).contentShape(Rectangle()).pointerStyle(.rowResize).offset(y: y(segment.end) - 4)
                    }
                }
            }
        }
    }

    /// Nur für den Mauszeiger; gezogen wird über die Geste des Termins.
    @ViewBuilder
    private func handle(for item: WeekItem, height: CGFloat) -> some View {
        if item.isMovable, height > 30 {
            Color.clear.frame(height: Self.edge).contentShape(Rectangle()).pointerStyle(.rowResize)
        }
    }

    private func commit(_ item: WeekItem, to slot: GridSlot) {
        withAnimation(.snappy(duration: 0.15)) { selection.select(only: move(item, to: slot)) }
    }

    private func commit(_ items: [WeekItem], columns: Int, minutes: Int) {
        // In Zugrichtung die vordersten zuerst: Sonst landete die Lernzeit von Montag in der von Dienstag, bevor die weiterzieht.
        let ordered = items.sorted { columns > 0 ? $0.slot.column > $1.slot.column : $0.slot.column < $1.slot.column }
        withAnimation(.snappy(duration: 0.15)) {
            selection.select(ordered.compactMap { move($0, to: $0.slot.offset(columns: columns, minutes: minutes)) })
        }
    }

    /// Gibt die Kennung zurück, unter der der Termin danach steht.
    private func move(_ item: WeekItem, to slot: GridSlot) -> String? {
        switch item.content {
        case .item(let planItem):
            semester.place(.item(planItem), on: days[slot.column], at: slot.time, today: today, in: context)
            return "sache/\(planItem.calendarKey)"
        case .studyBlock:
            semester.moveStudyBlock(from: days[item.slot.column], to: days[slot.column], time: slot.time, today: today, in: context)
            return "lernen/\(BackupCodec.dayString(days[slot.column]))"
        case .other:
            return nil
        }
    }

    private var movableSelection: [WeekItem] { items.filter { selection.contains($0.id) && $0.isMovable } }

    /// Ausgewählte einzelne Sachen, ohne Lernblöcke und Termine aus anderen Kalendern.
    private var selectedPlanItems: [PlanItem] {
        items.compactMap { item in if selection.contains(item.id), case .item(let planItem) = item.content { planItem } else { nil } }
    }

    @ViewBuilder
    private func popover(for item: WeekItem) -> some View {
        switch item.content {
        case .item(let planItem):
            PlanItemEditor(semester: semester, item: planItem) { editedItem = nil }
                .environment(\.today, today)
        case .studyBlock:
            DayPopover(semester: semester, day: days[item.slot.column], openDay: openDay) { editedItem = nil }
                .environment(\.today, today)
        case .other:
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                Text(item.timeText(item.slot)).monospacedDigit()
                Text(item.source).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: 320, alignment: .leading)
        }
    }

    @ViewBuilder
    private func menu(for item: WeekItem) -> some View {
        let picked = selectedPlanItems
        if picked.count > 1, selection.contains(item.id) {
            PlanItemsActions(semester: semester, items: picked) { select(nil) }
        } else {
            singleMenu(for: item)
        }
    }

    @ViewBuilder
    private func singleMenu(for item: WeekItem) -> some View {
        Button("Öffnen …") {
            select(item.id)
            editedItem = item.id
        }
        if case .item(let planItem) = item.content {
            Divider()
            Button(planItem.isLinkedDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { planItem.toggle() } }
            if planItem.studyTime != nil {
                Button("Ohne feste Uhrzeit (in die Lernzeit)") { withAnimation(.snappy) { planItem.studyTime = nil } }
            }
            Divider()
            Button("Entfernen") { withAnimation(.snappy) { semester.removeFromPlan(planItem) } }
        }
    }

    private func select(_ id: String?) {
        selection.select(only: id)
        isFocused = true
    }

    /// Im Raster gibt es keine Reihenfolge von oben nach unten, deshalb nehmen ⇧ und ⌘ beide einen Termin dazu oder weg.
    private func toggle(_ id: String) {
        selection.keep(only: items.map(\.id))
        selection.toggle(id)
        isFocused = true
    }

    /// ⌫ entfernt nur einzelne Sachen, nie einen ganzen Lernblock und nichts aus anderen Kalendern. ⌘Z holt sie zurück.
    private func removeSelected() {
        let picked = selectedPlanItems
        guard !picked.isEmpty else {
            NSSound.beep()
            return
        }
        withAnimation(.snappy) { for item in picked { semester.removeFromPlan(item) } }
        selection.select(only: nil)
    }

    // MARK: Neues und Vorschau

    /// Der Lernblock nimmt das Gezogene auf: nur ein Rahmen, damit sein Inhalt lesbar bleibt, und die Erklärung darüber.
    private func blockHighlight(_ slot: GridSlot, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).strokeBorder(Color.plan, lineWidth: 2.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.plan.opacity(0.12)))
            .frame(width: max(8, width - 5), height: max(18, y(slot.minutes) - 1))
            .overlay(alignment: .topLeading) {
                Text("In den Lernblock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.plan))
                    .offset(y: -20)
            }
    }

    private func ghost(_ slot: GridSlot, width: CGFloat, title: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.isEmpty ? "Neu" : title).font(.caption.weight(.semibold)).lineLimit(1)
            Text(WeekItem.timeText(slot)).font(.caption2).monospacedDigit()
        }
        .padding(.leading, 7)
        .padding(.vertical, 2)
        .frame(width: max(8, width - 5), height: max(18, y(slot.minutes) - 1), alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.plan.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.plan, lineWidth: 1.5))
    }

    private func draftBlock(_ slot: GridSlot, width: CGFloat) -> some View {
        ghost(slot, width: width, title: "")
            .popover(isPresented: Binding(get: { draftIsOpen }, set: { if !$0 { draftIsOpen = false; draft = nil } }), arrowEdge: .trailing) {
                NewPlanEntry(semester: semester, day: days[slot.column], slot: slot) { source in
                    let placed = withAnimation(.snappy) { semester.place(source, on: days[slot.column], at: slot.time, today: today, in: context) }
                    select(placed.map { "sache/\($0.calendarKey)" })
                    draftIsOpen = false
                    draft = nil
                }
                .environment(\.today, today)
            }
            .offset(x: CGFloat(slot.column) * width + 2, y: y(slot.start))
            .zIndex(3)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func nowLine(width: CGFloat) -> some View {
        if let index = days.firstIndex(where: { Calendar.semester.isDate($0, inSameDayAs: today) }) {
            TimelineView(.everyMinute) { timeline in
                let parts = Calendar.semester.dateComponents([.hour, .minute], from: timeline.date)
                Rectangle().fill(Color.red).frame(width: width, height: 1.5)
                    .offset(x: CGFloat(index) * width, y: y((parts.hour ?? 0) * 60 + (parts.minute ?? 0)))
            }
            .allowsHitTesting(false)
        }
    }
}

/// Uhrzeiten am Rand, je nach Zoom auch dazwischen.
private struct HourAxis: View {
    let zoom: GridZoom

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                ZStack(alignment: .topTrailing) {
                    ForEach(Array(stride(from: 0, to: 60, by: zoom.labelStep)), id: \.self) { minute in
                        if hour > 0 || minute > 0 {
                            Text(String(format: "%d:%02d", hour, minute))
                                .foregroundStyle(minute == 0 ? .secondary : .tertiary)
                                .offset(y: CGFloat(minute) / 60 * zoom.hourHeight - 7)
                        }
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .frame(width: WeekView.axisWidth - 6, height: zoom.hourHeight, alignment: .topTrailing)
            }
        }
        .padding(.trailing, 6)
    }
}

/// Linien und die Fläche für heute. Eine Zeichenfläche je Stunde: Ganz nah herangezoomt wäre eine einzige zu groß.
private struct HourLines: View {
    let zoom: GridZoom
    let width: CGFloat
    let today: Int?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                Canvas { canvas, size in
                    if let today {
                        canvas.fill(Path(CGRect(x: CGFloat(today) * width, y: 0, width: width, height: size.height)), with: .color(.accentColor.opacity(0.05)))
                    }
                    for column in 0..<7 {
                        canvas.fill(Path(CGRect(x: CGFloat(column) * width, y: 0, width: 1, height: size.height)), with: .color(.secondary.opacity(0.18)))
                    }
                    for minute in stride(from: 0, to: 60, by: zoom.lineStep) {
                        let strength = minute == 0 ? 0.24 : minute % 15 == 0 ? 0.12 : 0.06
                        canvas.fill(Path(CGRect(x: 0, y: CGFloat(minute) / 60 * zoom.hourHeight, width: size.width, height: 1)), with: .color(.secondary.opacity(strength)))
                    }
                }
                .frame(height: zoom.hourHeight)
            }
        }
    }
}
