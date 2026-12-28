import Foundation
import SemesterCore
import SwiftData
import Testing
@testable import SemesterProgress

@MainActor
@Suite struct ModelTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        let schema = Schema([Semester.self, Course.self, Channel.self, Node.self, TodoItem.self, Exam.self, PlanItem.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    static let setup = """
    {"format": "semester-progress", "version": 1, "semesters": [{
      "name": "WS 26/27", "start": "2026-10-12", "end": "2027-02-05",
      "breaks": [{"start": "2026-12-24", "end": "2027-01-06"}],
      "generalTodos": [{"text": "Anmelden"}],
      "subjects": [{
        "name": "Turbo", "ects": 5,
        "channels": [
          {"name": "VL", "kind": "regular", "weekdays": [1], "done": [1]},
          {"name": "Video", "kind": "unscheduled", "count": 5, "done": [1, 2]},
          {"name": "Abgabe", "kind": "deadlines", "deadlines": ["2026-11-20", "2026-11-06"]}
        ],
        "todos": [{"text": "FoSa drucken"}]
      }]
    }]}
    """

    func day(_ text: String) -> Date { BackupCodec.day(from: text)! }

    @discardableResult
    func importSetup() throws -> Semester {
        let file = try BackupCodec.decode(Data(Self.setup.utf8))
        return try #require(try BackupMapper.importFile(file, into: context, replacing: false).first)
    }

    @Test func importBuildsRelationshipsBothWays() throws {
        let semester = try importSetup()
        #expect(semester.isActive)
        #expect(semester.sortedGeneralTodos.map(\.text) == ["Anmelden"])

        let course = try #require(semester.sortedCourses.first)
        #expect(course.semester === semester)
        #expect(course.ects == 5)
        #expect(course.sortedTodos.map(\.text) == ["FoSa drucken"])
        #expect(course.sortedChannels.map(\.name) == ["VL", "Video", "Abgabe"])

        let lecture = course.sortedChannels[0]
        // 17 Montage vom 12.10. bis 5.2., ohne 28.12. und 4.1.
        #expect(lecture.sortedNodes.count == 15)
        #expect(lecture.sortedNodes.allSatisfy { $0.channel === lecture })
        #expect(lecture.sortedNodes.map(\.isDone).prefix(2) == [true, false])
        #expect(lecture.plannedCount == nil)

        let video = course.sortedChannels[1]
        #expect(video.sortedNodes.count == 5)
        #expect(video.plannedCount == 5)
        #expect(video.sortedNodes.allSatisfy { $0.date == nil })

        let deadlines = course.sortedChannels[2]
        #expect(deadlines.sortedNodes.compactMap(\.date) == [day("2026-11-06"), day("2026-11-20")])
    }

    @Test func summaryCountsBacklog() throws {
        let semester = try importSetup()
        let summary = semester.summary(today: day("2026-10-25"))
        // VL 2 (19.10.) offen; Videos zählen nie als Rückstand.
        #expect(summary.overdue == 1)
        #expect(summary.done == 3)
        #expect(summary.total == 15 + 5 + 2)
    }

    @Test func rebuildKeepsDoneAndTopics() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        lecture.sortedNodes[1].topic = "Euler"
        lecture.rules = [RecurrenceRule(weekdays: [1], intervalWeeks: 2)]
        lecture.rebuildNodes(in: context)

        let nodes = lecture.sortedNodes
        #expect(nodes.count == 8)
        #expect(lecture.sortedNodes.count == 8)
        #expect(nodes[0].isDone)
        #expect(nodes[1].topic == "Euler")
        #expect(nodes[1].date == day("2026-10-26"))
    }

    @Test func movedDateSurvivesRebuild() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        let node = lecture.sortedNodes[2]
        node.date = day("2026-10-29")
        node.dateOverridden = true
        semester.rebuildAllChannels(in: context)
        #expect(lecture.sortedNodes[2].date == day("2026-10-29"))
    }

    @Test func exportImportRoundTrip() throws {
        let semester = try importSetup()
        semester.sortedCourses[0].sortedChannels[0].sortedNodes[3].isCancelled = true
        let before = semester.summary(today: day("2026-11-30"))

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        try context.save()

        #expect(context.liveSemesters().count == 1)
        #expect(restored.summary(today: day("2026-11-30")) == before)
        #expect(restored.sortedCourses[0].sortedChannels[0].sortedNodes[3].isCancelled)
        #expect(restored.sortedCourses[0].sortedChannels[1].plannedCount == 5)
    }

    @Test func deletingCourseCascades() throws {
        let semester = try importSetup()
        context.delete(semester.sortedCourses[0])
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Node>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TodoItem>()) == 1)
    }

    @Test func cancelShiftsNumbersAndRestores() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        #expect(lecture.shiftOnCancel)
        let third = lecture.sortedNodes[2]
        third.topic = "Thema 3"
        #expect(third.date == day("2026-10-26"))

        lecture.cancel(third, in: context)
        #expect(lecture.visibleCancelledDates == [day("2026-10-26")])
        #expect(lecture.sortedNodes.count == 14)
        #expect(lecture.sortedNodes[2].topic == "Thema 3")
        #expect(lecture.sortedNodes[2].date == day("2026-11-02"))
        #expect(!lecture.sortedNodes[2].isCancelled)

        lecture.restore(cancelledDate: day("2026-10-26"), in: context)
        #expect(lecture.visibleCancelledDates.isEmpty)
        #expect(lecture.sortedNodes.count == 15)
        #expect(lecture.sortedNodes[2].date == day("2026-10-26"))
        #expect(lecture.sortedNodes[2].topic == "Thema 3")
    }

    @Test func cancelWithFixedCountAppendsDate() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        lecture.plannedCount = 4
        lecture.rebuildNodes(in: context)
        lecture.cancel(lecture.sortedNodes[1], in: context)
        #expect(lecture.sortedNodes.count == 4)
        #expect(lecture.sortedNodes.compactMap(\.date) == ["2026-10-12", "2026-10-26", "2026-11-02", "2026-11-09"].map(day))
    }

    /// Bug vom 3.12.: VL 7 von Hand verschoben, dann „Fällt aus“. Sie sprang auf den alten Tag zurück,
    /// und gestrichen wurde der falsche Termin.
    @Test func cancellingMovedDateCancelsTheShownDay() throws {
        let semester = try importSetup()   // VL montags ab 12.10., 15 Termine
        let vl = semester.sortedCourses[0].sortedChannels[0]
        func move(_ number: Int, to text: String) {
            let node = vl.sortedNodes[number - 1]
            node.date = day(text)
            node.dateOverridden = true
            vl.rebuildNodes(in: context)
        }
        func dates() -> [String] { vl.sortedNodes.map { $0.date.map { BackupCodec.dayString($0) } ?? "-" } }

        // 9.11. fiel aus, VL 5 bis 7 von Hand je eine Woche später eingetragen.
        move(5, to: "2026-11-16")
        move(6, to: "2026-11-23")
        move(7, to: "2026-11-30")
        #expect(Array(dates()[4...8]) == ["2026-11-16", "2026-11-23", "2026-11-30", "2026-12-07", "2026-12-14"])

        // VL 7 am 30.11. fällt aus: Der 30.11. wird gestrichen, VL 7 kommt danach, der Rest rückt nach.
        let seventh = vl.sortedNodes[6]
        vl.cancel(seventh, in: context)
        #expect(vl.cancelledDates.map { BackupCodec.dayString($0) } == ["2026-11-30"])
        #expect(Array(dates()[4...8]) == ["2026-11-16", "2026-11-23", "2026-12-07", "2026-12-14", "2026-12-21"])
        #expect(!seventh.dateOverridden)
    }

    @Test func movingLaterPushesFollowingDatesAndRedundantMovesAreCleared() throws {
        let semester = try importSetup()
        let vl = semester.sortedCourses[0].sortedChannels[0]
        // Von Hand auf genau den Tag gesetzt, den sie ohnehin hätte: zählt nicht als verschoben.
        vl.sortedNodes[8].dateOverridden = true   // VL 9 am 7.12.
        vl.rebuildNodes(in: context)
        #expect(!vl.sortedNodes[8].dateOverridden)

        // VL 5 eine Woche später: die folgenden rücken mit, statt auf demselben Tag zu landen.
        vl.sortedNodes[4].date = day("2026-11-16")
        vl.sortedNodes[4].dateOverridden = true
        vl.rebuildNodes(in: context)
        #expect(vl.sortedNodes[5].date == day("2026-11-23") && vl.sortedNodes[8].date == day("2026-12-14"))
        #expect(vl.outOfOrderNodes.isEmpty)

        // Verschobener Termin an einem anderen Wochentag fällt aus: Auch der Montag davor war ohne VL 5.
        vl.sortedNodes[4].date = day("2026-11-12")   // Donnerstag
        vl.rebuildNodes(in: context)
        vl.cancel(vl.sortedNodes[4], in: context)
        #expect(vl.cancelledDates.map { BackupCodec.dayString($0) } == ["2026-11-09"])
        #expect(vl.sortedNodes[4].date == day("2026-11-16"))
    }

    @Test func fixedCountKeepsNodesWhenDatesRunOut() throws {
        let semester = try importSetup()
        let vl = semester.sortedCourses[0].sortedChannels[0]
        vl.plannedCount = 15
        vl.sortedNodes[14].topic = "Letzte"
        vl.rebuildNodes(in: context)
        vl.cancel(vl.sortedNodes[3], in: context)   // ein Montag weniger, als Termine geplant sind
        #expect(vl.sortedNodes.count == 15)
        #expect(vl.sortedNodes[14].topic == "Letzte" && vl.sortedNodes[14].date == nil)
    }

    @Test func cancelWithoutShiftingMarksNode() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        lecture.shiftOnCancel = false
        let second = lecture.sortedNodes[1]
        lecture.cancel(second, in: context)
        #expect(second.isCancelled)
        #expect(second.date == day("2026-10-19"))
        #expect(lecture.cancelledDates.isEmpty)
        #expect(lecture.sortedNodes.count == 15)
    }

    @Test func deadlineRhythmWithMovedDeadline() throws {
        let semester = try importSetup()
        let abgabe = semester.sortedCourses[0].sortedChannels[2]
        abgabe.rules = [RecurrenceRule(weekdays: [5], intervalWeeks: 2, startDate: day("2026-10-30"),
                                       time: TimeOfDay(hour: 23, minute: 59))]
        abgabe.plannedCount = 5
        abgabe.rebuildNodes(in: context)
        #expect(abgabe.sortedNodes.compactMap(\.date) == ["2026-10-30", "2026-11-13", "2026-11-27", "2026-12-11", "2027-01-08"].map(day))
        #expect(abgabe.sortedNodes[0].dateText == "Fr 30.10. 23:59")

        let second = abgabe.sortedNodes[1]
        second.date = day("2026-11-16")
        second.dateOverridden = true
        abgabe.rebuildNodes(in: context)
        #expect(abgabe.sortedNodes[1].date == day("2026-11-16"))
        #expect(abgabe.scheduleDescription == "Fristen · Fr 23:59 (14-tägig) ab Fr 30.10.")
    }

    @Test func migratesLegacyChannels() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        let legacy = Channel(name: "TÜ", kind: .regular, sortOrder: 9)
        context.insert(legacy)
        legacy.course = course
        legacy.weekdays = [2]
        legacy.startWeek = 2
        Migration.run(in: context)

        #expect(legacy.weekdays.isEmpty)
        #expect(legacy.rules.count == 1)
        legacy.rebuildNodes(in: context)
        #expect(legacy.sortedNodes.first?.date == day("2026-10-20"))
    }

    @Test func notesSurviveRoundTrip() throws {
        let semester = try importSetup()
        semester.generalNotes = "Semesterticket verlängern"
        semester.sortedCourses[0].notes = "Klausur 12.2."
        semester.sortedCourses[0].sortedChannels[0].isCollapsed = true

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.generalNotes == "Semesterticket verlängern")
        #expect(restored.sortedCourses[0].notes == "Klausur 12.2.")
        #expect(restored.sortedCourses[0].sortedChannels[0].isCollapsed)
        #expect(restored.sortedCourses[0].sortedChannels[0].rules.first?.weekdays == [1])
    }

    func titles(_ channel: Channel) -> [String] {
        channel.chainEntries.map { entry in
            switch entry {
            case .node(let node): node.title
            case .cancelled(let date): "Ausfall " + BackupCodec.dayString(date)
            }
        }
    }

    /// Der Fall aus dem Screenshot: Abgabe 2 von Hand hinter Abgabe 3 verschoben.
    @Test func chainKeepsNumberOrderWhenMovedPastNeighbour() throws {
        let semester = try importSetup()
        let abgabe = semester.sortedCourses[0].sortedChannels[2]
        abgabe.rules = [RecurrenceRule(weekdays: [2], intervalWeeks: 2, startDate: day("2026-10-27"))]
        abgabe.plannedCount = 4
        abgabe.rebuildNodes(in: context)
        let second = abgabe.sortedNodes[1]

        #expect(abgabe.dateBounds(for: second) == day("2026-10-27")...day("2026-11-24"))
        #expect(abgabe.outOfOrderNodes.isEmpty)

        second.date = day("2026-11-29")
        second.dateOverridden = true
        #expect(titles(abgabe) == ["Abgabe 1", "Abgabe 2", "Abgabe 3", "Abgabe 4"])
        #expect(abgabe.outOfOrderNodes == [second.persistentModelID])
    }

    @Test func cancelledMarkerSitsBetweenNumbers() throws {
        let semester = try importSetup()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        lecture.cancel(lecture.sortedNodes[2], in: context)
        #expect(titles(lecture).prefix(4) == ["VL 1", "VL 2", "Ausfall 2026-10-26", "VL 3"])
    }

    /// Wie im Fenster: Änderungen eines Ereignisses bilden eine Undo-Gruppe.
    func finishEvent() {
        context.processPendingChanges()
        UndoRecorder.shared.record()
        RunLoop.main.run(until: .now + 0.02)
    }

    /// Entferntes kommt mit ⌘Z vollständig zurück: Zusatztermin mit Thema, Plan-Eintrag, einzelne Frist.
    @Test func undoBringsBackRemovedThings() throws {
        let semester = try importSetup()
        let undo = UndoManager()
        let vl = semester.sortedCourses[0].sortedChannels[0]
        let abgabe = semester.sortedCourses[0].sortedChannels[2]
        let extra = try #require(vl.addNode(on: day("2026-11-12"), topic: "Nachholtermin", in: context))
        let item = try #require(semester.addToPlan(text: "Bib", on: .now, in: context))
        try context.save()
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)

        vl.cancel(extra, in: context)
        finishEvent()
        #expect(vl.sortedNodes.count == 15)
        try context.save()   // wie das automatische Sichern der App
        undo.undo()
        finishEvent()
        #expect(vl.sortedNodes.count == 16 && vl.extraDates.count == 1)
        #expect(vl.sortedNodes.first { $0.topic == "Nachholtermin" }?.date == day("2026-11-12"))
        #expect(vl.sortedNodes.map(\.index) == Array(1...16))

        semester.removeFromPlan(item)
        finishEvent()
        #expect(semester.plan(on: .now).isEmpty)
        try context.save()
        undo.undo()
        finishEvent()
        #expect(semester.plan(on: .now).map(\.title) == ["Bib"])

        abgabe.setSingleDeadlines([(abgabe.sortedNodes[1], day("2026-11-20"))], in: context)
        finishEvent()
        #expect(abgabe.sortedNodes.count == 1)
        try context.save()
        undo.undo()
        finishEvent()
        #expect(abgabe.sortedNodes.compactMap(\.date) == ["2026-11-06", "2026-11-20"].map(day))
    }

    @Test func undoAndRedoWorkAfterAutosave() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        let vl = course.sortedChannels[0]
        let exam = semester.addExam(title: "IT3", date: day("2027-02-10"), course: nil, in: context)
        semester.addToPlan(node: vl.sortedNodes[3], on: .now, in: context)
        try context.save()
        let undo = UndoManager()
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)
        /// Ändern, sichern, widerrufen, wiederholen, widerrufen.
        func check(_ change: () -> Void, _ state: () -> [Int], _ label: String) throws {
            let before = state()
            change(); finishEvent()
            let after = state()
            #expect(before != after, "\(label): keine Änderung")
            try context.save()
            undo.undo(); finishEvent()
            #expect(state() == before, "\(label): widerrufen")
            try context.save()
            undo.redo(); finishEvent()
            #expect(state() == after, "\(label): wiederholt")
            try context.save()
            undo.undo(); finishEvent()
            #expect(state() == before, "\(label): noch einmal widerrufen")
            try context.save()
            undo.removeAllActions()
        }
        try check({ course.sortedTodos[0].remove() }, { [course.sortedTodos.count] }, "Todo löschen")
        try check({ exam.remove() }, { [semester.allExams.count] }, "Klausur löschen")
        try check({ vl.remove() }, { [course.sortedChannels.count, semester.plan(on: .now).count] }, "Kanal löschen")
        try check({ course.remove() }, { [semester.sortedCourses.count, semester.plan(on: .now).count] }, "Fach löschen")
        try check({ vl.cancel(vl.sortedNodes[3], in: self.context) }, { [vl.sortedNodes.count, vl.cancelledDates.count, semester.plan(on: .now).count] }, "Ausfall")
        try check({ vl.addNode(on: self.day("2026-11-12"), topic: "Neu", in: self.context) }, { [vl.sortedNodes.count, vl.extraDates.count] + vl.sortedNodes.map(\.index) }, "Termin anlegen")
        try check({ semester.addToPlan(text: "Bib", on: .now, in: self.context) }, { [semester.plan(on: .now).count] }, "Aufgabe anlegen")
        try check({ semester.addGeneralTodo("Neu", in: self.context) }, { [semester.sortedGeneralTodos.count] }, "Todo anlegen")
        #expect(course.sortedChannels.map(\.name) == ["VL", "Video", "Abgabe"] && vl.sortedNodes.count == 15)
    }

    @Test func undoKeepsLaterTypingAndCoversImports() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        let vl = course.sortedChannels[0]
        let exam = semester.addExam(title: "Turbo", date: day("2027-02-10"), course: course, in: context)
        try context.save()
        let undo = UndoManager()
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)

        // Abhaken, danach tippen: ⌘Z nimmt nur den Haken zurück.
        vl.sortedNodes[1].setDone(true); finishEvent()
        try context.save()
        vl.sortedNodes[1].topic = "Getippt"; finishEvent()
        undo.undo(); finishEvent()
        #expect(!vl.sortedNodes[1].isDone && vl.sortedNodes[1].doneAt == nil && vl.sortedNodes[1].topic == "Getippt")
        #expect(!undo.canUndo)

        exam.course = nil; finishEvent()
        try context.save()
        undo.undo(); finishEvent()
        #expect(exam.course === course && course.sortedExams.count == 1)

        // Ergänzung und „Alles ersetzen“ sind je ein Schritt.
        _ = PatchApplier.apply(PatchFile(channels: [ChannelPatch(course: "Turbo", channel: "VL", topics: [1: "Intro", 3: "Drei"])],
                                         exams: [ExamPatch(name: "IT3", date: "2027-02-11")]), to: semester, in: context)
        finishEvent()
        try context.save()
        #expect(semester.allExams.count == 2 && vl.sortedNodes[2].topic == "Drei")
        undo.undo(); finishEvent()
        #expect(semester.allExams.count == 1 && vl.sortedNodes[2].topic == nil && vl.sortedNodes[1].topic == "Getippt")

        let file = try BackupCodec.decode(Data(Self.setup.utf8))
        let replaced = try #require(try BackupMapper.importFile(file, into: context, replacing: true).first)
        finishEvent()
        #expect(context.liveSemesters().map(\.persistentModelID) == [replaced.persistentModelID] && replaced.isActive)
        undo.undo(); finishEvent()
        #expect(context.liveSemesters().map(\.persistentModelID) == [semester.persistentModelID] && semester.isActive)
        #expect(semester.sortedCourses.count == 1 && vl.sortedNodes.count == 15)
    }

    @Test func removedThingsArePurgedOnLaunchOnly() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        course.sortedTodos[0].remove()
        course.sortedChannels[1].remove()   // 5 Videos
        semester.addToPlan(text: "Bib", on: .now, in: context)?.remove()
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 3)
        Migration.run(in: context)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<Node>()) == 17)   // 15 VL, 2 Abgaben
        #expect(try context.fetchCount(FetchDescriptor<PlanItem>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TodoItem>()) == 1)
        #expect(semester.sortedCourses.count == 1 && course.sortedChannels.map(\.name) == ["VL", "Abgabe"])
    }

    @Test func undoRevertsToggleAndShift() throws {
        let semester = try importSetup()
        try context.save()
        let undo = UndoManager()
        let lecture = semester.sortedCourses[0].sortedChannels[0]
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)

        let second = lecture.sortedNodes[1]
        second.setDone(true)
        finishEvent()
        #expect(second.isDone)
        #expect(undo.canUndo)
        undo.undo()
        finishEvent()
        #expect(!second.isDone)

        lecture.cancel(lecture.sortedNodes[2], in: context)
        finishEvent()
        #expect(lecture.sortedNodes.count == 14)
        undo.undo()
        finishEvent()
        #expect(lecture.cancelledDates.isEmpty)
        #expect(lecture.sortedNodes.count == 15)
        #expect(lecture.sortedNodes[2].date == day("2026-10-26"))
    }

    @Test func undoRevertsDraggingAndDividing() throws {
        let semester = try importSetup()
        let today = day("2026-11-10")
        let videos = semester.sortedCourses[0].sortedChannels[1].sortedNodes
        semester.addToPlan(node: videos[2], on: today, in: context)
        semester.addToPlan(node: videos[3], on: today, in: context)
        try context.save()
        let undo = UndoManager()
        // Im Fenster bildet AppKit je Mausereignis eine Gruppe; hier jede Handlung selbst.
        undo.groupsByEvent = false
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)
        let items = semester.plan(on: today)
        func act(_ change: () -> Void) throws {
            undo.beginUndoGrouping()
            change()
            finishEvent()
            undo.endUndoGrouping()
            try context.save()   // Auch danach muss es sich widerrufen lassen.
        }
        func back() { undo.undo(); finishEvent() }

        // Auf eine Uhrzeit an einem anderen Tag gezogen.
        try act { semester.place(.item(items[0]), on: day("2026-11-12"), at: StudyTime(start: TimeOfDay(hour: 9, minute: 0), minutes: 90), today: today, in: context) }
        #expect(items[0].day == day("2026-11-12"))
        back()
        #expect(items[0].day == today && items[0].studyTime == nil && semester.plan(on: today).count == 2)

        // Fein gestellt, dann eine Linie gezogen: zwei Schritte.
        try act { semester.studyBlock(on: today, today: today)?.divide(true) }
        try act { semester.studyBlock(on: today, today: today)?.setShares([80, 40]) }
        back()
        #expect(items.map(\.share) == [60, 60])
        back()
        #expect(items.map(\.share) == [nil, nil])

        // Der ganze Block samt Uhrzeit: ein Schritt.
        try act { semester.moveStudyBlock(from: today, to: day("2026-11-13"), time: StudyTime(start: TimeOfDay(hour: 8, minute: 0), minutes: 60), today: today, in: context) }
        #expect(semester.plan(on: day("2026-11-13")).count == 2)
        back()
        #expect(semester.plan(on: today).count == 2 && semester.calendarSync.dates.isEmpty)
    }

    @Test func releaseRhythmCreatesBacklog() throws {
        let semester = try importSetup()
        let video = semester.sortedCourses[0].sortedChannels[1]   // 5 Videos, 1 und 2 erledigt
        #expect(video.releaseGraceDays == 7)
        video.releaseGraceDays = 0
        video.releasePerWeek = 2
        video.rebuildNodes(in: context)

        #expect(video.sortedNodes.compactMap(\.date) == ["2026-10-18", "2026-10-18", "2026-10-25", "2026-10-25", "2026-11-01"].map(day))
        #expect(video.scheduleDescription == "Freigabe sonntags · 2 pro Woche")
        let summary = video.summary(today: day("2026-10-26"))
        #expect(summary.overdue == 2)   // Videos 3 und 4, freigeschaltet am 25.10.
        #expect(video.summary(today: day("2026-10-25")).overdue == 0)

        video.releasePerWeek = 0
        video.rebuildNodes(in: context)
        #expect(video.sortedNodes.allSatisfy { $0.date == nil })
        #expect(video.sortedNodes.map(\.isDone) == [true, true, false, false, false])
    }

    @Test func releaseGraceAndInterval() throws {
        let semester = try importSetup()
        let video = semester.sortedCourses[0].sortedChannels[1]   // 5 Videos, 1 und 2 erledigt
        video.releasePerWeek = 1
        video.releaseIntervalWeeks = 2
        video.rebuildNodes(in: context)

        #expect(video.sortedNodes.compactMap(\.date) == ["2026-10-18", "2026-11-01", "2026-11-15", "2026-11-29", "2026-12-13"].map(day))
        #expect(video.scheduleDescription == "Freigabe sonntags · 1 alle 2 Wochen · 7 Tage Puffer")
        let third = video.sortedNodes[2]
        #expect(third.overdueStart == day("2026-11-23"))
        #expect(third.status(today: day("2026-11-22")) == .available)
        #expect(video.summary(today: day("2026-11-22")).overdue == 0)
        #expect(video.summary(today: day("2026-11-23")).overdue == 1)
        #expect(semester.entries(today: day("2026-11-22")) { _, status in status == .available }.map(\.node.title) == ["Video 3"])

        video.markDoneUntilToday(day("2026-11-22"))
        #expect(video.sortedNodes.map(\.isDone) == [true, true, true, false, false])
    }

    @Test func releaseSurvivesBackup() throws {
        let semester = try importSetup()
        let video = semester.sortedCourses[0].sortedChannels[1]
        video.releasePerWeek = 1
        video.releaseStartWeek = 3
        video.releaseIntervalWeeks = 2
        video.releaseGraceDays = 3
        video.rebuildNodes(in: context)

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        let restoredVideo = restored.sortedCourses[0].sortedChannels[1]
        #expect(restoredVideo.releasePerWeek == 1 && restoredVideo.releaseStartWeek == 3)
        #expect(restoredVideo.releaseIntervalWeeks == 2 && restoredVideo.releaseGraceDays == 3)
        #expect(restoredVideo.sortedNodes.compactMap(\.date).prefix(2).elementsEqual(["2026-11-01", "2026-11-15"].map(day)))
    }

    @Test func upcomingDeadlinesForMenuBar() throws {
        let semester = try importSetup()   // Abgaben am 6.11. und 20.11.
        let soon = semester.upcomingDeadlines(today: day("2026-11-01"), days: 7)
        #expect(soon.map(\.node.title) == ["Abgabe 1"])
        soon[0].node.setDone(true)
        #expect(semester.upcomingDeadlines(today: day("2026-11-01"), days: 7).isEmpty)

        let backlog = semester.entries(today: day("2026-10-27")) { _, status in status == .overdue }
        #expect(backlog.map(\.node.title) == ["VL 2", "VL 3"])
    }

    @Test func openDeadlinesAreRedAndOpenButNotBacklog() throws {
        let semester = try importSetup()   // Abgaben am 6.11. und 20.11.
        let course = try #require(semester.sortedCourses.first)
        let abgabe = try #require(course.sortedChannels.first { $0.name == "Abgabe" })
        let vl = try #require(course.sortedChannels.first { $0.name == "VL" })
        let today = day("2026-11-01")

        let first = abgabe.sortedNodes[0]
        #expect(first.isDeadline && !vl.sortedNodes[0].isDeadline)
        #expect(first.status(today: today) == .upcoming)
        #expect(first.status(today: today).isRed(isDeadline: first.isDeadline))
        #expect(!NodeStatus.upcoming.isRed(isDeadline: false))
        #expect(course.summary(today: today).overdue == 2)   // nur VL 2 und VL 3
        #expect(course.summary(today: today).open == 4)      // dazu Abgabe 1 und 2
        #expect(abgabe.summary(today: today).open == 2)
        #expect(semester.summary(today: today).open == 4)

        first.setDone(true)
        #expect(!first.status(today: today).isRed(isDeadline: true))
        #expect(course.summary(today: today).open == 3)
    }

    @Test func hiddenChannelsDoNotCount() throws {
        let semester = try importSetup()   // VL 2 und 3 im Rückstand, Abgaben am 6.11. und 20.11.
        let course = try #require(semester.sortedCourses.first)
        let vl = try #require(course.sortedChannels.first { $0.name == "VL" })
        let abgabe = try #require(course.sortedChannels.first { $0.name == "Abgabe" })
        let today = day("2026-11-01")

        vl.isHidden = true
        let summary = course.summary(today: today)
        #expect(summary.overdue == 0 && summary.open == 2)
        #expect(summary.total == 7 && summary.done == 2)   // 5 Videos + 2 Abgaben
        #expect(semester.summary(today: today) == summary)
        #expect(semester.entries(today: today) { _, status in status == .overdue }.isEmpty)
        #expect(course.visibleChannels.map(\.name) == ["Video", "Abgabe"])
        #expect(course.hiddenChannels.map(\.name) == ["VL"])

        abgabe.isHidden = true
        #expect(semester.upcomingDeadlines(today: today, days: 7).isEmpty)
        #expect(course.summary(today: today).open == 0)

        vl.isHidden = false
        #expect(course.summary(today: today).overdue == 2)
        vl.isHidden = true

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.sortedCourses[0].hiddenChannels.map(\.name) == ["VL", "Abgabe"])
    }

    @Test func hiddenCoursesDoNotCount() throws {
        let semester = try importSetup()   // VL 2 und 3 im Rückstand, Abgaben am 6.11. und 20.11.
        let course = try #require(semester.sortedCourses.first)
        let today = day("2026-11-01")
        let own = course.summary(today: today)

        course.isHidden = true
        #expect(semester.visibleCourses.isEmpty && semester.hiddenCourses.map(\.name) == ["Turbo"])
        #expect(semester.summary(today: today) == ProgressSummary())
        #expect(semester.entries(today: today) { _, _ in true }.isEmpty)
        #expect(semester.upcomingDeadlines(today: today, days: 7).isEmpty)
        #expect(course.summary(today: today) == own)   // die Fachseite zeigt weiter den eigenen Stand

        course.isHidden = false
        #expect(semester.summary(today: today).overdue == 2)
        course.isHidden = true

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.hiddenCourses.map(\.name) == ["Turbo"])
    }

    @Test func patchSetsReleaseAndFillsOnlyEmptyTopics() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        course.shortName = "Turbo"
        course.sortedChannels[0].sortedNodes[0].topic = "Schon da"

        let patch = PatchFile(channels: [
            ChannelPatch(course: "turbo", channel: "vl", topics: [1: "Überschreibt nicht", 2: "Euler"]),
            ChannelPatch(course: "Turbo", channel: "Video", releasePerWeek: 1, releaseStartWeek: 2, topics: [5: "Letztes Video"]),
            ChannelPatch(course: "Turbo", channel: "VL", releasePerWeek: 1),   // hat Termine: keine Freigabe
            ChannelPatch(course: "Turbo", channel: "Video", releaseIntervalWeeks: 2, releaseGraceDays: 14),
            ChannelPatch(course: "Gibt es nicht", channel: "VL", topics: [1: "x"]),
        ])
        let result = PatchApplier.apply(patch, to: semester, in: context)

        #expect(result.topics == 2)
        #expect(result.releases == 2)
        #expect(result.missing == ["Gibt es nicht · VL"])
        #expect(course.sortedChannels[0].sortedNodes[0].topic == "Schon da")
        #expect(course.sortedChannels[0].sortedNodes[1].topic == "Euler")
        #expect(course.sortedChannels[0].releasePerWeek == 0)

        let video = course.sortedChannels[1]
        #expect(video.releasePerWeek == 1 && video.releaseStartWeek == 2)
        #expect(video.releaseIntervalWeeks == 2 && video.releaseGraceDays == 14)
        #expect(video.sortedNodes.compactMap(\.date).prefix(2).elementsEqual(["2026-10-25", "2026-11-08"].map(day)))
        #expect(video.sortedNodes[4].topic == "Letztes Video")
        #expect(video.sortedNodes.map(\.isDone).prefix(2) == [true, true])
    }

    @Test func patchCancelsAndSetsCount() throws {
        let semester = try importSetup()   // VL montags ab 12.10., VL 1 erledigt
        let vl = semester.sortedCourses[0].sortedChannels[0]
        let patch = PatchFile(channels: [
            ChannelPatch(course: "Turbo", channel: "VL", cancelledDates: ["2026-10-19", "kaputt"], count: 3, topics: [2: "Zwei"]),
        ])
        let result = PatchApplier.apply(patch, to: semester, in: context)

        #expect(result.cancellations == 1 && result.counts == 1)
        #expect(vl.sortedNodes.compactMap(\.date) == ["2026-10-12", "2026-10-26", "2026-11-02"].map(day))
        #expect(vl.sortedNodes.map(\.isDone) == [true, false, false])
        #expect(vl.sortedNodes[1].topic == "Zwei")
        #expect(vl.chainEntries.count == 4)   // Ausfall am 19.10. als Markierung

        // Noch einmal importiert ändert sich nichts.
        let again = PatchApplier.apply(patch, to: semester, in: context)
        #expect(again.cancellations == 0 && again.counts == 0 && again.topics == 0)

        // Ohne Nachrücken wird der Node markiert.
        vl.shiftOnCancel = false
        let marked = PatchApplier.apply(PatchFile(channels: [ChannelPatch(course: "Turbo", channel: "VL", cancelledDates: ["2026-11-02"])]),
                                        to: semester, in: context)
        #expect(marked.cancellations == 1)
        #expect(vl.sortedNodes.map(\.isCancelled) == [false, false, true])
    }

    @Test func patchAddsExamsOnceAndBackupKeepsThem() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        course.shortName = "Tu"
        let patch = PatchFile(exams: [
            ExamPatch(course: "tu", date: "2027-03-25"),
            ExamPatch(name: "IT3", date: "2027-02-10", tentative: true, note: "Raum offen"),
            ExamPatch(course: "Gibt es nicht", date: "2027-02-01"),
            ExamPatch(name: "Kaputt", date: "10.2."),
        ])
        let result = PatchApplier.apply(patch, to: semester, in: context)
        #expect(result.exams == 2 && result.missing.count == 2)
        #expect(semester.allExams.map(\.displayName) == ["IT3", "Turbo"])
        #expect(semester.allExams[0].isTentative && semester.allExams[0].course == nil && semester.allExams[0].note == "Raum offen")
        #expect(course.sortedExams.map(\.date) == [day("2027-03-25")])
        #expect(PatchApplier.apply(patch, to: semester, in: context).exams == 0)

        #expect(semester.upcomingExams(today: day("2027-03-01")).map(\.displayName) == ["Turbo"])
        course.isHidden = true
        #expect(semester.upcomingExams(today: day("2027-03-01")).isEmpty)
        course.isHidden = false

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.allExams.map(\.displayName) == ["IT3", "Turbo"])
        #expect(restored.allExams[1].course === restored.sortedCourses[0])
        #expect(restored.allExams[0].isTentative)
    }

    @Test func patchAddsCourseOnceWithChannelsTodosAndExam() throws {
        let semester = try importSetup()   // ein Fach „Turbo“
        let json = """
        {"format": "semester-progress-patch", "version": 1, "courses": [
          {"name": "Versuch", "shortName": "WiVe", "notes": "## Hinweis",
           "channels": [
             {"name": "FDM", "kind": "unscheduled", "count": 3, "nodes": [{"index": 1, "topic": "Einführung"}, {"index": 2}, {"index": 3}]},
             {"name": "Abgabe", "kind": "deadlines", "deadlines": ["2026-12-01"]}
           ],
           "todos": [{"text": "FDMP"}]},
          {"name": "TURBO", "channels": [{"name": "Doppelt", "kind": "unscheduled", "count": 1}]}
        ],
        "channels": [{"course": "WiVe", "channel": "FDM", "topics": {"2": "Planung"}}],
        "exams": [{"course": "Versuch", "date": "2027-02-01"}]}
        """
        guard case .patch(let patch) = try BackupCodec.decodeAny(Data(json.utf8)) else {
            Issue.record("Ergänzung nicht erkannt")
            return
        }
        let result = PatchApplier.apply(patch, to: semester, in: context)
        #expect(result.courses == 1 && result.topics == 1 && result.exams == 1 && result.missing.isEmpty)
        #expect(result.summary.hasPrefix("Übernommen: 1 neues Fach, 1 Thema"))

        #expect(semester.sortedCourses.map(\.name) == ["Turbo", "Versuch"])
        let first = semester.sortedCourses[0]
        let course = semester.sortedCourses[1]
        #expect(first.sortedChannels.map(\.name) == ["VL", "Video", "Abgabe"])   // vorhandenes Fach unverändert
        #expect(course.shortName == "WiVe" && course.notes == "## Hinweis" && course.sortedTodos.map(\.text) == ["FDMP"])
        #expect(course.sortOrder > first.sortOrder)
        #expect(course.colorHex.uppercased() != first.colorHex.uppercased())
        #expect(course.sortedChannels.map(\.name) == ["FDM", "Abgabe"])
        let fdm = course.sortedChannels[0]
        #expect(fdm.sortedNodes.map(\.trimmedTopic) == ["Einführung", "Planung", nil])
        #expect(fdm.sortedNodes.allSatisfy { $0.date == nil && $0.status(today: day("2027-01-15")) == .unscheduled })
        #expect(course.sortedChannels[1].sortedNodes.compactMap(\.date) == [day("2026-12-01")])
        #expect(course.sortedExams.map(\.date) == [day("2027-02-01")])

        // Ohne Termin: zählt zum Fortschritt, aber nie zum Rückstand.
        let summary = fdm.summary(today: day("2027-01-15"))
        #expect(summary.total == 3 && summary.done == 0 && summary.overdue == 0 && summary.open == 0)

        // Zweimal importieren legt nichts doppelt an.
        let again = PatchApplier.apply(patch, to: semester, in: context)
        #expect(again.courses == 0 && again.exams == 0)
        #expect(semester.sortedCourses.count == 2)
    }

    // MARK: Tagesplan

    @Test func planKeepsOrderAndCountsOnlyItsOwnDay() throws {
        let semester = try importSetup()   // Turbo: VL, Video (1, 2 erledigt), Abgabe
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let video3 = semester.sortedCourses[0].sortedChannels[1].sortedNodes[2]
        let todo = semester.sortedGeneralTodos[0]   // „Anmelden“

        let nodeItem = try #require(semester.addToPlan(node: video3, on: today, in: context))
        let todoItem = try #require(semester.addToPlan(todo: todo, on: today, in: context))
        let textItem = try #require(semester.addToPlan(text: "  Bib  ", on: today, in: context))
        #expect(semester.addToPlan(node: video3, on: today, in: context) === nodeItem)   // nicht doppelt
        #expect(semester.addToPlan(text: "   ", on: today, in: context) == nil)
        #expect(semester.plan(on: today).map(\.title) == ["Video 3", "Anmelden", "Bib"])
        #expect(textItem.text == "Bib" && nodeItem.course === semester.sortedCourses[0] && todoItem.course == nil)

        semester.movePlan(on: today, fromOffsets: [2], toOffset: 0)
        #expect(semester.plan(on: today).map(\.title) == ["Bib", "Video 3", "Anmelden"])
        semester.movePlanItem(todoItem, by: nil)
        #expect(semester.plan(on: today).map(\.title) == ["Anmelden", "Bib", "Video 3"])
        semester.movePlanItem(todoItem, by: 1)
        #expect(semester.plan(on: today).map(\.title) == ["Bib", "Anmelden", "Video 3"])
        semester.movePlanItem(nodeItem, by: 5)   // bleibt unten
        #expect(semester.plan(on: today).map(\.title) == ["Bib", "Anmelden", "Video 3"])

        let checkedBefore = semester.checkedOffCount(on: today)
        #expect(semester.planProgress(on: today) == DayPlanProgress(done: 0, total: 3))
        nodeItem.toggle()
        textItem.toggle()
        #expect(video3.isDone && nodeItem.isCompleted && textItem.isCompleted)
        #expect(semester.planProgress(on: today) == DayPlanProgress(done: 2, total: 3))
        #expect(semester.checkedOffCount(on: today) == checkedBefore + 2)
        nodeItem.toggle()
        #expect(!video3.isDone && semester.planProgress(on: today).done == 1)

        // Morgen: Offenes von heute liegt herum, Erledigtes nicht.
        #expect(semester.plan(on: tomorrow).isEmpty)
        #expect(semester.leftoverPlanItems(today: tomorrow).map(\.title) == ["Anmelden", "Video 3"])
        semester.carryOver(nodeItem, to: tomorrow, in: context)
        #expect(semester.plan(on: tomorrow).map(\.title) == ["Video 3"])
        #expect(semester.leftoverPlanItems(today: tomorrow).map(\.title) == ["Anmelden"])
        semester.dismissLeftover(todoItem, today: tomorrow)
        #expect(semester.leftoverPlanItems(today: tomorrow).isEmpty)

        // Erst morgen abgehakt: zählt für morgen, heute bleibt es unerledigt.
        video3.setDone(true)
        video3.doneAt = calendar.date(byAdding: .hour, value: 10, to: tomorrow)
        #expect(!nodeItem.isCompleted)
        #expect(semester.plan(on: tomorrow)[0].isCompleted)
        let history = semester.planHistory(days: 2, today: tomorrow)
        #expect(history.map(\.plan) == [DayPlanProgress(done: 1, total: 3), DayPlanProgress(done: 1, total: 1)])
        #expect(history.map(\.day) == [today, tomorrow])

        // Ein Todo verschwindet mit seinen Plan-Einträgen.
        context.delete(todo)
        try context.save()
        #expect(semester.plan(on: today).map(\.title) == ["Bib", "Video 3"])
        semester.removeFromPlan(textItem)
        #expect(semester.plan(on: today).map(\.title) == ["Video 3"])
        #expect(semester.plan(on: today)[0].sortOrder == 0)
    }

    @Test func planSuggestionsSkipPlannedAndDone() throws {
        let semester = try importSetup()
        let today = day("2026-11-10")   // Dienstag
        let course = semester.sortedCourses[0]
        let groups = semester.planSuggestions(today: today)
        #expect(groups.map(\.title) == ["Fristen", "Rückstand", "Als Nächstes (ohne Termin)", "Todos"])
        func titles(_ group: PlanSuggestionGroup?) -> [String] {
            (group?.candidates ?? []).map {
                switch $0 {
                case .node(_, let node): node.title
                case .todo(let todo): todo.text
                }
            }
        }
        #expect(titles(groups[0]) == ["Abgabe 1", "Abgabe 2"])
        #expect(titles(groups[1]) == ["VL 2", "VL 3", "VL 4", "VL 5"])
        #expect(titles(groups[2]) == ["Video 3"])
        #expect(titles(groups[3]) == ["FoSa drucken", "Anmelden"])

        semester.add(groups[0].candidates[0], on: today, in: context)
        semester.add(groups[2].candidates[0], on: today, in: context)
        course.sortedTodos[0].setDone(true)
        let after = semester.planSuggestions(today: today)
        #expect(titles(after.first { $0.title == "Fristen" }) == ["Abgabe 2"])
        #expect(after.first { $0.title == "Als Nächstes (ohne Termin)" } == nil)
        #expect(titles(after.first { $0.title == "Todos" }) == ["Anmelden"])
        #expect(semester.plan(on: today).map(\.title) == ["Abgabe 1", "Video 3"])
        #expect(semester.plan(on: today)[0].hint(today: today)?.text == "Frist vor 4 Tagen")
        #expect(semester.plan(on: today)[0].hint(today: today)?.isUrgent == true)
    }

    @Test func planAndCompletionDaysSurviveBackup() throws {
        let semester = try importSetup()
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let course = semester.sortedCourses[0]
        let video3 = course.sortedChannels[1].sortedNodes[2]
        let fosa = course.sortedTodos[0]

        let old = try #require(semester.addToPlan(node: video3, on: yesterday, in: context))
        semester.addToPlan(text: "Mensa", on: yesterday, in: context)?.isDone = true
        semester.carryOver(old, to: today, in: context)
        semester.addToPlan(todo: fosa, on: today, in: context)
        semester.addToPlan(todo: semester.sortedGeneralTodos[0], on: today, in: context)
        semester.addToPlan(text: "Bib", on: today, in: context)
        semester.movePlan(on: today, fromOffsets: [3], toOffset: 0)
        video3.setDone(true)
        fosa.setDone(true)

        let before = (semester.planHistory(days: 2, today: today), semester.plan(on: today).map(\.title))
        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.plan(on: today).map(\.title) == before.1)
        #expect(restored.plan(on: today).map(\.title) == ["Bib", "Video 3", "FoSa drucken", "Anmelden"])
        #expect(restored.planHistory(days: 2, today: today) == before.0)
        #expect(restored.plan(on: yesterday).map(\.isClosed) == [true, false])
        #expect(restored.plan(on: today)[1].node === restored.sortedCourses[0].sortedChannels[1].sortedNodes[2])
        #expect(restored.plan(on: today)[3].todo === restored.sortedGeneralTodos[0])
        #expect(restored.leftoverPlanItems(today: today).isEmpty)
    }

    // MARK: Aufholplan

    /// Turbo: VL montags (1 erledigt, 14 offen), Video (3 offen), Abgaben 6.11. und 20.11., Klausur am 15.2.
    func catchUpSemester() throws -> (Semester, Course) {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        semester.addExam(title: "Turbo", date: day("2027-02-15"), course: course, in: context)
        return (semester, course)
    }

    @Test func catchUpSpreadsEverythingBeforeTheExam() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        var settings = CatchUpSettings()
        settings.perDay = 1
        settings.freeDays = [DayRange(start: day("2026-12-24"), end: day("2026-12-26"))]
        let preview = semester.catchUpPreview(today: today, settings: settings)
        #expect(preview.openCount == 19 && preview.unplacedCount == 0 && preview.lateCount == 0 && preview.neededPerDay == 1)
        #expect(preview.courses.count == 1 && preview.courses[0].due == day("2027-02-07"))
        let days = preview.assignments.map(\.day)
        #expect(days == days.sorted() && Set(days).count == 19)   // höchstens eins am Tag
        #expect(days.allSatisfy { settings.isWorkday($0) && $0 >= today && $0 <= day("2027-02-07") })
        // Keine VL vor ihrem Termin, die Abgabe vom 20.11. mit Vorlauf.
        #expect(preview.assignments.allSatisfy { $0.node.isDeadline || ($0.node.date ?? today) <= $0.day })
        #expect(preview.assignments.first { $0.node === course.sortedChannels[2].sortedNodes[1] }?.day == day("2026-11-18"))
        #expect(preview.assignments.first?.node === course.sortedChannels[2].sortedNodes[0])   // am 6.11. abgelaufen: zuerst
        let lectures = preview.assignments.filter { $0.node.channel?.name == "VL" }.map(\.node.index)
        #expect(lectures == lectures.sorted())

        // Zwei Wochen vor der Klausur reicht eins am Tag nicht mehr, die App nennt das nötige Pensum.
        let late = semester.catchUpPreview(today: day("2027-02-01"), settings: settings)
        #expect(late.unplacedCount > 0 && (late.neededPerDay ?? 0) > 1)
        settings.perDay = late.neededPerDay!
        let enough = semester.catchUpPreview(today: day("2027-02-01"), settings: settings)
        #expect(enough.unplacedCount == 0 && enough.lateCount == 0)
        // Klausur vorbei: nichts mehr zu holen.
        #expect(semester.catchUpPreview(today: day("2027-02-15"), settings: settings).courses.isEmpty)
    }

    @Test func catchUpEntersMovesAndLeavesTheCalendar() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let tomorrow = day("2026-11-11")
        let video3 = course.sortedChannels[1].sortedNodes[2]
        semester.addToPlan(text: "Bib", on: today, in: context)
        semester.addToPlan(node: video3, on: day("2026-11-12"), in: context)
        semester.catchUp.perDay = 2
        semester.applyCatchUp(semester.catchUpPreview(today: today, settings: semester.catchUp), today: today, in: context)

        #expect(semester.catchUp.isActive)
        #expect(semester.plan(on: today).count == 2 && semester.plan(on: today)[0].title == "Bib")   // selbst Geplantes zuerst und mitgezählt
        #expect(semester.plan(on: day("2026-11-12")).filter { $0.node === video3 }.count == 1 && !semester.plan(on: day("2026-11-12"))[0].isAuto)
        #expect(semester.allPlanItems.filter(\.isAuto).count == 18)
        #expect(!semester.differs(from: semester.catchUpPreview(today: today, settings: semester.catchUp)))

        // Nächster Tag, das Verteilte von gestern nicht geschafft: neu verteilt, nicht „liegen geblieben“.
        let missed = try #require(semester.plan(on: today).last)
        #expect(semester.refreshCatchUp(today: tomorrow, in: context))
        #expect(!semester.refreshCatchUp(today: tomorrow, in: context))   // nur einmal am Tag
        #expect(missed.isClosed && missed.day == today)
        #expect(semester.leftoverPlanItems(today: tomorrow).map(\.title) == ["Bib"])
        #expect(semester.planItem(for: try #require(missed.node), on: tomorrow)?.isAuto == true)
        let open = semester.allPlanItems.filter { $0.day >= tomorrow && $0.node != nil }.compactMap { $0.node?.persistentModelID }
        #expect(open.count == 19 && Set(open).count == 19)   // jede Sache genau einmal

        // Selbst auf einen Tag gelegt: Der automatische Eintrag weicht.
        let node = try #require(semester.allPlanItems.first { $0.isAuto && $0.day > tomorrow }?.node)
        semester.addToPlan(node: node, on: tomorrow, in: context)
        #expect(semester.allPlanItems.filter { $0.node === node && $0.day >= tomorrow }.map(\.day) == [tomorrow])

        // Auch selbst Geplantes, das liegen bleibt, wandert in die Verteilung, statt doppelt aufzutauchen.
        let later = day("2026-11-13")
        #expect(semester.refreshCatchUp(today: later, in: context))
        #expect(semester.leftoverPlanItems(today: later).map(\.title) == ["Bib"])
        #expect(semester.allPlanItems.filter { $0.node === video3 && $0.day >= later }.map(\.isAuto) == [true])
        semester.removeCatchUp(today: later)
        #expect(!semester.catchUp.isActive && semester.allPlanItems.filter { $0.isAuto && $0.day >= later }.isEmpty)
        #expect(semester.planItem(for: node, on: tomorrow) != nil && semester.plan(on: today).count == 2)
    }

    @Test func removingTheCatchUpKeepsWhatWasPlannedByHand() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let tomorrow = day("2026-11-11")
        let node = course.sortedChannels[1].sortedNodes[2]
        semester.applyCatchUp(semester.catchUpPreview(today: today, settings: semester.catchUp), today: today, in: context)
        semester.addToPlan(node: node, on: tomorrow, in: context)
        semester.addToPlan(text: "Bib", on: today, in: context)
        semester.removeCatchUp(today: tomorrow)
        #expect(!semester.catchUp.isActive && semester.allPlanItems.filter { $0.isAuto && $0.day >= tomorrow }.isEmpty)
        #expect(semester.planItem(for: node, on: tomorrow) != nil && semester.plan(on: today).contains { $0.title == "Bib" })
    }

    @Test func calendarFollowsThePlan() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let tomorrow = day("2026-11-11")
        let videos = course.sortedChannels[1].sortedNodes
        semester.addToPlan(node: videos[2], on: today, in: context)
        semester.addToPlan(text: "Bib", on: today, in: context)
        semester.addToPlan(node: videos[3], on: tomorrow, in: context)
        semester.addToPlan(text: "Gestern", on: day("2026-11-09"), in: context)

        func keys() -> [String] { semester.calendarEntries(today: today).map(\.key) }
        #expect(keys() == ["lernen/2026-11-10", "lernen/2026-11-11"])   // Vergangenes bleibt außen vor
        #expect(semester.calendarEntries(today: today)[0].title == "Lernen: Turbo, Bib")

        // Heute Erledigtes bleibt mit Haken stehen, vorab Erledigtes räumt den späteren Tag.
        videos[2].setDone(true)
        videos[3].setDone(true)
        let entries = semester.calendarEntries(today: today)
        #expect(entries.count == 1 && entries[0].notes.hasPrefix("✓ Turbo Video 3") && entries[0].notes.contains("○ Bib"))

        // Umgebauter Plan: Der Termin zieht um bzw. verschwindet.
        let bib = try #require(semester.plan(on: today).last)
        bib.day = day("2026-11-12")
        #expect(keys() == ["lernen/2026-11-10", "lernen/2026-11-12"])
        bib.remove()
        #expect(keys() == ["lernen/2026-11-10"])

        // Klausuren und Fristen nur auf Wunsch, ausgeblendete Fächer nie.
        semester.updateCalendarSync { $0.includesExams = true; $0.includesDeadlines = true }
        #expect(semester.calendarEntries(today: today).map(\.title).suffix(2) == ["Klausur: Turbo", "Frist: Turbo Abgabe 2"])
        course.isHidden = true
        #expect(semester.calendarEntries(today: today).filter { $0.key.hasPrefix("termin/") }.isEmpty)
    }

    @Test func linksFromTheCalendarFindTheirDay() throws {
        let semester = try importSetup()
        let today = day("2026-11-10")
        let item = try #require(semester.place(.text("Übung"), on: day("2026-11-12"), at: StudyTime(start: TimeOfDay(hour: 9, minute: 0), minutes: 60), today: today, in: context))
        semester.addToPlan(text: "Bib", on: day("2026-11-13"), in: context)
        semester.updateCalendarSync { $0.includesDeadlines = true }
        // Jede Adresse, die im Kalender landet, führt zu ihrem Tag zurück.
        let entries = semester.calendarEntries(today: today)
        #expect(entries.count == 3)
        for entry in entries {
            let url = try #require(CalendarSync.url(for: entry.key))
            #expect(semester.day(for: url) == Calendar.semester.startOfDay(for: entry.start), "\(url)")
        }
        // Gleichzeitig angelegt: trotzdem zwei Termine, die sich beide ihrer Sache zuordnen lassen.
        let twin = try #require(semester.place(.text("Zwilling"), on: day("2026-11-14"), at: StudyTime(start: TimeOfDay(hour: 9, minute: 0), minutes: 60), today: today, in: context))
        #expect(twin.calendarKey != item.calendarKey)
        twin.createdAt = item.createdAt
        let timed = semester.timedItems(today: today)
        let keys = semester.calendarEntries(today: today).map(\.key).filter { $0.hasPrefix("sache/") }
        #expect(keys.count == 2 && Set(keys) == Set(timed.keys) && timed[keys[0]] === item && timed[keys[1]] === twin)
        twin.remove()

        let url = try #require(CalendarSync.url(for: "sache/\(item.calendarKey)"))
        item.remove()
        #expect(semester.day(for: url) == nil)
        for other in ["https://example.com/lernen/2026-11-12", "semesterprogress://", "semesterprogress://lernen", "semesterprogress://quatsch/1"] {
            #expect(semester.day(for: URL(string: other)!) == nil, "\(other)")
        }
    }

    @Test func placingMovesInsteadOfDoubling() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let video = course.sortedChannels[1].sortedNodes[2]
        let nine = StudyTime(start: TimeOfDay(hour: 9, minute: 0), minutes: 45)
        semester.applyCatchUp(semester.catchUpPreview(today: today, settings: semester.catchUp), today: today, in: context)
        let planned = semester.allPlanItems.filter { $0.node === video }
        #expect(planned.count == 1 && planned[0].isAuto)

        // Aus der Leiste auf eine Uhrzeit: Der automatische Eintrag zieht um und gehört jetzt dir.
        let item = try #require(semester.place(.candidate(.node(course, video)), on: day("2026-11-13"), at: nine, today: today, in: context))
        #expect(item === planned[0] && !item.isAuto && item.day == day("2026-11-13") && item.studyTime == nine)
        let entry = try #require(semester.calendarEntries(today: today).first { $0.key == "sache/\(item.calendarKey)" })
        #expect(entry.title == "Turbo Video 3" && Calendar.semester.component(.hour, from: entry.start) == 9)
        #expect(!semester.calendarEntries(today: today).contains { $0.key == "lernen/2026-11-13" && $0.notes.contains("Video 3") })

        // Bleibt beim Neuverteilen liegen, überlebt Backup, und ⌘Z kennt die Uhrzeit.
        #expect(semester.refreshCatchUp(today: day("2026-11-11"), in: context))
        #expect(item.day == day("2026-11-13") && semester.allPlanItems.filter { $0.node === video && !$0.isClosed }.count == 1)
        let copy = try #require(try BackupMapper.importFile(try BackupCodec.decode(try BackupCodec.encode(BackupMapper.export([semester]))), into: context, replacing: true).first)
        #expect(copy.plan(on: day("2026-11-13")).compactMap(\.studyTime) == [nine])
        #expect(PlanItem.undoFields.contains { $0.get(item) == AnyHashable(Optional(540)) })
    }

    @Test func movingTheStudyBlockTakesItsContentAlong() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let videos = course.sortedChannels[1].sortedNodes
        semester.addToPlan(node: videos[2], on: today, in: context)
        semester.addToPlan(node: videos[3], on: today, in: context)
        semester.place(.text("Sport"), on: today, at: StudyTime(start: TimeOfDay(hour: 8, minute: 0), minutes: 60), today: today, in: context)
        videos[2].setDone(true)
        semester.moveStudyBlock(from: today, to: day("2026-11-12"), time: StudyTime(start: TimeOfDay(hour: 19, minute: 0), minutes: 90), today: today, in: context)
        // Erledigtes und was eine eigene Uhrzeit hat, bleibt heute.
        #expect(semester.plan(on: today).map(\.title) == ["Video 3", "Sport"])
        #expect(semester.plan(on: day("2026-11-12")).map(\.title) == ["Video 4"])
        #expect(semester.calendarSync.time(on: day("2026-11-12")).start.string == "19:00" && !semester.calendarSync.hasOwnTime(on: today))
    }

    @Test func amountsPerDayShapeTheCatchUp() throws {
        let (semester, _) = try catchUpSemester()
        let today = day("2026-11-10")   // Dienstag
        semester.updateCatchUp {
            $0.perDay = 1
            $0.setAmount(3, weekday: 6)
            $0.setAmount(0, on: day("2026-11-11"))
            $0.setAmount(2, on: day("2026-11-15"))   // Sonntag, sonst frei
        }
        let preview = semester.catchUpPreview(today: today, settings: semester.catchUp)
        let perDay = Dictionary(grouping: preview.assignments, by: \.day).mapValues(\.count)
        #expect(perDay[day("2026-11-11")] == nil && perDay[day("2026-11-15")] == 2)
        #expect(perDay.allSatisfy { $0.value <= semester.catchUp.amount(on: $0.key) })
        #expect(perDay[day("2026-11-14")] ?? 0 > 1)
        #expect(preview.unplacedCount == 0)
    }

    @Test func calendarSettingsSurviveBackupAndUndo() throws {
        let semester = try importSetup()
        semester.updateCalendarSync {
            $0.isEnabled = true
            $0.style = .single
            $0.setTime(StudyTime(start: TimeOfDay(hour: 8, minute: 30), minutes: 45), on: day("2026-11-10"))
        }
        semester.updateCatchUp { $0.setAmount(5, on: day("2026-11-10")) }
        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let copy = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(copy.calendarSync == semester.calendarSync && copy.catchUp.amount(on: day("2026-11-10")) == 5)
        #expect(Semester.undoFields.contains { $0.get(copy) == AnyHashable(copy.calendarSyncData) })
        // Der Schlüssel eines Termins übersteht den Weg durch die Adresse.
        #expect(CalendarSync.url(for: "termin/2026-11-20/FristÜbung2")?.absoluteString.hasPrefix("semesterprogress://termin/") == true)
    }

    @Test func skippedNodesCountNowhereAndComeBack() throws {
        let (semester, course) = try catchUpSemester()
        let today = day("2026-11-10")
        let second = course.sortedChannels[0].sortedNodes[1]
        let before = semester.summary(today: today)
        semester.addToPlan(node: second, on: .now, in: context)
        second.skip()
        let after = semester.summary(today: today)
        #expect(after.total == before.total - 1 && after.overdue == before.overdue - 1)
        #expect(second.status(today: today) == .skipped && semester.plan(on: .now).isEmpty)
        #expect(!semester.catchUpPreview(today: today, settings: semester.catchUp).assignments.contains { $0.node === second })
        #expect(course.skippedNodes == [second])
        course.sortedChannels[0].rebuildNodes(in: context)
        #expect(second.isSkipped)
        second.setDone(true)
        #expect(!second.isSkipped)
    }

    @Test func autoBackupRunsDailyKeepsFourteenAndRestores() throws {
        let (semester, course) = try catchUpSemester()
        let folder = URL.temporaryDirectory.appending(path: "backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backup = AutoBackup(folder: folder)
        course.sortedChannels[0].sortedNodes[1].setDone(true)
        course.sortedChannels[0].sortedNodes[2].skip()
        semester.catchUp.perDay = 4
        let doneAt = try #require(course.sortedChannels[0].sortedNodes[1].doneAt)

        #expect(backup.runIfNeeded(context, today: day("2026-12-01")))
        #expect(!backup.runIfNeeded(context, today: day("2026-12-01")))
        try Data("fremd".utf8).write(to: folder.appending(path: "Notizen.json"))
        for offset in 1...15 {
            #expect(backup.runIfNeeded(context, today: Calendar.semester.date(byAdding: .day, value: offset, to: day("2026-12-01"))!))
        }
        #expect(backup.files.count == 14 && backup.files.first?.day == day("2026-12-16") && backup.files.last?.day == day("2026-12-03"))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Notizen.json").path))

        course.remove()
        try backup.restore(backup.files[0], into: context)
        let restored = try #require(context.liveSemesters().first)
        #expect(context.liveSemesters().count == 1 && restored.catchUp.perDay == 4)
        // Der Stand direkt davor liegt daneben und zählt nicht zu den 14.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.filter { $0.hasPrefix("Vor dem Wiederherstellen") }.count == 1 && backup.files.count == 14)
        let vl = restored.sortedCourses[0].sortedChannels[0]
        #expect(vl.sortedNodes.count == 15 && vl.sortedNodes[2].isSkipped && vl.sortedNodes[1].isDone)
        #expect(abs(try #require(vl.sortedNodes[1].doneAt).timeIntervalSince(doneAt)) < 60)   // auch die Uhrzeit
        #expect(restored.sortedCourses[0].sortedExams.count == 1)

        for semester in context.liveSemesters() { semester.remove() }
        #expect(!backup.runIfNeeded(context, today: day("2026-12-20")))   // nichts da: keine leere Sicherung
        #expect(backup.files.count == 14)
    }

    // MARK: Kalender, Verlauf, Fokus

    @Test func setupCompletionsDoNotCountAndDayStatsAddUp() throws {
        let semester = try importSetup()   // Turbo: VL Mo (1 erledigt), Video (1, 2 erledigt), Abgabe 6.11./20.11.
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let course = semester.sortedCourses[0]
        let lectures = course.sortedChannels[0].sortedNodes
        let videos = course.sortedChannels[1].sortedNodes

        // Häkchen aus der Setup-Datei haben keinen Tag.
        #expect(lectures[0].isDone && lectures[0].doneAt == nil && videos[1].doneAt == nil)
        #expect(semester.checkedOffCount(on: today) == 0)

        videos[2].setDone(true)
        course.sortedTodos[0].setDone(true)
        lectures[1].setDone(true)
        lectures[1].doneAt = calendar.date(byAdding: .hour, value: 12, to: yesterday)
        semester.addToPlan(text: "Bib", on: today, in: context)?.isDone = true
        semester.addToPlan(node: videos[3], on: tomorrow, in: context)
        semester.addToPlan(text: "Mensa", on: tomorrow, in: context)

        let stats = semester.dayStats(from: yesterday, to: tomorrow)
        #expect(stats[today]?.checkedOff == 3 && semester.checkedOffCount(on: today) == 3)
        #expect(stats[yesterday]?.checkedOff == 1 && semester.checkedOffCount(on: yesterday) == 1)
        #expect(stats[today]?.plan == semester.planProgress(on: today))
        #expect(stats[tomorrow]?.plan == DayPlanProgress(done: 0, total: 2))
        #expect(semester.checkOffStreak(today: today) == 2)
        #expect(semester.checkOffStreak(today: tomorrow) == 2)   // morgen noch nichts: zählt bis heute

        let november = semester.dayStats(from: day("2026-11-01"), to: day("2026-11-30"))
        #expect(november[day("2026-11-06")]?.deadlines == 1 && november[day("2026-11-06")]?.openDeadlines == 1)
        #expect(november[day("2026-11-09")]?.appointments == 1)
        semester.addExam(title: "Turbo", date: day("2026-11-20"), course: course, in: context)
        #expect(semester.dayStats(from: day("2026-11-20"), to: day("2026-11-20"))[day("2026-11-20")]?.exams == 1)
        #expect(semester.exams(on: day("2026-11-20")).count == 1)

        #expect(semester.completedItems(on: today).count == 3)
        #expect(semester.completedItems(on: yesterday).map(\.id) == [lectures[1].persistentModelID])
    }

    @Test func appointmentsFocusAndPlanningAhead() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        let monday = day("2026-11-09")
        let friday = day("2026-11-20")   // Abgabe 2
        let video3 = course.sortedChannels[1].sortedNodes[2]
        let lecture5 = course.sortedChannels[0].sortedNodes[4]
        #expect(semester.appointments(on: monday).map(\.node.title) == ["VL 5"])
        #expect(semester.appointments(on: friday).map(\.node.title) == ["Abgabe 2"])

        // Fokus: erst das Vorgenommene in eigener Reihenfolge, dann die übrigen Termine des Tags.
        semester.addToPlan(node: video3, on: monday, in: context)
        semester.addToPlan(text: "Bib", on: monday, in: context)
        semester.movePlan(on: monday, fromOffsets: [1], toOffset: 0)
        var focus = semester.focusItems(on: monday)
        #expect(focus.map(\.title) == ["Bib", "Video 3", "VL 5"])
        semester.addToPlan(node: lecture5, on: monday, in: context)
        focus = semester.focusItems(on: monday)
        #expect(focus.map(\.title) == ["Bib", "Video 3", "VL 5"])   // nicht doppelt
        focus[2].setDone(true)
        focus[0].setDone(true)
        #expect(lecture5.isDone && focus.filter(\.isDone).count == 2)
        focus[2].setDone(false)
        #expect(!lecture5.isDone)

        // Vorschläge für einen Tag lassen nur das weg, was an genau dem Tag schon vorgenommen ist.
        let thursday = day("2026-11-12")
        let titles = { (day: Date) in
            semester.planSuggestions(today: thursday, for: day).flatMap(\.candidates).compactMap { candidate -> String? in
                if case .node(_, let node) = candidate { return node.title }
                return nil
            }
        }
        semester.addToPlan(node: course.sortedChannels[2].sortedNodes[1], on: friday, in: context)
        #expect(!titles(friday).contains("Abgabe 2"))
        #expect(titles(thursday).contains("Abgabe 2"))
        let abgabe2 = PlanCandidate.node(course, course.sortedChannels[2].sortedNodes[1])
        #expect(semester.plannedDay(for: abgabe2, from: thursday) == friday)
        #expect(semester.plannedDay(for: abgabe2, from: thursday, excluding: friday) == nil)
    }

    @Test func doneEarlyCountsForThePlannedDay() throws {
        let semester = try importSetup()
        let calendar = Calendar.semester
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let video3 = semester.sortedCourses[0].sortedChannels[1].sortedNodes[2]
        let item = try #require(semester.addToPlan(node: video3, on: tomorrow, in: context))
        video3.setDone(true)   // schon heute geschafft
        #expect(item.isCompleted)
        #expect(semester.planProgress(on: tomorrow) == DayPlanProgress(done: 1, total: 1))
        #expect(semester.checkedOffCount(on: today) == 1 && semester.checkedOffCount(on: tomorrow) == 0)
    }

    /// Bei ML liegt VL 5 von Hand eine Woche später. Ein Zusatztermin danach muss sein Thema am eigenen Tag haben.
    @Test func addingDateAfterMovedDateKeepsTopicsOnTheirDays() throws {
        let semester = try importSetup()
        let vl = semester.sortedCourses[0].sortedChannels[0]
        vl.sortedNodes[4].date = day("2026-11-16")
        vl.sortedNodes[4].dateOverridden = true
        vl.sortedNodes[5].topic = "Thema 6"
        vl.rebuildNodes(in: context)
        #expect(vl.sortedNodes[5].date == day("2026-11-23"))

        let added = try #require(vl.addNode(on: day("2026-11-18"), topic: "Nachholtermin", in: context))
        #expect(added.date == day("2026-11-18") && added.index == 6)
        let sixth = try #require(vl.sortedNodes.first { $0.topic == "Thema 6" })
        #expect(sixth.date == day("2026-11-23") && sixth.index == 7)
    }

    /// ML-Abgaben: wöchentliche Regel mit fester Anzahl, neue Frist per + weit hinten. Sie landete auf dem
    /// nächsten Regeltermin statt auf dem gewählten Tag.
    @Test func addedDeadlineStaysOnTheChosenDay() throws {
        let semester = try importSetup()
        let abgabe = semester.sortedCourses[0].sortedChannels[2]
        abgabe.rules = [RecurrenceRule(weekdays: [5], intervalWeeks: 1, startDate: day("2026-10-30"), time: TimeOfDay(hour: 23, minute: 0))]
        abgabe.plannedCount = 2
        abgabe.rebuildNodes(in: context)
        func dates() -> [Date] { abgabe.sortedNodes.compactMap(\.date) }
        #expect(dates() == ["2026-10-30", "2026-11-06"].map(day))

        let added = try #require(abgabe.addNode(on: day("2026-11-27"), topic: "Projekt", in: context))
        #expect(dates() == ["2026-10-30", "2026-11-06", "2026-11-27"].map(day))
        #expect(added.index == 3 && added.topic == "Projekt" && abgabe.isExtra(added))
        #expect(added.time == TimeOfDay(hour: 23, minute: 0))

        // Noch eine dahinter: Die erste bleibt, wo sie ist.
        abgabe.addNode(on: day("2026-12-09"), topic: nil, in: context)
        #expect(dates() == ["2026-10-30", "2026-11-06", "2026-11-27", "2026-12-09"].map(day))

        // Verschoben bleibt sie ein Zusatztermin, und entfernt nimmt sie nichts anderes mit.
        abgabe.move(added, to: day("2026-12-01"), in: context)
        #expect(dates() == ["2026-10-30", "2026-11-06", "2026-12-01", "2026-12-09"].map(day) && abgabe.isExtra(added))
        abgabe.cancel(added, in: context)
        #expect(dates() == ["2026-10-30", "2026-11-06", "2026-12-09"].map(day))
        #expect(abgabe.cancelledDates.isEmpty && abgabe.plannedCount == 3 && abgabe.extraDates == [day("2026-12-09")])
    }

    @Test func editingSingleDeadlinesKeepsStateWithItsDeadline() throws {
        let semester = try importSetup()   // Abgabe 6.11. und 20.11.
        let abgabe = semester.sortedCourses[0].sortedChannels[2]
        let first = abgabe.sortedNodes[0]
        let second = abgabe.sortedNodes[1]
        first.setDone(true)
        first.topic = "Erste"
        second.topic = "Zweite"

        // Eine davor ergänzen, die zweite verschieben.
        abgabe.setSingleDeadlines([(first, day("2026-11-06")), (second, day("2026-11-27")), (nil, day("2026-11-01"))], in: context)
        #expect(abgabe.sortedNodes.map(\.trimmedTopic) == [nil, "Erste", "Zweite"])
        #expect(abgabe.sortedNodes.map(\.isDone) == [false, true, false])
        #expect(abgabe.sortedNodes.compactMap(\.date) == ["2026-11-01", "2026-11-06", "2026-11-27"].map(day))

        // Die erledigte löschen: Haken und Thema gehen mit, die anderen behalten ihre.
        abgabe.setSingleDeadlines([(abgabe.sortedNodes[0], day("2026-11-01")), (second, day("2026-11-27"))], in: context)
        #expect(abgabe.sortedNodes.map(\.trimmedTopic) == [nil, "Zweite"])
        #expect(abgabe.sortedNodes.map(\.isDone) == [false, false] && abgabe.sortedNodes.last === second)
    }

    @Test func patchSummaryUsesSingularAndPlural() {
        var result = PatchApplier.Result()
        result.topics = 1
        result.exams = 2
        result.cancellations = 1
        #expect(result.summary == "Übernommen: 1 Thema, 1 Ausfall, 2 Klausuren.")
    }

    @Test func migrationClearsSetupCompletionTimes() throws {
        let semester = try importSetup()
        let nodes = semester.sortedCourses[0].sortedChannels[1].sortedNodes
        nodes[0].doneAt = semester.createdAt.addingTimeInterval(1)        // wie früher beim Einrichten gesetzt
        nodes[1].doneAt = semester.createdAt.addingTimeInterval(3600)     // echt abgehakt
        Migration.run(in: context)
        #expect(nodes[0].doneAt == nil)
        #expect(nodes[1].doneAt != nil)
    }

    @Test func deletingCourseKeepsExamWithName() throws {
        let semester = try importSetup()
        let course = semester.sortedCourses[0]
        semester.addExam(title: course.name, date: day("2027-03-25"), course: course, in: context)
        context.delete(course)
        try context.save()
        #expect(semester.allExams.map(\.displayName) == ["Turbo"])
        #expect(semester.allExams[0].course == nil)
    }

    @Test func deadlinesComeFirst() throws {
        let semester = try importSetup()   // VL, Video, Abgabe
        let course = semester.sortedCourses[0]
        #expect(course.displayChannels.map(\.name) == ["Abgabe", "VL", "Video"])
        let open = semester.openDeadlines(today: day("2026-11-10"))
        #expect(open.map(\.node.title) == ["Abgabe 1", "Abgabe 2"])   // abgelaufene zuerst
        open[0].node.setDone(true)
        #expect(semester.openDeadlines(today: day("2026-11-10")).map(\.node.title) == ["Abgabe 2"])
        #expect(semester.allDeadlines(today: day("2026-11-10")).count == 2)
    }

    @Test func addingDateKeepsOtherNodes() throws {
        let semester = try importSetup()   // VL montags ab 12.10., VL 1 erledigt
        let vl = semester.sortedCourses[0].sortedChannels[0]
        let before = vl.sortedNodes.count
        vl.sortedNodes[1].topic = "Zwei"
        vl.sortedNodes[2].topic = "Drei"

        let extra = try #require(vl.addNode(on: day("2026-10-21"), topic: " Fragestunde ", in: context))
        #expect(extra.index == 3 && extra.topic == "Fragestunde")
        #expect(vl.sortedNodes.count == before + 1)
        #expect(vl.sortedNodes.prefix(4).compactMap(\.date) == ["2026-10-12", "2026-10-19", "2026-10-21", "2026-10-26"].map(day))
        #expect(vl.sortedNodes.prefix(4).map(\.topic) == [nil, "Zwei", "Fragestunde", "Drei"])
        #expect(vl.sortedNodes[0].isDone)
        #expect(vl.isExtra(extra) && !vl.isExtra(vl.sortedNodes[1]))
        #expect(vl.scheduleDescription.hasSuffix("+1 Zusatztermin"))

        // Bleibt nach dem Neuerzeugen und im Backup erhalten.
        vl.rebuildNodes(in: context)
        #expect(vl.sortedNodes[2].date == day("2026-10-21"))

        // Fällt der Zusatztermin aus, ist alles wie vorher.
        vl.cancel(extra, in: context)
        #expect(vl.sortedNodes.count == before && vl.extraDates.isEmpty && vl.cancelledDates.isEmpty)
        #expect(vl.sortedNodes[2].date == day("2026-10-26") && vl.sortedNodes[2].topic == "Drei")

        // Nach dem Semesterende ist auch möglich.
        vl.addNode(on: day("2027-02-08"), topic: nil, in: context)
        #expect(vl.sortedNodes.last?.date == day("2027-02-08"))
        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: true).first)
        #expect(restored.sortedCourses[0].sortedChannels[0].extraDates == [day("2027-02-08")])
    }

    @Test func addingDateWithFixedCountAndCancelledDay() throws {
        let semester = try importSetup()
        let vl = semester.sortedCourses[0].sortedChannels[0]
        vl.plannedCount = 3
        vl.rebuildNodes(in: context)
        vl.cancel(vl.sortedNodes[1], in: context)   // 19.10. fällt aus, Anzahl bleibt 3
        #expect(vl.sortedNodes.compactMap(\.date) == ["2026-10-12", "2026-10-26", "2026-11-02"].map(day))

        // Den Ausfall doch eintragen: eigener Termin, nichts fällt hinten weg.
        vl.addNode(on: day("2026-10-19"), topic: "Nachgeholt", in: context)
        #expect(vl.plannedCount == 4 && vl.cancelledDates.isEmpty)
        #expect(vl.sortedNodes.compactMap(\.date) == ["2026-10-12", "2026-10-19", "2026-10-26", "2026-11-02"].map(day))
        #expect(vl.sortedNodes[1].topic == "Nachgeholt")
    }

    @Test func addingDeadlineAndUnscheduledEntry() throws {
        let semester = try importSetup()   // Abgaben 6.11. und 20.11., Videos 1–5 (1, 2 erledigt)
        let channels = semester.sortedCourses[0].sortedChannels
        let abgabe = channels[2]
        abgabe.sortedNodes[1].setDone(true)   // 20.11.
        abgabe.addNode(on: day("2026-11-13"), topic: nil, in: context)
        #expect(abgabe.sortedNodes.compactMap(\.date) == ["2026-11-06", "2026-11-13", "2026-11-20"].map(day))
        #expect(abgabe.sortedNodes.map(\.isDone) == [false, false, true])

        let video = channels[1]
        video.addNode(on: nil, topic: "Bonus", in: context)
        #expect(video.sortedNodes.count == 6 && video.plannedCount == 6)
        #expect(video.sortedNodes.last?.topic == "Bonus")
        #expect(video.sortedNodes.map(\.isDone).prefix(2) == [true, true])
    }

    @Test func activatingSwitchesSemester() throws {
        let first = try importSetup()
        let second = Semester(name: "SS 27", startDate: day("2027-04-12"), endDate: day("2027-07-23"))
        context.insert(second)
        second.activate(in: context)
        #expect(second.isActive && !first.isActive)
    }
}
