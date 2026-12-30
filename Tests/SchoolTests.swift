import AppKit
import SemesterCore
import SwiftData
import SwiftUI
import Testing
@testable import SemesterProgress

/// Schulmodus: Hausaufgaben, Prüfungen mit Themengebieten, Stundenplan und das Umschalten ohne Verlust.
@MainActor
@Suite(.serialized) struct SchoolTests {
    static let setup = """
    {"format": "semester-progress", "version": 1, "semesters": [{
      "name": "Schuljahr 26/27", "start": "2026-08-01", "end": "2027-07-31", "mode": "schule",
      "breaks": [{"start": "2026-12-24", "end": "2027-01-06"}],
      "generalTodos": [{"text": "Bücher abgeben"}, {"text": "Unterschrift", "homework": true, "due": "2026-11-11"}],
      "exams": [
        {"name": "Mathe", "course": "Mathe", "date": "2026-11-19", "kind": "kurzarbeit", "topics": ["Bruchrechnung", "Terme", "Gleichungen"]},
        {"name": "Mathe", "course": "Mathe", "date": "2027-03-10", "kind": "schulaufgabe", "topics": ["Funktionen", "Geometrie"]},
        {"name": "Englisch", "course": "Englisch", "date": "2026-11-13", "kind": "test"}],
      "subjects": [
        {"name": "Mathe", "shortName": "M", "color": "#3B82F6", "lessons": [1, 3, 5],
         "todos": [{"text": "Zirkel kaufen"}, {"text": "S. 34 Nr. 5", "homework": true, "due": "2026-11-11"},
                   {"text": "S. 30 Nr. 1", "homework": true, "due": "2026-11-09"}]},
        {"name": "Englisch", "color": "#22C55E", "lessons": [2, 4],
         "todos": [{"text": "Vokabeln", "homework": true, "due": "2026-11-05", "isDone": true, "doneAt": "2026-11-04"},
                   {"text": "Vokabeln", "homework": true, "due": "2026-11-12"}]},
        {"name": "Deutsch", "color": "#F59E0B"}
      ]
    }]}
    """

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let semester: Semester
    let math: Course
    let english: Course
    let today = BackupCodec.day(from: "2026-11-10")!.addingTimeInterval(9 * 3600)   // Dienstag

    static let schema = AppSchema.current

    init() throws {
        container = try ModelContainer(for: Self.schema, configurations: ModelConfiguration(schema: Self.schema, isStoredInMemoryOnly: true))
        semester = try #require(try BackupMapper.importFile(try BackupCodec.decode(Data(Self.setup.utf8)), into: container.mainContext, replacing: false).first)
        math = semester.sortedCourses[0]
        english = semester.sortedCourses[1]
    }

    func day(_ text: String) -> Date { BackupCodec.day(from: text)! }

    func finishEvent() {
        context.processPendingChanges()
        UndoRecorder.shared.record()
        RunLoop.main.run(until: .now + 0.02)
    }

    /// Alles, was gespeichert ist. Die Einstellungen stehen für sich: Als Text wäre die Reihenfolge ihrer Mengen Zufall.
    struct Contents: Equatable {
        let text: String
        let catchUp: CatchUpSettings?
        let sync: CalendarSyncSettings?
    }

    /// Ohne den Modus und ob der Zeitraum gerade der aktive ist.
    func contents(_ semester: Semester) throws -> Contents {
        var file = BackupMapper.export([semester])
        let (catchUp, sync) = (file.semesters[0].catchUp, file.semesters[0].calendarSync)
        file.semesters[0].mode = nil
        file.semesters[0].isActive = nil
        file.semesters[0].catchUp = nil
        file.semesters[0].calendarSync = nil
        return Contents(text: String(decoding: try BackupCodec.encode(file), as: UTF8.self), catchUp: catchUp, sync: sync)
    }

    // MARK: Umschalten

    @Test func switchingChangesNothingButTheMode() throws {
        semester.addToPlan(todo: math.homework[1], on: today, in: context)
        semester.addToPlan(node: semester.allExams[1].liveTopics[0], on: today, in: context)
        math.addTopics("Ohne Prüfung", exam: nil, in: context)
        try context.save()
        let before = try contents(semester)
        for mode in [StudyMode.university, .school, .university] {
            semester.mode = mode
            try context.save()
            Migration.run(in: context)
            semester.rebuildAllChannels(in: context)
            #expect(try contents(semester) == before, "\(mode)")
        }
        // An der Uni bleibt alles erreichbar: Hausaufgaben behalten ihre Seite, Themengebiete stehen bei der Prüfung.
        #expect(semester.showsHomework && semester.showsDeadlines && semester.openHomework.count == 4)
        #expect(math.looseTopics.map(\.title) == ["Ohne Prüfung"])
    }

    @Test func aUniversitySemesterKeepsEverythingAsSchool() throws {
        let file = try BackupCodec.decode(Data(ModelTests.setup.utf8))
        let uni = try #require(try BackupMapper.importFile(file, into: context, replacing: false).first)
        #expect(uni.mode == .university && !uni.showsHomework)
        let before = try contents(uni)
        let open = uni.summary(today: today)
        uni.mode = .school
        #expect(try contents(uni) == before && uni.summary(today: today) == open)
        // Abgaben gibt es weiter, also auch ihre Seite; jeder Kanal steht auf der Fachseite.
        #expect(uni.showsDeadlines && uni.sortedCourses[0].displayChannels.count == 3)
        #expect(uni.catchUpPreview(today: today, settings: uni.catchUp).openCount > 0)
    }

    @Test func backupKeepsEverything() throws {
        semester.addToPlan(todo: english.homework[1], on: today, in: context)
        semester.allExams[1].liveTopics[1].setDone(true)
        math.addTopics("Ohne Prüfung", exam: nil, in: context)
        let file = BackupMapper.export([semester])
        #expect(file.semesters[0].mode == "schule")
        let data = try BackupCodec.encode(file)
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: false).first)
        #expect(try contents(restored) == contents(semester))
        #expect(restored.mode == .school && restored.sortedCourses[0].lessonWeekdays == [1, 3, 5])
        #expect(restored.allExams.map(\.kind) == [.test, .shortExam, .schoolExam])
        #expect(restored.allExams[1].liveTopics.map(\.title) == ["Bruchrechnung", "Terme", "Gleichungen"])
        #expect(restored.allExams[1].topicProgress == DayPlanProgress(done: 1, total: 3))
        // „Vokabeln“ gibt es zweimal: Geplant ist die offene.
        #expect(restored.plan(on: today).map(\.isLinkedDone) == [false])
    }

    /// Mit `OLD_STORE=<Kopie einer Datenbank von 1.0.0>`: öffnen, umschalten, sichern. Verglichen wird danach von außen, Spalte für Spalte.
    @Test func opensAnOldStore() throws {
        guard let path = ProcessInfo.processInfo.environment["OLD_STORE"] else { return }
        let old = try ModelContainer(for: Self.schema, configurations: ModelConfiguration(schema: Self.schema, url: URL(filePath: path), cloudKitDatabase: .none))
        let all = old.mainContext.liveSemesters()
        #expect(!all.isEmpty)
        for semester in all {
            #expect(semester.mode == .university && semester.allExams.allSatisfy { $0.kind == .exam } && semester.allHomework.isEmpty)
            let before = try contents(semester)
            semester.mode = .school
            #expect(try contents(semester) == before)
        }
        try old.mainContext.save()
    }

    // MARK: Hausaufgaben

    @Test func homeworkIsDueNextLesson() throws {
        // Dienstag: Mathe ist Mittwoch wieder dran, Englisch erst Donnerstag, Deutsch hat keinen Stundenplan.
        #expect(semester.suggestedDueDate(for: math, today: today) == day("2026-11-11"))
        #expect(semester.suggestedDueDate(for: english, today: today) == day("2026-11-12"))
        #expect(semester.suggestedDueDate(for: semester.sortedCourses[2], today: today) == day("2026-11-11"))
        // Letzter Schultag vor Weihnachten: erst nach den Ferien.
        #expect(semester.suggestedDueDate(for: math, today: day("2026-12-23")) == day("2027-01-08"))
        #expect(math.nextLessons(after: day("2026-12-23")).last == day("2027-01-11"))
        #expect(semester.suggestedDueDate(for: nil, today: day("2026-12-23")) == day("2027-01-07"))
    }

    @Test func homeworkCountsAsOpenUntilChecked() throws {
        #expect(semester.openHomework.map(\.text) == ["S. 30 Nr. 1", "S. 34 Nr. 5", "Unterschrift", "Vokabeln"])
        let summary = semester.summary(today: today)
        #expect(summary.overdue == 1 && summary.open == 4 && summary.done == 0 && summary.total == 5)   // 5 Themen
        #expect(HomeworkGroup.groups(semester.openHomework, today: today).map { $0.title(today: today) }
                == ["Zu spät", "Für morgen · Mi 11.11.", "Bis Do 12.11. · in 2 Tagen"])
        // Nicht unter den Todos und nicht doppelt.
        #expect(semester.todoGroups.flatMap(\.todos).map(\.text) == ["Bücher abgeben", "Zirkel kaufen"])
        semester.openHomework[0].setDone(true)
        #expect(semester.summary(today: today).open == 3 && semester.summary(today: today).overdue == 0)
        #expect(semester.completedItems(on: .now).count == 1)

        let added = try #require(semester.addHomework("  Lesen ", course: nil, due: today, in: context))
        #expect(added.text == "Lesen" && added.dueDate == day("2026-11-10") && added.semester === semester)
        added.move(to: math, in: semester)
        #expect(added.semester == nil && semester.allHomework.filter { $0 === added }.count == 1)
        #expect(semester.addHomework("  ", course: math, due: nil, in: context) == nil)
        #expect(semester.dayStats(from: today, to: day("2026-11-12"))[day("2026-11-11")]?.openHomework == 2)
    }

    @Test func homeworkShowsUpInPlanMenuBarCalendarAndReminders() throws {
        #expect(semester.planSuggestions(today: today).map(\.title) == ["Hausaufgaben", "Themengebiete", "Todos"])
        let sections = semester.menuBarSections(today: today, filter: PlanFilter())
        #expect(sections.map(\.kind) == [.homework, .exams] && sections[0].entries.count == 4)

        let item = try #require(semester.addToPlan(todo: math.homework[1], on: today, in: context))
        #expect(item.hint(today: today)?.text == "für morgen" && item.hint(today: today)?.isUrgent == true)

        var sync = semester.calendarSync
        sync.includesExams = true
        sync.includesDeadlines = true
        semester.calendarSync = sync
        let titles = semester.calendarEntries(today: today).map(\.title)
        #expect(titles.contains("Hausaufgabe: M S. 34 Nr. 5") && titles.contains("Kurzarbeit: Mathe") && !titles.contains { $0.contains("S. 30") })

        let infos = semester.openHomework.compactMap { todo in todo.dueDate.map { HomeworkInfo(subject: todo.course?.displayShortName, text: todo.text, due: $0) } }
        let reminders = ReminderPlanner.homeworkReminders(for: infos, now: today, at: TimeOfDay(hour: 18, minute: 0))
        #expect(reminders.map(\.title) == ["2 Hausaufgaben für morgen", "Eine Hausaufgabe für morgen"])
        #expect(reminders[0].body == "M: S. 34 Nr. 5\nUnterschrift" && reminders[0].fireDate == day("2026-11-10").addingTimeInterval(18 * 3600))
    }

    // MARK: Prüfungen und Themengebiete

    @Test func topicsStayWhenTheirExamGoes() throws {
        let exam = semester.allExams[1]
        exam.liveTopics[0].setDone(true)
        exam.remove()
        #expect(math.looseTopics.map(\.title) == ["Bruchrechnung", "Terme", "Gleichungen"])
        try context.save()
        Migration.run(in: context)
        #expect(math.looseTopics.count == 3 && math.looseTopics[0].isDone)
        #expect(try context.fetchCount(FetchDescriptor<Node>()) == 5)
    }

    @Test func topicsAreAddedRemovedAndSurviveChangedDates() throws {
        let exam = semester.allExams[1]
        math.addTopics("- Potenzen\n\n• Wurzeln\n  ", exam: exam, in: context)
        #expect(exam.liveTopics.map(\.title) == ["Bruchrechnung", "Terme", "Gleichungen", "Potenzen", "Wurzeln"])
        exam.liveTopics[1].removeTopic()
        let list = try #require(math.topicLists.first)
        #expect(math.topicLists.count == 1 && list.sortedNodes.map(\.index) == Array(1...6) && list.plannedCount == 6)
        semester.startDate = day("2026-09-01")
        semester.rebuildAllChannels(in: context)
        #expect(exam.liveTopics.map(\.title) == ["Bruchrechnung", "Gleichungen", "Potenzen", "Wurzeln"])

        // Das Thema zieht mit Haken und Plan zu einem anderen Fach.
        let topic = exam.liveTopics[0]
        topic.setDone(true)
        semester.addToPlan(node: topic, on: today, in: context)
        english.adopt(topic, in: context)
        #expect(topic.channel?.course === english && topic.isDone && semester.plan(on: today).count == 1)
        #expect(list.sortedNodes.map(\.index) == Array(1...5))
    }

    @Test func undoCoversTheNewThings() throws {
        try context.save()
        let undo = UndoManager()
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)
        let before = try contents(semester)
        let changes: [(String, () -> Void)] = [
            ("Modus", { self.semester.mode = .university }),
            ("Hausaufgabe anlegen", { self.semester.addHomework("Neu", course: self.math, due: self.today, in: self.context) }),
            ("Fach und Termin ändern", { self.math.homework[0].dueDate = self.today; self.math.homework[0].move(to: nil, in: self.semester) }),
            ("Themen anlegen", { self.math.addTopics("A\nB", exam: self.semester.allExams[1], in: self.context) }),
            ("Thema löschen", { self.semester.allExams[1].liveTopics[0].removeTopic() }),
            ("Thema umhängen", { self.semester.allExams[1].liveTopics[0].exam = nil }),
            ("Thema in anderes Fach", { self.english.adopt(self.semester.allExams[1].liveTopics[0], in: self.context) }),
            ("Art und Stundenplan", { self.semester.allExams[0].kind = .oral; self.math.lessonWeekdays = [2] }),
        ]
        for (label, change) in changes {
            change(); finishEvent()
            try context.save()
            undo.undo(); finishEvent()
            #expect(try contents(semester) == before && semester.mode == .school, "\(label)")
            try context.save()
            undo.removeAllActions()
        }
    }

    @Test func examKindsAreToldApart() throws {
        #expect(["Stegreifaufgabe", "Ex", "Kurztest", "test", "Kurzarbeit", "Mündliche Prüfung"].map { ExamKind(named: $0) }
                == [.surprise, .surprise, .test, .test, .shortExam, .oral])
        for kind in ExamKind.allCases { #expect(ExamKind(named: kind.name) == kind && ExamKind(named: kind.rawValue) == kind) }
        semester.addExam(title: "Mathe", date: day("2026-11-25"), course: math, kind: .surprise, in: context)
        semester.addExam(title: "Mathe", date: day("2026-12-02"), course: math, kind: .shortExam, in: context)
        #expect(semester.examKinds.map(\.kind) == [.schoolExam, .shortExam, .surprise, .test] && semester.examKinds.map(\.count) == [1, 2, 1, 1])
        let restored = try #require(try BackupMapper.importFile(BackupMapper.export([semester]), into: context, replacing: false).first)
        #expect(restored.allExams.map(\.kind) == semester.allExams.map(\.kind))
    }

    /// Bilder der Seite: alle Arten, nur eine, schmal; dazu die Zeilen in verschiedenen Breiten.
    @Test func examPageFiltersByKind() throws {
        semester.addExam(title: "Geschichte", date: day("2026-11-25"), course: semester.sortedCourses[2], kind: .surprise, in: context)
        semester.addExam(title: "Deutsch", date: day("2026-12-02"), course: semester.sortedCourses[2], kind: .talk, in: context)
        for (name, kinds, width) in [("94-alle-arten", Set<ExamKind>(), 800.0), ("95-nur-stegreif", [.surprise], 800), ("96-schmal", [], 520)] {
            let stage = stage(ExamsView(semester: semester, kinds: kinds), CGSize(width: width, height: 900))
            stage.picture(name)
            stage.close()
        }
        let row = stage(VStack(alignment: .leading) { ForEach([260.0, 330, 400, 520], id: \.self) { width in ForEach(semester.upcomingExams(today: today)) { ExamRow(exam: $0) }.frame(width: width) } }.padding(10), CGSize(width: 540, height: 560))
        row.picture("97-zeilen")
        row.close()
    }

    @Test func learningPlanKeepsExamsApart() throws {
        semester.applySchoolDefaults()
        let preview = semester.catchUpPreview(today: today, settings: semester.catchUp)
        #expect(preview.courses.map { $0.exam?.kind } == [.shortExam, .schoolExam])
        #expect(preview.courses.map(\.entries.count) == [3, 2] && preview.unplacedCount == 0 && preview.lateCount == 0)
        // Die Kurzarbeit ist am 19.11. dran, die Schulaufgabe im März erst in den Wochen davor.
        #expect(preview.courses[0].entries.compactMap(\.day).allSatisfy { $0 >= day("2026-11-10") && $0 <= day("2026-11-17") })
        #expect(preview.courses[1].entries.compactMap(\.day).allSatisfy { $0 >= day("2027-02-20") && $0 < day("2027-03-10") })
        #expect(Set(preview.courses.map(\.id)).count == 2)

        semester.applyCatchUp(preview, today: today, in: context)
        #expect(semester.allPlanItems.count == 5)
        // Nach der Kurzarbeit bleiben nur die Themen der nächsten.
        #expect(semester.catchUpPreview(today: day("2026-11-20"), settings: semester.catchUp).openCount == 2)
    }

    @Test func subjectsAndPatches() throws {
        #expect(semester.addCourses(named: ["Kunst", "mathe", " ", "Physik"], in: context).map(\.name) == ["Kunst", "Physik"])
        #expect(Set(semester.sortedCourses.map(\.colorHex)).count == 5 && semester.sortedCourses.map(\.sortOrder) == Array(0..<5))

        let json = """
        {"format": "semester-progress-patch", "version": 1,
         "exams": [{"course": "Kunst", "date": "2026-12-01", "kind": "Referat", "topics": ["Bauhaus", "Kubismus"]}],
         "homework": [{"course": "M", "text": "S. 34 Nr. 5", "due": "2026-11-11"}, {"course": "Kunst", "text": "Skizze", "due": "2026-11-16"},
                      {"course": "Chemie", "text": "Protokoll"}]}
        """
        guard case .patch(let patch) = try BackupCodec.decodeAny(Data(json.utf8)) else { Issue.record("keine Ergänzung"); return }
        let result = PatchApplier.apply(patch, to: semester, in: context)
        #expect(result.summary == "Übernommen: 2 Themen, 1 Prüfung, 1 Hausaufgabe. Nicht gefunden: Hausaufgabe „Protokoll“ (Chemie).")
        #expect(semester.allExams.last { $0.displayName == "Kunst" }?.kind == .talk)
    }

    @Test func defaultsForANewSchoolYear() {
        let winter = SemesterEditor.defaults(for: day("2027-01-10"), mode: .school)
        #expect(winter.name == "Schuljahr 26/27" && winter.start == day("2026-08-01") && winter.end == day("2027-07-31"))
        #expect(SemesterEditor.defaults(for: day("2027-08-02"), mode: .school).name == "Schuljahr 27/28")
        #expect(SemesterEditor.defaults(for: day("2027-01-10")).name == "WS 26/27")
    }

    // MARK: Noten

    /// Mathe: Schulaufgabe 3 und Kurzarbeit 2, dazu mündlich 1 und eine Stegreifaufgabe 2-.
    func addGrades() {
        semester.allExams[2].setGrade(3, scale: .marks, in: context)   // Schulaufgabe
        semester.allExams[1].setGrade(2, scale: .marks, in: context)   // Kurzarbeit
        math.addGrade(1, scale: .marks, kind: .participation, date: day("2026-10-12"), title: "Abfrage", in: context)
        math.addGrade(GradeScale.marks.parse("2-")!, scale: .marks, kind: .exam(.surprise), date: day("2026-10-20"), in: context)
        english.addGrade(2, scale: .marks, kind: .exam(.talk), date: day("2026-10-21"), in: context)
    }

    @Test func gradesAverageByHalves() throws {
        #expect(semester.overallAverage == nil && semester.showsGrades)
        addGrades()
        let average = math.gradeAverage(in: .marks)
        #expect(average.written == 3)
        #expect(GradeScale.marks.formatAverage(try #require(average.oral)) == "1,78")   // (2 + 1 + 2,33) / 3
        #expect(GradeScale.marks.formatAverage(try #require(average.total)) == "2,39")
        // Englisch hat nur ein Referat: Dann zählt nur das. Deutsch hat nichts und zählt nicht mit.
        #expect(english.gradeAverage(in: .marks).total == 2)
        #expect(GradeScale.marks.formatAverage(try #require(semester.overallAverage)) == "2,19")

        // Kurzarbeiten zur schriftlichen Hälfte, die 60 % zählt: 0,6 · 2,5 + 0,4 · 1,67
        math.gradeWeighting = GradeWeighting(writtenPercent: 60, writtenKinds: ["klausur", "schulaufgabe", "kurzarbeit"])
        #expect(GradeScale.marks.formatAverage(try #require(math.gradeAverage(in: .marks).total)) == "2,17")
        #expect(english.gradeWeighting == .standard)

        // In Punkten nur anders angezeigt, gespeichert bleibt die Note.
        semester.gradeScale = .points
        #expect(math.sortedGrades.map { GradeScale.points.format($0.value(in: .points)) } == ["14", "10", "11", "8"])
        #expect(math.sortedGrades.map(\.value)[0] == 1)
    }

    @Test func gradesFollowAndOutliveTheirExam() throws {
        addGrades()
        let exam = semester.allExams[1]
        let grade = try #require(exam.grade)
        exam.kind = .surprise
        exam.date = day("2026-11-20")
        #expect(grade.kind == .exam(.surprise) && grade.shownDate == day("2026-11-20"))
        exam.setGrade(4, scale: .marks, in: context)
        #expect(exam.grade === grade && grade.value == 4 && math.sortedGrades.count == 4)
        exam.remove()
        try context.save()
        Migration.run(in: context)
        #expect(math.sortedGrades.contains { $0 === grade } && grade.kind == .exam(.surprise) && grade.shownDate == day("2026-11-20"))
        #expect(math.ungradedExams(today: day("2027-04-01")).isEmpty && english.ungradedExams(today: day("2027-04-01")).count == 1)
        semester.allExams.last?.setGrade(nil, scale: .marks, in: context)
        #expect(math.sortedGrades.count == 3)
    }

    @Test func gradesSurviveBackupSwitchingAndUndo() throws {
        addGrades()
        english.gradeWeighting = GradeWeighting(writtenPercent: 70, writtenKinds: ["klausur"])
        semester.gradeScale = .points
        let before = try contents(semester)
        semester.mode = .university
        #expect(try contents(semester) == before && semester.showsGrades)
        semester.mode = .school

        let data = try BackupCodec.encode(BackupMapper.export([semester]))
        let restored = try #require(try BackupMapper.importFile(try BackupCodec.decode(data), into: context, replacing: false).first)
        #expect(try contents(restored) == before && restored.gradeScale == .points)
        #expect(restored.overallAverage == semester.overallAverage && restored.allExams[1].grade?.value == 2)

        try context.save()
        let undo = UndoManager()
        finishEvent()
        UndoRecorder.shared.start(context, undoManager: undo)
        let changes: [(String, () -> Void)] = [
            ("anlegen", { self.math.addGrade(5, scale: .points, kind: .participation, date: self.today, in: self.context) }),
            ("ändern", { self.math.sortedGrades[0].set(9, scale: .points) }),
            ("löschen", { self.math.sortedGrades[0].remove() }),
            ("Note der Prüfung", { self.semester.allExams[0].setGrade(1, scale: .marks, in: self.context) }),
            ("Gewichtung", { self.math.gradeWeighting = GradeWeighting(writtenPercent: 30, writtenKinds: []) }),
        ]
        for (label, change) in changes {
            change(); finishEvent()
            #expect(try contents(semester) != before, "\(label)")
            try context.save()
            undo.undo(); finishEvent()
            #expect(try contents(semester) == before, "\(label)")
            undo.removeAllActions()
        }
    }

    @Test func gradePagesRender() throws {
        addGrades()
        english.addExamForTest(day("2026-11-05"), semester, context)
        for (name, view, size) in [
            ("100-noten", AnyView(GradesView(semester: semester, selection: .constant(.grades))), CGSize(width: 860, height: 820)),
            ("101-noten-schmal", AnyView(GradesView(semester: semester, selection: .constant(.grades))), CGSize(width: 520, height: 900)),
            ("102-neue-note", AnyView(GradeEditor(grade: nil, course: math, exam: nil, today: today)), CGSize(width: 480, height: 380)),
            ("103-gewichtung", AnyView(GradeWeightingSheet(course: math)), CGSize(width: 480, height: 700)),
            ("104-fach-noten", AnyView(CourseView(course: math)), CGSize(width: 800, height: 1300)),
            ("105-pruefungen-noten", AnyView(ExamsView(semester: semester)), CGSize(width: 800, height: 900)),
        ] {
            let stage = stage(view, size)
            stage.picture(name)
            stage.close()
        }
        semester.gradeScale = .points
        let points = stage(GradesView(semester: semester, selection: .constant(.grades)), CGSize(width: 860, height: 820))
        points.picture("106-punkte")
        points.close()
    }

    // MARK: Bilder

    func stage(_ view: some View, _ size: CGSize) -> WeekViewTests.Stage {
        WeekViewTests.Stage(view.environment(\.today, today).environment(\.studyMode, semester.mode)
            .defaultAppStorage(UserDefaults(suiteName: "SemesterProgressTests")!).modelContainer(container), size: size)
    }

    @Test func pagesRender() throws {
        semester.applySchoolDefaults()
        semester.allExams[1].liveTopics[0].setDone(true)
        semester.allExams[1].note = "2. Stunde, Taschenrechner erlaubt"
        math.addTopics("Kopfrechnen", exam: nil, in: context)
        semester.addToPlan(todo: math.homework[1], on: today, in: context)
        let empty = Semester(name: "Schuljahr 26/27", startDate: day("2026-08-01"), endDate: day("2027-07-31"))
        empty.mode = .school
        context.insert(empty)
        let pages: [(String, AnyView, CGSize)] = [
            ("70-uebersicht", AnyView(OverviewView(semester: semester, selection: .constant(.overview))), CGSize(width: 1000, height: 1100)),
            ("71-hausaufgaben", AnyView(HomeworkView(semester: semester)), CGSize(width: 800, height: 620)),
            ("72-pruefungen", AnyView(ExamsView(semester: semester)), CGSize(width: 800, height: 760)),
            ("73-fach", AnyView(CourseView(course: math)), CGSize(width: 800, height: 1150)),
            ("74-lernplan", AnyView(CatchUpView(semester: semester, selection: .constant(.catchUp))), CGSize(width: 800, height: 1100)),
            ("75-stundenplan", AnyView(TimetableSheet(semester: semester)), CGSize(width: 520, height: 330)),
            ("76-neues-schuljahr", AnyView(SemesterEditor(semester: nil, mode: .school)), CGSize(width: 480, height: 760)),
            ("77-pruefung", AnyView(ExamEditor(exam: semester.allExams[1], semester: semester, course: math)), CGSize(width: 480, height: 760)),
            ("78-start", AnyView(WelcomeView(onCreate: { _ in }, onImport: {})), CGSize(width: 760, height: 480)),
            ("79-hausaufgabe", AnyView(HomeworkEditor(todo: nil, semester: semester, course: math, today: today)), CGSize(width: 480, height: 380)),
            ("80-menueleiste", AnyView(MenuBarContent(fixedToday: today)), CGSize(width: MenuBarContent.width, height: 620)),
            ("81-seitenleiste", AnyView(SidebarView(semester: semester, selection: .constant(.homework))), CGSize(width: 240, height: 480)),
            ("82-leer", AnyView(OverviewView(semester: empty, selection: .constant(.overview))), CGSize(width: 900, height: 900)),
            ("83-einstellungen", AnyView(SettingsView()), CGSize(width: 580, height: 620)),
            ("84-kalender", AnyView(CalendarPage(semester: semester, selection: .constant(.calendar))), CGSize(width: 1100, height: 800)),
            ("85-tagesplan", AnyView(DayPlanView(semester: semester, selection: .constant(.plan))), CGSize(width: 800, height: 900)),
        ]
        func render(_ pages: [(String, AnyView, CGSize)], suffix: String = "") {
            for (name, view, size) in pages {
                let stage = stage(view, size)
                stage.picture(name + suffix)
                stage.close()
            }
        }
        render(pages)
        // Dieselben Daten an der Uni: Hausaufgaben und Themengebiete sind weiter da.
        semester.mode = .university
        render([pages[0], pages[3], pages[11], pages[2]].map { ($0.0, $0.1, $0.2) }, suffix: "-uni")
    }

    @Test func theExampleFileImports() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "setup/beispiel-schule.json")
        let example = try #require(try BackupMapper.importFile(try BackupCodec.decode(try Data(contentsOf: url)), into: context, replacing: false).first)
        #expect(example.mode == .school && example.openHomework.count == 3 && example.allExams.map(\.liveTopics.count) == [2, 4, 2, 3])
        #expect(example.overallAverage == 2.25)   // Mathe: (3 + (2 + 1) / 2) / 2
    }

    /// Im ganzen Hauptfenster hin und her, wie über das Menü oben links.
    @Test func switchingInTheOpenWindow() throws {
        let before = try contents(semester)
        let stage = stage(ContentView(), CGSize(width: 1100, height: 800))
        defer { stage.close() }
        for (step, mode) in [StudyMode.school, .university, .school].enumerated() {
            semester.mode = mode
            stage.settle(0.6)
            stage.picture("90-fenster-\(step)-\(mode.rawValue)")
        }
        PageLink.shared.page = .homework
        stage.settle(0.6)
        stage.picture("93-fenster-hausaufgaben")
        #expect(try contents(semester) == before)
    }

    /// Eintragen mit echten Tasten: Fach steht fest, Text tippen, ↩.
    @Test func typingAddsHomework() throws {
        let stage = stage(HomeworkEntry(semester: semester, fixedCourse: math).padding(20), CGSize(width: 600, height: 120))
        defer { stage.close() }
        stage.window.makeKey()
        stage.click(CGPoint(x: 200, y: 32))
        let editor = try #require(stage.window.firstResponder as? NSTextView, "Feld nicht getroffen")
        editor.insertText("S. 40 Nr. 2", replacementRange: NSRange(location: NSNotFound, length: 0))
        stage.settle()
        editor.insertNewline(nil)
        stage.settle(0.5)
        let added = try #require(math.homework.first { $0.text == "S. 40 Nr. 2" }, "nicht angelegt")
        #expect(added.dueDate == day("2026-11-11"))
    }

    /// Eine eingefügte Liste ergibt ein Thema je Zeile.
    @Test func pastingAListAddsTopics() throws {
        var received: [String] = []
        let stage = stage(NewTopicField { received += Course.topicNames(in: $0) }.padding(20), CGSize(width: 500, height: 120))
        defer { stage.close() }
        stage.window.makeKey()
        stage.click(CGPoint(x: 200, y: 30))
        let editor = try #require(stage.window.firstResponder as? NSTextView, "Feld nicht getroffen")
        editor.insertText("Optik\nMechanik\nWärme", replacementRange: NSRange(location: NSNotFound, length: 0))
        stage.settle(0.5)
        #expect(received == ["Optik", "Mechanik", "Wärme"])
    }
}

private extension Course {
    @MainActor
    func addExamForTest(_ day: Date, _ semester: Semester, _ context: ModelContext) {
        semester.addExam(title: name, date: day, course: self, kind: .exam, in: context)
    }
}
