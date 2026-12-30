import AppKit
import Security

/// Es soll genau eine Kopie der App geben und laufen, nämlich die in „Programme“: Sonst stehen zwei Symbole in der
/// Menüleiste, und zwei Prozesse schreiben in dieselbe Datenbank.
///
/// Wird eine andere Kopie geöffnet, z. B. frisch aus „Downloads“, ersetzt sie die installierte, wenn sie neuer ist.
/// Andernfalls übergibt sie an die installierte. Die alte Version landet im Papierkorb, die Daten liegen woanders und bleiben.
enum Installation {
    static let folder = URL(filePath: "/Applications", directoryHint: .isDirectory)
    static let installedURL = folder.appending(path: "Lernstand.app", directoryHint: .isDirectory)
    /// Frühere Namen der App.
    static let formerURLs = [folder.appending(path: "Semester Progress.app", directoryHint: .isDirectory)]

    enum Failure: LocalizedError {
        case stillRunning, verification(String)

        var errorDescription: String? {
            switch self {
            case .stillRunning: "Die alte Version läuft noch. Beende sie mit ⌘Q und versuch es noch einmal."
            case .verification(let reason): reason
            }
        }
    }

    enum Step: Equatable { case stay, handOff, install, offerInstall }

    /// Was eine gerade gestartete Kopie tun soll, nach interner Nummer (`AppVersion.build`). `installed`: die der installierten, `nil` = keine da.
    static func step(isInstalledCopy: Bool, isDevelopmentBuild: Bool, version: Int, installed: Int?) -> Step {
        if isInstalledCopy { return .stay }
        guard let installed else { return isDevelopmentBuild ? .stay : .offerInstall }
        return !isDevelopmentBuild && version > installed ? .install : .handOff
    }

    /// Interne Nummer; Versionen vor 1.0.0 lesen sie auch und erkennen daran die neue.
    static func version(of app: URL) -> Int? {
        // Nicht über `Bundle`: Das merkt sich den alten Inhalt, wenn die App darunter ersetzt wird.
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) else { return nil }
        return (info["CFBundleVersion"] as? String).flatMap(Int.init)
    }

    static func identifier(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    static var currentBuild: Int { (Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap(Int.init) ?? 0 }

    /// Nur die richtige App installiert und aktualisiert sich; Beta, Probe und Tests nicht.
    static var isManaged: Bool { !AppSettings.isRunningTests && Bundle.main.bundleIdentifier == AppSettings.mainIdentifier }

    private static var isDevelopmentBuild: Bool {
        #if DEBUG
        true
        #else
        Bundle.main.bundleURL.path.contains("/build.noindex/")
        #endif
    }

    /// Alle vorhandenen Kopien in „Programme“, die aktuelle zuerst.
    private static func installedCopies() -> [URL] {
        ([installedURL] + formerURLs).filter { identifier(of: $0) == AppSettings.mainIdentifier }
    }

    // MARK: Beim Start

    static func prepare() {
        guard isManaged else { return }
        waitForPredecessor()
        let bundle = Bundle.main.bundleURL
        // Ohne sich selbst: Unter dem früheren Namen in „Programme“ übergäbe sie sonst endlos an sich.
        let copies = installedCopies().filter { !isSame($0, bundle) }
        switch step(isInstalledCopy: isSame(bundle, installedURL), isDevelopmentBuild: isDevelopmentBuild, version: currentBuild,
                    installed: copies.compactMap(version(of:)).max()) {
        case .stay:
            keepOnlyThisOne()
        case .handOff:
            open(copies.first ?? installedURL, newInstance: runningCopies().isEmpty)
            exit(0)
        case .install:
            installAndRestart(from: bundle)
        case .offerInstall:
            let alert = NSAlert()
            alert.messageText = "Lernstand in „Programme“ legen?"
            alert.informativeText = "Dann findest du die App dort und über Spotlight, und sie kann sich selbst aktualisieren."
            alert.addButton(withTitle: "In „Programme“ legen")
            alert.addButton(withTitle: "Nur öffnen")
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate()
            if alert.runModal() == .alertFirstButtonReturn { installAndRestart(from: bundle) } else { keepOnlyThisOne() }
        }
    }

    private static func installAndRestart(from bundle: URL) {
        do {
            try replaceInstalled(with: bundle)
            relaunch()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Die neue Version ließ sich nicht installieren"
            alert.informativeText = "\(error.localizedDescription)\n\nDu kannst Lernstand auch von Hand in den Ordner „Programme“ ziehen. Deine Daten sind davon nicht betroffen."
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate()
            alert.runModal()
            exit(1)
        }
    }

    /// Läuft diese Kopie schon einmal, gewinnt die laufende. Andere Kopien sollen gehen.
    private static func keepOnlyThisOne() {
        let running = runningCopies()
        if running.contains(where: { isSame($0.bundleURL, Bundle.main.bundleURL) }) {
            // Wie ein Klick aufs Dock-Symbol: holt die laufende App mit ihrem Fenster nach vorn.
            open(Bundle.main.bundleURL, newInstance: false)
            exit(0)
        }
        try? quit(running)
        // Von Hand nach „Programme“ gezogen: Unter dem früheren Namen liegt die alte Version noch daneben.
        if isSame(Bundle.main.bundleURL, installedURL) {
            for old in formerURLs where identifier(of: old) == AppSettings.mainIdentifier { try? FileManager.default.trashItem(at: old, resultingItemURL: nil) }
        }
    }

    // MARK: Ersetzen

    /// Legt `source` nach „Programme“ und räumt alle älteren Kopien in den Papierkorb. Klappt etwas nicht, bleibt die alte an ihrem Platz.
    static func replaceInstalled(with source: URL) throws {
        let files = FileManager.default
        try quit(runningCopies())
        // Erst vollständig kopieren, auf demselben Laufwerk: Das eigentliche Austauschen dauert dann nur einen Augenblick.
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: staging) }
        let fresh = staging.appending(path: installedURL.lastPathComponent, directoryHint: .isDirectory)
        try files.copyItem(at: source, to: fresh)
        // Diese Kopie hat der Nutzer gerade selbst freigegeben, macOS muss nicht noch einmal fragen.
        try run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", fresh.path])

        var trashed: [(from: URL, to: URL)] = []
        do {
            for old in installedCopies() {
                var target: NSURL?
                try files.trashItem(at: old, resultingItemURL: &target)
                if let target { trashed.append((old, target as URL)) }
            }
            try files.moveItem(at: fresh, to: installedURL)
        } catch {
            for item in trashed where !files.fileExists(atPath: item.from.path) { try? files.moveItem(at: item.to, to: item.from) }
            throw error
        }
    }

    /// Stammt die App von derselben Signatur wie diese hier? Sonst könnte ein untergeschobener Download sie ersetzen.
    static func verify(_ app: URL, isNewerThan version: Int) throws {
        guard identifier(of: app) == Bundle.main.bundleIdentifier, let new = self.version(of: app), new > version else {
            throw Failure.verification("Der Download enthält keine neuere Version von Lernstand.")
        }
        var me: SecCode?
        var mine: SecStaticCode?
        var requirement: SecRequirement?
        var theirs: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &theirs) == errSecSuccess, let theirs,
              SecStaticCodeCheckValidity(theirs, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw Failure.verification("Die Signatur des Downloads passt nicht zu dieser App. Zur Sicherheit wurde nichts ersetzt.")
        }
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: Laufende Kopien

    private static func runningCopies() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppSettings.mainIdentifier)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.processIdentifier != predecessor && !$0.isTerminated }
    }

    /// Beendet sie wie mit ⌘Q, damit sie vorher sichern, und wartet darauf.
    private static func quit(_ apps: [NSRunningApplication]) throws {
        for app in apps { app.terminate() }
        let limit = Date.now.addingTimeInterval(10)
        // `isTerminated` ändert sich nur mit laufender Ereignisschleife, deshalb der Blick auf den Prozess selbst.
        while apps.contains(where: { kill($0.processIdentifier, 0) == 0 }) {
            guard .now < limit else { throw Failure.stillRunning }
            usleep(100_000)
        }
    }

    private static func isSame(_ lhs: URL?, _ rhs: URL) -> Bool {
        lhs?.resolvingSymlinksInPath().standardizedFileURL.path == rhs.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Startet die gerade ersetzte App und beendet diese. Die neue läuft kurz daneben und wartet, bis diese weg ist (`waitForPredecessor`).
    /// Ein Hilfsprozess, der danach neu startet, geht nicht: macOS beendet ihn oft zusammen mit der App.
    static func relaunch() {
        open(installedURL, newInstance: true, arguments: [predecessorArgument, String(ProcessInfo.processInfo.processIdentifier)])
        exit(0)
    }

    private static let predecessorArgument = "-replacesProcess"

    /// Kennung des Prozesses, den diese Kopie ablöst.
    private static let predecessor: pid_t? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: predecessorArgument), index + 1 < arguments.count else { return nil }
        return pid_t(arguments[index + 1])
    }()

    private static func waitForPredecessor() {
        guard let predecessor, predecessor > 0 else { return }
        let limit = Date.now.addingTimeInterval(10)
        while kill(predecessor, 0) == 0, .now < limit { usleep(50_000) }
    }

    /// Wartet kurz, damit die Anfrage sicher ankommt, bevor dieser Prozess endet.
    static func open(_ url: URL, newInstance: Bool, arguments: [String] = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        // Neue Instanz erzwingen, sonst aktiviert macOS nur diesen Prozess mit derselben Kennung.
        configuration.createsNewApplicationInstance = newInstance
        configuration.arguments = arguments
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }
}
