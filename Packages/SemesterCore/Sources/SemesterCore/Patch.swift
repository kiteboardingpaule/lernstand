import Foundation

/// Ergänzung für vorhandene Daten: neue Fächer, Ausfälle, Anzahl, Freigabe-Rhythmen und Themen je Kanal, dazu Klausuren.
/// Fach und Kanal werden über den Namen gefunden; vorhandene Themen bleiben unangetastet.
public struct PatchFile: Codable, Sendable {
    public var format: String
    public var version: Int
    /// Name des Semesters; fehlt er, gilt das aktive.
    public var semester: String?
    /// Neue Fächer im selben Format wie im Backup. Gibt es ein Fach mit dem Namen schon, bleibt es unverändert.
    public var courses: [SubjectDTO]?
    public var channels: [ChannelPatch]
    public var exams: [ExamPatch]?
    public var homework: [HomeworkPatch]?

    public static let formatName = "semester-progress-patch"
    public static let currentVersion = 1

    public init(semester: String? = nil, courses: [SubjectDTO]? = nil, channels: [ChannelPatch] = [], exams: [ExamPatch]? = nil, homework: [HomeworkPatch]? = nil) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.semester = semester
        self.courses = courses
        self.channels = channels
        self.exams = exams
        self.homework = homework
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decode(Int.self, forKey: .version)
        semester = try container.decodeIfPresent(String.self, forKey: .semester)
        courses = try container.decodeIfPresent([SubjectDTO].self, forKey: .courses)
        channels = try container.decodeIfPresent([ChannelPatch].self, forKey: .channels) ?? []
        exams = try container.decodeIfPresent([ExamPatch].self, forKey: .exams)
        homework = try container.decodeIfPresent([HomeworkPatch].self, forKey: .homework)
    }
}

/// Hausaufgabe aus einer Ergänzung.
public struct HomeworkPatch: Codable, Sendable {
    /// Name oder Kurzname; fehlt er, ohne Fach.
    public var course: String?
    public var text: String
    /// „2027-02-15“; fehlt es, gilt die nächste Stunde des Fachs.
    public var due: String?

    public init(course: String? = nil, text: String, due: String? = nil) {
        self.course = course
        self.text = text
        self.due = due
    }
}

/// Klausur aus einer Ergänzung: mit `course` (Name oder Kurzname) oder nur mit `name`.
public struct ExamPatch: Codable, Sendable {
    public var course: String?
    public var name: String?
    /// „2027-02-15“
    public var date: String
    public var tentative: Bool?
    public var note: String?
    /// Wie in `ExamDTO`.
    public var kind: String?
    public var topics: [String]?

    public init(course: String? = nil, name: String? = nil, date: String, tentative: Bool? = nil, note: String? = nil, kind: String? = nil, topics: [String]? = nil) {
        self.course = course
        self.name = name
        self.date = date
        self.tentative = tentative
        self.note = note
        self.kind = kind
        self.topics = topics
    }

    public var day: Date? { BackupCodec.day(from: date) }
}

public struct ChannelPatch: Codable, Sendable {
    /// Name oder Kurzname des Fachs.
    public var course: String
    public var channel: String
    public var releasePerWeek: Int?
    public var releaseStartWeek: Int?
    public var releaseIntervalWeeks: Int?
    public var releaseGraceDays: Int?
    /// Ausgefallene Tage („2026-12-21“), zusätzlich zu den schon eingetragenen.
    public var cancelledDates: [String]?
    /// Feste Anzahl Termine ohne Ausfälle; was danach käme, fällt weg.
    public var count: Int?
    /// Thema je 1-basiertem Index; im JSON sind die Schlüssel Strings („"3": "Regression"“).
    /// Die Nummern gelten nach den Ausfällen.
    public var topics: [String: String]?

    public init(course: String, channel: String, releasePerWeek: Int? = nil, releaseStartWeek: Int? = nil,
                releaseIntervalWeeks: Int? = nil, releaseGraceDays: Int? = nil, cancelledDates: [String]? = nil,
                count: Int? = nil, topics: [Int: String]? = nil) {
        self.course = course
        self.channel = channel
        self.releasePerWeek = releasePerWeek
        self.releaseStartWeek = releaseStartWeek
        self.releaseIntervalWeeks = releaseIntervalWeeks
        self.releaseGraceDays = releaseGraceDays
        self.cancelledDates = cancelledDates
        self.count = count
        self.topics = topics.map { Dictionary(uniqueKeysWithValues: $0.map { (String($0.key), $0.value) }) }
    }

    /// Unlesbare Daten werden übergangen.
    public var cancelledDays: [Date] {
        (cancelledDates ?? []).compactMap { BackupCodec.day(from: $0) }
    }

    public var topicsByIndex: [Int: String] {
        Dictionary((topics ?? [:]).compactMap { key, value in Int(key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }
}

/// Inhalt einer importierten Datei.
public enum ImportFile: Sendable {
    case backup(BackupFile)
    case patch(PatchFile)
}

extension BackupCodec {
    /// Backup/Setup oder Ergänzung, je nach `format`.
    public static func decodeAny(_ data: Data, calendar: Calendar = .semester) throws -> ImportFile {
        struct Header: Decodable { var format: String; var version: Int }
        let header = try JSONDecoder().decode(Header.self, from: data)
        switch header.format {
        case PatchFile.formatName:
            guard header.version <= PatchFile.currentVersion else { throw BackupError.unsupportedVersion(header.version) }
            return .patch(try dayDecoder(calendar: calendar).decode(PatchFile.self, from: data))
        default:
            return .backup(try decode(data, calendar: calendar))
        }
    }

    public static func encode(_ patch: PatchFile, calendar: Calendar = .semester) throws -> Data {
        try dayEncoder(calendar: calendar).encode(patch)
    }
}
