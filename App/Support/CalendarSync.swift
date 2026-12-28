import AppKit
import EventKit
import Observation
import SemesterCore
import SwiftData
import SwiftUI

/// Ein Termin aus dem Kalender des Nutzers, nur zum Anzeigen.
struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarName: String
    let color: Color
    /// Von dieser App angelegt.
    let isOwn: Bool
    /// Belegt Zeit, zählt also bei Überschneidungen.
    let isBusy: Bool

    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// Schreibt die Lernzeiten in einen eigenen Kalender mit dem Namen der App und zeigt die übrigen Termine an.
///
/// Der Abgleich geht in beide Richtungen: Zuerst kommt in den Plan, was der Nutzer im Kalender geändert hat
/// (`CalendarImport.swift`), danach wird der Kalender ab heute mit dem Plan verglichen und angepasst.
/// Wer von beiden sich geändert hat, zeigt der Vergleich mit dem zuletzt eingetragenen Stand (`CalendarSnapshot`).
/// Angefasst werden nur Termine, die die App selbst angelegt hat. Erkannt werden sie an ihrer Adresse
/// (`semesterprogress://…`), denn die Kennungen von EventKit ändern sich beim Abgleich mit iCloud.
@MainActor
@Observable
final class CalendarSync {
    static let shared = CalendarSync()

    enum Permission { case unknown, denied, granted }

    struct Source: Identifiable, Equatable {
        let id: String
        let name: String
        let account: String
        let color: Color
    }

    private(set) var permission = Permission.unknown
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    /// Konto des eigenen Kalenders, z. B. „iCloud“; `nil`, solange es ihn nicht gibt.
    private(set) var account: String?
    /// Der eigene Kalender liegt nur auf diesem Mac und kommt nicht aufs iPhone.
    private(set) var isLocalOnly = false
    /// Steigt mit jeder Änderung am Kalender, damit Ansichten ihre Termine neu laden.
    private(set) var revision = 0

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pending: Task<Void, Never>?

    /// Nur in den Tests: Termine statt der echten Kalender.
    @ObservationIgnored var testEvents: [CalendarEvent] = []

    nonisolated static let scheme = "semesterprogress"
    private static let calendarIDKey = "calendarIdentifier"
    /// Es stehen womöglich Termine der App im Kalender; nach dem Ausschalten sind sie zu entfernen.
    private static let hasEntriesKey = "calendarHasEntries"
    private static let hiddenKey = "hiddenCalendars"
    private static let snapshotKey = "calendarSnapshot"
    /// So lange ruht ein neu angelegter Termin, bevor die App ihn übernimmt: Vielleicht wird der Titel noch getippt.
    private static let settleTime: TimeInterval = 20

    /// „Lernstand“, in der Beta entsprechend anders, damit sich beide nicht in die Quere kommen.
    nonisolated static var calendarName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Lernstand"
    }

    /// So hieß die App bis Version 34, und so heißt der Kalender noch, wenn er damals angelegt wurde.
    nonisolated private static let formerName = "Semester Progress"

    private init() { updatePermission() }

    private func updatePermission() {
        guard !AppSettings.isRunningTests else { return }
        permission = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .unknown
        // Nur schreiben reicht nicht: Ohne Lesen lassen sich eigene Termine nicht wiederfinden.
        default: .denied
        }
    }

    // MARK: Ablauf

    func start(in context: ModelContext) {
        guard !AppSettings.isRunningTests else { return }
        self.context = context
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers = [
                // Hängt nicht am Fenster, damit es auch läuft, wenn nur das Menüleisten-Symbol da ist.
                center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { CalendarSync.shared.schedule() }
                },
                center.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        CalendarSync.shared.revision += 1
                        CalendarSync.shared.schedule()
                    }
                },
                // Den Zugriff ändert man in den Systemeinstellungen, also außerhalb der App.
                center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        let sync = CalendarSync.shared
                        let before = sync.permission
                        sync.updatePermission()
                        if sync.permission != before { sync.permissionChanged() }
                    }
                },
            ]
        }
        schedule()
    }

    /// Fragt nach dem Zugriff, falls das noch nicht entschieden ist.
    @discardableResult
    func requestAccess() async -> Bool {
        guard !AppSettings.isRunningTests else { return false }
        if permission == .unknown {
            do { _ = try await store.requestFullAccessToEvents() } catch { lastError = error.localizedDescription }
            updatePermission()
            permissionChanged()
        }
        return permission == .granted
    }

    private func permissionChanged() {
        // Ein Store von vor der Erlaubnis kennt die Kalender noch nicht.
        store.reset()
        revision += 1
        schedule()
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    /// Kurz warten, damit mehrere Änderungen nacheinander nur einen Durchgang auslösen.
    func schedule(after delay: TimeInterval = 1.5) {
        guard context != nil, permission == .granted else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            sync()
        }
    }

    func sync(today: Date = .now) {
        guard let context, permission == .granted else { return }
        let semesters = context.liveSemesters()
        let semester = semesters.first(where: \.isActive)
        let isEnabled = semester?.calendarSync.isEnabled ?? false
        guard isEnabled || UserDefaults.standard.bool(forKey: Self.hasEntriesKey) else {
            lastError = nil
            return
        }
        do {
            guard let calendar = try ownCalendar(creating: isEnabled) else {
                UserDefaults.standard.set(false, forKey: Self.hasEntriesKey)
                return
            }
            let start = Calendar.semester.startOfDay(for: today)
            var snapshot = storedSnapshot(for: calendar)
            var recheck: TimeInterval?
            if isEnabled, let semester, let known = snapshot {
                (snapshot, recheck) = try takeOver(from: calendar, into: semester, snapshot: known, today: start, context: context)
            }
            let desired = isEnabled ? semester?.calendarEntries(today: today) ?? [] : []
            try apply(desired, to: calendar, from: start, snapshot: snapshot)
            store(isEnabled ? (snapshot ?? CalendarSnapshot(calendarID: calendar.calendarIdentifier, since: .now)).updated(with: desired, today: start) : nil)
            if let recheck { schedule(after: recheck) }
            UserDefaults.standard.set(isEnabled, forKey: Self.hasEntriesKey)
            if isEnabled {
                account = calendar.source.title
                isLocalOnly = calendar.source.sourceType == .local
            } else {
                try removeIfEmpty(calendar)
                account = nil
                isLocalOnly = false
            }
            lastSync = .now
            lastError = nil
        } catch {
            // Halb Eingetragenes verwerfen; der nächste Durchgang fängt sauber an.
            store.reset()
            lastError = error.localizedDescription
        }
    }

    // MARK: Aus dem Kalender in den Plan

    private func storedSnapshot(for calendar: EKCalendar) -> CalendarSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(CalendarSnapshot.self, from: data),
              snapshot.calendarID == calendar.calendarIdentifier else { return nil }
        return snapshot
    }

    private func store(_ snapshot: CalendarSnapshot?) {
        UserDefaults.standard.set(snapshot.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.snapshotKey)
    }

    /// Übernimmt, was der Nutzer geändert oder neu angelegt hat. Zurück kommen der ergänzte Stand und, falls ein neuer Termin
    /// noch zu frisch ist, wann noch einmal nachzusehen ist.
    private func takeOver(from calendar: EKCalendar, into semester: Semester, snapshot: CalendarSnapshot, today: Date,
                          context: ModelContext) throws -> (CalendarSnapshot, TimeInterval?) {
        var snapshot = snapshot
        let events = self.events(in: [calendar], around: today)
        let desired = semester.calendarEntries(today: today)
        var edits = CalendarPlanner.edits(existing: events.compactMap(Self.entry(of:)), snapshot: snapshot, desired: desired, today: today)
        if edits.contains(where: \.isDeleted) {
            // In einen anderen Kalender verschoben ist nicht gelöscht.
            let elsewhere = Set(self.events(in: store.calendars(for: .event).filter { $0.calendarIdentifier != calendar.calendarIdentifier }, around: today).compactMap(Self.key(of:)))
            edits.removeAll { $0.isDeleted && elsewhere.contains($0.base.key) }
        }
        semester.applyCalendarEdits(edits, snapshot: snapshot, today: today, in: context)

        var recheck: TimeInterval?
        var adopted: [(event: EKEvent, item: PlanItem)] = []
        for event in events where Self.isNew(event, since: snapshot.since, today: today) {
            let age = Date.now.timeIntervalSince(event.lastModifiedDate ?? .distantPast)
            if age >= 0, age < Self.settleTime {
                recheck = max(recheck ?? 0, Self.settleTime - age + 0.5)
                continue
            }
            guard let item = semester.adoptCalendarEvent(title: event.title, start: event.startDate, end: event.endDate, today: today, in: context) else { continue }
            adopted.append((event, item))
        }
        guard !edits.isEmpty || !adopted.isEmpty else { return (snapshot, recheck) }
        do {
            for (event, item) in adopted {
                event.url = Self.url(for: "sache/\(item.calendarKey)")
                try store.save(event, span: .thisEvent, commit: false)
            }
            if !adopted.isEmpty { try store.commit() }
        } catch {
            // Ohne die Adresse am Termin entstünde die Aufgabe beim nächsten Durchgang noch einmal.
            for (_, item) in adopted { item.remove() }
            throw error
        }
        // Notiz und Erinnerung des neuen Termins hat der Nutzer gesetzt, sie sollen stehen bleiben.
        let keys = Set(adopted.map { "sache/\($0.item.calendarKey)" })
        snapshot = snapshot.adding(semester.calendarEntries(today: today).filter { keys.contains($0.key) })
        // Vor dem Zurückschreiben sichern: Ginge die Änderung danach verloren, sähe der alte Plan wie eine neue Änderung aus.
        try context.save()
        return (snapshot, recheck)
    }

    /// Vom Nutzer im Kalender der App angelegt. Serien, Einladungen, Ganztägiges und Termine mit eigenem Link bleiben, wie sie sind.
    private static func isNew(_ event: EKEvent, since: Date, today: Date) -> Bool {
        guard event.url == nil, !event.isAllDay, !event.hasRecurrenceRules, !event.hasAttendees, event.startDate >= today,
              let created = event.creationDate, created > since else { return false }
        return !(event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func events(in calendars: [EKCalendar], around today: Date) -> [EKEvent] {
        guard !calendars.isEmpty else { return [] }   // Ohne Kalender sucht EventKit in allen.
        let range = store.predicateForEvents(withStart: today.addingTimeInterval(-400 * 86400), end: today.addingTimeInterval(800 * 86400), calendars: calendars)
        return store.events(matching: range)
    }

    private static func entry(of event: EKEvent) -> CalendarEntry? {
        guard let key = key(of: event) else { return nil }
        return CalendarEntry(key: key, title: event.title ?? "", notes: event.notes ?? "", start: event.startDate, end: event.endDate,
                             isAllDay: event.isAllDay, alarmMinutes: alarmMinutes(of: event))
    }

    private static func alarmMinutes(of event: EKEvent) -> Int? {
        event.alarms?.first.map { Int((-$0.relativeOffset / 60).rounded()) }
    }

    // MARK: Aus dem Plan in den Kalender

    private func apply(_ desired: [CalendarEntry], to calendar: EKCalendar, from today: Date, snapshot: CalendarSnapshot?) throws {
        let wanted = Set(desired.map(\.key))
        var existing = events(in: [calendar], around: today).compactMap { event -> (id: EKEvent, entry: CalendarEntry)? in
            guard let entry = Self.entry(of: event) else { return nil }
            if event.startDate >= today { return (event, entry) }
            // Vergangenes bleibt stehen, außer der Nutzer hat etwas Kommendes dorthin gezogen: Das kommt zurück.
            guard wanted.contains(entry.key), let base = snapshot?.entries[entry.key], base.start >= today else { return nil }
            return (event, entry)
        }
        var desired = desired
        if let snapshot {
            let renames = CalendarPlanner.renames(existing: Set(existing.map(\.entry.key)), snapshot: snapshot, desired: desired)
            for index in existing.indices { existing[index].entry.key = renames[existing[index].entry.key] ?? existing[index].entry.key }
            desired = CalendarPlanner.keepingOwnDetails(desired, existing: existing.map(\.entry), snapshot: snapshot.renaming(renames))
        }
        let changes = CalendarPlanner.changes(existing: existing, desired: desired)
        // Ein neuer Schlüssel zählt auch dann, wenn sonst alles gleich geblieben ist.
        let deleted = Set(changes.delete)
        let rekeyed = existing.filter { !deleted.contains($0.id) && Self.key(of: $0.id) != $0.entry.key }
        guard !changes.isEmpty || !rekeyed.isEmpty else { return }
        for event in changes.delete { try store.remove(event, span: .thisEvent, commit: false) }
        for (event, entry) in rekeyed {
            event.url = Self.url(for: entry.key)
            try store.save(event, span: .thisEvent, commit: false)
        }
        for (event, entry) in changes.update { try write(entry, to: event) }
        for entry in changes.create {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.url = Self.url(for: entry.key)
            try write(entry, to: event)
        }
        try store.commit()
        revision += 1
    }

    private func write(_ entry: CalendarEntry, to event: EKEvent) throws {
        event.title = entry.title
        event.notes = entry.notes.isEmpty ? nil : entry.notes
        event.isAllDay = entry.isAllDay
        event.timeZone = entry.isAllDay ? nil : .current
        event.startDate = entry.start
        event.endDate = entry.end
        if Self.alarmMinutes(of: event) != entry.alarmMinutes {
            event.alarms = entry.alarmMinutes.map { [EKAlarm(relativeOffset: TimeInterval(-$0 * 60))] }
        }
        try store.save(event, span: .thisEvent, commit: false)
    }

    // MARK: Eigener Kalender

    static func url(for key: String) -> URL? {
        key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: "\(scheme)://\($0)") }
    }

    private static func key(of event: EKEvent) -> String? { event.url.flatMap(key(of:)) }

    nonisolated static func key(of url: URL) -> String? {
        let text = url.absoluteString
        guard text.hasPrefix("\(scheme)://") else { return nil }
        return String(text.dropFirst(scheme.count + 3)).removingPercentEncoding
    }

    private func ownCalendar(creating: Bool) throws -> EKCalendar? {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: Self.calendarIDKey), let calendar = store.calendar(withIdentifier: id), calendar.allowsContentModifications {
            return try adoptingName(calendar)
        }
        // Nach dem ersten Abgleich mit iCloud kann die Kennung eine andere sein.
        if let calendar = store.calendars(for: .event).filter({ $0.allowsContentModifications && ($0.title == Self.calendarName || $0.title == Self.formerName && !AppSettings.isBeta) })
            .max(by: { $0.title != Self.calendarName && $1.title == Self.calendarName }) {
            defaults.set(calendar.calendarIdentifier, forKey: Self.calendarIDKey)
            return try adoptingName(calendar)
        }
        guard creating else { return nil }

        // Am liebsten in iCloud, damit er aufs iPhone kommt. Manche Konten erlauben keine neuen Kalender, dann das nächste.
        let all = store.sources
        let candidates = all.filter { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud") }
            + [store.defaultCalendarForNewEvents?.source].compactMap { $0 }
            + all.filter { $0.sourceType == .calDAV || $0.sourceType == .exchange }
            + all.filter { $0.sourceType == .local }
        var failure: Error?
        for source in candidates {
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = Self.calendarName
            calendar.cgColor = NSColor(Color.plan).cgColor
            calendar.source = source
            do {
                try store.saveCalendar(calendar, commit: true)
                defaults.set(calendar.calendarIdentifier, forKey: Self.calendarIDKey)
                return calendar
            } catch { failure = error }
        }
        throw failure ?? CocoaError(.featureUnsupported)
    }

    /// Der Kalender zieht beim Umbenennen der App mit; hat der Nutzer ihm selbst einen Namen gegeben, bleibt der.
    private func adoptingName(_ calendar: EKCalendar) throws -> EKCalendar {
        if calendar.title == Self.formerName, !AppSettings.isBeta {
            calendar.title = Self.calendarName
            try store.saveCalendar(calendar, commit: true)
        }
        return calendar
    }

    /// Nach dem Ausschalten: Steht gar nichts mehr drin, auch nichts Vergangenes oder Eigenes, kann der Kalender weg.
    private func removeIfEmpty(_ calendar: EKCalendar) throws {
        // EventKit sucht höchstens vier Jahre am Stück.
        let range = store.predicateForEvents(withStart: .now.addingTimeInterval(-700 * 86400), end: .now.addingTimeInterval(700 * 86400), calendars: [calendar])
        guard store.events(matching: range).isEmpty else { return }
        try store.removeCalendar(calendar, commit: true)
        UserDefaults.standard.removeObject(forKey: Self.calendarIDKey)
        revision += 1
    }

    // MARK: Anzeigen

    /// Kalender, die in der App nicht erscheinen sollen.
    var hiddenCalendars: Set<String> {
        get {
            access(keyPath: \.hiddenCalendars)
            return Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? [])
        }
        set {
            withMutation(keyPath: \.hiddenCalendars) { UserDefaults.standard.set(newValue.sorted(), forKey: Self.hiddenKey) }
        }
    }

    /// Alle Kalender außer dem eigenen.
    var sources: [Source] {
        _ = revision
        guard permission == .granted else { return [] }
        let own = UserDefaults.standard.string(forKey: Self.calendarIDKey)
        return store.calendars(for: .event).filter { $0.calendarIdentifier != own && $0.title != Self.calendarName }
            .map { Source(id: $0.calendarIdentifier, name: $0.title, account: $0.source.title, color: Color(cgColor: $0.cgColor)) }
            .sorted { ($0.account, $0.name) < ($1.account, $1.name) }
    }

    /// Termine aus allen sichtbaren Kalendern, die den Zeitraum berühren.
    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        _ = revision
        if AppSettings.isRunningTests { return testEvents.filter { $0.start < end && $0.end > start } }
        guard permission == .granted else { return [] }
        let hidden = hiddenCalendars
        let calendars = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .filter { $0.status != .canceled }
            .map { event in
                CalendarEvent(id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSinceReferenceDate)", title: event.title ?? "Ohne Titel",
                              start: event.startDate, end: event.endDate, isAllDay: event.isAllDay, calendarName: event.calendar.title,
                              color: Color(cgColor: event.calendar.cgColor), isOwn: Self.key(of: event) != nil,
                              isBusy: !event.isAllDay && event.availability != .free)
            }
            .sorted { ($0.start, $0.end, $0.title) < ($1.start, $1.end, $1.title) }
    }

    /// Fremde Termine eines Tags.
    func events(on day: Date) -> [CalendarEvent] {
        let start = Calendar.semester.startOfDay(for: day)
        return events(from: start, to: Calendar.semester.date(byAdding: .day, value: 1, to: start)!).filter { !$0.isOwn }
    }
}
