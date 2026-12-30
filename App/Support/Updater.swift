import AppKit
import Observation
import SwiftUI

/// Sucht einmal am Tag auf GitHub nach einer neuen Version und ersetzt die App auf Klick.
/// Übertragen wird dabei nichts außer der Anfrage selbst.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    struct Release: Decodable, Equatable {
        struct Asset: Decodable, Equatable {
            let name: String
            let url: URL
            enum CodingKeys: String, CodingKey { case name, url = "browser_download_url" }
        }

        let tag: String
        let page: URL
        let assets: [Asset]
        enum CodingKeys: String, CodingKey { case tag = "tag_name", page = "html_url", assets }

        /// `nil` bei den früheren einfachen Nummern wie „v36“: Die sind immer älter.
        var version: AppVersion? { AppVersion(tag) }
        var download: URL? { assets.first { $0.name == "Lernstand.zip" }?.url }

        func isNewer(than current: AppVersion) -> Bool { version.map { $0 > current } == true && download != nil }
    }

    enum State: Equatable { case idle, checking, upToDate, installing, failed(String) }

    private(set) var state = State.idle
    /// Neuere Version, falls es eine gibt.
    private(set) var available: Release?

    static let automaticKey = "checksForUpdates"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let source = URL(string: "https://api.github.com/repos/kiteboardingpaule/lernstand/releases/latest")!

    private init() {}

    private var isAutomatic: Bool { UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true }

    func checkIfDue(now: Date = .now) {
        guard Installation.isManaged, isAutomatic, state != .checking, state != .installing else { return }
        if let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date, now.timeIntervalSince(last) < 20 * 3600, last <= now { return }
        Task {
            await check()
            // Ohne Internet still bleiben; von Hand gesucht, steht der Grund in den Einstellungen.
            if case .failed = state { state = .idle }
        }
    }

    func check() async {
        guard state != .checking, state != .installing else { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(Release.self, from: data)
            UserDefaults.standard.set(Date.now, forKey: Self.lastCheckKey)
            available = release.isNewer(than: .current) ? release : nil
            state = available == nil ? .upToDate : .idle
        } catch {
            state = .failed("Die Suche hat nicht geklappt: \(error.localizedDescription)")
        }
    }

    /// Aus dem Menü: mit Antwort, auch wenn es nichts Neues gibt.
    func checkByHand() {
        Task {
            await check()
            let alert = NSAlert()
            if let available, let version = available.version {
                alert.messageText = "Version \(version) ist da"
                alert.informativeText = "Du hast Version \(AppVersion.current). Die App startet danach neu, deine Daten bleiben."
                alert.addButton(withTitle: "Jetzt aktualisieren")
                alert.addButton(withTitle: "Später")
                if alert.runModal() == .alertFirstButtonReturn {
                    await install()
                    if case .failed(let message) = state { show(message) }
                }
            } else if case .failed(let message) = state {
                show(message)
            } else {
                alert.messageText = "Du hast die neueste Version"
                alert.informativeText = "Lernstand \(AppVersion.current)"
                alert.runModal()
            }
        }
    }

    private func show(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Aktualisieren hat nicht geklappt"
        alert.informativeText = message
        alert.runModal()
    }

    /// Laden, prüfen, ersetzen, neu starten.
    func install() async {
        guard let release = available, let download = release.download, state != .installing, Installation.isManaged else { return }
        state = .installing
        let folder = URL.temporaryDirectory.appending(path: "Lernstand-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let (file, response) = try await URLSession.shared.download(from: download)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let current = Installation.currentBuild
            try await Task.detached {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let zip = folder.appending(path: "Lernstand.zip")
                try FileManager.default.moveItem(at: file, to: zip)
                guard try Installation.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path]) == 0 else { throw CocoaError(.fileReadCorruptFile) }
                let app = folder.appending(path: "Lernstand.app", directoryHint: .isDirectory)
                try Installation.verify(app, isNewerThan: current)
            }.value
            UndoRecorder.shared.saveNow()
            try Installation.replaceInstalled(with: folder.appending(path: "Lernstand.app", directoryHint: .isDirectory))
            // `exit` überspringt `defer`.
            try? FileManager.default.removeItem(at: folder)
            Installation.relaunch()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

/// Unten in der Seitenleiste, nur wenn es etwas Neues gibt.
struct UpdateBanner: View {
    var body: some View {
        let updater = Updater.shared
        if let version = updater.available?.version {
            VStack(alignment: .leading, spacing: 6) {
                Label("Version \(version) ist da", systemImage: "arrow.down.circle.fill").fontWeight(.medium)
                if case .failed(let message) = updater.state {
                    Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(updater.state == .installing ? "Wird geladen …" : "Aktualisieren") { Task { await updater.install() } }
                        .disabled(updater.state == .installing)
                        .help("Lädt die neue Version, ersetzt die alte und startet neu. Deine Daten bleiben.")
                    if let page = updater.available?.page { Link("Was ist neu?", destination: page).font(.callout) }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.14)))
            .padding(10)
        }
    }
}

struct UpdateSection: View {
    @AppStorage(Updater.automaticKey) private var isAutomatic = true

    var body: some View {
        let updater = Updater.shared
        Section {
            Toggle("Einmal am Tag nach neuen Versionen suchen", isOn: $isAutomatic)
            LabeledContent("Lernstand \(AppVersion.current)") {
                if let version = updater.available?.version {
                    Button(updater.state == .installing ? "Wird geladen …" : "Auf Version \(version) aktualisieren") { Task { await updater.install() } }
                        .disabled(updater.state == .installing)
                } else {
                    Button(updater.state == .checking ? "Sucht …" : updater.state == .upToDate ? "Ist die neueste" : "Jetzt suchen") { Task { await updater.check() } }
                        .disabled(updater.state == .checking)
                }
            }
            if case .failed(let message) = updater.state { Text(message).foregroundStyle(.red) }
        } header: {
            Text("Aktualisieren")
        } footer: {
            Text("Gefragt wird GitHub, wo die App veröffentlicht ist. Von deinen Daten wird nichts übertragen.")
        }
    }
}
