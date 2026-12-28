import Foundation

/// Einstellungen des Aufholplans, je Semester. Wie viel auf einen Tag passt, sagt dessen Lernzeit (`CalendarSyncSettings`).
public struct CatchUpSettings: Codable, Equatable, Sendable {
    /// Der Plan ist im Kalender eingetragen und wird jeden Tag nachgeführt.
    public var isActive = false
    /// ISO-Wochentage, an denen gelernt wird (1 = Montag).
    public var weekdays: Set<Int> = [1, 2, 3, 4, 5, 6]
    /// So viele Tage direkt vor jeder Klausur bleiben zum Wiederholen frei.
    public var bufferDays = 7
    public var freeDays: [DayRange] = []
    /// Tag der letzten Verteilung.
    public var lastRun: Date?
    /// „yyyy-MM-dd“ → an diesem Tag lernen oder nicht. Geht allem anderen vor, auch freien Tagen.
    public var dateChoices: [String: Bool] = [:]

    /// Bis Version 32 galt eine Menge an Sachen je Tag statt der Lernzeit. Nur noch da, um alte Einstellungen umzurechnen.
    public private(set) var legacy: LegacyAmounts?

    public struct LegacyAmounts: Equatable, Sendable {
        public var perDay: Int
        public var weekdays: [Int: Int]
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case isActive, weekdays, bufferDays, freeDays, lastRun, dateChoices
        case perDay, weekdayAmounts, dateAmounts   // alt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isActive = try values.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
        weekdays = try values.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? [1, 2, 3, 4, 5, 6]
        bufferDays = try values.decodeIfPresent(Int.self, forKey: .bufferDays) ?? 7
        freeDays = try values.decodeIfPresent([DayRange].self, forKey: .freeDays) ?? []
        lastRun = try values.decodeIfPresent(Date.self, forKey: .lastRun)
        dateChoices = try values.decodeIfPresent([String: Bool].self, forKey: .dateChoices) ?? [:]
        if let perDay = try values.decodeIfPresent(Int.self, forKey: .perDay) {
            legacy = LegacyAmounts(perDay: perDay, weekdays: try values.decodeIfPresent([Int: Int].self, forKey: .weekdayAmounts) ?? [:])
            for (date, amount) in try values.decodeIfPresent([String: Int].self, forKey: .dateAmounts) ?? [:] { dateChoices[date] = amount > 0 }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(isActive, forKey: .isActive)
        try values.encode(weekdays, forKey: .weekdays)
        try values.encode(bufferDays, forKey: .bufferDays)
        try values.encode(freeDays, forKey: .freeDays)
        try values.encodeIfPresent(lastRun, forKey: .lastRun)
        try values.encode(dateChoices, forKey: .dateChoices)
        // Solange nicht umgerechnet ist, darf die alte Menge nicht verloren gehen.
        try values.encodeIfPresent(legacy?.perDay, forKey: .perDay)
        try values.encodeIfPresent(legacy?.weekdays, forKey: .weekdayAmounts)
    }

    public mutating func dropLegacy() { legacy = nil }

    /// Wird an dem Tag gelernt?
    public func learns(on day: Date, calendar: Calendar = .semester) -> Bool {
        dateChoices[BackupCodec.dayString(day)] ?? isWorkday(day, calendar: calendar)
    }

    public func hasOwnChoice(on day: Date) -> Bool { dateChoices[BackupCodec.dayString(day)] != nil }

    /// `nil` nimmt die Ausnahme wieder weg; was ohnehin gilt, ist keine.
    public mutating func setLearns(_ learns: Bool?, on day: Date) {
        dateChoices[BackupCodec.dayString(day)] = learns == isWorkday(day) ? nil : learns
    }

    /// Ohne die Ausnahme für den einzelnen Tag.
    public func isWorkday(_ day: Date, calendar: Calendar = .semester) -> Bool {
        weekdays.contains(calendar.isoWeekday(of: day)) && !freeDays.contains { $0.contains(day, calendar: calendar) }
    }
}

/// Etwas, das bis zur Klausur drankommen soll.
public struct CatchUpTask: Sendable, Equatable {
    /// Fach.
    public var group: Int
    /// Was zusammengehört, hat im selben Fach dieselbe Nummer: die Vorlesung, ihre Übung, ihre Abgabe.
    /// Pakete kommen in dieser Reihenfolge dran, innen gilt die Reihenfolge der Aufgaben.
    public var package: Int
    /// Geschätzte Dauer.
    public var minutes: Int
    /// Vorher gibt es den Stoff noch nicht.
    public var earliest: Date
    /// Bis hierhin soll es fertig sein.
    public var due: Date
    /// Danach nützt es nichts mehr.
    public var latest: Date
    /// Abgabe: Das ganze Paket muss vorher fertig sein.
    public var isDeadline: Bool
    /// Tag, auf dem es bisher liegt. Ohne guten Grund bleibt es dort.
    public var current: Date?

    public init(group: Int, package: Int, minutes: Int = 60, earliest: Date, due: Date, latest: Date, isDeadline: Bool = false, current: Date? = nil) {
        self.group = group
        self.package = package
        self.minutes = minutes
        self.earliest = earliest
        self.due = due
        self.latest = latest
        self.isDeadline = isDeadline
        self.current = current
    }
}

public struct CatchUpResult: Sendable, Equatable {
    /// Aufgabe (Index) → Tag.
    public var days: [Int: Date] = [:]
    /// Je Tag in der Reihenfolge, in der es drankommen soll.
    public var order: [Int] = []
    /// Erst nach dem Wunschtermin untergebracht, also in der Zeit zum Wiederholen.
    public var late: Set<Int> = []
    public var unplaced: Set<Int> = []

    public var fitsCompletely: Bool { late.isEmpty && unplaced.isEmpty }
}

/// Verteilt Pakete auf Tage mit begrenzter Lernzeit.
///
/// Tag für Tag bekommt das Fach das nächste Paket, das es am nötigsten hat: Anteil an der freien Zeit bis zu seinem Ziel,
/// mal Tage, seit es zuletzt dran war. Dadurch wechseln sich die Fächer von Tag zu Tag ab, statt sich jeden Tag alle zu drängen.
/// Wo ein Paket einem früheren Ziel die Zeit nähme, geht das frühere Ziel vor.
public enum CatchUpPlanner {
    /// So viel darf ein Tag über die Lernzeit gehen, bevor ein Paket geteilt wird.
    static let tolerance = 1.15
    /// Ist weniger als dieser Teil der Lernzeit übrig, bleibt er lieber frei, als dafür ein Paket zu teilen.
    static let splitShare = 0.35
    /// Mehr Abstand macht ein Fach nicht noch dringender.
    static let longestGap = 8
    /// Ein weiteres Fach am Tag je angefangener so vieler Minuten, mindestens zwei.
    static let minutesPerGroup = 110.0
    /// Ein Paket, das schon auf dem Tag liegt, zählt doppelt.
    static let stayBonus = 2.0
    /// So viele Tage vor dem Wunschtermin soll es fertig sein, falls Tage ausfallen.
    static let reserveDays = 5
    /// Dieser Teil der kommenden Lernzeit gilt als unsicher, wenn es darum geht, ob frühere Ziele noch zu schaffen sind.
    /// In Simulationen mit ausfallenden und halb genutzten Tagen blieb damit am wenigsten liegen.
    static let uncertainShare = 0.45

    private struct Package {
        let group: Int
        var tasks: [Int]
        var minutes: Int
        let earliest: Int
        var due: Int
        let latest: Int
        let current: Int?
    }

    /// `capacity`: Lernzeit in Minuten je Tag, aufsteigend sortiert. `lastStudied`: wann ein Fach zuletzt dran war.
    public static func plan(tasks: [CatchUpTask], capacity: [(day: Date, minutes: Int)], lastStudied: [Int: Date] = [:], calendar: Calendar = .semester) -> CatchUpResult {
        var result = CatchUpResult()
        guard let first = capacity.first?.day else {
            result.unplaced = Set(tasks.indices)
            return result
        }
        // Ab hier nur noch Tagesnummern, das ist um ein Vielfaches schneller als Datumsrechnung.
        let origin = calendar.startOfDay(for: first)
        func number(_ date: Date) -> Int { calendar.dateComponents([.day], from: origin, to: calendar.startOfDay(for: date)).day ?? 0 }
        let days = capacity.map { number($0.day) }
        let minutes = capacity.map { max(0, $0.minutes) }
        var sums = [0]
        for value in minutes { sums.append(sums.last! + value) }
        /// Lernzeit ab dem Tag an Stelle `position` bis einschließlich Tag `day`.
        func free(from position: Int, through day: Int) -> Int {
            let end = days.partitioningIndex { $0 > day }
            return max(0, sums[max(end, position)] - sums[position])
        }

        let taskDue = tasks.map { number($0.due) }
        let taskLatest = tasks.map { number($0.latest) }
        var packages = makePackages(tasks, due: taskDue, latest: taskLatest, number: number)
        let groups = Set(tasks.map(\.group)).sorted()
        var lastDay = lastStudied.mapValues(number)

        for position in days.indices where minutes[position] > 0 {
            let day = days[position]
            var room = minutes[position]
            var today: [Int] = []
            var placed: [Int] = []
            let groupLimit = max(2, Int((Double(room) / minutesPerGroup).rounded()))
            while room >= 10 {
                let open = packages.indices.filter { !packages[$0].tasks.isEmpty }
                let candidates = groups.compactMap { group in
                    open.first { packages[$0].group == group && packages[$0].earliest <= day && packages[$0].latest >= day }
                }
                guard !candidates.isEmpty else { break }

                // Wie viel Luft bis zu jedem Ziel bleibt, wenn alles bis dahin Fällige noch dran muss.
                var slack: [(due: Int, minutes: Int)] = []
                var sum = 0
                for index in open.sorted(by: { packages[$0].due < packages[$1].due }) {
                    sum += packages[index].minutes
                    let due = packages[index].due
                    let left = Int((1 - uncertainShare) * Double(free(from: position + 1, through: due))) + (day <= due ? room : 0) - sum
                    if slack.last?.due == due { slack[slack.count - 1].minutes = left } else { slack.append((due, left)) }
                }
                let safe = candidates.filter { index in
                    slack.allSatisfy { $0.due >= packages[index].due || $0.minutes >= min(packages[index].minutes, room) }
                }
                let pool = safe.isEmpty ? [candidates.min { packages[$0].due < packages[$1].due }!] : safe

                func score(_ index: Int) -> Double {
                    let package = packages[index]
                    let own = open.filter { packages[$0].group == package.group }
                    let work = own.reduce(0) { $0 + packages[$1].minutes }
                    let end = own.map { packages[$0].due }.max()!
                    let need = max(Double(work) / Double(max(free(from: position, through: end), 1)),
                                   Double(package.minutes) / Double(max(free(from: position, through: package.due), 1)))
                    var score = need * Double(min(max(lastDay[package.group].map { day - $0 } ?? longestGap, 0), longestGap))
                    if today.contains(package.group) {
                        score = need + 0.15   // Heute schon dran: noch ein Paket, wenn sonst nichts drängt.
                    } else if today.count >= groupLimit {
                        score -= 10
                    }
                    if Double(package.minutes) > Double(room) * tolerance { score -= 5 * (1 - Double(room) / Double(package.minutes)) }
                    return package.current == day ? score * (score > 0 ? stayBonus : 1 / stayBonus) : score
                }
                let scores = Dictionary(uniqueKeysWithValues: pool.map { ($0, score($0)) })
                // Bei Gleichstand das frühere Ziel, dann das vordere Fach: So kommt immer derselbe Plan heraus.
                let index = pool.min { lhs, rhs in
                    abs(scores[lhs]! - scores[rhs]!) > 1e-9 ? scores[lhs]! > scores[rhs]! : (packages[lhs].due, lhs) < (packages[rhs].due, rhs)
                }!

                let isTooLong = Double(packages[index].minutes) > Double(room) * tolerance
                if isTooLong, !safe.isEmpty, Double(room) < splitShare * Double(minutes[position]) { break }
                var hasPlaced = false
                // Die Toleranz gilt für das ganze Paket, nicht für jedes Teil neu.
                let end = Double(room) * (1 - tolerance)
                while let task = packages[index].tasks.first {
                    let length = tasks[task].minutes
                    // Länger als der ganze Tag: allein auf einen Tag, statt nie dranzukommen.
                    guard Double(room - length) >= end || (!hasPlaced && today.isEmpty) else { break }
                    packages[index].tasks.removeFirst()
                    packages[index].minutes -= length
                    hasPlaced = true
                    if tasks[task].isDeadline, day > taskLatest[task] {
                        result.unplaced.insert(task)   // Die Frist ist an diesem Tag schon vorbei.
                        continue
                    }
                    room -= length
                    result.days[task] = capacity[position].day
                    placed.append(task)
                    if !tasks[task].isDeadline, day > taskDue[task] { result.late.insert(task) }
                }
                guard hasPlaced else { break }
                let group = packages[index].group
                lastDay[group] = day
                if !today.contains(group) { today.append(group) }
            }
            // Ein Fach am Stück, auch wenn seine Pakete nicht direkt nacheinander gewählt wurden.
            for group in today { result.order += placed.filter { tasks[$0].group == group } }
        }
        result.unplaced.formUnion(packages.flatMap(\.tasks))
        return result
    }

    private static func makePackages(_ tasks: [CatchUpTask], due: [Int], latest: [Int], number: (Date) -> Int) -> [Package] {
        struct Key: Hashable { let group: Int; let package: Int }
        let members = Dictionary(grouping: tasks.indices) { Key(group: tasks[$0].group, package: tasks[$0].package) }
        var result: [Package] = []
        for key in members.keys.sorted(by: { ($0.group, $0.package) < ($1.group, $1.package) }) {
            let all = members[key]!
            let content = all.filter { !tasks[$0].isDeadline }
            let earliest = content.map { number(tasks[$0].earliest) }.max()
            // Eine Abgabe, die vor ihrem vermeintlichen Stoff fällig ist, gehört nicht dazu und steht für sich.
            let own = all.filter { index in tasks[index].isDeadline && (earliest.map { $0 >= due[index] } ?? true) }
            for index in own.sorted(by: { due[$0] < due[$1] }) {
                let start = number(tasks[index].earliest)
                result.append(Package(group: key.group, tasks: [index], minutes: tasks[index].minutes, earliest: start, due: max(start, due[index] - 1),
                                      latest: latest[index], current: tasks[index].current.map(number)))
            }
            guard let earliest else { continue }
            let rest = all.filter { !own.contains($0) }.sorted { (tasks[$0].isDeadline ? 1 : 0, $0) < (tasks[$1].isDeadline ? 1 : 0, $1) }
            var target = content.map { due[$0] }.min()!
            // Etwas Reserve, aber neuer Stoff behält mindestens seine Zeit nach dem Termin.
            target = max(min(target, earliest + 2), target - reserveDays)
            for index in rest where tasks[index].isDeadline { target = min(target, max(earliest, due[index] - 1)) }
            result.append(Package(group: key.group, tasks: rest, minutes: rest.reduce(0) { $0 + tasks[$1].minutes }, earliest: earliest, due: target,
                                  latest: content.map { latest[$0] }.max()!, current: rest.compactMap { tasks[$0].current }.min().map(number)))
        }
        // Der Stoff baut aufeinander auf: Was vor einem dringenden Paket kommt, ist genauso dringend.
        for index in result.indices.dropLast().reversed() where result[index].group == result[index + 1].group {
            result[index].due = max(result[index].earliest, min(result[index].due, result[index + 1].due))
        }
        return result
    }
}

private extension Array where Element == Int {
    /// Erste Stelle, ab der die Bedingung gilt; das Feld muss danach sortiert sein.
    func partitioningIndex(where matches: (Int) -> Bool) -> Int {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            if matches(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
