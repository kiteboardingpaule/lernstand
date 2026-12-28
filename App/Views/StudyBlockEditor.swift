import SemesterCore
import SwiftData
import SwiftUI

/// Der Lernblock eines Tags: grob als Liste, oder fein mit einem Abschnitt je Sache.
/// Abschnitte lassen sich an den Linien länger und kürzer ziehen und als Ganzes umsortieren.
struct StudyBlockEditor: View {
    let semester: Semester
    let block: StudyBlock

    @Environment(\.today) private var today
    /// Während des Ziehens: Längen bzw. die angehobene Sache.
    @State private var draggedShares: [Int]?
    @State private var lifted: Lifted?

    private struct Lifted: Equatable {
        let index: Int
        var offset: CGFloat
    }

    private static let axis: CGFloat = 46

    var body: some View {
        let canDivide = semester.calendarSync.style != .allDay
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Lernblock").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if canDivide {
                    Picker("Einteilung", selection: Binding(get: { block.isDivided }, set: { isDivided in withAnimation(.snappy) { block.divide(isDivided) } })) {
                        Text("Grob").tag(false)
                        Text("Fein").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Fein: jede Sache mit eigenem Abschnitt. Im Kalender bleibt es ein Termin, die Zeiten stehen in der Notiz.")
                }
            }
            if canDivide, block.isDivided {
                timeline
                HStack {
                    Text("Linien ziehen: Länge. Sachen ziehen: Reihenfolge.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Gleichmäßig") { withAnimation(.snappy) { block.divideEvenly() } }
                        .controlSize(.small)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(block.items) { PlanRow(item: $0) }
                }
            }
        }
    }

    // MARK: Fein

    private var timeline: some View {
        let total = block.time.minutes
        let count = block.items.count
        // Hängt nur von Dauer und Anzahl ab, damit beim Ziehen nichts springt.
        let height = min(max(CGFloat(count) * 28, CGFloat(total) * 0.9), 420)
        let scale = height / CGFloat(max(total, 1))
        let committed = block.segments
        let minutes = draggedShares ?? committed.map(\.minutes)
        let order = order(committed: committed, scale: scale)
        // Lage je Sache in der gezeigten Reihenfolge.
        var starts = Array(repeating: 0, count: count)
        var next = 0
        for index in order where minutes.indices.contains(index) { starts[index] = next; next += minutes[index] }

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(Color.plan.opacity(0.08))
                .frame(height: height)
                .padding(.leading, Self.axis)
            ForEach(Array(block.items.enumerated()), id: \.element.persistentModelID) { index, item in
                if minutes.indices.contains(index) {
                    let isLifted = lifted?.index == index
                    let top = isLifted ? CGFloat(committed[index].start) * scale + lifted!.offset : CGFloat(starts[index]) * scale
                    row(item, index: index, start: starts[index], minutes: minutes[index], height: CGFloat(minutes[index]) * scale, isLifted: isLifted)
                        .offset(y: top)
                        .zIndex(isLifted ? 2 : 0)
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("block"))
                            .onChanged { value in lifted = Lifted(index: index, offset: value.translation.height) }
                            .onEnded { _ in drop(order: self.order(committed: committed, scale: scale), minutes: committed.map(\.minutes)) })
                }
            }
            if next < total, lifted == nil {
                Text("\(DayFormat.duration(minutes: total - next)) frei")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, Self.axis + 10)
                    .frame(height: CGFloat(total - next) * scale)
                    .offset(y: CGFloat(next) * scale)
            }
            if lifted == nil {
                ForEach(0..<count, id: \.self) { index in
                    if minutes.indices.contains(index) {
                        edge(index, y: CGFloat(starts[index] + minutes[index]) * scale, committed: committed, scale: scale)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        .coordinateSpace(.named("block"))
        .animation(.snappy(duration: 0.18), value: order)
    }

    private func clock(_ minute: Int) -> String { TimeOfDay(minutes: (block.time.start.minutes + minute) % (24 * 60)).string }

    private func row(_ item: PlanItem, index: Int, start: Int, minutes: Int, height: CGFloat, isLifted: Bool) -> some View {
        let color = item.course?.color ?? .plan
        return HStack(alignment: .top, spacing: 6) {
            Text(height >= 13 ? clock(start) : "")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: Self.axis - 6, alignment: .trailing)
                .padding(.top, 3)
            HStack(spacing: 7) {
                if height >= 18 {
                    Button { withAnimation(.snappy) { item.toggle() } } label: {
                        Image(systemName: item.isLinkedDone ? "checkmark.circle.fill" : "circle").foregroundStyle(item.isLinkedDone ? color : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.title) abhaken")
                }
                if height >= 12 {
                    HStack(spacing: 5) {
                        if let course = item.course { Text(course.displayShortName).fontWeight(.semibold).foregroundStyle(color).fixedSize() }
                        Text(item.title).fontWeight(.medium)
                        if let detail = item.node?.trimmedTopic { Text(detail).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    .strikethrough(item.isLinkedDone)
                    Spacer(minLength: 4)
                    Text(DayFormat.duration(minutes: minutes)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                } else {
                    Spacer(minLength: 0)
                }
            }
            .font(height >= 20 ? .callout : .caption)
            .padding(.leading, 9)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, minHeight: max(3, height - 2), maxHeight: max(3, height - 2))
            .background(color.opacity(isLifted ? 0.5 : 0.22))
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: 5, y: 2)
        }
        .padding(.top, 1)
        .contentShape(Rectangle())
        .pointerStyle(isLifted ? .grabActive : .grabIdle)
        .help("\(item.title), \(clock(start)) bis \(clock(start + minutes))")
        .contextMenu {
            Button(item.isLinkedDone ? "Als offen markieren" : "Abhaken") { withAnimation(.snappy) { item.toggle() } }
            if let time = block.studyTime(at: index) {
                Button("Als eigener Termin um \(time.start.string)") {
                    withAnimation(.snappy) { semester.placeSeparately(item, at: time) }
                }
            }
            Divider()
            Button("Entfernen") { withAnimation(.snappy) { semester.removeFromPlan(item) } }
        }
    }

    /// Linie unter einem Abschnitt.
    private func edge(_ index: Int, y: CGFloat, committed: [BlockSegment], scale: CGFloat) -> some View {
        Capsule().fill(Color.secondary.opacity(0.7)).frame(width: 26, height: 3)
            .frame(maxWidth: .infinity)
            .padding(.leading, Self.axis)
            .frame(height: 9)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("block"))
                .onChanged { value in
                    let next = BlockPlanner.movingEdge(index, by: Double(value.translation.height / scale), in: committed, total: block.time.minutes)
                    if draggedShares != next { draggedShares = next }
                }
                .onEnded { _ in
                    if let draggedShares { block.setShares(draggedShares) }
                    draggedShares = nil
                })
            .offset(y: y - 5)
            .zIndex(1)
            .accessibilityLabel("Länge von \(block.items[index].title)")
    }

    /// Reihenfolge der Sachen, mit der angehobenen an der Stelle, über der sie gerade schwebt.
    private func order(committed: [BlockSegment], scale: CGFloat) -> [Int] {
        guard let lifted, committed.indices.contains(lifted.index) else { return Array(block.items.indices) }
        let segment = committed[lifted.index]
        let middle = Double(segment.start) + Double(segment.minutes) / 2 + Double(lifted.offset / scale)
        var rest = Array(block.items.indices)
        rest.remove(at: lifted.index)
        rest.insert(lifted.index, at: BlockPlanner.position(at: middle, in: rest.map { committed[$0] }))
        return rest
    }

    private func drop(order: [Int], minutes: [Int]) {
        withAnimation(.snappy) {
            if order != Array(block.items.indices) {
                block.setShares(minutes)   // Jede Sache nimmt ihre Länge mit.
                semester.reorder(block, to: order.map { block.items[$0] })
            }
            lifted = nil
        }
    }
}

extension Semester {
    /// Aus dem Lernblock heraus als eigener Termin.
    func placeSeparately(_ item: PlanItem, at time: StudyTime) {
        item.isAuto = false
        item.studyTime = time
    }

    /// Uhrzeit einer Sache in der fein eingeteilten Lernzeit; `nil`, wenn der Block grob ist.
    func blockTime(of item: PlanItem, today: Date) -> StudyTime? {
        guard item.studyTime == nil, calendarSync.style != .allDay, let block = studyBlock(on: item.day, today: today), block.isDivided,
              let index = block.items.firstIndex(where: { $0 === item }) else { return nil }
        return block.studyTime(at: index)
    }
}
