import AppKit
import SemesterCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Themen aus PDF oder Screenshot erkennen und den Nodes eines Kanals zuordnen.
struct TopicImportView: View {
    let channel: Channel

    @Environment(\.dismiss) private var dismiss

    private struct Line: Identifiable {
        let id = UUID()
        var text: String
    }

    @State private var lines: [Line] = []
    @State private var hasResult = false
    @State private var isLoading = false
    @State private var isPickingFile = false
    @State private var isTargeted = false
    @State private var errorMessage: String?
    @State private var startIndex: Int
    @State private var overwrite = false

    init(channel: Channel) {
        self.channel = channel
        let firstWithoutTopic = channel.sortedNodes.first { $0.trimmedTopic == nil }?.index
        _startIndex = State(initialValue: firstWithoutTopic ?? 1)
    }

    private var nodes: [Node] { channel.sortedNodes }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Themen importieren: \(channel.course?.name ?? "") · \(channel.name)")
                .font(.headline)

            if hasResult {
                review
            } else {
                dropZone
            }

            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }

            HStack {
                if hasResult {
                    Button("Andere Datei") {
                        hasResult = false
                        lines = []
                    }
                }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if hasResult {
                    Button("\(counted(assignment.count, "Thema", "Themen")) übernehmen") { apply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(assignment.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.pdf, .image]) { result in
            if case .success(let url) = result { load(url) }
        }
    }

    // MARK: Schritt 1: Datei

    private var dropZone: some View {
        VStack(spacing: 14) {
            if isLoading {
                ProgressView("Text wird erkannt …")
            } else {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("PDF oder Screenshot des Semesterplans hierher ziehen")
                    .font(.title3)
                Text("Der Text wird auf dem Mac erkannt, nichts verlässt den Rechner.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Datei wählen …") { isPickingFile = true }
                    Button("Aus Zwischenablage") { pasteImage() }
                        .help("Z. B. nach ⌃⇧⌘4: Screenshot in die Zwischenablage")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.4))
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            load(url)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    // MARK: Schritt 2: Prüfen

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Stepper(value: $startIndex, in: 1...max(1, nodes.count)) {
                    Text("Erste Zeile → \(channel.name) \(startIndex)")
                }
                Spacer()
                Toggle("Vorhandene Themen überschreiben", isOn: $overwrite)
            }
            Text("Zeilen per Drag & Drop umsortieren, unpassende löschen. Eine leere Zeile überspringt einen Termin.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List {
                ForEach(Array(lines.enumerated()), id: \.element.id) { offset, line in
                    HStack(spacing: 10) {
                        Text(label(forRow: offset))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 110, alignment: .leading)
                        TextField("überspringen", text: binding(for: line.id))
                            .textFieldStyle(.plain)
                        Button { lines.removeAll { $0.id == line.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Zeile entfernen")
                    }
                    .contextMenu {
                        Button("Leere Zeile davor einfügen") { lines.insert(Line(text: ""), at: offset) }
                        Button("Zeile entfernen", role: .destructive) { lines.removeAll { $0.id == line.id } }
                    }
                }
                .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
    }

    private func label(forRow row: Int) -> String {
        let index = startIndex + row
        guard let node = nodes.first(where: { $0.index == index }) else { return "– (ignoriert)" }
        if let date = node.date { return "\(node.title) · \(DayFormat.short(date))" }
        return node.title
    }

    private func binding(for id: UUID) -> Binding<String> {
        Binding(
            get: { lines.first { $0.id == id }?.text ?? "" },
            set: { newValue in
                if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].text = newValue }
            }
        )
    }

    private var assignment: [Int: String] {
        let map = TopicAssigner.assign(lines.map(\.text), to: nodes.map(\.index), startingAt: startIndex)
        guard !overwrite else { return map }
        let withTopic = Set(nodes.filter { $0.trimmedTopic != nil }.map(\.index))
        return map.filter { !withTopic.contains($0.key) }
    }

    private func apply() {
        let map = assignment
        for node in nodes {
            if let topic = map[node.index] { node.topic = topic }
        }
        dismiss()
    }

    // MARK: Erkennung

    private func load(_ url: URL) {
        extract {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try TextExtractor.lines(from: url)
        }
    }

    private func pasteImage() {
        let pasteboard = NSPasteboard.general
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first, url.isFileURL {
            load(url)
            return
        }
        guard let image = (pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            errorMessage = "In der Zwischenablage ist kein Bild."
            return
        }
        extract { try TextExtractor.lines(fromImage: cgImage) }
    }

    private func extract(_ work: @escaping @Sendable () throws -> [String]) {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                let raw = try await Task.detached(priority: .userInitiated) { try work() }.value
                let candidates = TopicAssigner.candidates(from: raw)
                lines = candidates.map { Line(text: $0) }
                hasResult = true
                if candidates.isEmpty { errorMessage = "Kein Text erkannt." }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
