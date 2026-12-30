import Foundation
import SemesterCore
import SwiftData

// CloudKit-tauglich: jedes Attribut hat einen Default oder ist optional,
// alle Relationships sind optional, keine Unique-Constraints.

/// Alle gespeicherten Typen, für die App und die Tests dieselben.
enum AppSchema {
    static let current = Schema([Semester.self, Course.self, Channel.self, Node.self, TodoItem.self, Exam.self, Grade.self, PlanItem.self])
}

@Model
final class Semester {
    var name: String = ""
    var startDate: Date = Date.now
    var endDate: Date = Date.now
    /// JSON von `[DayRange]`; Zugriff über `breaks`.
    var breaksData: Data = Data()
    var isActive: Bool = false
    /// Uni oder Schule; Zugriff über `mode`. Ändert nur Darstellung und Vorgaben, nie die Daten.
    var modeRaw: String = StudyMode.university.rawValue
    /// Noten oder Punkte; Zugriff über `gradeScale`.
    var gradeScaleRaw: String = GradeScale.marks.rawValue
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    /// JSON von `CatchUpSettings`; Zugriff über `catchUp`.
    var catchUpData: Data = Data()
    /// JSON von `CalendarSyncSettings`; Zugriff über `calendarSync`.
    var calendarSyncData: Data = Data()
    /// Freitext unter „Allgemein“.
    var generalNotes: String = ""
    var createdAt: Date = Date.now

    @Relationship(deleteRule: .cascade, inverse: \Course.semester)
    var courses: [Course]? = []

    @Relationship(deleteRule: .cascade, inverse: \TodoItem.semester)
    var generalTodos: [TodoItem]? = []

    @Relationship(deleteRule: .cascade, inverse: \Exam.semester)
    var exams: [Exam]? = []

    @Relationship(deleteRule: .cascade, inverse: \PlanItem.semester)
    var planItems: [PlanItem]? = []

    init(name: String, startDate: Date, endDate: Date, breaks: [DayRange] = []) {
        self.name = name
        self.startDate = startDate
        self.endDate = endDate
        self.breaks = breaks
    }

    var breaks: [DayRange] {
        get { (try? JSONDecoder().decode([DayRange].self, from: breaksData)) ?? [] }
        set { breaksData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

/// Ein Fach („Subject“ im JSON).
@Model
final class Course {
    var name: String = ""
    var shortName: String = ""
    var colorHex: String = "#3B82F6"
    var ects: Int = 0
    /// ISO-Wochentage mit Unterricht (Stundenplan); daraus folgt „bis zur nächsten Stunde“.
    var lessonWeekdays: [Int] = []
    /// JSON von `GradeWeighting`; leer = üblich, also halb und halb. Zugriff über `gradeWeighting`.
    var gradeWeightingData: Data = Data()
    /// Freitext neben den Todos.
    var notes: String = ""
    /// Ausgeblendet: zählt nirgends mit (Übersicht, offen, Rückstand, Menüleiste, Erinnerungen).
    var isHidden: Bool = false
    var sortOrder: Int = 0
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var createdAt: Date = Date.now

    var semester: Semester?

    @Relationship(deleteRule: .cascade, inverse: \Channel.course)
    var channels: [Channel]? = []

    @Relationship(deleteRule: .cascade, inverse: \TodoItem.course)
    var todos: [TodoItem]? = []

    /// Wird das Fach gelöscht, bleibt die Klausur mit ihrem Namen stehen.
    @Relationship(deleteRule: .nullify, inverse: \Exam.course)
    var exams: [Exam]? = []

    @Relationship(deleteRule: .cascade, inverse: \Grade.course)
    var grades: [Grade]? = []

    init(name: String, colorHex: String, sortOrder: Int) {
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }
}

/// VL, ZÜ, TÜ, Abgabe … eines Fachs.
@Model
final class Channel {
    var name: String = ""
    var kindRaw: String = ChannelKind.regular.rawValue
    /// JSON von `[RecurrenceRule]`; Zugriff über `rules`.
    var rulesData: Data = Data()
    /// JSON von `[Date]`: ausgefallene Tage, die Nummern rücken nach.
    var cancelledDatesData: Data = Data()
    /// JSON von `[Date]`: Zusatztermine außerhalb der Regeln.
    var extraDatesData: Data = Data()
    /// Ausfall verschiebt die Nummern statt den Node als ausgefallen zu markieren.
    var shiftOnCancel: Bool = true
    var isCollapsed: Bool = false
    /// Sammelt die Themengebiete der Prüfungen: eine Liste statt einer Kette, benannt nach dem Thema statt nach der Nummer.
    var isTopicList: Bool = false
    /// Ausgeblendet: zählt nirgends mit (Fortschritt, offen, Rückstand, Übersicht, Erinnerungen).
    var isHidden: Bool = false
    /// Nur „Ohne Termin“: so viele Nodes werden je Sonntag freigeschaltet; 0 = kein Freigabe-Rhythmus.
    var releasePerWeek: Int = 0
    var releaseStartWeek: Int = 1
    /// 1 = jeden Sonntag, 2 = jeden zweiten …
    var releaseIntervalWeeks: Int = 1
    /// So viele Tage nach der Freigabe zählt Offenes noch nicht zum Rückstand.
    var releaseGraceDays: Int = 7
    /// Feste Anzahl; `nil` = bis zum Ende der Regeln. Bei „Ohne Termin“ die Anzahl der Nodes.
    var plannedCount: Int?
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var sortOrder: Int = 0
    // Altes Format vor den Regelterminen, wird beim Start in `rules` übernommen.
    var weekdays: [Int] = []
    var intervalWeeks: Int = 1
    var startWeek: Int = 1
    var createdAt: Date = Date.now

    var course: Course?

    @Relationship(deleteRule: .cascade, inverse: \Node.channel)
    var nodes: [Node]? = []

    init(name: String, kind: ChannelKind, sortOrder: Int) {
        self.name = name
        self.kindRaw = kind.rawValue
        self.sortOrder = sortOrder
    }

    var kind: ChannelKind {
        get { ChannelKind(rawValue: kindRaw) ?? .regular }
        set { kindRaw = newValue.rawValue }
    }

    var rules: [RecurrenceRule] {
        get { (try? JSONDecoder().decode([RecurrenceRule].self, from: rulesData)) ?? [] }
        set { rulesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var cancelledDates: [Date] {
        get { (try? JSONDecoder().decode([Date].self, from: cancelledDatesData)) ?? [] }
        set { cancelledDatesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var extraDates: [Date] {
        get { (try? JSONDecoder().decode([Date].self, from: extraDatesData)) ?? [] }
        set { extraDatesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

/// Ein einzelner Termin bzw. ein Video, eine Abgabe …
@Model
final class Node {
    /// 1-basiert.
    var index: Int = 0
    var date: Date?
    /// Uhrzeit in Minuten ab Mitternacht.
    var startMinutes: Int?
    var topic: String?
    var note: String?
    var isDone: Bool = false
    var isCancelled: Bool = false
    /// Bewusst weggelassen: zählt nirgends mit.
    var isSkipped: Bool = false
    var dateOverridden: Bool = false
    var doneAt: Date?
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?

    var channel: Channel?
    /// Prüfung, für die das Themengebiet gelernt wird.
    var exam: Exam?

    /// Fällt der Node weg, verschwindet er auch aus den Tagesplänen.
    @Relationship(deleteRule: .cascade, inverse: \PlanItem.node)
    var planItems: [PlanItem]? = []

    init(index: Int) {
        self.index = index
    }

    var time: TimeOfDay? {
        get { startMinutes.map(TimeOfDay.init(minutes:)) }
        set { startMinutes = newValue?.minutes }
    }

    var state: NodeState {
        NodeState(index: index, date: date, time: time, isDone: isDone, isCancelled: isCancelled,
                  topic: topic, note: note, dateOverridden: dateOverridden)
    }

    func apply(_ state: NodeState) {
        index = state.index
        date = state.date
        time = state.time
        if isDone != state.isDone { doneAt = state.isDone ? .now : nil }
        isDone = state.isDone
        isCancelled = state.isCancelled
        topic = state.topic
        note = state.note
        dateOverridden = state.dateOverridden
    }
}

/// Freies Todo eines Fachs oder, ohne Fach, unter „Allgemein“ des Semesters. Mit `isHomework` eine Hausaufgabe.
@Model
final class TodoItem {
    var text: String = ""
    var isHomework: Bool = false
    /// Nur Hausaufgaben: Mitternacht des Tags, zu dem sie fertig sein soll.
    var dueDate: Date?
    var isDone: Bool = false
    /// Wann abgehakt; zählt für den Tagesplan und den Verlauf.
    var doneAt: Date?
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var sortOrder: Int = 0
    var createdAt: Date = Date.now

    var course: Course?
    var semester: Semester?

    @Relationship(deleteRule: .cascade, inverse: \PlanItem.todo)
    var planItems: [PlanItem]? = []

    init(text: String, sortOrder: Int) {
        self.text = text
        self.sortOrder = sortOrder
    }
}

/// Klausur oder andere Prüfung, meist zu einem Fach. `title` trägt den Namen auch ohne Fach.
@Model
final class Exam {
    var title: String = ""
    /// Klausur, Kurzarbeit, Test …; Zugriff über `kind`.
    var kindRaw: String = ExamKind.exam.rawValue
    var date: Date = Date.now
    /// Termin steht noch nicht sicher fest („voraussichtlich“).
    var isTentative: Bool = false
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var note: String = ""
    var createdAt: Date = Date.now

    var semester: Semester?
    var course: Course?

    /// Wird die Prüfung gelöscht, bleiben ihre Themengebiete beim Fach.
    @Relationship(deleteRule: .nullify, inverse: \Node.exam)
    var topics: [Node]? = []

    /// Höchstens eine nicht entfernte. Wird die Prüfung gelöscht, bleibt die Note beim Fach.
    @Relationship(deleteRule: .nullify, inverse: \Grade.exam)
    var grades: [Grade]? = []

    init(title: String, date: Date) {
        self.title = title
        self.date = date
    }
}

/// Eine Note in einem Fach, zu einer Prüfung oder für sich (mündlich).
@Model
final class Grade {
    /// Genau wie eingetragen, in der Skala aus `isPoints`.
    var value: Double = 0
    var isPoints: Bool = false
    /// Siehe `GradeKind`; bei einer Prüfung gilt deren Art.
    var kindRaw: String = GradeKind.participation.rawValue
    /// Wofür, z. B. „Abfrage Vokabeln“.
    var title: String = ""
    var date: Date = Date.now
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var createdAt: Date = Date.now

    var course: Course?
    var exam: Exam?

    init(value: Double, date: Date) {
        self.value = value
        self.date = date
    }
}

/// Eintrag im Tagesplan: ein Node, ein Todo oder eine eigene Aufgabe (`text`), für genau einen Tag.
@Model
final class PlanItem {
    /// Mitternacht des geplanten Tags.
    var day: Date = Date.now
    var sortOrder: Int = 0
    /// Nur eigene Aufgaben: Text und Haken.
    var text: String = ""
    var isDone: Bool = false
    /// Vom Aufholplan verteilt; zieht beim Neuverteilen mit um.
    var isAuto: Bool = false
    /// Liegen geblieben und dann auf einen späteren Tag übernommen oder verworfen.
    var isClosed: Bool = false
    /// Eigene Uhrzeit in Minuten ab Mitternacht; `nil` = gehört zur Lernzeit des Tags.
    var startMinutes: Int?
    /// Dauer der eigenen Uhrzeit, oder ohne sie die Länge in der fein eingeteilten Lernzeit (`share`).
    var durationMinutes: Int?
    /// Entfernt, aber bis zum nächsten Start noch mit ⌘Z zurückzuholen.
    var removedAt: Date?
    var createdAt: Date = Date.now

    var semester: Semester?
    var node: Node?
    var todo: TodoItem?

    init(day: Date, sortOrder: Int) {
        self.day = day
        self.sortOrder = sortOrder
    }
}
