import AppKit
import SemesterCore
import SwiftData
import SwiftUI
import UserNotifications

@main
struct SemesterProgressApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @AppStorage(AppSettings.showMenuBarKey) private var showMenuBar = true

    init() {
        if !AppSettings.isRunningTests {
            UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
            // Die Tests laufen in derselben App mit unsichtbarem Symbol, und macOS merkt sich
            // das unter diesem Schlüssel. Maßgeblich ist die eigene Einstellung.
            if AppSettings.showMenuBar {
                UserDefaults.standard.removeObject(forKey: "NSStatusItem VisibleCC Item-0")
            }
        }
    }

    let container: ModelContainer = {
        // Vor dem Öffnen der Datenbank: Läuft noch eine alte Version, soll sie erst zu Ende sichern.
        Installation.prepare()
        let schema = AppSchema.current
        let folder = AppSettings.dataFolder
        do {
            if AppSettings.isRunningTests {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            }
            if let trial = AppSettings.trialStoreURL {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: trial, cloudKitDatabase: .none))
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Ohne iCloud, bis es den iPad-Sync gibt.
            let configuration = ModelConfiguration(
                schema: schema,
                url: folder.appending(path: "SemesterProgress.store"),
                cloudKitDatabase: .none
            )
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("Datenbank konnte nicht geöffnet werden: \(error)")
        }
    }()

    var body: some Scene {
        Window("Lernstand", id: "main") {
            ContentView()
                .frame(minWidth: 760, minHeight: 480)
        }
        .modelContainer(container)
        .commands { AppCommands() }

        // In den Tests nichts zurückschreiben: Sie laufen in derselben App und teilen ihre Einstellungen.
        MenuBarExtra(isInserted: Binding(get: { showMenuBar && !AppSettings.isRunningTests },
                                         set: { if !AppSettings.isRunningTests { showMenuBar = $0 } })) {
            MenuBarContent()
                .modelContainer(container)
        } label: {
            MenuBarLabel()
                .modelContainer(container)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .modelContainer(container)
        }
    }
}

/// ⌘W schließt nur das Fenster: Mit Menüleisten-Symbol läuft die App weiter, ⌘Q beendet sie.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppSettings.showMenuBar
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { UndoRecorder.shared.saveNow() }
    }
}

/// Aktuelles Datum für das Menüleisten-Symbol, das auch ohne Fenster über Mitternacht weiterläuft.
/// Der Status hängt nur am Tag, deshalb reichen Tageswechsel und Aufwachen aus dem Ruhezustand.
@Observable
final class DayClock {
    static let shared = DayClock()

    private(set) var today = Date.now
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let refresh: (Notification) -> Void = { [weak self] _ in
            self?.today = .now
            MainActor.assumeIsolated { DailyRoutine.run() }
        }
        observers = [
            NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main, using: refresh),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refresh),
        ]
    }
}

/// Einstellungen: Allgemeines und der Abgleich mit dem Kalender.
struct SettingsView: View {
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]

    var body: some View {
        TabView {
            Tab("Allgemein", systemImage: "gearshape") { GeneralSettingsView() }
            Tab("Kalender", systemImage: "calendar") {
                if let semester = semesters.first(where: \.isActive) ?? semesters.first {
                    CalendarSyncForm(semester: semester)
                } else {
                    ContentUnavailableView("Noch nichts angelegt", systemImage: "calendar", description: Text("Leg zuerst ein Semester oder Schuljahr an."))
                }
            }
        }
        .frame(width: 580, height: 620)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage(AppSettings.shiftOnCancelKey) private var shiftOnCancel = true
    @AppStorage(AppSettings.showMenuBarKey) private var showMenuBar = true
    @AppStorage(AppSettings.remindersEnabledKey) private var remindersEnabled = true
    @AppStorage(AppSettings.reminderMinutesKey) private var reminderMinutes = 18 * 60

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]

    var body: some View {
        Form {
            if let semester = semesters.first(where: \.isActive) ?? semesters.first {
                Section {
                    ModeCards(mode: Binding(get: { semester.mode }, set: { semester.mode = $0 }))
                } header: {
                    Text("Modus für „\(semester.name)“")
                } footer: {
                    Text("Jederzeit umschaltbar. Es ändern sich nur Begriffe, Seiten und Vorschläge, deine Daten bleiben vollständig. Zeitraum und Ferien stellst du im Hauptfenster oben links am Namen ein.")
                }
            }
            Section {
                Toggle("Ausfall verschiebt Nummern", isOn: $shiftOnCancel)
            } footer: {
                Text("Standard für neue Kanäle. Fällt z. B. VL 5 aus, rückt sie mit Thema und Notiz auf den nächsten Termin. Pro Kanal lässt sich das im Kanal-Editor umstellen.")
            }
            Section {
                Toggle("In der Menüleiste anzeigen", isOn: $showMenuBar)
            } footer: {
                Text("Symbol mit der Zahl „offen“ (Rückstand, noch laufende Fristen und offene Hausaufgaben); beim Klick Hausaufgaben, Klausuren, Fristen, Tagesplan und Heute zum Abhaken, nach Fächern filterbar. Der Rückstand erscheint dort, wenn im Tagesplan nichts mehr offen ist. Solange das Symbol da ist, schließt ⌘W nur das Fenster und die App läuft weiter; ⌘Q beendet sie.")
            }
            Section {
                Toggle("An Fristen und Hausaufgaben erinnern", isOn: $remindersEnabled)
                DatePicker("Uhrzeit", selection: Binding(
                    get: { Calendar.semester.date(bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60, second: 0, of: .now) ?? .now },
                    set: { newValue in
                        let parts = Calendar.semester.dateComponents([.hour, .minute], from: newValue)
                        reminderMinutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
                    }
                ), displayedComponents: .hourAndMinute)
                .disabled(!remindersEnabled)
            } footer: {
                Text("Mitteilung 2 Tage und 1 Tag vor jeder Frist, die noch nicht abgehakt ist. Offene Hausaufgaben für morgen kommen gesammelt am Tag davor.")
            }
            BackupSection()
            UpdateSection()
        }
        .formStyle(.grouped)
        .onChange(of: remindersEnabled) { Task { await ReminderScheduler.refresh(in: context) } }
        .onChange(of: reminderMinutes) { Task { await ReminderScheduler.refresh(in: context) } }
    }
}

/// Automatische Sicherungen: wann zuletzt, und zurück zu einem früheren Tag.
private struct BackupSection: View {
    @Environment(\.modelContext) private var context
    @State private var fileToRestore: AutoBackup.File?
    @State private var message: String?

    var body: some View {
        let backup = AutoBackup.shared
        Section {
            LabeledContent("Letzte Sicherung") {
                Text(backup.files.first.map { DayFormat.relative($0.day, today: .now) + ", " + DayFormat.short($0.day) } ?? "noch keine")
            }
            if let error = backup.lastError {
                Text("Die Sicherung ist fehlgeschlagen: \(error)").foregroundStyle(.red)
            }
            HStack {
                Menu("Wiederherstellen …") {
                    ForEach(backup.files) { file in
                        Button("\(DayFormat.long(file.day)) (\(DayFormat.relative(file.day, today: .now)))") { fileToRestore = file }
                    }
                }
                .disabled(backup.files.isEmpty)
                .fixedSize()
                Spacer()
                Button("Im Finder zeigen") { NSWorkspace.shared.open(backup.folder) }
                    .disabled(backup.files.isEmpty)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        } header: {
            Text("Sicherung")
        } footer: {
            Text("Einmal am Tag, aufgehoben werden die letzten \(AutoBackup.keep). Sie liegen auf diesem Mac: Gegen einen Verlust des Macs hilft nur ein Backup woanders, z. B. Time Machine.")
        }
        .onAppear { backup.reload() }
        .confirmationDialog("Zum Stand vom \(fileToRestore.map { DayFormat.long($0.day) } ?? "") zurück?",
                            isPresented: Binding(get: { fileToRestore != nil }, set: { if !$0 { fileToRestore = nil } }), presenting: fileToRestore) { file in
            Button("Wiederherstellen", role: .destructive) {
                do {
                    try AutoBackup.shared.restore(file, into: context)
                    DailyRoutine.run()
                    message = "Wiederhergestellt. Im Hauptfenster holt ⌘Z den vorherigen Stand zurück. Er liegt auch als „Vor dem Wiederherstellen …“ im Ordner."
                } catch {
                    message = "Das hat nicht geklappt: \(error.localizedDescription)"
                }
            }
        } message: { _ in
            Text("Alles, was seitdem dazukam, wird ersetzt.")
        }
    }
}

/// Aktionen des Hauptfensters für die Menüleiste.
struct AppActions {
    var importBackup: () -> Void
    var exportBackup: () -> Void
    var newCourse: () -> Void
    var newHomework: () -> Void
    var newExam: () -> Void
}

private struct AppActionsKey: FocusedValueKey {
    typealias Value = AppActions
}

private struct TodayKey: EnvironmentKey {
    static let defaultValue = Date.now
}

private struct PresentSheetKey: EnvironmentKey {
    static let defaultValue: (SheetKind) -> Void = { _ in }
}

extension FocusedValues {
    var appActions: AppActions? {
        get { self[AppActionsKey.self] }
        set { self[AppActionsKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Wird regelmäßig aktualisiert, damit „offen“ und „heute“ über Mitternacht stimmen.
    var today: Date {
        get { self[TodayKey.self] }
        set { self[TodayKey.self] = newValue }
    }

    var presentSheet: (SheetKind) -> Void {
        get { self[PresentSheetKey.self] }
        set { self[PresentSheetKey.self] = newValue }
    }
}

struct AppCommands: Commands {
    @FocusedValue(\.appActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            // Ohne die interne Nummer in Klammern.
            Button("Über Lernstand") { NSApp.orderFrontStandardAboutPanel(options: [.version: ""]) }
            Button("Nach neuer Version suchen …") { Updater.shared.checkByHand() }
        }
        CommandGroup(after: .newItem) {
            Button("Neues Fach …") { actions?.newCourse() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Neue Hausaufgabe …") { actions?.newHomework() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Neue Klausur oder Prüfung …") { actions?.newExam() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Importieren …") { actions?.importBackup() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Exportieren …") { actions?.exportBackup() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
    }
}
