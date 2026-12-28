import Foundation

/// Was der Nutzer in der Kalender-App an einem Termin dieser App geändert hat.
public struct CalendarEdit: Equatable, Sendable {
    /// So hatte die App den Termin zuletzt eingetragen.
    public var base: CalendarEntry
    /// So steht er jetzt da; `nil` = gelöscht.
    public var now: CalendarEntry?

    public init(base: CalendarEntry, now: CalendarEntry?) {
        self.base = base
        self.now = now
    }

    public var isDeleted: Bool { now == nil }
    public var hasNewTime: Bool { now.map { !$0.hasSameTime(as: base) } ?? false }
    public var hasNewTitle: Bool { now.map { !$0.hasSameTitle(as: base) } ?? false }
}

/// Der Stand, den die App zuletzt in den Kalender geschrieben hat. Nur im Vergleich damit ist zu erkennen,
/// ob sich der Plan in der App oder der Termin im Kalender geändert hat.
public struct CalendarSnapshot: Codable, Equatable, Sendable {
    /// Gilt nur für diesen Kalender. Wird er neu angelegt, fehlen darin Termine, ohne dass jemand sie gelöscht hat.
    public var calendarID: String
    /// Ab hier werden neue Termine aus dem Kalender übernommen, ältere bleiben, wie sie sind.
    public var since: Date
    public private(set) var entries: [String: CalendarEntry]

    /// So lange lässt sich ein vergangener Termin noch auf einen kommenden Tag ziehen.
    static let pastDays = 60

    public init(calendarID: String, since: Date, entries: [CalendarEntry] = []) {
        self.calendarID = calendarID
        self.since = since
        self.entries = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func adding(_ new: [CalendarEntry]) -> CalendarSnapshot {
        CalendarSnapshot(calendarID: calendarID, since: since, entries: new + entries.values)
    }

    public func renaming(_ keys: [String: String]) -> CalendarSnapshot {
        CalendarSnapshot(calendarID: calendarID, since: since, entries: entries.values.map { entry in
            var entry = entry
            entry.key = keys[entry.key] ?? entry.key
            return entry
        })
    }

    /// Nach dem Schreiben: `desired` gilt, Vergangenes bleibt eine Weile bekannt.
    public func updated(with desired: [CalendarEntry], today: Date) -> CalendarSnapshot {
        let oldest = today.addingTimeInterval(TimeInterval(-Self.pastDays * 86400))
        let past = entries.values.filter { $0.start < today && $0.start >= oldest }
        // Bei gleichem Schlüssel gewinnt der neue Stand.
        return CalendarSnapshot(calendarID: calendarID, since: since, entries: desired + past)
    }
}

extension CalendarPlanner {
    /// Änderungen des Nutzers im Kalender. `existing`: alle Termine der App darin, auch vergangene.
    ///
    /// Was gleich geblieben ist, zählt nicht, auch wenn die App inzwischen etwas anderes will: Dann gilt sie.
    /// Hat sich beides geändert, gilt der Kalender. In die Vergangenheit lässt sich nichts ziehen.
    public static func edits(existing: [CalendarEntry], snapshot: CalendarSnapshot, desired: [CalendarEntry], today: Date) -> [CalendarEdit] {
        let present = Dictionary(grouping: existing, by: \.key)
        let wanted = Dictionary(desired.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var edits: [CalendarEdit] = []
        var missing: [CalendarEdit] = []
        for base in snapshot.entries.values.sorted(by: { ($0.start, $0.key) < ($1.start, $1.key) }) {
            guard let found = present[base.key] else {
                // Vergangenes darf verschwinden, und was die App selbst nicht mehr will, ist ohnehin weg.
                if base.start >= today, wanted[base.key] != nil { missing.append(CalendarEdit(base: base, now: nil)) }
                continue
            }
            if found.contains(where: { $0.hasSameTime(as: base) && $0.hasSameTitle(as: base) }) { continue }
            guard let now = found.first(where: { $0.start >= today }) else { continue }
            if let target = wanted[base.key], now.hasSameTime(as: target), now.hasSameTitle(as: target) { continue }
            edits.append(CalendarEdit(base: base, now: now))
        }
        // Fehlt auf einmal ein großer Teil, war das eher der Abgleich mit iCloud als der Nutzer: lieber neu eintragen.
        let known = snapshot.entries.values.filter { $0.start >= today && wanted[$0.key] != nil }.count
        if missing.count < 4 || missing.count * 2 < known { edits += missing }
        return edits
    }

    /// Dieselben Sachen unter neuem Schlüssel, z. B. wenn eine aus der Lernzeit eine eigene Uhrzeit bekommt: alter → neuer.
    /// So bleibt es im Kalender derselbe Termin, statt zu verschwinden und neu zu entstehen.
    public static func renames(existing: Set<String>, snapshot: CalendarSnapshot, desired: [CalendarEntry]) -> [String: String] {
        let wanted = Set(desired.map(\.key))
        var fresh = desired.filter { !existing.contains($0.key) && !$0.items.isEmpty }
        var result: [String: String] = [:]
        for key in existing.subtracting(wanted).sorted() {
            guard let base = snapshot.entries[key], let index = fresh.firstIndex(where: { $0.items == base.items }) else { continue }
            result[key] = fresh.remove(at: index).key
        }
        return result
    }

    /// Notiz und Erinnerung kennt die App nur in einer Richtung. Was der Nutzer daran geändert hat, bleibt stehen,
    /// solange die App selbst nichts Neues einzutragen hat. Die Liste im Lernblock gehört immer der App.
    public static func keepingOwnDetails(_ desired: [CalendarEntry], existing: [CalendarEntry], snapshot: CalendarSnapshot) -> [CalendarEntry] {
        let present = Dictionary(existing.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return desired.map { entry in
            guard let base = snapshot.entries[entry.key], let now = present[entry.key] else { return entry }
            var entry = entry
            if entry.alarmMinutes == base.alarmMinutes, entry.isAllDay == now.isAllDay { entry.alarmMinutes = now.alarmMinutes }
            if entry.key.hasPrefix("sache/"), entry.notes == base.notes { entry.notes = now.notes }
            return entry
        }
    }
}
