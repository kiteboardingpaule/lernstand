import Foundation

public enum NodeStatus: Sendable {
    case done
    case cancelled
    /// Bewusst weggelassen: zählt wie ausgefallen nirgends mit.
    case skipped
    /// Termin vorbei, nicht erledigt: Rückstand.
    case overdue
    case today
    /// Freigeschaltet und noch im Puffer: offen, aber noch kein Rückstand.
    case available
    case upcoming
    /// Kein Termin, nicht erledigt.
    case unscheduled

    public static func of(
        isDone: Bool,
        isCancelled: Bool,
        date: Date?,
        today: Date,
        graceDays: Int = 0,
        calendar: Calendar = .semester
    ) -> NodeStatus {
        if isCancelled { return .cancelled }
        if isDone { return .done }
        guard let date else { return .unscheduled }
        let day = calendar.startOfDay(for: date)
        let now = calendar.startOfDay(for: today)
        if day > now { return .upcoming }
        if graceDays > 0, let due = calendar.date(byAdding: .day, value: graceDays, to: day), now <= due {
            return .available
        }
        return day < now ? .overdue : .today
    }

    /// Erster Tag, an dem ein offener Node mit diesem Termin zum Rückstand zählt.
    public static func overdueStart(for date: Date, graceDays: Int = 0, calendar: Calendar = .semester) -> Date {
        calendar.date(byAdding: .day, value: max(0, graceDays) + 1, to: calendar.startOfDay(for: date))!
    }
}

public struct ProgressSummary: Hashable, Sendable {
    /// Ohne ausgefallene und weggelassene Nodes.
    public var total = 0
    public var done = 0
    public var overdue = 0
    /// Fristen, die noch nicht abgelaufen und nicht abgehakt sind.
    public var pendingDeadlines = 0

    public init() {}

    /// Bei `isDeadline` zählt jede offene Frist mit, nicht erst die abgelaufene.
    public init(statuses: some Sequence<NodeStatus>, isDeadline: Bool = false) {
        for status in statuses {
            switch status {
            case .cancelled, .skipped: continue
            case .done: done += 1
            case .overdue: overdue += 1
            case .today, .available, .upcoming, .unscheduled: if isDeadline { pendingDeadlines += 1 }
            }
            total += 1
        }
    }

    /// Was in der App „offen“ heißt: Rückstand plus noch laufende Fristen.
    public var open: Int { overdue + pendingDeadlines }

    public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    public var percent: Int { Int((fraction * 100).rounded()) }

    public static func + (lhs: ProgressSummary, rhs: ProgressSummary) -> ProgressSummary {
        var sum = ProgressSummary()
        sum.total = lhs.total + rhs.total
        sum.done = lhs.done + rhs.done
        sum.overdue = lhs.overdue + rhs.overdue
        sum.pendingDeadlines = lhs.pendingDeadlines + rhs.pendingDeadlines
        return sum
    }
}

public enum DayFormat {
    static let weekdayNames = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]

    /// „Di 4.11.“
    public static func short(_ date: Date, calendar: Calendar = .semester) -> String {
        let parts = calendar.dateComponents([.day, .month], from: date)
        let weekday = weekdayNames[calendar.isoWeekday(of: date) - 1]
        return "\(weekday) \(parts.day ?? 0).\(parts.month ?? 0)."
    }

    /// „Mo 15.2.2027“
    public static func long(_ date: Date, calendar: Calendar = .semester) -> String {
        let weekday = weekdayNames[calendar.isoWeekday(of: date) - 1]
        return "\(weekday) \(full(date, calendar: calendar))"
    }

    /// „4.11.2026“
    public static func full(_ date: Date, calendar: Calendar = .semester) -> String {
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        return "\(parts.day ?? 0).\(parts.month ?? 0).\(parts.year ?? 0)"
    }

    /// „heute“, „morgen“, „in 5 Tagen“, „gestern“, „vor 3 Tagen“, gezählt in Kalendertagen.
    public static func relative(_ date: Date, today: Date, calendar: Calendar = .semester) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "heute"
        case 1: return "morgen"
        case -1: return "gestern"
        case ..<0: return "vor \(-days) Tagen"
        default: return "in \(days) Tagen"
        }
    }

    /// „Mo, Do“ für ISO-Wochentage.
    public static func weekdays(_ isoWeekdays: [Int]) -> String {
        Set(isoWeekdays).sorted().filter { (1...7).contains($0) }.map { weekdayNames[$0 - 1] }.joined(separator: ", ")
    }
}
