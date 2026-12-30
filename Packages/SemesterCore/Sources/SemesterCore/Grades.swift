import Foundation

/// Noten von 1 bis 6 oder Punkte von 0 bis 15 (Oberstufe).
public enum GradeScale: String, CaseIterable, Codable, Sendable {
    case marks = "noten"
    case points = "punkte"

    public var range: ClosedRange<Double> { self == .marks ? 1...6 : 0...15 }

    /// Liest „2“, „2,5“, „2+“, „3-“ oder „11“. Ein Plus oder Minus zählt eine Drittelnote, genau wie ein Punkt der Oberstufe.
    public func parse(_ text: String) -> Double? {
        var text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        var shift = 0.0
        if self == .marks, let last = text.last, "+-".contains(last) {
            shift = last == "+" ? -1.0 / 3 : 1.0 / 3
            text = text.dropLast().trimmingCharacters(in: .whitespaces)
            guard Int(text) != nil else { return nil }
        }
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let value = Double(text), range.contains(value) else { return nil }
        // Halbe Punkte vergibt niemand, das wäre ein Tippfehler.
        guard self == .marks || value == value.rounded() else { return nil }
        return min(max(value + shift, range.lowerBound), range.upperBound)
    }

    /// „2“, „2+“, „2,5“ oder „11“.
    public func format(_ value: Double) -> String {
        guard self == .marks else { return Self.number(value, digits: 0...2) }
        for (sign, shift) in [("", 0.0), ("+", -1.0 / 3), ("−", 1.0 / 3)] {
            let base = value - shift
            if abs(base - base.rounded()) < 0.005 { return "\(Int(base.rounded()))\(sign)" }
        }
        return Self.number(value, digits: 0...2)
    }

    /// Durchschnitt immer mit zwei Stellen: „2,33“.
    public func formatAverage(_ value: Double) -> String { Self.number(value, digits: 2...2) }

    /// Umrechnung nach der üblichen Tabelle: 15 Punkte = 1+, 11 = 2, 5 = 4, 0 = 6. Besser als 1 und schlechter als 6 gibt es nicht.
    public func convert(_ value: Double, to other: GradeScale) -> Double {
        switch (self, other) {
        case (.marks, .points): min(max(17 - 3 * value, 0), 15)
        case (.points, .marks): value == 0 ? 6 : min(max((17 - value) / 3, 1), 6)
        default: value
        }
    }

    private static func number(_ value: Double, digits: ClosedRange<Int>) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "de_DE")))
    }
}

/// Wie sich der Durchschnitt eines Fachs zusammensetzt.
public struct GradeWeighting: Codable, Equatable, Sendable {
    /// Anteil der großen schriftlichen Noten in Prozent; der Rest gehört allem anderen.
    public var writtenPercent: Int
    /// Arten, die zur schriftlichen Hälfte zählen.
    public var writtenKinds: Set<String>

    /// Üblich: Klausuren die eine Hälfte, alles Mündliche samt Stegreifaufgaben und Referaten die andere.
    public static let standard = GradeWeighting(writtenPercent: 50, writtenKinds: ["klausur", "schulaufgabe"])

    public init(writtenPercent: Int, writtenKinds: Set<String>) {
        self.writtenPercent = min(max(writtenPercent, 0), 100)
        self.writtenKinds = writtenKinds
    }

    /// Sortiert, damit dieselbe Einstellung immer gleich gespeichert wird.
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(writtenPercent, forKey: .writtenPercent)
        try values.encode(writtenKinds.sorted(), forKey: .writtenKinds)
    }

    private enum CodingKeys: String, CodingKey { case writtenPercent, writtenKinds }
}

public struct GradeAverage: Equatable, Sendable {
    /// Durchschnitt je Hälfte; `nil`, solange dort keine Note steht.
    public var written: Double?
    public var oral: Double?
    /// Gewichteter Durchschnitt; steht erst in einer Hälfte etwas, zählt nur die.
    public var total: Double?

    public init(written: [Double], oral: [Double], writtenPercent: Int) {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        self.written = mean(written)
        self.oral = mean(oral)
        let share = Double(min(max(writtenPercent, 0), 100)) / 100
        total = switch (self.written, self.oral) {
        case let (w?, o?): w * share + o * (1 - share)
        case let (w?, nil): w
        case let (nil, o?): o
        case (nil, nil): nil
        }
    }
}
