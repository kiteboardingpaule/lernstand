import Foundation

public enum ChannelKind: String, Codable, CaseIterable, Sendable {
    /// Regeltermine mit Datum.
    case regular
    /// Videos, Kapitel o. Ä.: nur offen/erledigt, kein Rückstand.
    case unscheduled
    /// Abgaben: per Regeltermin (z. B. alle 2 Wochen) oder einzeln eingetragen.
    case deadlines

    public var displayName: String {
        switch self {
        case .regular: "Regelmäßig"
        case .unscheduled: "Ohne Termin"
        case .deadlines: "Fristen"
        }
    }
}

/// Uhrzeit ohne Datum, im JSON als „HH:mm“.
public struct TimeOfDay: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(23, max(0, hour))
        self.minute = min(59, max(0, minute))
    }

    public init(minutes: Int) {
        self.init(hour: minutes / 60, minute: minutes % 60)
    }

    public init?(string: String) {
        let parts = string.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        self.init(hour: parts[0], minute: parts[1])
    }

    public var minutes: Int { hour * 60 + minute }
    public var string: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool { lhs.minutes < rhs.minutes }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let time = TimeOfDay(string: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Ungültige Uhrzeit „\(text)“ (erwartet HH:mm).")
        }
        self = time
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}

/// Ein Regeltermin: Wochentage im Rhythmus, optional mit eigenem Zeitraum und Uhrzeit.
public struct RecurrenceRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// ISO-Wochentage: 1 = Montag … 7 = Sonntag.
    public var weekdays: [Int]
    /// 1 = wöchentlich, 2 = 14-tägig …
    public var intervalWeeks: Int
    /// `nil` = ab Semesterbeginn. Der Rhythmus zählt ab der Woche dieses Datums.
    public var startDate: Date?
    /// `nil` = bis Semesterende.
    public var endDate: Date?
    public var time: TimeOfDay?

    public init(id: UUID = UUID(), weekdays: [Int], intervalWeeks: Int = 1, startDate: Date? = nil,
                endDate: Date? = nil, time: TimeOfDay? = nil) {
        self.id = id
        self.weekdays = weekdays
        self.intervalWeeks = intervalWeeks
        self.startDate = startDate
        self.endDate = endDate
        self.time = time
    }

    enum CodingKeys: String, CodingKey {
        case id, weekdays, intervalWeeks, startDate, endDate, time
    }

    // Setup-Dateien dürfen `id` und `intervalWeeks` weglassen.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        weekdays = try container.decode([Int].self, forKey: .weekdays)
        intervalWeeks = try container.decodeIfPresent(Int.self, forKey: .intervalWeeks) ?? 1
        startDate = try container.decodeIfPresent(Date.self, forKey: .startDate)
        endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        time = try container.decodeIfPresent(TimeOfDay.self, forKey: .time)
    }

    /// Altes Format: Wochentage, Rhythmus und Startwoche direkt am Kanal.
    public static func legacy(weekdays: [Int], intervalWeeks: Int, startWeek: Int, in semester: SemesterCalendar) -> RecurrenceRule {
        let start = startWeek > 1
            ? semester.calendar.date(byAdding: .day, value: (startWeek - 1) * 7, to: semester.firstMonday)
            : nil
        return RecurrenceRule(weekdays: weekdays, intervalWeeks: intervalWeeks, startDate: start)
    }
}

/// Ein erzeugter Termin.
public struct ScheduledSlot: Hashable, Sendable {
    public var date: Date
    public var time: TimeOfDay?

    public init(date: Date, time: TimeOfDay? = nil) {
        self.date = date
        self.time = time
    }
}

public enum ScheduleGenerator {
    /// Alle Tage einer Regel in ihrem Zeitraum (Standard: Semester), ohne Pausen.
    public static func dates(for rule: RecurrenceRule, in semester: SemesterCalendar) -> [Date] {
        let weekdays = Set(rule.weekdays.filter { (1...7).contains($0) }).sorted()
        guard !weekdays.isEmpty else { return [] }

        let calendar = semester.calendar
        let start = calendar.startOfDay(for: rule.startDate ?? semester.start)
        let end = calendar.startOfDay(for: rule.endDate ?? semester.end)
        guard start <= end else { return [] }

        let anchor = calendar.date(byAdding: .day, value: -(calendar.isoWeekday(of: start) - 1), to: start)!
        let interval = max(1, rule.intervalWeeks)
        var result: [Date] = []
        var week = 0

        while let monday = calendar.date(byAdding: .day, value: week * 7, to: anchor), monday <= end {
            for weekday in weekdays {
                let day = calendar.date(byAdding: .day, value: weekday - 1, to: monday)!
                if day >= start, day <= end, !semester.isBreak(day) { result.append(day) }
            }
            week += interval
        }
        return result
    }

    /// Termine mehrerer Regeln, chronologisch. Ausgefallene Tage zählen nicht mit,
    /// dadurch rücken die Nummern nach. `extra` sind Zusatztermine, auch außerhalb der
    /// Regeln und des Semesters, mit der Uhrzeit der ersten Regel. `count` begrenzt die Anzahl.
    public static func slots(for rules: [RecurrenceRule], in semester: SemesterCalendar,
                             excluding cancelled: [Date] = [], extra: [Date] = [], count: Int? = nil) -> [ScheduledSlot] {
        let calendar = semester.calendar
        let skipped = Set(cancelled.map { calendar.startOfDay(for: $0) })
        var unique = Set<ScheduledSlot>()
        for rule in rules {
            for day in dates(for: rule, in: semester) where !skipped.contains(day) {
                unique.insert(ScheduledSlot(date: day, time: rule.time))
            }
        }
        // Zusatztermine nicht zusammenfassen: Zwei Termine am selben Tag sind gewollt.
        let extras = extra.map { ScheduledSlot(date: calendar.startOfDay(for: $0), time: rules.first?.time) }
        let sorted = (Array(unique) + extras).sorted { ($0.date, $0.time?.minutes ?? -1) < ($1.date, $1.time?.minutes ?? -1) }
        guard let count else { return sorted }
        return Array(sorted.prefix(max(0, count)))
    }
}

/// Freigabe für Unterlagen ohne Termin: Sonntags wird die Vorlesungswoche freigeschaltet.
public enum ReleasePlanner {
    /// Sonntage am Ende jeder `intervalWeeks`-ten Woche ab `startWeek`, sofern die Woche
    /// mindestens einen Vorlesungstag hat.
    public static func releaseDays(in semester: SemesterCalendar, startWeek: Int = 1, intervalWeeks: Int = 1) -> [Date] {
        let calendar = semester.calendar
        let first = max(1, startWeek)
        guard first <= semester.weekCount else { return [] }
        return stride(from: first, through: semester.weekCount, by: max(1, intervalWeeks)).compactMap { week in
            let monday = calendar.date(byAdding: .day, value: (week - 1) * 7, to: semester.firstMonday)!
            let weekDays = (0..<6).map { calendar.date(byAdding: .day, value: $0, to: monday)! }
            guard weekDays.contains(where: semester.isLectureDay) else { return nil }
            return calendar.date(byAdding: .day, value: 6, to: monday)
        }
    }

    /// `perWeek` Nodes je Freigabe-Sonntag; was nicht mehr ins Semester passt, bleibt ohne Datum.
    public static func slots(count: Int, perWeek: Int, startWeek: Int, intervalWeeks: Int = 1,
                             in semester: SemesterCalendar) -> [ScheduledSlot?] {
        let days = releaseDays(in: semester, startWeek: startWeek, intervalWeeks: intervalWeeks)
        let perWeek = max(1, perWeek)
        return (0..<max(0, count)).map { offset in
            let week = offset / perWeek
            return week < days.count ? ScheduledSlot(date: days[week]) : nil
        }
    }
}

public enum ChannelPlanner {
    /// Solltermine je Node eines Kanals; `nil` = Node ohne Termin.
    /// `releasePerWeek` > 0 gibt Kanälen ohne Termin einen Freigabe-Rhythmus.
    public static func slots(
        kind: ChannelKind,
        rules: [RecurrenceRule],
        count: Int?,
        cancelled: [Date] = [],
        extra: [Date] = [],
        manualDates: [Date] = [],
        releasePerWeek: Int = 0,
        releaseStartWeek: Int = 1,
        releaseIntervalWeeks: Int = 1,
        in semester: SemesterCalendar
    ) -> [ScheduledSlot?] {
        switch kind {
        case .unscheduled where releasePerWeek > 0:
            return ReleasePlanner.slots(count: count ?? 0, perWeek: releasePerWeek, startWeek: releaseStartWeek,
                                        intervalWeeks: releaseIntervalWeeks, in: semester)
        case .unscheduled:
            return Array(repeating: nil, count: max(0, count ?? 0))
        case .deadlines where rules.isEmpty:
            let calendar = semester.calendar
            return manualDates.map { calendar.startOfDay(for: $0) }.sorted().map { ScheduledSlot(date: $0) }
        case .regular, .deadlines:
            return ScheduleGenerator.slots(for: rules, in: semester, excluding: cancelled, extra: extra, count: count)
        }
    }
}

/// Wertkopie eines Nodes, damit die Logik ohne SwiftData testbar bleibt.
public struct NodeState: Hashable, Sendable {
    /// 1-basiert, ergibt den Titel („VL 3“).
    public var index: Int
    public var date: Date?
    public var time: TimeOfDay?
    public var isDone: Bool
    public var isCancelled: Bool
    public var topic: String?
    public var note: String?
    /// Von Hand verschoben: bleibt beim Neuerzeugen der Termine erhalten.
    public var dateOverridden: Bool

    public init(
        index: Int,
        date: Date? = nil,
        time: TimeOfDay? = nil,
        isDone: Bool = false,
        isCancelled: Bool = false,
        topic: String? = nil,
        note: String? = nil,
        dateOverridden: Bool = false
    ) {
        self.index = index
        self.date = date
        self.time = time
        self.isDone = isDone
        self.isCancelled = isCancelled
        self.topic = topic
        self.note = note
        self.dateOverridden = dateOverridden
    }
}

public enum NodeReconciler {
    /// Bringt bestehende Nodes auf neue Solltermine. Status, Thema, Notiz und
    /// verschobene Termine bleiben über den Index erhalten; überzählige fallen weg.
    ///
    /// `availableSlots` sind alle freien Termine ohne Begrenzung der Anzahl (Standard: die Solltermine).
    /// Daraus bekommt jeder nicht verschobene Node den nächsten Termin, und zwar nie einen am selben
    /// Tag oder vor einem vorher von Hand verschobenen Node: Wird ein Termin nach hinten verschoben,
    /// rücken die folgenden nach. Nach vorn verschoben zieht er nichts mit. Ein verschobener Node,
    /// der ohnehin auf diesem Termin läge, gilt nicht mehr als verschoben.
    public static func reconcile(existing: [NodeState], targetSlots: [ScheduledSlot?],
                                 availableSlots: [ScheduledSlot]? = nil) -> [NodeState] {
        let byIndex = Dictionary(existing.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        let pool = availableSlots ?? targetSlots.compactMap { $0 }
        var next = 0
        var floor: Date?
        return targetSlots.indices.map { offset in
            let index = offset + 1
            var state = byIndex[index] ?? NodeState(index: index)
            var position = max(next, offset)
            if let floor {
                while position < pool.count, pool[position].date <= floor { position += 1 }
            }
            let candidate = position < pool.count ? pool[position] : nil
            if state.dateOverridden, let date = state.date, candidate?.date != date {
                floor = max(floor ?? date, date)
                next = max(next, offset + 1)
            } else {
                state.dateOverridden = false
                state.date = candidate?.date
                state.time = candidate?.time
                next = position + 1
            }
            return state
        }
    }
}
