import Foundation

/// Wann und wie lange an einem Tag gelernt wird.
public struct StudyTime: Codable, Hashable, Sendable {
    public var start: TimeOfDay
    public var minutes: Int

    public init(start: TimeOfDay, minutes: Int) {
        self.start = start
        self.minutes = max(5, minutes)
    }

    /// Gleich lang, aber früher begonnen, falls es sonst zu spät endet. Vor 6 Uhr beginnt nichts.
    public func endingBy(_ end: Int) -> StudyTime {
        guard start.minutes + minutes > end else { return self }
        return StudyTime(start: TimeOfDay(minutes: max(6 * 60, end - minutes)), minutes: minutes)
    }

    public func interval(on day: Date, calendar: Calendar = .semester) -> DateInterval {
        let begin = calendar.date(bySettingHour: start.hour, minute: start.minute, second: 0, of: day) ?? day
        return DateInterval(start: begin, duration: TimeInterval(minutes * 60))
    }
}

/// Einstellungen für den Abgleich mit dem Kalender, je Semester.
public struct CalendarSyncSettings: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        /// Ein Termin am Tag, die Aufgaben stehen in der Notiz.
        case block
        /// Jede Sache als eigener Termin, nacheinander in der Lernzeit.
        case single
        /// Ein ganztägiger Eintrag am Tag.
        case allDay
    }

    public var isEnabled = false
    public var style = Style.block
    /// ISO-Wochentag → Lernzeit. Fehlt einer, gilt der Standard.
    public var weekdays: [Int: StudyTime] = [:]
    /// „yyyy-MM-dd“ → Lernzeit nur an diesem Tag.
    public var dates: [String: StudyTime] = [:]
    /// Tage, die nicht im Kalender erscheinen sollen.
    public var offDates: Set<String> = []
    /// Von Hand eingeteilte Tage: Was keine eigene Uhrzeit hat, steht nur im Tagesplan, statt die Lernzeit zu füllen.
    public var manualDates: Set<String> = []
    public var includesExams = false
    public var includesDeadlines = false
    /// Minuten vorher erinnern; `nil` = keine Erinnerung.
    public var alarmMinutes: Int?

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        style = try values.decodeIfPresent(Style.self, forKey: .style) ?? .block
        weekdays = try values.decodeIfPresent([Int: StudyTime].self, forKey: .weekdays) ?? [:]
        dates = try values.decodeIfPresent([String: StudyTime].self, forKey: .dates) ?? [:]
        offDates = try values.decodeIfPresent(Set<String>.self, forKey: .offDates) ?? []
        manualDates = try values.decodeIfPresent(Set<String>.self, forKey: .manualDates) ?? []
        includesExams = try values.decodeIfPresent(Bool.self, forKey: .includesExams) ?? false
        includesDeadlines = try values.decodeIfPresent(Bool.self, forKey: .includesDeadlines) ?? false
        alarmMinutes = try values.decodeIfPresent(Int.self, forKey: .alarmMinutes)
    }

    /// Unter der Woche nachmittags, am Wochenende vormittags.
    public static func standardTime(weekday: Int) -> StudyTime {
        StudyTime(start: TimeOfDay(hour: weekday >= 6 ? 10 : 16, minute: 0), minutes: 120)
    }

    public func time(weekday: Int) -> StudyTime { weekdays[weekday] ?? Self.standardTime(weekday: weekday) }

    public func time(on day: Date, calendar: Calendar = .semester) -> StudyTime {
        dates[BackupCodec.dayString(day, calendar: calendar)] ?? time(weekday: calendar.isoWeekday(of: day))
    }

    public func hasOwnTime(on day: Date) -> Bool { dates[BackupCodec.dayString(day)] != nil }

    /// `nil` nimmt die eigene Zeit des Tags wieder weg. Was ohnehin dem Wochentag entspricht, ist keine eigene.
    public mutating func setTime(_ time: StudyTime?, on day: Date, calendar: Calendar = .semester) {
        let usual = self.time(weekday: calendar.isoWeekday(of: day))
        dates[BackupCodec.dayString(day, calendar: calendar)] = time == usual ? nil : time
    }

    public func isOff(_ day: Date) -> Bool { offDates.contains(BackupCodec.dayString(day)) }

    public func isManual(_ day: Date) -> Bool { manualDates.contains(BackupCodec.dayString(day)) }

    public mutating func setManual(_ isManual: Bool, on day: Date) {
        let key = BackupCodec.dayString(day)
        if isManual { manualDates.insert(key) } else { manualDates.remove(key) }
    }

    public mutating func setOff(_ isOff: Bool, on day: Date) {
        let key = BackupCodec.dayString(day)
        if isOff { offDates.insert(key) } else { offDates.remove(key) }
    }
}

/// Etwas, das an einem Tag gelernt werden soll.
public struct StudyItem: Equatable, Sendable {
    /// Kürzel des Fachs; `nil` bei eigenen Aufgaben.
    public var subject: String?
    public var title: String
    public var detail: String?
    public var isDone: Bool
    /// Eigene Uhrzeit: wird ein eigener Termin statt Teil der Lernzeit des Tags.
    public var time: StudyTime?
    /// Kennung der Sache; bleibt gleich, wenn sie auf einen anderen Tag zieht.
    public var key: String
    /// Eigene Länge im Lernblock. Hat mindestens eine Sache eine, ist er fein eingeteilt.
    public var share: Int?

    public init(subject: String? = nil, title: String, detail: String? = nil, isDone: Bool = false, time: StudyTime? = nil, key: String = "", share: Int? = nil) {
        self.share = share
        self.subject = subject
        self.title = title
        self.detail = detail
        self.isDone = isDone
        self.time = time
        self.key = key
    }

    var name: String { [subject, title].compactMap { $0 }.joined(separator: " ") }
}

/// Klausur oder Frist.
public struct CalendarMark: Equatable, Sendable {
    public var title: String
    public var day: Date
    /// Mit Uhrzeit endet der Eintrag dann, sonst ist er ganztägig.
    public var time: TimeOfDay?
    public var notes: String

    public init(title: String, day: Date, time: TimeOfDay? = nil, notes: String = "") {
        self.title = title
        self.day = day
        self.time = time
        self.notes = notes
    }

    /// Schlüssel des Termins, solange es ihn an dem Tag nur einmal gibt.
    public func key(calendar: Calendar = .semester) -> String {
        "termin/\(BackupCodec.dayString(day, calendar: calendar))/\(title.filter { $0.isLetter || $0.isNumber })"
    }
}

/// Ein Termin, wie er im Kalender stehen soll.
public struct CalendarEntry: Codable, Equatable, Sendable, Identifiable {
    /// Daran erkennt die App ihre Termine wieder.
    public var key: String
    public var title: String
    public var notes: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var alarmMinutes: Int?
    /// Kennungen der Sachen darin. Steht nicht im Kalender, sondern hilft, Änderungen von dort zuzuordnen.
    public var items: [String] = []

    public var id: String { key }

    public init(key: String, title: String, notes: String, start: Date, end: Date, isAllDay: Bool, alarmMinutes: Int? = nil, items: [String] = []) {
        self.items = items
        self.key = key
        self.title = title
        self.notes = notes
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.alarmMinutes = alarmMinutes
    }

    /// Steht im Kalender schon dasselbe? Kalender-Server ändern Kleinigkeiten (Leerraum am Ende, Sekunden,
    /// das Ende ganztägiger Termine); würde das zählen, schriebe die App endlos neu.
    func matches(_ other: CalendarEntry, calendar: Calendar = .semester) -> Bool {
        hasSameTitle(as: other) && Self.plain(notes) == Self.plain(other.notes) && alarmMinutes == other.alarmMinutes
            && hasSameTime(as: other, calendar: calendar)
    }

    private static func plain(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func hasSameTitle(as other: CalendarEntry) -> Bool { Self.plain(title) == Self.plain(other.title) }

    public func hasSameTime(as other: CalendarEntry, calendar: Calendar = .semester) -> Bool {
        guard isAllDay == other.isAllDay else { return false }
        if isAllDay { return calendar.isDate(start, inSameDayAs: other.start) }
        return abs(start.timeIntervalSince(other.start)) < 60 && abs(end.timeIntervalSince(other.end)) < 60
    }
}

/// Was im Kalender zu tun ist, damit er zum Plan passt.
public struct CalendarChanges<ID: Hashable> {
    public var create: [CalendarEntry] = []
    public var update: [(id: ID, entry: CalendarEntry)] = []
    public var delete: [ID] = []

    public var isEmpty: Bool { create.isEmpty && update.isEmpty && delete.isEmpty }
}

public enum CalendarPlanner {
    /// Termine für die Lerntage. Leere und abgeschaltete Tage bekommen keinen.
    public static func entries(for days: [(day: Date, items: [StudyItem])], marks: [CalendarMark] = [],
                               settings: CalendarSyncSettings, calendar: Calendar = .semester) -> [CalendarEntry] {
        var result: [CalendarEntry] = []
        var used: [String: Int] = [:]
        func unique(_ base: String) -> String {
            used[base, default: 0] += 1
            return used[base]! == 1 ? base : "\(base)-\(used[base]!)"
        }
        for (day, all) in days where !settings.isOff(day) {
            for item in all {
                guard let time = item.time else { continue }
                let interval = time.interval(on: day, calendar: calendar)
                result.append(CalendarEntry(key: unique("sache/\(item.key)"), title: (item.isDone ? "✓ " : "") + item.name, notes: item.detail ?? "",
                                            start: interval.start, end: interval.end, isAllDay: false, alarmMinutes: settings.alarmMinutes, items: [item.key]))
            }
            let items = settings.isManual(day) ? [] : all.filter { $0.time == nil }
            guard !items.isEmpty else { continue }
            let key = BackupCodec.dayString(day, calendar: calendar)
            let interval = settings.time(on: day, calendar: calendar).interval(on: day, calendar: calendar)
            let segments = BlockPlanner.segments(total: Int(interval.duration / 60), shares: items.map(\.share))
            func moment(_ minutes: Int) -> Date { interval.start.addingTimeInterval(TimeInterval(minutes * 60)) }
            switch settings.style {
            case .block, .allDay:
                let isAllDay = settings.style == .allDay
                let start = calendar.startOfDay(for: day)
                // Fein eingeteilt bleibt es ein Termin, nur die Notiz nennt die Zeiten.
                let isDivided = !isAllDay && items.contains { $0.share != nil }
                let lines = zip(items, segments).map { item, segment in
                    line(item, time: isDivided ? "\(clock(moment(segment.start), calendar)) – \(clock(moment(segment.end), calendar))  " : "")
                }
                result.append(CalendarEntry(key: "lernen/\(key)", title: blockTitle(items), notes: lines.joined(separator: "\n"),
                                            start: isAllDay ? start : interval.start, end: isAllDay ? start : interval.end,
                                            isAllDay: isAllDay, alarmMinutes: isAllDay ? nil : settings.alarmMinutes, items: items.map(\.key)))
            case .single:
                for (index, (item, segment)) in zip(items, segments).enumerated() {
                    result.append(CalendarEntry(key: "lernen/\(key)/\(index + 1)", title: (item.isDone ? "✓ " : "") + item.name, notes: item.detail ?? "",
                                                start: moment(segment.start), end: moment(segment.end), isAllDay: false, alarmMinutes: index == 0 ? settings.alarmMinutes : nil, items: [item.key]))
                }
            }
        }
        for mark in marks {
            let key = unique(mark.key(calendar: calendar))
            let day = calendar.startOfDay(for: mark.day)
            if let time = mark.time, let end = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day) {
                result.append(CalendarEntry(key: key, title: mark.title, notes: mark.notes, start: max(day, end.addingTimeInterval(-30 * 60)), end: end, isAllDay: false))
            } else {
                result.append(CalendarEntry(key: key, title: mark.title, notes: mark.notes, start: day, end: day, isAllDay: true))
            }
        }
        return result
    }

    /// „Lernen: Turbo, Thermo 2 +1“
    static func blockTitle(_ items: [StudyItem]) -> String {
        var labels: [String] = []
        for item in items where !labels.contains(item.subject ?? item.title) { labels.append(item.subject ?? item.title) }
        let more = labels.count > 3 ? " +\(labels.count - 3)" : ""
        return (items.allSatisfy(\.isDone) ? "✓ " : "") + "Lernen: " + labels.prefix(3).joined(separator: ", ") + more
    }

    private static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0).string
    }

    private static func line(_ item: StudyItem, time: String) -> String {
        (item.isDone ? "✓ " : "○ ") + time + item.name + (item.detail.map { " · \($0)" } ?? "")
    }

    /// Vergleicht den Kalender mit dem Soll. `existing` darf nur Termine enthalten, die die App selbst angelegt hat.
    public static func changes<ID: Hashable>(existing: [(id: ID, entry: CalendarEntry)], desired: [CalendarEntry]) -> CalendarChanges<ID> {
        var changes = CalendarChanges<ID>()
        var open = Dictionary(desired.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        // Doppelt vorhanden: Es bleibt der Termin, der schon richtig liegt, nicht einfach der frühere.
        let settled = existing.filter { entry in open[entry.entry.key].map { entry.entry.hasSameTime(as: $0) } ?? false }
        let others = existing.filter { entry in !(open[entry.entry.key].map { entry.entry.hasSameTime(as: $0) } ?? false) }
        for (id, entry) in settled + others {
            // Nicht mehr gewollt oder doppelt vorhanden: weg damit.
            guard let wanted = open.removeValue(forKey: entry.key) else {
                changes.delete.append(id)
                continue
            }
            if !entry.matches(wanted) { changes.update.append((id, wanted)) }
        }
        changes.create = desired.filter { open.removeValue(forKey: $0.key) != nil }
        return changes
    }

    /// Beginn der freien Zeit, die am nächsten an `preferred` liegt, in Viertelstunden zwischen 7 und 23 Uhr.
    public static func freeStart(minutes: Int, on day: Date, busy: [DateInterval], preferred: TimeOfDay,
                                 notBefore: Date? = nil, calendar: Calendar = .semester) -> TimeOfDay? {
        let last = 23 * 60 - minutes
        guard last >= 7 * 60 else { return nil }
        return stride(from: 7 * 60, through: last, by: 15)
            .sorted { (abs($0 - preferred.minutes), $0) < (abs($1 - preferred.minutes), $1) }
            .map { TimeOfDay(minutes: $0) }
            .first { time in
                let interval = StudyTime(start: time, minutes: minutes).interval(on: day, calendar: calendar)
                if let notBefore, interval.start < notBefore { return false }
                return !busy.contains { overlaps($0, interval) }
            }
    }

    /// Aneinandergrenzen zählt nicht als Überschneidung.
    public static func overlaps(_ lhs: DateInterval, _ rhs: DateInterval) -> Bool {
        lhs.start < rhs.end && rhs.start < lhs.end
    }

    /// Spalten für die Wochenansicht: Was sich überschneidet, steht nebeneinander.
    public static func lanes(_ intervals: [DateInterval]) -> [(lane: Int, count: Int)] {
        var result = Array(repeating: (lane: 0, count: 1), count: intervals.count)
        var cluster: [Int] = []
        var laneEnds: [Date] = []
        var clusterEnd = Date.distantPast
        func close() {
            for index in cluster { result[index].count = laneEnds.count }
            cluster = []
            laneEnds = []
        }
        for index in intervals.indices.sorted(by: { (intervals[$0].start, intervals[$1].end) < (intervals[$1].start, intervals[$0].end) }) {
            let interval = intervals[index]
            if interval.start >= clusterEnd { close() }
            if let lane = laneEnds.firstIndex(where: { $0 <= interval.start }) {
                laneEnds[lane] = interval.end
                result[index].lane = lane
            } else {
                result[index].lane = laneEnds.count
                laneEnds.append(interval.end)
            }
            cluster.append(index)
            clusterEnd = cluster.count == 1 ? interval.end : max(clusterEnd, interval.end)
        }
        close()
        return result
    }
}

/// Ein Platz in der Wochenansicht: Spalte und Minuten ab Mitternacht.
public struct GridSlot: Equatable, Sendable {
    public var column: Int
    public var start: Int
    public var minutes: Int

    public static let step = 15
    static let day = 24 * 60

    public init(column: Int, start: Int, minutes: Int) {
        self.column = column
        self.start = start
        self.minutes = minutes
    }

    public var time: StudyTime { StudyTime(start: TimeOfDay(minutes: start), minutes: minutes) }
    public var end: Int { start + minutes }

    static func snap(_ minutes: Double, to step: Int) -> Int { Int((minutes / Double(step)).rounded()) * step }

    /// Auf das Raster gelegt. Wer gar nicht gezogen hat (z. B. nur auf einen anderen Tag), behält seine krumme Zeit.
    private static func shifted(_ value: Int, by delta: Double, step: Int) -> Int {
        snap(delta, to: step) == 0 ? value : snap(Double(value) + delta, to: step)
    }

    /// Verschoben um Spalten und Minuten, ganz innerhalb des Tags und der erlaubten Spalten.
    public func moved(columns: Int, minutes delta: Double, within range: ClosedRange<Int>, step: Int = GridSlot.step) -> GridSlot {
        let latest = max(0, Self.day - min(minutes, Self.day))
        return GridSlot(column: min(max(column + columns, range.lowerBound), range.upperBound),
                        start: min(max(Self.shifted(start, by: delta, step: step), 0), latest), minutes: minutes)
    }

    /// Am unteren Rand gezogen: Der Beginn bleibt.
    public func resizedEnd(by delta: Double, step: Int = GridSlot.step) -> GridSlot {
        let end = min(max(Self.shifted(self.end, by: delta, step: step), start + step), Self.day)
        return GridSlot(column: column, start: start, minutes: max(5, end - start))
    }

    /// Am oberen Rand gezogen: Das Ende bleibt.
    public func resizedStart(by delta: Double, step: Int = GridSlot.step) -> GridSlot {
        let begin = max(min(Self.shifted(start, by: delta, step: step), end - step), 0)
        return GridSlot(column: column, start: begin, minutes: end - begin)
    }

    /// Auf freier Fläche aufgezogen, in beide Richtungen.
    public static func drawn(column: Int, from: Double, to: Double, step: Int = GridSlot.step) -> GridSlot {
        // Der Anfang rastet nach unten ein: Er gehört zu der Viertelstunde, in der die Maus gedrückt wurde.
        let anchor = min(max(Int(from) / step * step, 0), day - step)
        let other = min(max(snap(to, to: step), 0), day)
        if other > anchor { return GridSlot(column: column, start: anchor, minutes: max(step, other - anchor)) }
        return GridSlot(column: column, start: other, minutes: max(step, anchor + step - other))
    }

    /// Fallen gelassen oder doppelt geklickt: beginnt an dieser Stelle.
    public static func placed(column: Int, at minute: Double, minutes: Int = 60, step: Int = GridSlot.step) -> GridSlot {
        GridSlot(column: column, start: min(max(snap(minute, to: step), 0), day - minutes), minutes: minutes)
    }
}

/// Zoom der Wochenansicht: Höhe einer Stunde in Punkten, und was davon abhängt.
public struct GridZoom: Equatable, Sendable {
    public static let standard = 46.0
    public static let range = 24.0...420.0

    public private(set) var hourHeight: Double

    public init(hourHeight: Double = GridZoom.standard) {
        self.hourHeight = min(max(hourHeight, Self.range.lowerBound), Self.range.upperBound)
    }

    /// Raster beim Ziehen in Minuten. Feiner als 5 wird es bewusst nicht, auch ganz nah.
    public var step: Int { hourHeight >= 90 ? 5 : 15 }

    /// Abstand der Beschriftungen bzw. Linien in Minuten, ohne dass sie sich drängen.
    public var labelStep: Int { spacing(atLeast: 28) }
    public var lineStep: Int { spacing(atLeast: 20) }

    private func spacing(atLeast points: Double) -> Int {
        [5, 10, 15, 30].first { Double($0) / 60 * hourHeight >= points } ?? 60
    }

    /// Größer oder kleiner, wobei die Uhrzeit bei `anchor` unter dem Mauszeiger stehen bleibt.
    /// `anchor` und `offset` sind Höhen im Inhalt; zurück kommt die neue obere Kante des sichtbaren Ausschnitts.
    public func zoomed(by factor: Double, anchor: Double, offset: Double, viewport: Double) -> (zoom: GridZoom, offset: Double) {
        let next = GridZoom(hourHeight: hourHeight * factor)
        let ratio = next.hourHeight / hourHeight
        let lowest = max(0, 24 * next.hourHeight - viewport)
        return (next, min(max(anchor * ratio - (anchor - offset), 0), lowest))
    }
}

extension DayFormat {
    /// „45 Min.“, „2 Std.“, „1 Std. 30 Min.“
    public static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return [hours > 0 ? "\(hours) Std." : nil, rest > 0 || hours == 0 ? "\(rest) Min." : nil].compactMap { $0 }.joined(separator: " ")
    }
}
