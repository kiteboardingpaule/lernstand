import Foundation

extension Calendar {
    /// Gregorianisch, deutsche Locale, Woche beginnt am Montag.
    public static var semester: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// ISO-Wochentage in der Reihenfolge der Anzeige. Nur dafür: Vorlesungswochen und Rhythmen zählen immer ab Montag.
    public static func displayedWeekdays(startingOnSunday: Bool) -> [Int] {
        startingOnSunday ? [7, 1, 2, 3, 4, 5, 6] : Array(1...7)
    }

    /// Erster Tag der angezeigten Woche, in der `date` liegt.
    public func startOfDisplayedWeek(for date: Date, startingOnSunday: Bool) -> Date {
        let weekday = isoWeekday(of: date)
        let offset = startingOnSunday ? weekday % 7 : weekday - 1
        return self.date(byAdding: .day, value: -offset, to: startOfDay(for: date))!
    }

    /// ISO-Wochentag: 1 = Montag … 7 = Sonntag.
    public func isoWeekday(of date: Date) -> Int {
        let weekday = component(.weekday, from: date) // 1 = Sonntag
        return ((weekday + 5) % 7) + 1
    }
}

/// Ein Zeitraum ganzer Tage, beide Enden eingeschlossen.
public struct DayRange: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public func contains(_ date: Date, calendar: Calendar = .semester) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= calendar.startOfDay(for: start) && day <= calendar.startOfDay(for: end)
    }
}

/// Vorlesungszeit eines Semesters mit Ausfallzeiträumen.
public struct SemesterCalendar: Sendable {
    public var start: Date
    public var end: Date
    public var breaks: [DayRange]
    public var calendar: Calendar

    public init(start: Date, end: Date, breaks: [DayRange] = [], calendar: Calendar = .semester) {
        self.start = calendar.startOfDay(for: start)
        self.end = calendar.startOfDay(for: end)
        self.breaks = breaks
        self.calendar = calendar
    }

    /// Montag der ersten Vorlesungswoche.
    public var firstMonday: Date {
        let offset = calendar.isoWeekday(of: start) - 1
        return calendar.date(byAdding: .day, value: -offset, to: start)!
    }

    public func isBreak(_ date: Date) -> Bool {
        breaks.contains { $0.contains(date, calendar: calendar) }
    }

    /// Liegt der Tag in der Vorlesungszeit und nicht in einer Pause?
    public func isLectureDay(_ date: Date) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= start && day <= end && !isBreak(day)
    }

    /// Vorlesungswoche (1-basiert, Kalenderwochen ab `firstMonday`). Kann außerhalb des Semesters < 1 oder > `weekCount` sein.
    public func lectureWeek(of date: Date) -> Int {
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: firstMonday, to: day).day ?? 0
        return Int((Double(days) / 7).rounded(.down)) + 1
    }

    public var weekCount: Int { lectureWeek(of: end) }
}
