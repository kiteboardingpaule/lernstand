import Foundation

/// Einstellungen des Aufholplans, je Semester.
public struct CatchUpSettings: Codable, Equatable, Sendable {
    /// Der Plan ist im Kalender eingetragen und wird jeden Tag nachgeführt.
    public var isActive = false
    public var perDay = 3
    /// ISO-Wochentage, an denen gelernt wird (1 = Montag).
    public var weekdays: Set<Int> = [1, 2, 3, 4, 5, 6]
    /// So viele Tage direkt vor jeder Klausur bleiben zum Wiederholen frei.
    public var bufferDays = 7
    public var freeDays: [DayRange] = []
    /// Tag der letzten Verteilung.
    public var lastRun: Date?
    /// ISO-Wochentag → eigene Menge statt `perDay`.
    public var weekdayAmounts: [Int: Int] = [:]
    /// „yyyy-MM-dd“ → Menge nur an diesem Tag, auch 0. Geht allem anderen vor, auch freien Tagen.
    public var dateAmounts: [String: Int] = [:]

    public init() {}

    // Von Hand, damit Einstellungen aus älteren Versionen ohne die neueren Felder lesbar bleiben.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isActive = try values.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
        perDay = try values.decodeIfPresent(Int.self, forKey: .perDay) ?? 3
        weekdays = try values.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? [1, 2, 3, 4, 5, 6]
        bufferDays = try values.decodeIfPresent(Int.self, forKey: .bufferDays) ?? 7
        freeDays = try values.decodeIfPresent([DayRange].self, forKey: .freeDays) ?? []
        lastRun = try values.decodeIfPresent(Date.self, forKey: .lastRun)
        weekdayAmounts = try values.decodeIfPresent([Int: Int].self, forKey: .weekdayAmounts) ?? [:]
        dateAmounts = try values.decodeIfPresent([String: Int].self, forKey: .dateAmounts) ?? [:]
    }

    /// So viel gehört auf den Tag. `perDay` ersetzt die allgemeine Menge, eigene Mengen bleiben.
    public func amount(on day: Date, perDay: Int? = nil, calendar: Calendar = .semester) -> Int {
        dateAmounts[BackupCodec.dayString(day, calendar: calendar)] ?? usualAmount(on: day, perDay: perDay, calendar: calendar)
    }

    /// Ohne die Ausnahme für den einzelnen Tag.
    public func usualAmount(on day: Date, perDay: Int? = nil, calendar: Calendar = .semester) -> Int {
        guard isWorkday(day, calendar: calendar) else { return 0 }
        return weekdayAmounts[calendar.isoWeekday(of: day)] ?? perDay ?? self.perDay
    }

    public func hasOwnAmount(on day: Date) -> Bool { dateAmounts[BackupCodec.dayString(day)] != nil }

    /// `nil` nimmt die eigene Menge wieder weg; was ohnehin gilt, ist keine eigene.
    public mutating func setAmount(_ amount: Int?, on day: Date) {
        dateAmounts[BackupCodec.dayString(day)] = amount == usualAmount(on: day) ? nil : amount
    }

    public mutating func setAmount(_ amount: Int, weekday: Int) {
        weekdayAmounts[weekday] = amount == perDay ? nil : amount
    }

    public func amount(weekday: Int) -> Int { weekdayAmounts[weekday] ?? perDay }

    public func isWorkday(_ day: Date, calendar: Calendar = .semester) -> Bool {
        weekdays.contains(calendar.isoWeekday(of: day)) && !freeDays.contains { $0.contains(day, calendar: calendar) }
    }
}

/// Etwas, das bis zur Klausur drankommen soll. Die Reihenfolge innerhalb einer Gruppe (Fach) bleibt erhalten.
public struct CatchUpTask: Sendable, Equatable {
    public var group: Int
    /// Vorher gibt es den Stoff noch nicht.
    public var earliest: Date
    /// Bis hierhin soll es fertig sein.
    public var due: Date
    /// Danach nützt es nichts mehr.
    public var latest: Date
    /// Abgabe: kommt vor allem anderen, mit zwei Tagen Vorlauf.
    public var isDeadline: Bool

    public init(group: Int, earliest: Date, due: Date, latest: Date, isDeadline: Bool = false) {
        self.group = group
        self.earliest = earliest
        self.due = due
        self.latest = latest
        self.isDeadline = isDeadline
    }
}

public struct CatchUpResult: Sendable, Equatable {
    /// Aufgabe (Index) → Tag.
    public var days: [Int: Date] = [:]
    /// Erst nach dem Wunschtermin untergebracht, also in der Zeit zum Wiederholen.
    public var late: Set<Int> = []
    public var unplaced: Set<Int> = []

    public var fitsCompletely: Bool { late.isEmpty && unplaced.isEmpty }
}

/// Verteilt Aufgaben auf Tage mit begrenzten Plätzen.
public enum CatchUpPlanner {
    /// `capacity`: freie Plätze je Tag, aufsteigend sortiert.
    public static func plan(tasks: [CatchUpTask], capacity: [(day: Date, slots: Int)], calendar: Calendar = .semester) -> CatchUpResult {
        let days = capacity.map(\.day)
        var slots = capacity.map { max(0, $0.slots) }
        var result = CatchUpResult()

        // 1. Abgaben: möglichst zwei Tage vorher, sonst früher, notfalls bis zum Tag selbst.
        for index in tasks.indices.filter({ tasks[$0].isDeadline }).sorted(by: { tasks[$0].due < tasks[$1].due }) {
            let task = tasks[index]
            let target = calendar.date(byAdding: .day, value: -2, to: task.due)!
            let usable = days.indices.filter { slots[$0] > 0 && days[$0] >= task.earliest && days[$0] <= task.latest }
            guard let day = usable.last(where: { days[$0] <= target }) ?? usable.first else {
                result.unplaced.insert(index)
                continue
            }
            slots[day] -= 1
            result.days[index] = days[day]
        }

        // 2. Der Rest: gleichmäßig nach Dringlichkeit. Geht das nicht auf, streng nach der frühesten Klausur.
        let rest = tasks.indices.filter { !tasks[$0].isDeadline }
        let balanced = distribute(rest, of: tasks, days: days, slots: slots, byUrgency: true)
        let chosen: CatchUpResult
        if balanced.fitsCompletely {
            chosen = balanced
        } else {
            let strict = distribute(rest, of: tasks, days: days, slots: slots, byUrgency: false)
            let isBetter = (strict.unplaced.count, strict.late.count) < (balanced.unplaced.count, balanced.late.count)
            chosen = isBetter ? strict : balanced
        }
        result.days.merge(chosen.days) { first, _ in first }
        result.late = chosen.late
        result.unplaced.formUnion(chosen.unplaced)
        return result
    }

    private static func distribute(_ indices: [Int], of tasks: [CatchUpTask], days: [Date], slots: [Int], byUrgency: Bool) -> CatchUpResult {
        var slots = slots
        var result = CatchUpResult()
        var queues = Dictionary(grouping: indices) { tasks[$0].group }
        let groups = queues.keys.sorted()

        for (position, day) in days.enumerated() {
            while slots[position] > 0 {
                // Je Fach das Nächste in seiner Reihenfolge, das es schon gibt und das noch rechtzeitig wäre.
                var best: (task: Int, urgency: Double, due: Date)?
                for group in groups {
                    guard let queue = queues[group],
                          let task = queue.first(where: { tasks[$0].earliest <= day && tasks[$0].due >= day }) else { continue }
                    let due = tasks[task].due
                    // Anteil der noch freien Plätze bis zur Klausur, den das Fach braucht.
                    let free = zip(days, slots).dropFirst(position).reduce(0) { $1.0 <= due ? $0 + $1.1 : $0 }
                    let urgency = byUrgency ? Double(queue.count) / Double(max(free, 1)) : 0
                    if best == nil || urgency > best!.urgency + 1e-9 || (abs(urgency - best!.urgency) <= 1e-9 && due < best!.due) {
                        best = (task, urgency, due)
                    }
                }
                guard let best else { break }
                slots[position] -= 1
                result.days[best.task] = day
                queues[tasks[best.task].group]?.removeAll { $0 == best.task }
            }
        }

        // Was bis zum Wunschtermin nicht passt, kommt in freie Plätze danach, bis zum letzten sinnvollen Tag.
        for task in groups.flatMap({ queues[$0] ?? [] }).sorted(by: { (tasks[$0].latest, $0) < (tasks[$1].latest, $1) }) {
            if let position = days.indices.first(where: { slots[$0] > 0 && days[$0] >= tasks[task].earliest && days[$0] <= tasks[task].latest }) {
                slots[position] -= 1
                result.days[task] = days[position]
                if days[position] > tasks[task].due { result.late.insert(task) }
            } else {
                result.unplaced.insert(task)
            }
        }
        return result
    }
}
