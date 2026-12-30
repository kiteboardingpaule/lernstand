import Foundation
import SemesterCore
import SwiftData

enum Migration {
    /// Kanäle aus der Zeit vor den Regelterminen (Wochentage direkt am Kanal) umstellen.
    static func run(in context: ModelContext) {
        guard let channels = try? context.fetch(FetchDescriptor<Channel>()) else { return }
        var changed = false
        for channel in channels where channel.rulesData.isEmpty && !channel.weekdays.isEmpty {
            guard let semester = channel.course?.semester else { continue }
            channel.rules = [.legacy(weekdays: channel.weekdays, intervalWeeks: channel.intervalWeeks,
                                     startWeek: channel.startWeek, in: semester.calendar)]
            channel.weekdays = []
            changed = true
        }
        changed = purgeRemoved(in: context) || changed
        changed = clearImportedCompletionDates(in: context) || changed
        changed = settleMovedDates(in: context) || changed
        for semester in (try? context.fetch(FetchDescriptor<Semester>())) ?? [] { changed = semester.convertLegacyAmounts() || changed }
        if changed { try? context.save() }
    }

    /// Entferntes endgültig löschen (siehe `Removal.swift`). Nur beim Start: Da gibt es noch nichts zu widerrufen.
    private static func purgeRemoved(in context: ModelContext) -> Bool {
        func removed<Item: Removable>(_ type: Item.Type) -> [any PersistentModel] {
            ((try? context.fetch(FetchDescriptor<Item>())) ?? []).filter { $0.removedAt != nil }
        }
        // Von innen nach außen, damit nichts über eine Kaskade doppelt gelöscht wird.
        let items = removed(PlanItem.self) + removed(Grade.self) + removed(Node.self) + removed(TodoItem.self) + removed(Exam.self)
            + removed(Channel.self) + removed(Course.self) + removed(Semester.self)
        for item in items { context.delete(item) }
        return !items.isEmpty
    }

    /// Kanäle mit Regeln auf die aktuelle Verteilung bringen: Was nach einem nach hinten verschobenen
    /// Termin liegt, rückt nach; von Hand gesetzte Daten, die ohnehin stimmen, gelten nicht mehr als verschoben.
    /// Nur wo sich etwas ändert, damit der Start sonst nichts schreibt.
    private static func settleMovedDates(in context: ModelContext) -> Bool {
        guard let channels = try? context.fetch(FetchDescriptor<Channel>()) else { return false }
        var changed = false
        for channel in channels where channel.usesRules && channel.course?.semester != nil {
            guard channel.reconciledStates() != channel.sortedNodes.map(\.state) else { continue }
            channel.rebuildNodes(in: context)
            changed = true
        }
        return changed
    }

    /// Häkchen aus dem Einrichten (gleiche Sekunde wie das Semester) zählen nicht als an dem Tag geschafft.
    private static func clearImportedCompletionDates(in context: ModelContext) -> Bool {
        guard let semesters = try? context.fetch(FetchDescriptor<Semester>()) else { return false }
        var changed = false
        for semester in semesters {
            for node in semester.sortedCourses.flatMap(\.sortedChannels).flatMap(\.sortedNodes) where node.isDone {
                guard let doneAt = node.doneAt, abs(doneAt.timeIntervalSince(semester.createdAt)) < 5 else { continue }
                node.doneAt = nil
                changed = true
            }
        }
        return changed
    }
}
