import AppKit
import SemesterCore
import SwiftData
import SwiftUI
import Testing
@testable import SemesterProgress

/// Die Wochenansicht in einem Fenster außerhalb des Bildschirms, bedient mit echten Mausereignissen.
@MainActor
@Suite(.serialized) struct WeekViewTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let semester: Semester
    let course: Course
    let today: Date
    let monday: Date

    init() throws {
        let schema = AppSchema.current
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let file = try BackupCodec.decode(Data(ModelTests.setup.utf8))
        semester = try #require(try BackupMapper.importFile(file, into: container.mainContext, replacing: false).first)
        course = semester.sortedCourses[0]
        today = BackupCodec.day(from: "2026-11-10")!.addingTimeInterval(9 * 3600)   // Dienstag
        monday = BackupCodec.day(from: "2026-11-09")!
    }

    func day(_ offset: Int) -> Date { Calendar.semester.date(byAdding: .day, value: offset, to: monday)! }
    func time(_ hour: Int, _ minute: Int = 0, _ minutes: Int) -> StudyTime { StudyTime(start: TimeOfDay(hour: hour, minute: minute), minutes: minutes) }

    // MARK: Fenster

    final class Stage {
        let window: NSWindow
        let host: NSView
        let size: CGSize

        init(_ view: some View, size: CGSize = CGSize(width: 1240, height: 1240)) {
            self.size = size
            window = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = .windowBackgroundColor
            host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height, alignment: .topLeading).background(Color(white: 0.13)).environment(\.colorScheme, .dark)))
            window.contentView = host
            window.orderFrontRegardless()
            settle()
        }

        func settle(_ seconds: Double = 0.25) { RunLoop.main.run(until: .now.addingTimeInterval(seconds)) }

        /// Punkt von oben links gezählt.
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: size.height - point.y), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
            settle(0.03)
        }

        func click(_ point: CGPoint, flags: NSEvent.ModifierFlags = []) {
            mouse(.leftMouseDown, point, flags: flags)
            mouse(.leftMouseUp, point, flags: flags)
            settle(0.4)
        }

        func drag(from: CGPoint, to: CGPoint, release: Bool = true) {
            mouse(.leftMouseDown, from)
            for step in 1...8 {
                let share = CGFloat(step) / 8
                mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share))
            }
            if release { mouse(.leftMouseUp, to); settle() }
        }

        func picture(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_FOLDER"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
        }

        func close() { window.orderOut(nil); window.close() }
    }

    func stage(zoom: WeekZoom? = nil, height: CGFloat = 1240) -> Stage {
        CalendarSync.shared.testEvents = [
            CalendarEvent(id: "a", title: "Turbo VL", start: day(2).addingTimeInterval(9 * 3600), end: day(2).addingTimeInterval(11 * 3600), isAllDay: false,
                          calendarName: "Uni", color: .gray, isOwn: false, isBusy: true),
        ]
        return Stage(WeekView(semester: semester, selectedDay: .constant(day(1)), zoom: zoom, openDay: { _ in })
            // Eigene Ablage: Die Tests laufen mit der Kennung der App und sollen deren Einstellungen nicht verstellen.
            .defaultAppStorage(UserDefaults(suiteName: "SemesterProgressTests")!)
            .environment(\.today, today)
            .modelContainer(container), size: CGSize(width: 1240, height: height))
    }

    /// Lage im Fenster: Das Raster wird beim Öffnen auf 7 Uhr gerollt.
    struct Metrics {
        let gridTop: CGFloat
        var hourHeight: CGFloat = GridZoom.standard
        let left: CGFloat = 46
        let width: CGFloat = (1240 - 251 - 46 - 12) / 7

        func point(_ column: Int, _ hour: Double, inset: CGFloat = 0.5) -> CGPoint {
            CGPoint(x: left + (CGFloat(column) + inset) * width, y: gridTop + CGFloat(hour) * hourHeight)
        }
    }

    /// Findet die Bildlaufansicht des Rasters und damit, wo 0 Uhr liegt.
    func metrics(_ stage: Stage, zoom: WeekZoom? = nil) throws -> Metrics {
        func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
        let grid = try #require(scrollViews(stage.host).first { ($0.documentView?.frame.height ?? 0) > 1000 && $0.frame.width > 600 })
        let frame = grid.convert(grid.bounds, to: nil)
        return Metrics(gridTop: stage.size.height - frame.maxY - grid.contentView.bounds.minY, hourHeight: zoom?.hourHeight ?? CGFloat(GridZoom.standard))
    }

    @Test func draggingMovesResizesAndCreates() throws {
        let video = course.sortedChannels[1].sortedNodes[2]
        let item = try #require(semester.place(.candidate(.node(course, video)), on: day(1), at: time(14, 0, 60), today: today, in: context))
        semester.addToPlan(text: "Bib", on: day(3), in: context)   // Donnerstag ohne Uhrzeit: Lernzeit 16 bis 18
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        stage.picture("1-woche")

        // Verschieben: Dienstag 14:00 → Freitag 11:30
        stage.drag(from: m.point(1, 14.5), to: m.point(4, 12), release: false)
        stage.picture("2-beim-ziehen")
        stage.mouse(.leftMouseUp, m.point(4, 12)); stage.settle()
        #expect(item.day == day(4) && item.studyTime == time(11, 30, 60))

        // Unten ziehen: eine Stunde länger
        stage.drag(from: CGPoint(x: m.point(4, 0).x, y: m.point(4, 12.5).y - 4), to: CGPoint(x: m.point(4, 0).x, y: m.point(4, 13.5).y - 4))
        #expect(item.day == day(4) && item.studyTime == time(11, 30, 120))

        // Oben ziehen: beginnt eine halbe Stunde früher
        stage.drag(from: CGPoint(x: m.point(4, 0).x, y: m.point(4, 11.5).y + 3), to: CGPoint(x: m.point(4, 0).x, y: m.point(4, 11).y + 3))
        #expect(item.studyTime == time(11, 0, 150))

        // In die Vergangenheit geht nicht: bleibt am Dienstag hängen.
        stage.drag(from: m.point(4, 12), to: m.point(0, 12))
        #expect(item.day == day(1))

        // Die Lernzeit samt Inhalt auf Samstag
        stage.drag(from: m.point(3, 17), to: m.point(5, 10))
        #expect(semester.plan(on: day(5)).map(\.title) == ["Bib"] && semester.plan(on: day(3)).isEmpty)
        #expect(semester.calendarSync.time(on: day(5)) == time(9, 0, 120))

        // Fremde Termine bleiben, wo sie sind; auf freier Fläche entsteht nur ein Entwurf.
        let count = semester.allPlanItems.count
        stage.drag(from: m.point(2, 10), to: m.point(3, 15))
        stage.drag(from: m.point(6, 13), to: m.point(6, 14.5), release: false)
        stage.picture("3-aufziehen")
        stage.mouse(.leftMouseUp, m.point(6, 14.5)); stage.settle(0.5)
        #expect(semester.allPlanItems.count == count)
        #expect(stage.window.childWindows?.isEmpty == false)   // fragt, was es werden soll
        stage.picture("4-danach")
    }

    /// Alle Ansichten einer Art unterhalb von `view`.
    func find<Kind: NSView>(_ kind: Kind.Type, in view: NSView) -> [Kind] {
        ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { find(kind, in: $0) }
    }

    @Test func typingAfterDrawingCreatesTheTask() throws {
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        stage.drag(from: m.point(3, 13), to: m.point(3, 14.5))
        stage.settle(0.6)
        let popover = try #require(stage.window.childWindows?.first)
        let editor = try #require(popover.firstResponder as? NSTextView)   // Das Feld ist gleich bereit zum Tippen.
        editor.insertText("Altklausur", replacementRange: NSRange(location: NSNotFound, length: 0))
        stage.settle()
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        stage.settle(0.5)
        let item = try #require(semester.plan(on: day(3)).first)
        #expect(item.title == "Altklausur" && item.studyTime == time(13, 0, 90))
        stage.picture("5-angelegt")
    }

    @Test func clickSelectsAndDoubleClickOpens() throws {
        let item = try #require(semester.place(.text("Sport"), on: day(2), at: time(14, 0, 60), today: today, in: context))
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        func click(_ point: CGPoint, times: Int = 1) {
            for clicks in 1...times { stage.mouse(.leftMouseDown, point, clicks: clicks); stage.mouse(.leftMouseUp, point, clicks: clicks) }
            stage.settle(0.5)
        }
        func press(_ key: String, code: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber,
                                         context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            stage.window.sendEvent(event)
            stage.settle(0.4)
        }
        var openWindows: Int { stage.window.childWindows?.count ?? 0 }

        // Ein Klick: nur ausgewählt, kein Fenster, nichts verschoben.
        click(m.point(2, 14.5))
        #expect(openWindows == 0 && item.studyTime == time(14, 0, 60) && item.day == day(2))
        stage.picture("22-ausgewaehlt")
        // Doppelklick: öffnet.
        click(m.point(2, 14.5), times: 2)
        #expect(openWindows == 1)
        stage.window.childWindows?.first?.close()
        stage.settle(0.5)

        // Klick ins Leere hebt die Auswahl auf, ⌫ trifft dann nichts mehr.
        click(m.point(2, 20))
        press("\u{7F}", code: 51)
        #expect(item.isPresent)
        // Ausgewählt entfernt ⌫ die Sache, einen Lernblock aber nie.
        click(m.point(2, 14.5))
        press("\u{7F}", code: 51)
        #expect(!item.isPresent)
        semester.addToPlan(text: "Bib", on: day(3), in: context); stage.settle()
        click(m.point(3, 17))
        press("\u{7F}", code: 51)
        #expect(semester.plan(on: day(3)).count == 1)
        press("\r", code: 36)   // ↩ öffnet das Ausgewählte
        #expect(openWindows == 1)
        stage.window.childWindows?.first?.close()
        stage.settle(0.5)

        // Doppelklick auf freie Fläche: eine Stunde ab dort.
        let free = m.point(5, 11.1)
        for clicks in 1...2 { stage.mouse(.leftMouseDown, free, clicks: clicks); stage.mouse(.leftMouseUp, free, clicks: clicks) }
        stage.settle(0.6)
        let editor = try #require(stage.window.childWindows?.last?.firstResponder as? NSTextView)
        editor.insertText("Lesen", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        stage.settle(0.4)
        #expect(semester.plan(on: day(5)).map(\.title) == ["Lesen"] && semester.plan(on: day(5)).first?.studyTime == time(11, 0, 60))
    }

    /// Ablegen, wie es AppKit meldet.
    final class FakeDrag: NSObject, NSDraggingInfo {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("test-\(UUID().uuidString)"))
        var point: CGPoint
        weak var window: NSWindow?

        init(_ window: NSWindow, at point: CGPoint) {
            self.window = window
            self.point = point
            super.init()
            pasteboard.clearContents()
            pasteboard.setData(Data("{}".utf8), forType: NSPasteboard.PasteboardType(PlanDrag.type.identifier))
        }

        var draggingDestinationWindow: NSWindow? { window }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
        var draggingLocation: NSPoint { point }
        var draggedImageLocation: NSPoint { point }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { pasteboard }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }

    /// ⇧ und ⌘ nehmen Termine dazu, Ziehen und ⌫ gelten dann für alle.
    @Test func severalEventsMoveAndGoTogether() throws {
        func item(_ text: String, _ column: Int, _ hour: Int) throws -> PlanItem {
            try #require(semester.place(.text(text), on: day(column), at: time(hour, 0, 60), today: today, in: context))
        }
        let (a, b, c) = (try item("A", 1, 14), try item("B", 2, 15), try item("C", 3, 10))
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        stage.click(m.point(1, 14.5))
        stage.click(m.point(2, 15.5), flags: .shift)
        stage.picture("30-mehrere")
        // Zusammen zwei Tage und eine Stunde weiter, C bleibt.
        stage.drag(from: m.point(1, 14.5), to: m.point(3, 15.5), release: false)
        stage.picture("31-mehrere-ziehen")
        stage.mouse(.leftMouseUp, m.point(3, 15.5)); stage.settle(0.4)
        #expect(a.day == day(3) && a.studyTime == time(15, 0, 60) && b.day == day(4) && b.studyTime == time(16, 0, 60))
        #expect(c.day == day(3) && c.studyTime == time(10, 0, 60))
        // Am Rand hält der erste alle auf: B ist nach zwei Tagen am Sonntag, also geht auch A nur zwei weiter.
        stage.drag(from: m.point(3, 15.5), to: m.point(6, 15.5))
        #expect(a.day == day(5) && b.day == day(6))

        // ⌘ nimmt B wieder heraus und C dazu; ⌫ entfernt A und C.
        stage.click(m.point(6, 16.5), flags: .command)
        stage.click(m.point(3, 10.5), flags: .command)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber,
                                   context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)!
        stage.window.sendEvent(key); stage.settle(0.4)
        #expect(!a.isPresent && b.isPresent && !c.isPresent)
        // Ein einfacher Klick wählt wieder nur einen.
        stage.click(m.point(6, 16.5))
        stage.window.sendEvent(key); stage.settle(0.4)
        #expect(!b.isPresent)
    }

    /// Geleert ist der Tag im Raster leer, und was hineingezogen wird, bleibt dort allein.
    @Test func clearedDayIsFilledByHand() throws {
        for text in ["A", "B"] { semester.addToPlan(text: text, on: day(3), in: context) }
        semester.updateCalendarSync { $0.style = .single }
        let stage = stage()
        defer { stage.close() }
        stage.picture("50-vor-dem-leeren")
        // Der Knopf im Tageskopf, gleich neben dem Datum.
        let m = try metrics(stage)
        let headerY = try #require(stride(from: CGFloat(60), through: 110, by: 6).first { y in
            stage.click(CGPoint(x: m.left + 3 * m.width + 92, y: y))
            return semester.calendarSync.isManual(day(3))
        }, "Kein Radierer gefunden")
        _ = headerY
        stage.settle(0.4)
        stage.picture("51-geleert")
        #expect(semester.plan(on: day(3)).map(\.title) == ["A", "B"] && semester.calendarEntries(today: today).isEmpty)

        let a = semester.plan(on: day(3))[0]
        _ = PlanDrag.begin(.item(a), title: "A")
        defer { PlanDrag.current = nil }
        let start = m.point(3, 10.17)
        let point = CGPoint(x: start.x, y: stage.size.height - start.y)
        let target = try #require(find(NSView.self, in: stage.host).filter { !$0.registeredDraggedTypes.isEmpty }.last { $0.convert($0.bounds, to: nil).contains(point) })
        let info = FakeDrag(stage.window, at: point)
        _ = target.draggingEntered(info)
        _ = target.draggingUpdated(info)
        #expect(target.performDragOperation(info))
        stage.settle()
        stage.picture("52-hineingezogen")
        #expect(a.studyTime?.start.string == "10:00" && semester.calendarEntries(today: today).map(\.title) == ["A"])
    }

    @Test func weekCanStartOnSunday() throws {
        let defaults = UserDefaults(suiteName: "SemesterProgressTests")!
        defaults.set(true, forKey: AppSettings.weekStartsOnSundayKey)
        defer { defaults.removeObject(forKey: AppSettings.weekStartsOnSundayKey) }
        // Dienstag, 10.11.: Die Woche geht von Sonntag, 8.11., bis Samstag, 14.11.
        let item = try #require(semester.place(.text("Sport"), on: day(1), at: time(14, 0, 60), today: today, in: context))
        let stage = stage()
        defer { stage.close() }
        stage.picture("53-sonntag")
        let m = try metrics(stage)
        stage.drag(from: m.point(2, 14.5), to: m.point(6, 14.5))
        #expect(item.day == day(5))
        stage.drag(from: m.point(6, 14.5), to: m.point(0, 14.5))
        #expect(item.day == day(1))   // Sonntag und Montag sind vorbei
    }

    /// Vorschläge eines Tags: ⇧ wählt alles dazwischen, der Knopf nimmt alles zusammen vor.
    @Test func suggestionsArePickedTogether() throws {
        PlanFilter.shared.showAll()
        PlanFilter.shared.order = .urgency
        let suggestions = semester.planSuggestions(today: today, for: day(3))
        let candidates = suggestions.flatMap(\.candidates)
        #expect(candidates.count >= 4)
        let picker = SuggestionPicker()
        let view = VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions) { SuggestionRows(semester: semester, group: $0, day: day(3), picker: picker, visible: candidates) }
            Spacer()
            SuggestionSelectionBar(semester: semester, day: day(3), picker: picker, visible: candidates)
        }
        let stage = Stage(view.environment(\.today, today).modelContainer(container), size: CGSize(width: 700, height: 420))
        defer { stage.close() }
        // Zeilen anhand ihrer Lage: alle gleich hoch, ohne Abstand.
        let height: CGFloat = 21
        func row(_ index: Int) -> CGPoint { CGPoint(x: 300, y: height * (CGFloat(index) + 0.5)) }
        stage.click(row(0), flags: .command)
        #expect(picker.selection.count == 1 && semester.plan(on: day(3)).isEmpty)
        stage.click(row(2), flags: .shift)
        #expect(picker.selection.count == 3)
        stage.picture("32-vorschlaege")
        // Solange etwas ausgewählt ist, erweitert auch der einfache Klick.
        stage.click(row(1))
        #expect(picker.selection.count == 2 && semester.plan(on: day(3)).isEmpty)
        picker.selection.select(only: nil); stage.settle()
        stage.click(row(0))
        #expect(semester.plan(on: day(3)).count == 1)
    }

    @Test func droppingFromThePoolPlansAtThatTime() throws {
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        let video = course.sortedChannels[1].sortedNodes[3]
        _ = PlanDrag.begin(.candidate(.node(course, video)), title: "Turbo Video 4")
        defer { PlanDrag.current = nil }

        let targets = find(NSView.self, in: stage.host).filter { !$0.registeredDraggedTypes.isEmpty }
        func window(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: stage.size.height - point.y) }
        let start = m.point(4, 10.17)
        let target = try #require(targets.last { $0.convert($0.bounds, to: nil).contains(window(start)) }, "Ablageziele: \(targets.count)")
        let info = FakeDrag(stage.window, at: window(start))
        _ = target.draggingEntered(info)
        #expect(target.draggingUpdated(info) != [])
        stage.settle()
        stage.picture("6-reinziehen")
        #expect(target.prepareForDragOperation(info))
        #expect(target.performDragOperation(info))
        target.concludeDragOperation(info)
        stage.settle()
        let item = try #require(semester.plan(on: day(4)).first)
        #expect(item.node === video && item.studyTime == time(10, 0, 75))   // so lang wie für ein Video geschätzt

        // Vergangene Tage nehmen nichts an.
        _ = PlanDrag.begin(.candidate(.node(course, course.sortedChannels[1].sortedNodes[4])), title: "")
        let past = FakeDrag(stage.window, at: window(m.point(0, 10)))
        _ = target.draggingEntered(past)
        #expect(target.draggingUpdated(past) == [])
        target.draggingExited(past)
    }

    // MARK: Zoom

    /// Ereignisse vom Trackpad lassen sich nicht erzeugen, nur nachstellen.
    final class FakeInput: NSEvent {
        var kind = NSEvent.EventType.scrollWheel
        var target: NSWindow?
        var point = CGPoint.zero
        var flags: NSEvent.ModifierFlags = []
        var amount: CGFloat = 0
        var isMomentum = false
        override var type: NSEvent.EventType { kind }
        override var window: NSWindow? { target }
        override var locationInWindow: NSPoint { point }
        override var modifierFlags: NSEvent.ModifierFlags { flags }
        override var magnification: CGFloat { amount }
        override var scrollingDeltaY: CGFloat { amount }
        override var hasPreciseScrollingDeltas: Bool { true }
        override var momentumPhase: NSEvent.Phase { isMomentum ? .changed : [] }
    }

    @Test func zoomingKeepsTheTimeAndDragsInFiveMinutes() throws {
        let item = try #require(semester.place(.text("Sport"), on: day(1), at: time(14, 0, 60), today: today, in: context))
        let zoom = WeekZoom()
        // Normal hohes Fenster: Passt der ganze Tag hinein, stößt das Zoomen am Rand an.
        let stage = stage(zoom: zoom, height: 760)
        defer { stage.close() }
        zoom.scroll(toMinute: 12 * 60); stage.settle()   // 14 Uhr im oberen Drittel
        let input = try #require(find(ZoomInputView.self, in: stage.host).first)
        var m = try metrics(stage, zoom: zoom)
        let pointer = m.point(1, 14)
        func send(_ kind: NSEvent.EventType, _ amount: CGFloat, flags: NSEvent.ModifierFlags = [], momentum: Bool = false) -> Bool {
            let event = FakeInput()
            event.kind = kind; event.target = stage.window; event.amount = amount; event.flags = flags; event.isMomentum = momentum
            event.point = CGPoint(x: pointer.x, y: stage.size.height - pointer.y)
            return input.handle(event) == nil
        }

        // Normales Scrollen bleibt Scrollen.
        #expect(!send(.scrollWheel, 30) && zoom.hourHeight == GridZoom.standard)
        // Zwei Finger auseinander: in vielen kleinen Schritten, 14 Uhr bleibt unter dem Zeiger.
        while zoom.hourHeight < 150 {
            #expect(send(.magnify, 0.05))
            stage.settle(0.02)
        }
        stage.settle()
        m = try metrics(stage, zoom: zoom)
        #expect(abs(m.point(1, 14).y - pointer.y) < 2, "14 Uhr liegt \(m.point(1, 14).y - pointer.y) Punkte daneben")
        #expect(zoom.grid.step == 5)
        stage.picture("20-zoom-5min")

        // Fünf-Minuten-Raster: 14:00 → 14:20
        let grab = m.point(1, 14.4)
        stage.drag(from: grab, to: CGPoint(x: grab.x, y: grab.y + 21.0 / 60 * m.hourHeight))
        #expect(item.studyTime == time(14, 20, 60))

        // ⌘ und Scrollen, ganz nah: bleibt beim Fünf-Minuten-Raster. Das Nachrollen zoomt nicht weiter.
        while zoom.hourHeight < 280 { #expect(send(.scrollWheel, 12, flags: .command)); stage.settle(0.02) }
        let before = zoom.hourHeight
        #expect(send(.scrollWheel, 50, flags: .command, momentum: true) && zoom.hourHeight == before)
        stage.settle()
        m = try metrics(stage, zoom: zoom)
        #expect(abs(m.point(1, 14).y - pointer.y) < 3)
        let bottom = m.point(1, 15 + 20.0 / 60)
        stage.drag(from: CGPoint(x: bottom.x, y: bottom.y - 3), to: CGPoint(x: bottom.x, y: bottom.y - 3 - 13.0 / 60 * m.hourHeight))
        #expect(item.studyTime == time(14, 20, 45), "\(String(describing: item.studyTime))")
        let middle = m.point(1, 14.6)
        stage.drag(from: middle, to: CGPoint(x: middle.x, y: middle.y - 13.0 / 60 * m.hourHeight))
        #expect(item.studyTime == time(14, 5, 45))
        // Auf einen anderen Tag, ohne die Uhrzeit zu verlieren, auch wieder im groben Raster.
        zoom.reset(); stage.settle()
        m = try metrics(stage, zoom: zoom)
        stage.drag(from: m.point(1, 14.5), to: m.point(3, 14.5))
        #expect(item.day == day(3) && item.studyTime == time(14, 5, 45))

        // Doppeltippen: heran und zurück.
        #expect(send(.smartMagnify, 0) && zoom.hourHeight == 200)
        #expect(send(.smartMagnify, 0) && abs(zoom.hourHeight - GridZoom.standard) < 0.001)
    }

    @Test func dividersFollowTheZoom() throws {
        let items = try filledBlock()
        semester.studyBlock(on: day(3), today: today)?.divide(true)
        let zoom = WeekZoom()
        let stage = stage(zoom: zoom)
        defer { stage.close() }
        zoom.zoom(by: 400 / GridZoom.standard, at: 0)
        stage.settle(0.1)
        zoom.scroll(toMinute: 15 * 60 + 50)
        stage.settle()
        let m = try metrics(stage, zoom: zoom)
        stage.picture("21-zoom-nah")
        stage.drag(from: m.point(3, 16 + 40.0 / 60), to: m.point(3, 16 + 47.0 / 60))
        #expect(items.map(\.share) == [45, 35, 40])
    }

    /// Flüssig heißt: deutlich unter 1/60 s wäre schön, mehr als 1/20 s je Schritt merkt man.
    @Test func zoomingStaysFast() throws {
        for offset in 1...6 {
            for index in 0..<4 { semester.place(.text("Sache \(index)"), on: day(offset), at: time(8 + index * 3, 0, 90), today: today, in: context) }
        }
        let zoom = WeekZoom()
        let stage = stage(zoom: zoom)
        defer { stage.close() }
        let clock = ContinuousClock()
        var steps: [Duration] = []
        for index in 0..<60 {
            steps.append(clock.measure {
                zoom.zoom(by: index < 30 ? 1.07 : 1 / 1.07, at: 400)
                stage.host.layoutSubtreeIfNeeded()
                stage.window.displayIfNeeded()
                RunLoop.main.run(until: .now)
            })
        }
        let sorted = steps.sorted()
        print("ZOOM je Schritt: Mitte \(sorted[30]), langsamste \(sorted[59])")
        #expect(sorted[30] < .milliseconds(50))
    }

    // MARK: Fein eingeteilter Lernblock

    /// Donnerstag 16 bis 18 Uhr mit drei Sachen.
    func filledBlock() throws -> [PlanItem] {
        let videos = course.sortedChannels[1].sortedNodes
        semester.addToPlan(node: videos[2], on: day(3), in: context)
        semester.addToPlan(node: videos[3], on: day(3), in: context)
        semester.addToPlan(text: "Altklausur", on: day(3), in: context)
        return semester.plan(on: day(3))
    }

    @Test func blockIsCoarseUntilDivided() throws {
        let items = try filledBlock()
        let block = try #require(semester.studyBlock(on: day(3), today: today))
        #expect(!block.isDivided && semester.blockTime(of: items[1], today: today) == nil)
        block.divide(true)
        #expect(items.map(\.share) == [40, 40, 40] && semester.blockTime(of: items[1], today: today) == time(16, 40, 40))
        // Im Kalender weiter genau ein Termin von 16 bis 18 Uhr.
        let entries = semester.calendarEntries(today: today)
        #expect(entries.count == 1 && entries[0].notes.hasPrefix("○ 16:00 – 16:40  Turbo Video 3\n○ 16:40 – 17:20  Turbo Video 4"))

        // Die Einteilung zieht mit dem Block um und überlebt das Backup.
        items[0].share = 60; items[1].share = 20
        semester.moveStudyBlock(from: day(3), to: day(4), time: time(9, 0, 120), today: today, in: context)
        #expect(semester.plan(on: day(4)).map(\.share) == [60, 20, 40])
        let copy = try #require(try BackupMapper.importFile(try BackupCodec.decode(try BackupCodec.encode(BackupMapper.export([semester]))), into: context, replacing: false).first)
        #expect(copy.plan(on: day(4)).map(\.share) == [60, 20, 40])
        // Einzeln auf einen anderen Tag: Die Länge galt nur für den alten Block.
        semester.place(.item(items[0]), on: day(5), at: nil, today: today, in: context)
        #expect(items[0].share == nil)
        semester.studyBlock(on: day(4), today: today)?.divide(false)
        #expect(semester.plan(on: day(4)).allSatisfy { $0.share == nil })
    }

    @Test func dividerInTheWeekChangesOnlyTheSplit() throws {
        let items = try filledBlock()
        semester.studyBlock(on: day(3), today: today)?.divide(true)
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        stage.picture("12-fein-woche")
        // Linie zwischen der ersten und zweiten Sache (16:40) auf 17:00
        stage.drag(from: m.point(3, 16 + 40.0 / 60), to: m.point(3, 17))
        #expect(items.map(\.share) == [60, 20, 40])
        #expect(!semester.calendarSync.hasOwnTime(on: day(3)))   // Der Block selbst blieb, wo er war.
        // Mitten im Abschnitt gegriffen, zieht der ganze Block um.
        stage.drag(from: m.point(3, 16.5), to: m.point(4, 10.5))
        #expect(semester.plan(on: day(4)).map(\.share) == [60, 20, 40] && semester.calendarSync.time(on: day(4)) == time(10, 0, 120))
        stage.picture("13-fein-verschoben")
    }

    @Test func droppingOnTheBlockPutsItInside() throws {
        _ = try filledBlock()
        semester.studyBlock(on: day(3), today: today)?.divide(true)
        let stage = stage()
        defer { stage.close() }
        let m = try metrics(stage)
        let lecture = course.sortedChannels[0].sortedNodes[1]
        _ = PlanDrag.begin(.candidate(.node(course, lecture)), title: "Turbo VL 2")
        defer { PlanDrag.current = nil }
        func window(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: stage.size.height - point.y) }
        let targets = find(NSView.self, in: stage.host).filter { !$0.registeredDraggedTypes.isEmpty }

        // Erst über freier Fläche: Die Vorschau steht unter der Maus.
        let info = FakeDrag(stage.window, at: window(m.point(5, 13.2)))
        let target = try #require(targets.last { $0.convert($0.bounds, to: nil).contains(info.point) })
        _ = target.draggingEntered(info)
        _ = target.draggingUpdated(info)
        stage.settle()
        stage.picture("14-vorschau-frei")
        info.point = window(m.point(3, 16.8))
        #expect(target.draggingUpdated(info) != [])
        stage.settle()
        stage.picture("15-vorschau-block")
        #expect(target.prepareForDragOperation(info) && target.performDragOperation(info))
        target.concludeDragOperation(info)
        stage.settle()
        let titles = semester.plan(on: day(3)).map(\.title)
        #expect(titles == ["Video 3", "VL 2", "Video 4", "Altklausur"], "\(titles)")
        #expect(semester.plan(on: day(3)).allSatisfy { $0.studyTime == nil } && semester.calendarEntries(today: today).count == 1)
    }

    @Test func editorResizesAndReorders() throws {
        let items = try filledBlock()
        semester.studyBlock(on: day(3), today: today)?.divide(true)
        struct Host: View {
            let semester: Semester
            let day: Date
            let today: Date
            var body: some View {
                if let block = semester.studyBlock(on: day, today: today) { StudyBlockEditor(semester: semester, block: block).padding(16).frame(width: 430) }
            }
        }
        let stage = Stage(Host(semester: semester, day: day(3), today: today).environment(\.today, today).modelContainer(container), size: CGSize(width: 430, height: 220))
        defer { stage.close() }
        stage.picture("16-editor")
        // 120 Minuten auf 108 Punkte; der Block beginnt unter der Kopfzeile.
        let picker = try #require(find(NSSegmentedControl.self, in: stage.host).first)
        let top = stage.size.height - picker.convert(picker.bounds, to: nil).minY + 8
        func y(_ minute: CGFloat) -> CGFloat { top + minute * 0.9 }
        stage.drag(from: CGPoint(x: 240, y: y(40)), to: CGPoint(x: 240, y: y(60)))
        #expect(items.map(\.share) == [60, 20, 40], "\(items.map(\.share))")
        // Die letzte Sache nach ganz oben; sie nimmt ihre Länge mit.
        stage.drag(from: CGPoint(x: 150, y: y(95)), to: CGPoint(x: 150, y: y(10)), release: false)
        stage.picture("17-editor-sortieren")
        stage.mouse(.leftMouseUp, CGPoint(x: 150, y: y(10))); stage.settle(0.4)
        #expect(semester.plan(on: day(3)).map(\.title) == ["Altklausur", "Video 3", "Video 4"])
        #expect(semester.plan(on: day(3)).map(\.share) == [40, 60, 20])
        stage.picture("18-editor-danach")
    }

    /// Die Pfeile dürfen beim Klicken nicht wandern.
    @Test func steppersStayInPlace() throws {
        semester.addToPlan(text: "Bib", on: day(1), in: context)
        let settings = Stage(DayStudySettings(semester: semester, day: day(1)).padding(16).frame(width: 400).environment(\.today, today).modelContainer(container),
                             size: CGSize(width: 400, height: 220))
        defer { settings.close() }
        func arrows(_ stage: Stage) -> [CGRect] { find(NSStepper.self, in: stage.host).map { $0.convert($0.bounds, to: nil) } }
        settings.picture("7-tag")
        let before = arrows(settings)
        #expect(before.isEmpty)   // Uhrzeiten haben keine Pfeile
        semester.updateCatchUp { $0.setLearns(false, on: day(1)) }
        settings.settle(0.1)
        semester.updateCalendarSync { $0.setTime(time(7, 15, 600), on: day(1)) }
        settings.settle(0.1)
        #expect(arrows(settings) == before)

        let table = Stage(CatchUpView(semester: semester, selection: .constant(nil)).environment(\.today, today).modelContainer(container), size: CGSize(width: 900, height: 700))
        defer { table.close() }
        let rows = arrows(table)
        #expect(!rows.isEmpty)   // Tage zum Wiederholen, freie Tage
        semester.updateCatchUp { $0.bufferDays = 1; $0.weekdays.remove(2) }
        table.settle(0.1)
        // Nur waagerecht: Darüber darf der Text zum Ergebnis eine Zeile mehr brauchen.
        #expect(arrows(table).map(\.minX) == rows.map(\.minX))
        table.picture("8-aufholplan")
    }

    /// Seitenleiste mit der Maus breiter und schmaler ziehen, während der Kalender das Layout wechselt.
    /// Wurde die Tagesliste dabei ausgetauscht, stürzte die App ab (1.1.0).
    @Test func draggingTheSidebarKeepsTheDayListAlive() throws {
        let defaults = try #require(UserDefaults(suiteName: "SemesterProgressTests"))
        defaults.set("month", forKey: "calendarMode")
        defer { defaults.removeObject(forKey: "calendarMode") }
        let stage = Stage(ContentView().defaultAppStorage(defaults).modelContainer(container), size: CGSize(width: 980, height: 800))
        defer { stage.close() }
        func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
            (view as? View).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
        }
        let split = try #require(views(NSSplitView.self, in: stage.host).first, "keine Trennlinie")
        func divider() -> CGFloat { split.convert(CGPoint(x: split.arrangedSubviews[0].frame.maxX, y: 0), to: stage.host).x }
        func dayList() -> NSTableView? { views(NSTableView.self, in: split.arrangedSubviews[1]).first }
        // Das Hauptfenster der Test-App hört auf denselben Link und nimmt ihn manchmal zuerst.
        for _ in 0..<15 where dayList() == nil {
            PageLink.shared.page = .calendar
            stage.settle(0.4)
        }
        let list = try #require(dayList(), "keine Tagesliste")
        let start = divider()
        #expect(980 - start >= 720)
        stage.drag(from: CGPoint(x: start, y: 500), to: CGPoint(x: start + 150, y: 500))
        stage.settle(0.5)
        #expect(980 - divider() < 720, "Trennlinie steht bei \(divider())")
        #expect(dayList() === list)
        stage.picture("110-kalender-schmal")
        stage.drag(from: CGPoint(x: divider(), y: 500), to: CGPoint(x: start, y: 500))
        stage.settle(0.5)
        #expect(980 - divider() >= 720 && dayList() === list)
        stage.picture("111-kalender-breit")
        // Öfter und mit offener Maustaste über die Grenze hin und her.
        for _ in 0..<4 {
            stage.mouse(.leftMouseDown, CGPoint(x: divider(), y: 500))
            for x in [40.0, 150, 60, 0] { stage.mouse(.leftMouseDragged, CGPoint(x: start + x, y: 500)) }
            stage.mouse(.leftMouseUp, CGPoint(x: start, y: 500))
        }
        stage.settle(0.3)
        #expect(dayList() === list)
    }

    @Test func popoversRender() throws {
        guard ProcessInfo.processInfo.environment["SNAPSHOT_FOLDER"] != nil else { return }
        let video = course.sortedChannels[1].sortedNodes[2]
        let item = try #require(semester.place(.candidate(.node(course, video)), on: day(1), at: time(14, 0, 60), today: today, in: context))
        for (name, view, size) in [
            ("9-neu", AnyView(NewPlanEntry(semester: semester, day: day(3), slot: GridSlot(column: 3, start: 780, minutes: 90)) { _ in }), CGSize(width: 300, height: 340)),
            ("10-termin", AnyView(PlanItemEditor(semester: semester, item: item) {}), CGSize(width: 320, height: 190)),
            ("11-einstellungen", AnyView(CalendarSyncSheet(semester: semester)), CGSize(width: 580, height: 660)),
        ] {
            let stage = Stage(view.environment(\.today, today).modelContainer(container), size: size)
            stage.picture(name)
            stage.close()
        }
    }
}
