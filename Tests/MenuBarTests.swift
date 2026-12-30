import AppKit
import SemesterCore
import SwiftData
import SwiftUI
import Testing
@testable import SemesterProgress

/// Fenster am Menüleisten-Symbol: was darin steht, Filter und Bedienung mit echten Klicks.
@MainActor
@Suite(.serialized) struct MenuBarTests {
    static let setup = """
    {"format": "semester-progress", "version": 1, "semesters": [{
      "name": "WS 26/27", "start": "2026-10-12", "end": "2027-02-05",
      "generalTodos": [{"text": "Rückmelden"}],
      "subjects": [
        {"name": "Turbomaschinen", "short": "Turbo", "color": "#3B82F6",
         "channels": [
           {"name": "VL", "kind": "regular", "weekdays": [1]},
           {"name": "Ü", "kind": "regular", "weekdays": [2]},
           {"name": "Abgabe", "kind": "deadlines", "deadlines": ["2026-11-12", "2026-11-20"]}],
         "todos": [{"text": "Formelsammlung drucken"}]},
        {"name": "Regelungstechnik", "short": "RT", "color": "#22C55E",
         "channels": [
           {"name": "VL", "kind": "regular", "weekdays": [2]},
           {"name": "Video", "kind": "unscheduled", "count": 10}]}
      ]
    }]}
    """

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let semester: Semester
    let turbo: Course
    let control: Course
    let today = BackupCodec.day(from: "2026-11-10")!.addingTimeInterval(9 * 3600)   // Dienstag
    let filter = PlanFilter()

    init() throws {
        let schema = Schema([Semester.self, Course.self, Channel.self, Node.self, TodoItem.self, Exam.self, PlanItem.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let file = try BackupCodec.decode(Data(Self.setup.utf8))
        semester = try #require(try BackupMapper.importFile(file, into: container.mainContext, replacing: false).first)
        turbo = semester.sortedCourses[0]
        control = semester.sortedCourses[1]
        semester.addExam(title: "", date: BackupCodec.day(from: "2027-02-10")!, course: turbo, in: container.mainContext)
    }

    func channel(_ name: String, _ course: Course) throws -> Channel { try #require(course.sortedChannels.first { $0.name == name }) }

    func kinds(kept: [PersistentIdentifier: MenuBarSection.Kind] = [:], keepsBacklog: Bool = false) -> [MenuBarSection.Kind] {
        semester.menuBarSections(today: today, filter: filter, kept: kept, keepsBacklog: keepsBacklog).map(\.kind)
    }

    @Test func backlogOnlyWithoutOpenPlan() throws {
        #expect(kinds() == [.exams, .deadlines, .today, .backlog])

        let item = try #require(semester.addToPlan(text: "Bib", on: today, in: context))
        #expect(kinds() == [.exams, .deadlines, .plan, .today])
        #expect(kinds(keepsBacklog: true).contains(.backlog))

        // Alles Geplante erledigt: Der Rückstand ist wieder da.
        item.toggle()
        #expect(kinds() == [.exams, .deadlines, .today, .backlog])

        // Ein Plan für morgen zählt nicht.
        semester.addToPlan(text: "Morgen", on: today.addingTimeInterval(86_400), in: context)
        #expect(kinds().contains(.backlog))
    }

    @Test func filterKeepsOnlyChosenCourses() throws {
        semester.addToPlan(text: "Bib", on: today, in: context)
        semester.addToPlan(node: try channel("Video", control).sortedNodes[0], on: today, in: context)
        func titles(_ kind: MenuBarSection.Kind) -> [String] {
            semester.menuBarSections(today: today, filter: filter).first { $0.kind == kind }?.entries.map {
                switch $0 { case .plan(let item): item.title; case .node(_, let node): node.title; case .exam(let exam): exam.displayShortName }
            } ?? []
        }
        #expect(titles(.plan) == ["Bib", "Video 1"])

        filter.toggle(control)
        #expect(titles(.plan) == ["Video 1"] && titles(.today) == ["VL 5"])
        #expect(kinds() == [.plan, .today])   // Klausur und Fristen gehören zu Turbo

        filter.toggle(control); filter.toggle(nil)
        #expect(titles(.plan) == ["Bib"] && kinds() == [.plan])

        // Der Rückstand hängt am ganzen Plan, nicht an der Auswahl.
        filter.showAll(); filter.toggle(turbo)
        #expect(titles(.plan).isEmpty && !kinds().contains(.backlog))
    }

    @Test func checkedEntriesStayInPlace() throws {
        let deadline = try channel("Abgabe", turbo).sortedNodes[0]
        semester.addToPlan(node: deadline, on: today, in: context)
        deadline.setDone(true)
        #expect(kinds() == [.exams, .deadlines, .today, .backlog])
        let kept = semester.menuBarSections(today: today, filter: filter, kept: [deadline.persistentModelID: .deadlines])
        // Bleibt an beiden Stellen stehen, und der Rückstand kommt dazu.
        #expect(kept.map(\.kind) == [.exams, .deadlines, .plan, .today, .backlog])
        #expect(kept[1].entries.map(\.isDone) == [true, false])

        let overdue = try channel("VL", turbo).sortedNodes[1]
        overdue.setDone(true)
        let backlog = semester.menuBarSections(today: today, filter: filter, kept: [overdue.persistentModelID: .backlog]).last
        #expect(backlog?.entries.contains { $0.id == overdue.persistentModelID } == true)
        #expect(semester.menuBarSections(today: today, filter: filter).last?.entries.contains { $0.id == overdue.persistentModelID } == false)
    }

    // MARK: Bedienung

    func stage(showsActions: Bool = false) -> WeekViewTests.Stage {
        let defaults = UserDefaults(suiteName: "SemesterProgressTests")!
        defaults.removeObject(forKey: AppSettings.menuBarCollapsedKey)
        PlanFilter.menuBar.showAll()
        return WeekViewTests.Stage(MenuBarContent(fixedToday: today, alwaysShowsActions: showsActions).defaultAppStorage(defaults).modelContainer(container),
                                   size: CGSize(width: MenuBarContent.width, height: 760))
    }

    /// Klickt von oben nach unten, bis `isHit` gilt, und gibt die Höhe zurück.
    func clickDown(_ stage: WeekViewTests.Stage, x: CGFloat, from: CGFloat, until isHit: () -> Bool) -> CGFloat? {
        stride(from: from, through: 700, by: 12).first { y in
            stage.click(CGPoint(x: x, y: y))
            return isHit()
        }
    }

    @Test func clickOnTheRowChecksAndTakesBack() throws {
        for text in ["Bib", "Zusammenfassung"] { semester.addToPlan(text: text, on: today, in: context) }
        let items = semester.plan(on: today)
        let stage = stage()
        defer { stage.close(); PlanFilter.menuBar.showAll() }
        stage.picture("60-mit-plan")

        // Klick mitten auf die Zeile, weit weg vom Kreis.
        PlanFilter.menuBar.toggle(nil)
        stage.settle(0.5)
        stage.picture("61-allgemein")
        let y = try #require(clickDown(stage, x: 250, from: 118) { items[0].isDone }, "Zeile nicht gefunden")
        stage.settle(0.4)
        stage.picture("62-abgehakt")
        #expect(!items[1].isDone)
        // Sie bleibt stehen: Derselbe Klick nimmt es zurück.
        stage.click(CGPoint(x: 250, y: y))
        #expect(!items[0].isDone && !items[1].isDone)

    }

    /// Unter dem Mauszeiger erscheinen „Für heute planen“ und „In Lernstand zeigen“.
    @Test func hoverButtonsPlanTheBacklog() throws {
        let stage = stage(showsActions: true)
        defer { stage.close(); PlanFilter.menuBar.showAll() }
        let y: CGFloat = 417   // erste Zeile im Rückstand
        stage.picture("63-mauszeiger")
        stage.click(CGPoint(x: 335, y: y))
        stage.picture("67-aus-rueckstand-geplant")
        #expect(semester.plan(on: today).map(\.title) == ["VL 1"])
        #expect(semester.plan(on: today).allSatisfy { !$0.isLinkedDone })
    }

    @Test func rendersWithoutPlan() throws {
        let stage = stage()
        defer { stage.close(); PlanFilter.menuBar.showAll() }
        stage.picture("64-ohne-plan")
        PlanFilter.menuBar.toggle(control)
        stage.settle(0.5)
        stage.picture("65-nur-rt")
        PlanFilter.menuBar.toggle(control); PlanFilter.menuBar.toggle(nil)
        stage.settle(0.5)
        stage.picture("66-leer")

        // Nach dem Plan: alles erledigt, der Rückstand kommt.
        PlanFilter.menuBar.showAll()
        semester.addToPlan(text: "Bib", on: today, in: context)?.toggle()
        stage.settle(0.5)
        stage.picture("68-plan-erledigt")
    }
}
