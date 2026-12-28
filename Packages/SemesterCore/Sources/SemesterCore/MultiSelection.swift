import Foundation

/// Auswahl mehrerer Zeilen wie im Finder: Klick wählt eine, ⌘-Klick nimmt einzelne dazu oder weg, ⇧-Klick alles bis dorthin.
public struct MultiSelection<ID: Hashable>: Equatable {
    public private(set) var ids: Set<ID> = []
    /// Von hier aus zählt der nächste ⇧-Klick.
    private var anchor: ID?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }
    public func contains(_ id: ID) -> Bool { ids.contains(id) }

    public mutating func select(only id: ID?) {
        ids = id.map { [$0] } ?? []
        anchor = id
    }

    public mutating func select(_ new: some Sequence<ID>) {
        ids = Set(new)
        anchor = nil
    }

    public mutating func toggle(_ id: ID) {
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
    }

    /// `order`: die sichtbaren Zeilen von oben nach unten.
    public mutating func extend(to id: ID, in order: [ID]) {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else {
            ids.insert(id)
            self.anchor = id
            return
        }
        ids.formUnion(order[min(from, to)...max(from, to)])
    }

    /// Was nicht mehr da ist, kann auch nicht ausgewählt sein.
    public mutating func keep(only existing: some Sequence<ID>) {
        let kept = ids.intersection(existing)
        if kept != ids { ids = kept }
    }
}

extension GridSlot {
    /// Mehrere Termine gemeinsam verschieben: Der Abstand untereinander bleibt, deshalb hält der erste, der anstößt, alle auf.
    public static func groupOffset(of slots: [GridSlot], columns: Int, minutes: Int, within range: ClosedRange<Int>) -> (columns: Int, minutes: Int) {
        guard let left = slots.map(\.column).min(), let right = slots.map(\.column).max(),
              let first = slots.map(\.start).min(), let last = slots.map(\.end).max() else { return (0, 0) }
        func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int { low > high ? 0 : min(max(value, low), high) }
        return (clamp(columns, range.lowerBound - left, range.upperBound - right), clamp(minutes, -first, max(0, day - last)))
    }

    public func offset(columns: Int, minutes: Int) -> GridSlot {
        GridSlot(column: column + columns, start: start + minutes, minutes: self.minutes)
    }
}
