import Testing
@testable import SemesterCore

@Suite struct MultiSelectionTests {
    let order = ["a", "b", "c", "d", "e"]

    @Test func clicksWorkLikeInTheFinder() {
        var selection = MultiSelection<String>()
        selection.extend(to: "b", in: order)   // ⇧ ohne Anfang wählt nur diese
        #expect(selection.ids == ["b"])
        selection.extend(to: "d", in: order)
        #expect(selection.ids == ["b", "c", "d"])
        selection.toggle("c")
        #expect(selection.ids == ["b", "d"])
        selection.extend(to: "a", in: order)   // rückwärts, ab der zuletzt mit ⌘ geklickten
        #expect(selection.ids == ["a", "b", "c", "d"])
        selection.select(only: "e")
        #expect(selection.ids == ["e"])
        // Der Anfang ist nicht mehr zu sehen: kein Bereich, sondern nur dazu.
        selection.extend(to: "a", in: ["a", "b"])
        #expect(selection.ids == ["a", "e"])
        selection.keep(only: ["a"])
        #expect(selection.ids == ["a"])
        selection.select(only: nil)
        #expect(selection.isEmpty)
    }

    @Test func groupsKeepTheirDistances() {
        let slots = [GridSlot(column: 1, start: 600, minutes: 60), GridSlot(column: 3, start: 1200, minutes: 120)]
        func offset(_ columns: Int, _ minutes: Int) -> [Int] {
            let result = GridSlot.groupOffset(of: slots, columns: columns, minutes: minutes, within: 1...6)
            return [result.columns, result.minutes]
        }
        #expect(offset(2, 30) == [2, 30])
        #expect(offset(5, 500) == [3, 120])      // rechts und unten stößt der zweite an
        #expect(offset(-1, -900) == [0, -600])   // links und oben der erste
        #expect(slots[1].offset(columns: 1, minutes: -60) == GridSlot(column: 4, start: 1140, minutes: 120))
        let nothing = GridSlot.groupOffset(of: [], columns: 1, minutes: 1, within: 0...6)
        #expect(nothing.columns == 0 && nothing.minutes == 0)
    }
}
