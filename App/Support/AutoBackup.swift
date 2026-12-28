import Foundation
import Observation
import SemesterCore
import SwiftData

/// Einmal am Tag der ganze Stand als JSON, die letzten 14 Tage. Lässt sich in den Einstellungen wiederherstellen
/// und wie jedes Backup importieren, auch wenn die Datenbank selbst nicht mehr aufgeht.
@MainActor
@Observable
final class AutoBackup {
    static let shared = AutoBackup(folder: AppSettings.dataFolder.appending(path: "Automatische Sicherungen", directoryHint: .isDirectory))
    static let keep = 14

    struct File: Identifiable, Equatable {
        let url: URL
        let day: Date
        var id: URL { url }
    }

    enum Failure: LocalizedError {
        case incomplete

        var errorDescription: String? { "Die Sicherung war unvollständig und wurde verworfen." }
    }

    let folder: URL
    private(set) var files: [File] = []
    private(set) var lastError: String?

    init(folder: URL) {
        self.folder = folder
        reload()
    }

    /// Nur die eigenen Dateien „Sicherung 2026-12-22.json“, neueste zuerst. Alles andere im Ordner bleibt unberührt.
    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        files = urls.compactMap { url -> File? in
            guard url.pathExtension == "json", let match = url.deletingPathExtension().lastPathComponent.wholeMatch(of: /Sicherung (\d{4}-\d{2}-\d{2})/),
                  let day = BackupCodec.day(from: String(match.1)) else { return nil }
            return File(url: url, day: day)
        }
        .sorted { $0.day > $1.day }
    }

    /// Sichert, wenn es für heute noch keine Datei gibt.
    @discardableResult
    func runIfNeeded(_ context: ModelContext, today: Date = .now) -> Bool {
        reload()
        guard !files.contains(where: { Calendar.semester.isDate($0.day, inSameDayAs: today) }) else { return false }
        do {
            guard try write(context, name: "Sicherung \(BackupCodec.dayString(today))") else { return false }
            reload()
            for old in files.dropFirst(Self.keep) { try FileManager.default.removeItem(at: old.url) }
            reload()
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Ohne Semester gibt es nichts zu sichern, und ein leerer Stand soll keine guten Sicherungen verdrängen.
    private func write(_ context: ModelContext, name: String) throws -> Bool {
        let semesters = context.liveSemesters()
        guard !semesters.isEmpty else { return false }
        let data = try BackupCodec.encode(BackupMapper.export(semesters))
        // Erst zurücklesen, dann ablegen: Eine kaputte Sicherung fiele sonst erst auf, wenn man sie braucht.
        func nodeCount(_ file: BackupFile) -> Int {
            file.semesters.flatMap(\.subjects).flatMap { $0.channels ?? [] }.reduce(0) { $0 + ($1.nodes?.count ?? 0) }
        }
        let expected = semesters.flatMap(\.sortedCourses).flatMap(\.sortedChannels).reduce(0) { $0 + $1.sortedNodes.count }
        guard nodeCount(try BackupCodec.decode(data)) == expected else { throw Failure.incomplete }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: "\(name).json"), options: .atomic)
        return true
    }

    /// Ersetzt alles durch den Stand der Sicherung. ⌘Z holt den vorherigen zurück, nach dem Beenden der App die Datei „Vor dem Wiederherstellen …“.
    func restore(_ file: File, into context: ModelContext) throws {
        let backup = try BackupCodec.decode(try Data(contentsOf: file.url))
        let now = Calendar.semester.dateComponents([.hour, .minute, .second], from: .now)
        let time = String(format: "%02d-%02d-%02d", now.hour ?? 0, now.minute ?? 0, now.second ?? 0)
        _ = try write(context, name: "Vor dem Wiederherstellen \(BackupCodec.dayString(.now)) \(time)")
        try BackupMapper.importFile(backup, into: context, replacing: true)
    }
}

/// Einmal je Tag: erst sichern, dann den Aufholplan auf die verbleibenden Tage verteilen.
/// Hängt nicht am Fenster, damit es auch läuft, wenn nur das Menüleisten-Symbol da ist.
@MainActor
enum DailyRoutine {
    private static var context: ModelContext?

    static func start(in context: ModelContext) {
        self.context = context
        run()
        CalendarSync.shared.start(in: context)
    }

    static func run(today: Date = .now) {
        guard let context, !AppSettings.isRunningTests else { return }
        AutoBackup.shared.runIfNeeded(context, today: today)
        for semester in context.liveSemesters() where semester.isActive { semester.refreshCatchUp(today: today, in: context) }
        CalendarSync.shared.schedule()
        Updater.shared.checkIfDue()
    }
}
