import AppKit
import SemesterCore
import SwiftUI

/// Zoom der Wochenansicht samt Rollposition. Eigenes Objekt, damit beim Zoomen nur das Raster neu gezeichnet wird.
@MainActor
@Observable
final class WeekZoom {
    private(set) var grid: GridZoom
    var position = ScrollPosition()

    /// Sichtbarer Ausschnitt: obere Kante im Inhalt und Höhe.
    @ObservationIgnored var offset: Double = 0
    @ObservationIgnored var viewport: Double = 0
    /// `nil` in den Tests: Sie sollen die Einstellung der App nicht verstellen.
    @ObservationIgnored private let defaults: UserDefaults?

    private static let key = "weekHourHeight"

    init(defaults: UserDefaults? = AppSettings.isRunningTests ? nil : .standard) {
        self.defaults = defaults
        grid = GridZoom(hourHeight: defaults?.object(forKey: Self.key) as? Double ?? GridZoom.standard)
    }

    var hourHeight: CGFloat { grid.hourHeight }

    /// `pointer`: Höhe im sichtbaren Ausschnitt, um die herum gezoomt wird; sonst dessen Mitte.
    func zoom(by factor: Double, at pointer: Double? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let pointer = pointer ?? viewport / 2
        let (next, top) = grid.zoomed(by: factor, anchor: offset + pointer, offset: offset, viewport: viewport)
        guard next != grid else { return }
        grid = next
        offset = top
        position.scrollTo(y: top)
        defaults?.set(next.hourHeight, forKey: Self.key)
    }

    func reset() { zoom(by: GridZoom.standard / grid.hourHeight) }

    /// Zwei Finger doppelt getippt: nah heran, beim nächsten Mal zurück.
    func toggle(at pointer: Double) {
        zoom(by: (grid.hourHeight > GridZoom.standard * 1.5 ? GridZoom.standard : 200) / grid.hourHeight, at: pointer)
    }

    func scroll(toMinute minute: Int) {
        offset = min(Double(minute) / 60 * grid.hourHeight, max(0, 24 * grid.hourHeight - viewport))
        position.scrollTo(y: offset)
    }
}

/// − Raster +: zeigt, wie fein das Ziehen gerade einrastet.
struct ZoomControls: View {
    let zoom: WeekZoom

    var body: some View {
        HStack(spacing: 6) {
            Button { zoom.zoom(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(zoom.grid.hourHeight <= GridZoom.range.lowerBound)
                .help("Kleiner (⌘−)")
                .accessibilityLabel("Kleiner")
            // Feste Breite, damit die Lupen beim Klicken stehen bleiben.
            Button { zoom.reset() } label: { Text("\(zoom.grid.step) Min.").monospacedDigit().frame(width: 52) }
                .keyboardShortcut("0", modifiers: .command)
                .help("Beim Ziehen rastet es alle \(zoom.grid.step) Minuten ein. Klick: normale Größe (⌘0). Zoomen auch mit zwei Fingern oder ⌘ und Scrollen.")
            Button { zoom.zoom(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(zoom.grid.hourHeight >= GridZoom.range.upperBound)
                .help("Größer, zum genauen Einstellen (⌘+)")
                .accessibilityLabel("Größer")
        }
    }
}

/// Liegt hinter dem Raster und fängt über ihm zwei Finger auseinander, ⌘ mit Scrollen und Doppeltippen mit zwei Fingern ab.
struct ZoomInput: NSViewRepresentable {
    let zoom: WeekZoom

    func makeNSView(context: Context) -> ZoomInputView { ZoomInputView(zoom: zoom) }
    func updateNSView(_ view: ZoomInputView, context: Context) { view.zoom = zoom }
    static func dismantleNSView(_ view: ZoomInputView, coordinator: ()) { view.stop() }
}

final class ZoomInputView: NSView {
    var zoom: WeekZoom
    private var monitor: Any?

    init(zoom: WeekZoom) {
        self.zoom = zoom
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("nicht aus einer Datei") }

    /// Wie in SwiftUI von oben gezählt.
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] event in
            // Ereignisse kommen immer auf dem Hauptthread an.
            let isUsed = MainActor.assumeIsolated { self.map { $0.handle(event) == nil } ?? false }
            return isUsed ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// `nil`, wenn das Ereignis zum Zoomen verbraucht ist.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, window != nil else { return event }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return event }
        switch event.type {
        case .magnify:
            zoom.zoom(by: 1 + event.magnification, at: point.y)
        case .smartMagnify:
            zoom.toggle(at: point.y)
        case .scrollWheel where event.modifierFlags.contains(.command):
            // Das Nachrollen nach dem Loslassen soll nicht weiterzoomen.
            guard event.momentumPhase.isEmpty else { return nil }
            zoom.zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.12)), at: point.y)
        default:
            return event
        }
        return nil
    }
}
