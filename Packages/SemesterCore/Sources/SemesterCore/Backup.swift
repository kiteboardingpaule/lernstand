import Foundation

/// JSON-Format für Backup und Setup-Dateien. Datumsangaben als „yyyy-MM-dd“.
///
/// Setup-Dateien dürfen `nodes` weglassen: Die App erzeugt die Termine dann aus
/// der Regel und hakt die Indizes in `done` ab.
public struct BackupFile: Codable, Sendable {
    public var format: String
    public var version: Int
    public var semesters: [SemesterDTO]

    public static let formatName = "semester-progress"
    public static let currentVersion = 1

    public init(semesters: [SemesterDTO]) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.semesters = semesters
    }
}

public struct SemesterDTO: Codable, Sendable {
    public var name: String
    public var start: Date
    public var end: Date
    public var breaks: [DayRange]?
    public var isActive: Bool?
    /// „uni“ oder „schule“; fehlt es, gilt „uni“.
    public var mode: String?
    /// „noten“ oder „punkte“; fehlt es, Noten.
    public var gradeScale: String?
    public var subjects: [SubjectDTO]
    public var generalTodos: [TodoDTO]?
    public var generalNotes: String?
    public var exams: [ExamDTO]?
    /// Tagespläne, auch vergangene (für den Verlauf).
    public var plan: [PlanDTO]?
    public var catchUp: CatchUpSettings?
    public var calendarSync: CalendarSyncSettings?

    public init(name: String, start: Date, end: Date, breaks: [DayRange]? = nil, isActive: Bool? = nil, mode: String? = nil,
                subjects: [SubjectDTO] = [], generalTodos: [TodoDTO]? = nil, generalNotes: String? = nil,
                exams: [ExamDTO]? = nil, plan: [PlanDTO]? = nil, catchUp: CatchUpSettings? = nil,
                calendarSync: CalendarSyncSettings? = nil) {
        self.name = name
        self.start = start
        self.end = end
        self.breaks = breaks
        self.isActive = isActive
        self.mode = mode
        self.subjects = subjects
        self.generalTodos = generalTodos
        self.generalNotes = generalNotes
        self.exams = exams
        self.plan = plan
        self.catchUp = catchUp
        self.calendarSync = calendarSync
    }
}

/// Eintrag im Tagesplan. Ein Node über `course`, `channel` und `index`; ein Todo über `todo` (Text)
/// und `course` (ohne Fach: allgemein); sonst eine eigene Aufgabe mit `text` und `done`.
/// Die Reihenfolge eines Tags ist die Reihenfolge in der Liste.
public struct PlanDTO: Codable, Sendable, Equatable {
    public var day: Date
    public var course: String?
    public var channel: String?
    public var index: Int?
    public var todo: String?
    /// Nur Hausaufgaben: Fälligkeit, weil derselbe Text („Vokabeln“) oft vorkommt.
    public var due: Date?
    public var text: String?
    public var done: Bool?
    /// Liegen geblieben und übernommen oder verworfen.
    public var closed: Bool?
    /// Vom Aufholplan verteilt.
    public var auto: Bool?
    /// Eigene Uhrzeit; fehlt sie, gehört es zur Lernzeit des Tags.
    public var time: StudyTime?
    /// Eigene Länge in der Lernzeit, wenn sie fein eingeteilt ist.
    public var minutes: Int?

    public init(day: Date, course: String? = nil, channel: String? = nil, index: Int? = nil, todo: String? = nil,
                text: String? = nil, done: Bool? = nil, closed: Bool? = nil) {
        self.day = day
        self.course = course
        self.channel = channel
        self.index = index
        self.todo = todo
        self.text = text
        self.done = done
        self.closed = closed
    }
}

/// Eine Klausur. `course` ist der Name des Fachs; ohne Fach zählt nur `name`.
public struct ExamDTO: Codable, Sendable {
    public var name: String
    public var course: String?
    public var date: Date
    /// Termin steht noch nicht sicher fest („voraussichtlich“).
    public var tentative: Bool?
    public var note: String?
    /// „klausur“, „schulaufgabe“, „kurzarbeit“, „stegreifaufgabe“, „test“, „referat“ oder „muendlich“; fehlt es, eine Klausur.
    public var kind: String?
    /// Nur Setup: Themengebiete, die beim Import angelegt werden. Im Backup stehen sie als Nodes mit `exam`.
    public var topics: [String]?

    public init(name: String, course: String? = nil, date: Date, tentative: Bool? = nil, note: String? = nil) {
        self.name = name
        self.course = course
        self.date = date
        self.tentative = tentative
        self.note = note
    }
}

/// Eine Note. `kind` wie bei Prüfungen, dazu „mitarbeit“ für die mündliche Note aus dem Unterricht.
public struct GradeDTO: Codable, Sendable {
    public var value: Double
    /// Wert in Punkten (0 bis 15) statt als Note.
    public var points: Bool?
    public var kind: String?
    public var title: String?
    public var date: Date
    /// Stelle der Prüfung in `exams` des Semesters, ab 0.
    public var exam: Int?

    public init(value: Double, points: Bool? = nil, kind: String? = nil, title: String? = nil, date: Date, exam: Int? = nil) {
        self.value = value
        self.points = points
        self.kind = kind
        self.title = title
        self.date = date
        self.exam = exam
    }
}

public struct SubjectDTO: Codable, Sendable {
    public var name: String
    public var shortName: String?
    /// Hex, z. B. „#3B82F6“.
    public var color: String?
    public var ects: Int?
    /// Tage mit Unterricht: 1 = Montag … 7 = Sonntag.
    public var lessons: [Int]?
    public var grades: [GradeDTO]?
    /// Fehlt sie, zählt es halb und halb.
    public var gradeWeighting: GradeWeighting?
    public var channels: [ChannelDTO]?
    public var todos: [TodoDTO]?
    public var notes: String?
    /// Ausgeblendet: zählt nirgends mit.
    public var hidden: Bool?

    public init(name: String, shortName: String? = nil, color: String? = nil, ects: Int? = nil,
                channels: [ChannelDTO]? = nil, todos: [TodoDTO]? = nil, notes: String? = nil, hidden: Bool? = nil) {
        self.name = name
        self.shortName = shortName
        self.color = color
        self.ects = ects
        self.channels = channels
        self.todos = todos
        self.notes = notes
        self.hidden = hidden
    }
}

public struct ChannelDTO: Codable, Sendable {
    public var name: String
    public var kind: ChannelKind
    public var rules: [RecurrenceRule]?
    /// Kurzform für Setup-Dateien: eine Regel aus Wochentagen, Rhythmus und Startwoche.
    public var weekdays: [Int]?
    public var intervalWeeks: Int?
    public var startWeek: Int?
    /// Feste Anzahl; fehlt sie, gelten die Regeln bis zu ihrem Ende.
    public var count: Int?
    /// Einzelne Fristen ohne Regel.
    public var deadlines: [Date]?
    /// Ausgefallene Tage; die Nummern rücken nach.
    public var cancelledDates: [Date]?
    /// Zusatztermine außerhalb der Regeln.
    public var extraDates: [Date]?
    public var shiftOnCancel: Bool?
    public var isCollapsed: Bool?
    /// Liste der Themengebiete.
    public var topicList: Bool?
    /// Ausgeblendet: zählt nirgends mit.
    public var hidden: Bool?
    /// Nur „Ohne Termin“: so viele Nodes werden je Sonntag freigeschaltet.
    public var releasePerWeek: Int?
    public var releaseStartWeek: Int?
    /// 1 = jeden Sonntag, 2 = jeden zweiten …
    public var releaseIntervalWeeks: Int?
    /// Tage nach der Freigabe, bis Offenes zum Rückstand zählt.
    public var releaseGraceDays: Int?
    /// Nur Setup: 1-basierte Indizes, die schon erledigt sind.
    public var done: [Int]?
    /// Vollständiger Stand (Backup). Fehlt er, werden die Nodes erzeugt.
    public var nodes: [NodeDTO]?

    public init(name: String, kind: ChannelKind, rules: [RecurrenceRule]? = nil, weekdays: [Int]? = nil,
                intervalWeeks: Int? = nil, startWeek: Int? = nil, count: Int? = nil, deadlines: [Date]? = nil,
                cancelledDates: [Date]? = nil, extraDates: [Date]? = nil, shiftOnCancel: Bool? = nil, isCollapsed: Bool? = nil,
                hidden: Bool? = nil, releasePerWeek: Int? = nil, releaseStartWeek: Int? = nil,
                releaseIntervalWeeks: Int? = nil, releaseGraceDays: Int? = nil,
                done: [Int]? = nil, nodes: [NodeDTO]? = nil) {
        self.name = name
        self.kind = kind
        self.rules = rules
        self.weekdays = weekdays
        self.intervalWeeks = intervalWeeks
        self.startWeek = startWeek
        self.count = count
        self.deadlines = deadlines
        self.cancelledDates = cancelledDates
        self.extraDates = extraDates
        self.shiftOnCancel = shiftOnCancel
        self.isCollapsed = isCollapsed
        self.hidden = hidden
        self.releasePerWeek = releasePerWeek
        self.releaseStartWeek = releaseStartWeek
        self.releaseIntervalWeeks = releaseIntervalWeeks
        self.releaseGraceDays = releaseGraceDays
        self.done = done
        self.nodes = nodes
    }

    /// `rules`, sonst die Kurzform als eine Regel.
    public func resolvedRules(in semester: SemesterCalendar) -> [RecurrenceRule] {
        if let rules { return rules }
        guard let weekdays, !weekdays.isEmpty else { return [] }
        return [.legacy(weekdays: weekdays, intervalWeeks: intervalWeeks ?? 1, startWeek: startWeek ?? 1, in: semester)]
    }

    /// Nodes aus `nodes` oder, falls nicht vorhanden, aus den Regeln und `done` erzeugt.
    public func nodeStates(in semester: SemesterCalendar) -> [NodeState] {
        if let nodes {
            return nodes.map(\.state).sorted { $0.index < $1.index }
        }
        let slots = ChannelPlanner.slots(kind: kind, rules: resolvedRules(in: semester), count: count,
                                         cancelled: cancelledDates ?? [], extra: extraDates ?? [], manualDates: deadlines ?? [],
                                         releasePerWeek: releasePerWeek ?? 0, releaseStartWeek: releaseStartWeek ?? 1,
                                         releaseIntervalWeeks: releaseIntervalWeeks ?? 1, in: semester)
        let doneSet = Set(done ?? [])
        return NodeReconciler.reconcile(existing: [], targetSlots: slots).map { state in
            var state = state
            state.isDone = doneSet.contains(state.index)
            return state
        }
    }
}

public struct NodeDTO: Codable, Sendable {
    public var index: Int
    public var date: Date?
    public var time: TimeOfDay?
    public var topic: String?
    public var note: String?
    public var isDone: Bool?
    public var isCancelled: Bool?
    public var dateOverridden: Bool?
    /// Bewusst weggelassen.
    public var isSkipped: Bool?
    /// Tag des Abhakens (für Tagesplan und Verlauf), dazu die Uhrzeit.
    public var doneAt: Date?
    public var doneTime: TimeOfDay?
    /// Themengebiet: Stelle der Prüfung in `exams` des Semesters, ab 0.
    public var exam: Int?

    public init(_ state: NodeState) {
        index = state.index
        date = state.date
        time = state.time
        topic = state.topic
        note = state.note
        isDone = state.isDone ? true : nil
        isCancelled = state.isCancelled ? true : nil
        dateOverridden = state.dateOverridden ? true : nil
    }

    public var state: NodeState {
        NodeState(index: index, date: date, time: time, isDone: isDone ?? false, isCancelled: isCancelled ?? false,
                  topic: topic, note: note, dateOverridden: dateOverridden ?? false)
    }
}

public struct TodoDTO: Codable, Sendable {
    public var text: String
    public var isDone: Bool?
    /// Tag des Abhakens, dazu die Uhrzeit.
    public var doneAt: Date?
    public var doneTime: TimeOfDay?
    /// Hausaufgabe statt Todo.
    public var homework: Bool?
    public var due: Date?

    public init(text: String, isDone: Bool? = nil, doneAt: Date? = nil) {
        self.text = text
        self.isDone = isDone
        self.doneAt = doneAt
    }
}

public enum BackupError: LocalizedError {
    case wrongFormat
    case unsupportedVersion(Int)
    case invalidDate(String)

    public var errorDescription: String? {
        switch self {
        case .wrongFormat: "Die Datei ist keine Sicherung oder Setup-Datei von Lernstand."
        case .unsupportedVersion(let version): "Die Datei hat Version \(version), diese App kann nur bis Version \(BackupFile.currentVersion) lesen."
        case .invalidDate(let text): "Ungültiges Datum: „\(text)“ (erwartet yyyy-MM-dd)."
        }
    }
}

public enum BackupCodec {
    public static func encode(_ file: BackupFile, calendar: Calendar = .semester) throws -> Data {
        try dayEncoder(calendar: calendar).encode(file)
    }

    public static func decode(_ data: Data, calendar: Calendar = .semester) throws -> BackupFile {
        let file = try dayDecoder(calendar: calendar).decode(BackupFile.self, from: data)
        guard file.format == BackupFile.formatName else { throw BackupError.wrongFormat }
        guard file.version <= BackupFile.currentVersion else { throw BackupError.unsupportedVersion(file.version) }
        return file
    }

    /// Daten als „yyyy-MM-dd“, lesbar sortiert.
    static func dayEncoder(calendar: Calendar) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(dayString(date, calendar: calendar))
        }
        return encoder
    }

    static func dayDecoder(calendar: Calendar) -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = day(from: text, calendar: calendar) else { throw BackupError.invalidDate(text) }
            return date
        }
        return decoder
    }

    public static func dayString(_ date: Date, calendar: Calendar = .semester) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// „yyyy-MM-dd“ als lokale Mitternacht; volle ISO-8601-Zeitstempel werden auf den Tag gekürzt.
    public static func day(from text: String, calendar: Calendar = .semester) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3, text.count == 10 {
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        if let date = ISO8601DateFormatter().date(from: text) {
            return calendar.startOfDay(for: date)
        }
        return nil
    }
}
