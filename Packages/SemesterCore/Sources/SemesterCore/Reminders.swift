import Foundation

/// Eine Frist, an die erinnert werden soll.
public struct DeadlineInfo: Sendable {
    public var id: String
    public var title: String
    public var date: Date
    public var time: TimeOfDay?
    public var isDone: Bool
    public var isCancelled: Bool

    public init(id: String, title: String, date: Date, time: TimeOfDay? = nil, isDone: Bool = false, isCancelled: Bool = false) {
        self.id = id
        self.title = title
        self.date = date
        self.time = time
        self.isDone = isDone
        self.isCancelled = isCancelled
    }
}

public struct Reminder: Hashable, Sendable {
    public var id: String
    public var fireDate: Date
    public var title: String
    public var body: String
}

/// Eine Hausaufgabe, an die am Abend vorher erinnert wird.
public struct HomeworkInfo: Sendable {
    public var subject: String?
    public var text: String
    public var due: Date

    public init(subject: String?, text: String, due: Date) {
        self.subject = subject
        self.text = text
        self.due = due
    }
}

public enum ReminderPlanner {
    /// Eine Mitteilung je Tag am Vortag, mit allen offenen Hausaufgaben für diesen Tag.
    public static func homeworkReminders(for homework: [HomeworkInfo], now: Date, at time: TimeOfDay, calendar: Calendar = .semester) -> [Reminder] {
        Dictionary(grouping: homework) { calendar.startOfDay(for: $0.due) }.sorted { $0.key < $1.key }.compactMap { due, items in
            guard let day = calendar.date(byAdding: .day, value: -1, to: due),
                  let fireDate = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day), fireDate > now else { return nil }
            return Reminder(id: "homework-\(BackupCodec.dayString(due, calendar: calendar))", fireDate: fireDate,
                            title: items.count == 1 ? "Eine Hausaufgabe für morgen" : "\(items.count) Hausaufgaben für morgen",
                            body: items.map { ($0.subject.map { $0 + ": " } ?? "") + $0.text }.joined(separator: "\n"))
        }
    }

    /// Tage vor der Frist, an denen erinnert wird.
    public static let daysBefore = [2, 1]

    /// Erinnerungen für offene Fristen, chronologisch und auf `limit` begrenzt (macOS hält nur 64 ausstehende Mitteilungen).
    public static func reminders(for deadlines: [DeadlineInfo], now: Date, at time: TimeOfDay,
                                 calendar: Calendar = .semester, limit: Int = 60) -> [Reminder] {
        var result: [Reminder] = []
        for deadline in deadlines where !deadline.isDone && !deadline.isCancelled {
            let due = DayFormat.short(deadline.date, calendar: calendar) + (deadline.time.map { " " + $0.string } ?? "")
            for days in daysBefore {
                guard let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: deadline.date)),
                      let fireDate = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day),
                      fireDate > now else { continue }
                let when = days == 1 ? "morgen" : "übermorgen"
                result.append(Reminder(id: "\(deadline.id)-\(days)", fireDate: fireDate, title: deadline.title,
                                       body: "Frist \(when), \(due). Noch nicht abgehakt."))
            }
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }
}
