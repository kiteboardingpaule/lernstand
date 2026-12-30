import Foundation

/// Stundenplan: Wann ist das Fach das nächste Mal dran?
public enum LessonPlanner {
    /// Die nächsten Tage nach `day` (ohne ihn selbst) an diesen ISO-Wochentagen, ohne Ferien. Gesucht wird höchstens 120 Tage weit.
    public static func next(after day: Date, weekdays: Set<Int>, count: Int, breaks: [DayRange], calendar: Calendar = .semester) -> [Date] {
        guard !weekdays.isEmpty, count > 0 else { return [] }
        let start = calendar.startOfDay(for: day)
        var result: [Date] = []
        for offset in 1...120 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { break }
            guard weekdays.contains(calendar.isoWeekday(of: date)), !breaks.contains(where: { $0.contains(date, calendar: calendar) }) else { continue }
            result.append(date)
            if result.count == count { break }
        }
        return result
    }
}
