import Foundation
import SemesterCore

enum AppSettings {
    /// Die Tests starten die App als Host: dann keine echte Datenbank, keine Mitteilungen, keine Menüleiste.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static let mainIdentifier = "local.paul.SemesterProgress"

    /// Die Beta ist eine eigene App mit eigenen Daten neben der richtigen (`scripts/beta.sh`).
    static let isBeta = Bundle.main.bundleIdentifier == mainIdentifier + ".Beta"

    /// Ordner für Datenbank und Sicherungen.
    static let dataFolder: URL = trialStoreURL?.deletingLastPathComponent()
        ?? URL.applicationSupportDirectory.appending(path: isBeta ? "SemesterProgress-Beta" : "SemesterProgress", directoryHint: .isDirectory)

    /// Zum Ausprobieren an einer Kopie der Daten: `open --env SEMESTER_PROGRESS_STORE=/pfad/Kopie.store …`.
    /// Gilt nur für Kopien der App mit anderer Kennung, nie für die richtige.
    static let trialStoreURL: URL? = {
        guard Bundle.main.bundleIdentifier != mainIdentifier else { return nil }
        return ProcessInfo.processInfo.environment["SEMESTER_PROGRESS_STORE"].map { URL(filePath: $0) }
    }()

    static let shiftOnCancelKey = "defaultShiftOnCancel"
    static let showMenuBarKey = "showMenuBar"
    static let remindersEnabledKey = "remindersEnabled"
    static let reminderMinutesKey = "reminderMinutes"
    /// Nur für die Anzeige: Woche, Monat und Listen der Wochentage.
    static let weekStartsOnSundayKey = "weekStartsOnSunday"
    /// Zugeklappte Abschnitte im Fenster am Menüleisten-Symbol.
    static let menuBarCollapsedKey = "menuBarCollapsed"

    static var showMenuBar: Bool {
        UserDefaults.standard.object(forKey: showMenuBarKey) as? Bool ?? true
    }

    static var remindersEnabled: Bool {
        UserDefaults.standard.object(forKey: remindersEnabledKey) as? Bool ?? true
    }

    /// Uhrzeit der Erinnerungen, Standard 18:00.
    static var reminderTime: TimeOfDay {
        TimeOfDay(minutes: UserDefaults.standard.object(forKey: reminderMinutesKey) as? Int ?? 18 * 60)
    }

    /// Standard für neue Kanäle: Ausfall verschiebt die Nummern.
    static var defaultShiftOnCancel: Bool {
        UserDefaults.standard.object(forKey: shiftOnCancelKey) as? Bool ?? true
    }
}
