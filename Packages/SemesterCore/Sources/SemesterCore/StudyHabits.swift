import Foundation

/// Was die App aus dem bisherigen Lernen ableitet: wie lange etwas dauert und was zusammengehört.
/// Bewusst einfache Schätzungen statt eines trainierten Modells: Dafür gibt es in einem Semester zu wenige Daten,
/// und so ist jede Zahl nachvollziehbar.
public enum StudyHabits {
    /// Übliche Dauer nach Art und Name des Kanals, solange nichts anderes bekannt ist.
    public static func usualMinutes(kind: ChannelKind, name: String) -> Int {
        guard kind != .deadlines else { return 45 }
        let name = name.lowercased()
        return ["vl", "vorl", "lect", "video", "kapitel", "chapter"].contains { name.contains($0) } ? 75 : 45
    }

    /// Mittel aus der üblichen Dauer und dem, was der Nutzer selbst eingeteilt hat. Die übliche zählt wie zwei Beobachtungen:
    /// Ein einzelner Ausreißer ändert wenig, nach einer Handvoll gilt der Nutzer.
    public static func minutes(usual: Int, observed: [Int]) -> Int {
        let sum = observed.reduce(2 * usual, +)
        return max(10, Int((Double(sum) / Double(observed.count + 2) / 5).rounded()) * 5)
    }

    /// Ein Termin eines Kanals: Nummer, Tag und wann er abgehakt wurde.
    public struct Entry: Sendable {
        public var index: Int
        public var date: Date?
        public var doneAt: Date?

        public init(index: Int, date: Date?, doneAt: Date?) {
            self.index = index
            self.date = date
            self.doneAt = doneAt
        }
    }

    /// Zu welcher Nummer im führenden Kanal (Vorlesung) gehört Nummer n eines anderen? Ergebnis d heißt: zu n + d.
    ///
    /// Am meisten zählt, was am selben Tag abgehakt wurde, dann, ob die Termine in derselben Woche liegen. Sonst gilt gleiche Nummer.
    /// `nil`, wenn es weder Termine noch Häkchen gibt, an denen man es erkennen könnte.
    public static func offset(of entries: [Entry], to lead: [Entry], isDeadline: Bool, calendar: Calendar = .semester) -> Int? {
        let leads = Dictionary(lead.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        func distance(_ lhs: Date, _ rhs: Date) -> Int {
            abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: lhs), to: calendar.startOfDay(for: rhs)).day ?? 0)
        }
        var best: (offset: Int, score: Double)?
        var hasEvidence = false
        for offset in [0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6, -6] {
            var together = 0.0
            var dated = 0
            var sameWeek = 0
            for entry in entries {
                guard let other = leads[entry.index + offset] else { continue }
                if let done = entry.doneAt, let otherDone = other.doneAt {
                    let days = distance(done, otherDone)
                    together += days == 0 ? 1 : days == 1 ? 0.4 : 0
                }
                // Das Datum einer Abgabe ist ihre Frist und sagt nichts über den Stoff.
                if !isDeadline, let date = entry.date, let otherDate = other.date {
                    dated += 1
                    if distance(date, otherDate) <= 3 { sameWeek += 1 }
                }
            }
            if together > 0 || sameWeek > 0 { hasEvidence = true }
            let score = together + (dated > 0 ? 2 * Double(sameWeek) / Double(dated) : 0) + (offset == 0 ? 0.5 : 0)
            if best == nil || score > best!.score + 1e-9 { best = (offset, score) }
        }
        return hasEvidence ? best?.offset : nil
    }
}
