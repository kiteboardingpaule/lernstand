import SemesterCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case overview
    case homework
    case exams
    case grades
    case deadlines
    case plan
    case calendar
    case catchUp
    case general
    case course(Course)
}

enum SheetKind: Identifiable {
    case newSemester(StudyMode)
    case editSemester(Semester)
    case newCourse(Semester)
    case editCourse(Course)
    case newChannel(Course)
    case editChannel(Channel)
    case importTopics(Channel)
    /// Neue Klausur, optional schon mit Fach.
    case newExam(Semester, Course?)
    case editExam(Exam)
    /// Neue Hausaufgabe, optional schon mit Fach.
    case newHomework(Semester, Course?)
    case editHomework(TodoItem)
    /// Neue Note, optional schon zu einer Prüfung.
    case newGrade(Course, Exam?)
    case editGrade(Grade)
    /// Was im Fach wie viel zählt.
    case gradeWeighting(Course)
    /// Welches Fach an welchen Tagen.
    case timetable(Semester)
    /// Fokus-Modus für einen Tag.
    case focus(Semester, Date)
    /// Lernzeiten und Abgleich mit dem Kalender.
    case calendarSync(Semester)

    var id: String {
        switch self {
        case .newSemester: "newSemester"
        case .editSemester(let semester): "editSemester-\(semester.persistentModelID.hashValue)"
        case .newCourse(let semester): "newCourse-\(semester.persistentModelID.hashValue)"
        case .editCourse(let course): "editCourse-\(course.persistentModelID.hashValue)"
        case .newChannel(let course): "newChannel-\(course.persistentModelID.hashValue)"
        case .editChannel(let channel): "editChannel-\(channel.persistentModelID.hashValue)"
        case .importTopics(let channel): "importTopics-\(channel.persistentModelID.hashValue)"
        case .newExam(let semester, _): "newExam-\(semester.persistentModelID.hashValue)"
        case .editExam(let exam): "editExam-\(exam.persistentModelID.hashValue)"
        case .newHomework(let semester, _): "newHomework-\(semester.persistentModelID.hashValue)"
        case .editHomework(let todo): "editHomework-\(todo.persistentModelID.hashValue)"
        case .newGrade(let course, let exam): "newGrade-\(course.persistentModelID.hashValue)-\(exam?.persistentModelID.hashValue ?? 0)"
        case .editGrade(let grade): "editGrade-\(grade.persistentModelID.hashValue)"
        case .gradeWeighting(let course): "gradeWeighting-\(course.persistentModelID.hashValue)"
        case .timetable(let semester): "timetable-\(semester.persistentModelID.hashValue)"
        case .focus(_, let day): "focus-\(day.timeIntervalSinceReferenceDate)"
        case .calendarSync(let semester): "calendarSync-\(semester.persistentModelID.hashValue)"
        }
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<Semester> { $0.removedAt == nil }, sort: \Semester.startDate, order: .reverse) private var semesters: [Semester]

    @State private var selection: SidebarItem? = .overview
    @State private var today = Date.now
    @State private var sheet: SheetKind?

    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportDocument = BackupDocument()
    @State private var pendingImport: BackupFile?
    @State private var errorMessage: String?
    @State private var patchSummary: String?

    private var activeSemester: Semester? {
        semesters.first(where: \.isActive) ?? semesters.first
    }

    // In Teile zerlegt, damit der Compiler die Modifier-Kette in vertretbarer Zeit prüft.
    var body: some View {
        withLifecycle(withBackupHandling(withPresentation(mainContent)))
    }

    @ViewBuilder
    private var mainContent: some View {
        if let semester = activeSemester {
            NavigationSplitView {
                SidebarView(semester: semester, selection: $selection)
                    .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            } detail: {
                detail(for: semester)
                    .navigationSubtitle(AppSettings.isBeta ? "Beta mit eigenen Daten" : "")
            }
            .toolbar { toolbar(for: semester) }
        } else {
            WelcomeView(
                onCreate: { sheet = .newSemester($0) },
                onImport: { isImporting = true }
            )
        }
    }

    private func withPresentation(_ content: some View) -> some View {
        content
            .environment(\.today, today)
            .environment(\.studyMode, activeSemester?.mode ?? .university)
            .environment(\.presentSheet, { sheet = $0 })
            .sheet(item: $sheet) { kind in
                sheetContent(kind)
                    .environment(\.today, today)
                    .environment(\.studyMode, activeSemester?.mode ?? .university)
            }
            .alert("Fehler", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: {
                Text(errorMessage ?? "")
            }
            .alert("Ergänzung übernommen", isPresented: Binding(get: { patchSummary != nil }, set: { if !$0 { patchSummary = nil } })) {
                Button("OK") {}
            } message: {
                Text((patchSummary ?? "") + " Mit ⌘Z lässt sich das rückgängig machen.")
            }
    }

    private func withBackupHandling(_ content: some View) -> some View {
        content
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                loadImport(result)
            }
            .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .json,
                          defaultFilename: "Semester-Progress-\(BackupCodec.dayString(.now)).json") { result in
                if case .failure(let error) = result { errorMessage = error.localizedDescription }
            }
            .confirmationDialog("Import", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                                presenting: pendingImport) { file in
                Button("Hinzufügen") { runImport(file, replacing: false) }
                Button("Alles ersetzen", role: .destructive) { runImport(file, replacing: true) }
                Button("Abbrechen", role: .cancel) {}
            } message: { file in
                Text("\(counted(file.semesters.count, "Zeitraum", "Zeiträume")) (Semester oder Schuljahr) in der Datei. Zu den vorhandenen Daten hinzufügen oder alles ersetzen?")
            }
            .focusedSceneValue(\.appActions, AppActions(
                importBackup: { isImporting = true },
                exportBackup: startExport,
                newCourse: { if let semester = activeSemester { sheet = .newCourse(semester) } },
                newHomework: { if let semester = activeSemester { sheet = .newHomework(semester, nil) } },
                newExam: { if let semester = activeSemester { sheet = .newExam(semester, nil) } }
            ))
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            // Alles hängt nur am Tag: bei Tageswechsel und Aufwachen, zur Sicherheit alle 5 Minuten geprüft.
            .onChange(of: DayClock.shared.today) { _, now in today = now }
            .onChange(of: Calendar.semester.startOfDay(for: today)) { DailyRoutine.run(today: today) }
            .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { now in
                if !Calendar.semester.isDate(now, inSameDayAs: today) { today = now }
            }
            .onChange(of: activeSemester?.persistentModelID) {
                selection = .overview
            }
            // Manche Seiten gibt es nur in einem der beiden Modi.
            .onChange(of: activeSemester?.modeRaw) { selection = .overview }
            .onChange(of: PageLink.shared.page, initial: true) { _, page in
                guard let page else { return }
                selection = page
                PageLink.shared.page = nil
            }
            // Klick auf die Adresse in einem Termin der Kalender-App.
            .onOpenURL { url in
                guard let semester = activeSemester, CalendarSync.key(of: url) != nil else { return }
                sheet = nil
                CalendarLink.shared.day = semester.day(for: url) ?? Calendar.semester.startOfDay(for: today)
                selection = .calendar
            }
            .task {
                Migration.run(in: context)
                DailyRoutine.start(in: context)
                UndoRecorder.shared.start(context, undoManager: undoManager)
                guard !AppSettings.isRunningTests else { return }
                await ReminderScheduler.requestAuthorization()
                await ReminderScheduler.refresh(in: context)
            }
            // Erinnerungen passend zum gespeicherten Stand (Abhaken, neue Fristen …) neu planen.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                guard !AppSettings.isRunningTests else { return }
                ReminderScheduler.scheduleRefresh(in: context)
            }
            // ⌘Z / Bearbeiten → Widerrufen: Änderungen am Datenmodell beim Fenster registrieren.
            .onChange(of: undoManager) { UndoRecorder.shared.undoManager = undoManager }
    }

    @ViewBuilder
    private func detail(for semester: Semester) -> some View {
        switch selection {
        case .homework:
            HomeworkView(semester: semester)
        case .exams:
            ExamsView(semester: semester)
        case .grades:
            GradesView(semester: semester, selection: $selection)
        case .deadlines:
            DeadlinesView(semester: semester)
        case .plan:
            DayPlanView(semester: semester, selection: $selection)
        case .calendar:
            CalendarPage(semester: semester, selection: $selection)
        case .catchUp:
            CatchUpView(semester: semester, selection: $selection)
        case .general:
            GeneralTodosView(semester: semester, selection: $selection)
        case .course(let course) where course.semester === semester && course.isPresent:
            CourseView(course: course)
        default:
            OverviewView(semester: semester, selection: $selection)
        }
    }

    @ToolbarContentBuilder
    private func toolbar(for semester: Semester) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Picker(semester.mode.term, selection: Binding(
                    get: { semester.persistentModelID },
                    set: { id in semesters.first { $0.persistentModelID == id }?.activate(in: context) }
                )) {
                    ForEach(semesters) { Text($0.name).tag($0.persistentModelID) }
                }
                .pickerStyle(.inline)
                Divider()
                Button("\(semester.mode.term) bearbeiten …") { sheet = .editSemester(semester) }
                Button("\(semester.mode.newTerm) …") { sheet = .newSemester(semester.mode) }
                if semester.mode == .school {
                    Button("Stundenplan …") { sheet = .timetable(semester) }
                }
                Divider()
                Picker("Modus", selection: Binding(get: { semester.mode }, set: { mode in withAnimation(.snappy) { semester.mode = mode } })) {
                    ForEach(StudyMode.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(semester.name, systemImage: "calendar")
                    .labelStyle(.titleAndIcon)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { isImporting = true } label: {
                Label("Importieren", systemImage: "square.and.arrow.down")
            }
            .help("Backup oder Ergänzung importieren (⇧⌘I)")
        }
        ToolbarItem(placement: .primaryAction) {
            if semester.mode == .school {
                Menu {
                    Button("Hausaufgabe …") { sheet = .newHomework(semester, nil) }
                    Button("Prüfung …") { sheet = .newExam(semester, nil) }
                    Button("Fach …") { sheet = .newCourse(semester) }
                } label: {
                    Label("Hinzufügen", systemImage: "plus")
                }
                .help("Hausaufgabe, Prüfung oder Fach eintragen")
            } else {
                Button { sheet = .newCourse(semester) } label: {
                    Label("Fach hinzufügen", systemImage: "plus")
                }
                .help("Fach hinzufügen")
            }
        }
    }

    @ViewBuilder
    private func sheetContent(_ kind: SheetKind) -> some View {
        switch kind {
        case .newSemester(let mode): SemesterEditor(semester: nil, mode: mode)
        case .editSemester(let semester): SemesterEditor(semester: semester)
        case .newCourse(let semester): CourseEditor(course: nil, semester: semester) { selection = .course($0) }
        case .editCourse(let course): CourseEditor(course: course, semester: course.semester) { _ in }
        case .newChannel(let course): ChannelEditor(channel: nil, course: course)
        case .editChannel(let channel): ChannelEditor(channel: channel, course: channel.course)
        case .importTopics(let channel): TopicImportView(channel: channel)
        case .newExam(let semester, let course): ExamEditor(exam: nil, semester: semester, course: course)
        case .editExam(let exam): ExamEditor(exam: exam, semester: exam.semester, course: exam.liveCourse)
        case .newHomework(let semester, let course): HomeworkEditor(todo: nil, semester: semester, course: course, today: today)
        case .editHomework(let todo): HomeworkEditor(todo: todo, semester: todo.owningSemester, course: todo.course, today: today)
        case .newGrade(let course, let exam): GradeEditor(grade: nil, course: course, exam: exam, today: today)
        case .editGrade(let grade): GradeEditor(grade: grade, course: grade.course, exam: grade.liveExam, today: today)
        case .gradeWeighting(let course): GradeWeightingSheet(course: course)
        case .timetable(let semester): TimetableSheet(semester: semester)
        case .focus(let semester, let day): FocusView(semester: semester, day: day)
        case .calendarSync(let semester): CalendarSyncSheet(semester: semester)
        }
    }

    // MARK: Backup

    private func startExport() {
        do {
            exportDocument = BackupDocument(data: try BackupCodec.encode(BackupMapper.export(semesters)))
            isExporting = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            switch try BackupCodec.decodeAny(try Data(contentsOf: url)) {
            case .patch(let patch):
                patchSummary = PatchApplier.apply(patch, to: activeSemester, in: context).summary
            case .backup(let file) where semesters.isEmpty:
                runImport(file, replacing: false)
            case .backup(let file):
                pendingImport = file
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runImport(_ file: BackupFile, replacing: Bool) {
        do {
            try BackupMapper.importFile(file, into: context, replacing: replacing)
            selection = .overview
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data = Data()

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct WelcomeView: View {
    var onCreate: (StudyMode) -> Void
    var onImport: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "graduationcap")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("Lernstand")
                .font(.largeTitle.bold())
            Text("Wofür brauchst du die App? Umstellen kannst du das jederzeit, ohne dass etwas verloren geht.")
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                ForEach(StudyMode.allCases, id: \.self) { mode in ModeCard(mode: mode) { onCreate(mode) } }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 560)
            Button("Sicherung oder Setup-Datei importieren …", action: onImport)
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
