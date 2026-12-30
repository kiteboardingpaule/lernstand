import Foundation
import SwiftUI

/// Wofür die App gerade gebraucht wird. Umschalten ändert nur, wie etwas heißt, was vorne steht und was vorgeschlagen wird.
/// Die Daten bleiben unberührt: Was es in der anderen Ansicht gibt, bleibt sichtbar, solange etwas darin steht.
enum StudyMode: String, CaseIterable {
    case university = "uni"
    case school = "schule"

    private var isSchool: Bool { self == .school }

    var name: String { isSchool ? "Schule" : "Uni" }
    var systemImage: String { isSchool ? "backpack" : "graduationcap" }

    var term: String { isSchool ? "Schuljahr" : "Semester" }
    var newTerm: String { isSchool ? "Neues Schuljahr" : "Neues Semester" }
    var termStart: String { isSchool ? "Beginn" : "Vorlesungsbeginn" }
    var termEnd: String { isSchool ? "Ende" : "Vorlesungsende" }
    var breaks: String { isSchool ? "Ferien und freie Tage" : "Vorlesungsfreie Zeiten" }

    var exam: String { isSchool ? "Prüfung" : "Klausur" }
    var exams: String { isSchool ? "Prüfungen" : "Klausuren" }

    /// Verteilt alles Offene bis zu den Prüfungen.
    var catchUp: String { isSchool ? "Lernplan" : "Aufholplan" }

    var summary: String {
        isSchool
            ? "Hausaufgaben, Kurzarbeiten und Klausuren mit ihren Themengebieten, Stundenplan und Lernplan."
            : "Vorlesungen, Übungen und Abgaben als Kette zum Abhaken, Rückstand und Aufholplan."
    }
}

/// Art einer Prüfung. Unbekanntes aus einer neueren Version bleibt gespeichert und zählt als Klausur.
enum ExamKind: String, CaseIterable {
    case exam = "klausur"
    case schoolExam = "schulaufgabe"
    case shortExam = "kurzarbeit"
    case surprise = "stegreifaufgabe"
    case test = "test"
    case talk = "referat"
    case oral = "muendlich"

    var name: String {
        switch self {
        case .exam: "Klausur"
        case .schoolExam: "Schulaufgabe"
        case .shortExam: "Kurzarbeit"
        case .surprise: "Stegreifaufgabe"
        case .test: "Kurztest"
        case .talk: "Referat"
        case .oral: "Mündliche Prüfung"
        }
    }

    /// Mehrzahl, für den Filter.
    var pluralName: String {
        switch self {
        case .exam: "Klausuren"
        case .schoolExam: "Schulaufgaben"
        case .shortExam: "Kurzarbeiten"
        case .surprise: "Stegreifaufgaben"
        case .test: "Kurztests"
        case .talk: "Referate"
        case .oral: "Mündliche"
        }
    }

    var systemImage: String {
        switch self {
        case .exam: "graduationcap"
        case .schoolExam: "doc.text"
        case .shortExam: "doc.plaintext"
        case .surprise: "bolt"
        case .test: "checklist"
        case .talk: "person.wave.2"
        case .oral: "bubble.left.and.bubble.right"
        }
    }

    /// Auch die Schreibweise mit Umlaut und gängige andere Namen, für Dateien von Hand.
    init?(named text: String) {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        let others: [String: ExamKind] = ["mündlich": .oral, "abfrage": .oral, "ex": .surprise, "stegi": .surprise, "kurztest": .test, "präsentation": .talk, "klassenarbeit": .schoolExam]
        guard let kind = ExamKind(rawValue: text) ?? others[text] ?? ExamKind.allCases.first(where: { $0.name.lowercased() == text }) else { return nil }
        self = kind
    }
}

extension Semester {
    var mode: StudyMode {
        get { StudyMode(rawValue: modeRaw) ?? .university }
        set { modeRaw = newValue.rawValue }
    }
}

extension Exam {
    var kind: ExamKind {
        get { ExamKind(rawValue: kindRaw) ?? .exam }
        set { kindRaw = newValue.rawValue }
    }
}

extension EnvironmentValues {
    /// Uni oder Schule, für Ansichten ohne eigenes Semester.
    @Entry var studyMode = StudyMode.university
}
