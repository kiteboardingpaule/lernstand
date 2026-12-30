import SemesterCore
import SwiftData
import SwiftUI

/// Rahmen für alle Editor-Sheets: Titel, Formular, Abbrechen/Sichern.
struct EditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let onSave: () -> Void
    var idealHeight: CGFloat = 620
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .padding(.top, 16)
            Form { content }
                .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sichern") {
                    onSave()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 480)
        .frame(minHeight: 300, idealHeight: idealHeight)
    }
}

// MARK: Semester

struct SemesterEditor: View {
    let semester: Semester?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var start: Date
    @State private var end: Date
    @State private var breaks: [EditableRange]
    @State private var confirmDelete = false
    @State private var mode: StudyMode
    /// Nur beim Anlegen eines Schuljahrs.
    @State private var subjects: [String] = []

    /// Mit eigener Kennung: Beim Löschen einer Zeile über den Index greifen die Datumsfelder sonst ins Leere.
    private struct EditableRange: Identifiable {
        let id = UUID()
        var start: Date
        var end: Date
    }

    init(semester: Semester?, mode: StudyMode = .university) {
        self.semester = semester
        let mode = semester?.mode ?? mode
        _mode = State(initialValue: mode)
        let defaults = Self.defaults(for: .now, mode: mode)
        _name = State(initialValue: semester?.name ?? defaults.name)
        _start = State(initialValue: semester?.startDate ?? defaults.start)
        _end = State(initialValue: semester?.endDate ?? defaults.end)
        _breaks = State(initialValue: (semester?.breaks ?? defaults.breaks).map { EditableRange(start: $0.start, end: $0.end) })
    }

    var body: some View {
        EditorSheet(title: semester == nil ? mode.newTerm : "\(mode.term) bearbeiten",
                    canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty && start <= end && breaks.allSatisfy { $0.start <= $0.end },
                    onSave: save) {
            Section {
                Picker("Modus", selection: Binding(get: { mode }, set: changeMode)) {
                    ForEach(StudyMode.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("Name", text: $name, prompt: Text(mode == .school ? "Schuljahr 26/27" : "WS 26/27"))
                DatePicker(mode.termStart, selection: $start, displayedComponents: .date)
                DatePicker(mode.termEnd, selection: $end, displayedComponents: .date)
            } footer: {
                if semester != nil {
                    Text("Den Modus kannst du jederzeit wechseln, alle Daten bleiben.")
                }
            }
            if semester == nil, mode == .school {
                Section {
                    SubjectPicker(selection: $subjects)
                } header: {
                    Text("Deine Fächer")
                } footer: {
                    Text("Klick alles an, was du hast. Ändern geht später jederzeit.")
                }
            }
            Section {
                ForEach($breaks) { $range in
                    HStack {
                        DatePicker("Von", selection: $range.start, displayedComponents: .date)
                            .labelsHidden()
                        Text("bis")
                        DatePicker("Bis", selection: $range.end, displayedComponents: .date)
                            .labelsHidden()
                        if range.start > range.end {
                            Text("Ende liegt vor dem Anfang")
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                        Spacer()
                        Button { breaks.removeAll { $0.id == range.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Zeitraum entfernen")
                    }
                }
                Button("Zeitraum hinzufügen") {
                    breaks.append(EditableRange(start: start, end: Calendar.semester.date(byAdding: .day, value: 6, to: start)!))
                }
            } header: {
                Text(mode.breaks)
            } footer: {
                Text(mode == .school
                     ? "„Bis zur nächsten Stunde“ überspringt diese Tage. Trag deine Ferien ein, sie sind je nach Bundesland verschieden."
                     : "An diesen Tagen erzeugt die App keine Termine, z. B. über Weihnachten.")
            }
            if let semester {
                Section {
                    Button("\(mode.term) löschen …", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("„\(semester.name)“ mit allen Fächern löschen?", isPresented: $confirmDelete) {
                            Button("Löschen", role: .destructive) {
                                semester.remove()
                                dismiss()
                            }
                        }
                }
            }
        }
    }

    /// Beim Anlegen passt der Vorschlag mit, solange nichts daran geändert wurde. Bei einem vorhandenen Zeitraum bleibt alles andere stehen.
    private func changeMode(_ new: StudyMode) {
        let old = Self.defaults(for: .now, mode: mode)
        mode = new
        guard semester == nil, name == old.name, start == old.start, end == old.end else { return }
        let fresh = Self.defaults(for: .now, mode: new)
        name = fresh.name
        start = fresh.start
        end = fresh.end
        breaks = fresh.breaks.map { EditableRange(start: $0.start, end: $0.end) }
    }

    private func save() {
        let calendar = Calendar.semester
        let target = semester ?? Semester(name: name, startDate: start, endDate: end)
        if semester == nil { context.insert(target) }
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.startDate = calendar.startOfDay(for: start)
        target.endDate = calendar.startOfDay(for: end)
        target.breaks = breaks.map { DayRange(start: calendar.startOfDay(for: $0.start), end: calendar.startOfDay(for: $0.end)) }
        target.mode = mode
        if semester == nil {
            if mode == .school {
                target.applySchoolDefaults()
                target.addCourses(named: subjects, in: context)
            }
            target.activate(in: context)
        } else {
            target.rebuildAllChannels(in: context)
        }
    }

    /// Vorschlag nach typischem Semesterrhythmus: WS Mitte Okt.–Mitte Feb., SS Mitte Apr.–Ende Juli.
    /// Das Schuljahr läuft überall vom 1. August bis 31. Juli, egal wann die Ferien liegen.
    static func defaults(for date: Date, mode: StudyMode = .university) -> (name: String, start: Date, end: Date, breaks: [DayRange]) {
        let calendar = Calendar.semester
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }

        if mode == .school {
            let startYear = month >= 8 ? year : year - 1
            return ("Schuljahr \(startYear % 100)/\((startYear + 1) % 100)", day(startYear, 8, 1), day(startYear + 1, 7, 31),
                    [DayRange(start: day(startYear, 12, 24), end: day(startYear + 1, 1, 6))])
        }
        if (4...8).contains(month) {
            return ("SS \(year % 100)", day(year, 4, 13), day(year, 7, 24), [])
        }
        let startYear = month >= 9 ? year : year - 1
        let name = "WS \(startYear % 100)/\((startYear + 1) % 100)"
        let christmas = DayRange(start: day(startYear, 12, 24), end: day(startYear + 1, 1, 6))
        return (name, day(startYear, 10, 12), day(startYear + 1, 2, 12), [christmas])
    }
}

// MARK: Fach

struct CourseEditor: View {
    let course: Course?
    let semester: Semester?
    let onCreate: (Course) -> Void

    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var shortName: String
    @State private var color: Color
    @State private var ects: Int
    @State private var lessons: [Int]

    private var isSchool: Bool { semester?.mode == .school }

    init(course: Course?, semester: Semester?, onCreate: @escaping (Course) -> Void) {
        self.course = course
        self.semester = semester
        self.onCreate = onCreate
        _name = State(initialValue: course?.name ?? "")
        _shortName = State(initialValue: course?.shortName ?? "")
        _color = State(initialValue: course?.color ?? Color(hex: semester?.nextCourseColor ?? Palette.color(at: 0))!)
        _ects = State(initialValue: course?.ects ?? 0)
        _lessons = State(initialValue: course?.lessonWeekdays ?? [])
    }

    var body: some View {
        EditorSheet(title: course == nil ? "Neues Fach" : "Fach bearbeiten",
                    canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty,
                    onSave: save) {
            Section {
                TextField("Name", text: $name, prompt: Text(isSchool ? "Mathe" : "Grundlagen der Turbomaschinen"))
                TextField("Kurzname", text: $shortName, prompt: Text(isSchool ? "M (optional)" : "Turbo (optional)"))
                // In der Schule nur, wenn schon etwas eingetragen ist.
                if !isSchool || ects > 0 {
                    Stepper(value: $ects, in: 0...30) {
                        Text(ects == 0 ? "ECTS: –" : "ECTS: \(ects)")
                    }
                }
            }
            if isSchool {
                Section {
                    LabeledContent("Unterricht am") { WeekdayButtons(weekdays: $lessons, color: color, name: name) }
                } footer: {
                    Text("Neue Hausaufgaben sind dann von selbst bis zur nächsten Stunde fällig.")
                }
            }
            Section("Farbe") {
                HStack(spacing: 8) {
                    ForEach(Palette.hexes, id: \.self) { hex in
                        let swatch = Color(hex: hex)!
                        Button { color = swatch } label: {
                            Circle()
                                .fill(swatch)
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(.primary, lineWidth: color.hexString == hex ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    ColorPicker("Eigene", selection: $color, supportsOpacity: false)
                        .labelsHidden()
                }
            }
        }
    }

    private func save() {
        let target = course ?? Course(name: name, colorHex: color.hexString, sortOrder: semester?.nextCourseSortOrder ?? 0)
        if course == nil {
            context.insert(target)
            target.semester = semester
        }
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.shortName = shortName.trimmingCharacters(in: .whitespaces)
        target.colorHex = color.hexString
        target.ects = ects
        target.lessonWeekdays = lessons
        if course == nil { onCreate(target) }
    }
}

// MARK: Hausaufgabe

struct HomeworkEditor: View {
    let todo: TodoItem?
    let semester: Semester?
    let today: Date

    @Environment(\.modelContext) private var context
    @State private var course: Course?
    @State private var text: String
    @State private var hasDue: Bool
    @State private var due: Date
    /// Solange kein Tag gewählt ist, folgt er dem Fach.
    @State private var isDueChosen: Bool

    init(todo: TodoItem?, semester: Semester?, course: Course?, today: Date) {
        self.todo = todo
        self.semester = semester
        self.today = today
        _course = State(initialValue: course)
        _text = State(initialValue: todo?.text ?? "")
        _hasDue = State(initialValue: todo == nil || todo?.dueDate != nil)
        _due = State(initialValue: todo?.dueDate ?? semester?.suggestedDueDate(for: course, today: today) ?? today)
        _isDueChosen = State(initialValue: todo?.dueDate != nil)
    }

    var body: some View {
        EditorSheet(title: todo == nil ? "Neue Hausaufgabe" : "Hausaufgabe bearbeiten",
                    canSave: semester != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    onSave: save, idealHeight: 380) {
            Section {
                Picker("Fach", selection: $course) {
                    Text("Ohne Fach").tag(Course?.none)
                    ForEach(semester?.sortedCourses ?? []) { Text($0.name).tag(Optional($0)) }
                }
                TextField("Aufgabe", text: $text, prompt: Text("S. 34 Nr. 5 a–d"), axis: .vertical)
                    .lineLimit(1...4)
            }
            Section {
                Toggle("Mit Termin", isOn: $hasDue)
                if hasDue, let semester {
                    DatePicker("Fertig bis", selection: Binding(get: { due }, set: { due = $0; isDueChosen = true }), displayedComponents: .date)
                    HStack {
                        ForEach(DueSuggestion.all(for: course, in: semester, today: today)) { suggestion in
                            Button("\(suggestion.title) · \(DayFormat.short(suggestion.day))") { due = suggestion.day; isDueChosen = true }
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
        .onChange(of: course) {
            guard !isDueChosen, let semester else { return }
            due = semester.suggestedDueDate(for: course, today: today)
        }
    }

    private func save() {
        guard let semester else { return }
        let day = hasDue ? Calendar.semester.startOfDay(for: due) : nil
        guard let todo else {
            semester.addHomework(text, course: course, due: day, in: context)
            return
        }
        todo.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        todo.dueDate = day
        if todo.course !== course { todo.move(to: course, in: semester) }
    }
}

// MARK: Klausur

struct ExamEditor: View {
    let exam: Exam?
    let semester: Semester?

    @Environment(\.modelContext) private var context
    @State private var course: Course?
    @State private var title: String
    @State private var date: Date
    @State private var isTentative: Bool
    @State private var note: String
    @State private var kind: ExamKind
    @State private var topics: [DraftTopic]
    @State private var newTopics = ""

    /// Ein Themengebiet im Formular; mit `node`, wenn es schon gespeichert ist.
    private struct DraftTopic: Identifiable {
        let id = UUID()
        var node: Node?
        var text: String
    }

    private var isSchool: Bool { semester?.mode == .school }

    init(exam: Exam?, semester: Semester?, course: Course?) {
        self.exam = exam
        self.semester = semester
        // In der Schule sind Kurzarbeiten häufiger als Klausuren.
        _kind = State(initialValue: exam?.kind ?? (semester?.mode == .school ? .shortExam : .exam))
        _topics = State(initialValue: (exam?.liveTopics ?? []).map { DraftTopic(node: $0, text: $0.topic ?? "") })
        _course = State(initialValue: course)
        _title = State(initialValue: exam?.course == nil ? exam?.title ?? "" : "")
        let suggested = semester?.mode == .school ? Calendar.semester.date(byAdding: .day, value: 7, to: .now) : semester?.endDate
        _date = State(initialValue: exam?.date ?? suggested ?? .now)
        _isTentative = State(initialValue: exam?.isTentative ?? false)
        _note = State(initialValue: exam?.note ?? "")
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let noun = semester?.mode.exam ?? "Klausur"
        EditorSheet(title: exam == nil ? "Neue \(noun)" : "\(noun) bearbeiten",
                    canSave: course != nil || !trimmedTitle.isEmpty,
                    onSave: save) {
            Section {
                // An der Uni nur, wenn es keine gewöhnliche Klausur ist.
                if isSchool || kind != .exam {
                    Picker("Art", selection: $kind) {
                        ForEach(ExamKind.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                }
                Picker("Fach", selection: $course) {
                    Text("Ohne Fach").tag(Course?.none)
                    ForEach(semester?.sortedCourses ?? []) { course in
                        Text(course.name).tag(Optional(course))
                    }
                }
                if course == nil {
                    TextField("Name", text: $title, prompt: Text("z. B. IT3"))
                }
                DatePicker("Datum", selection: $date, displayedComponents: .date)
                Toggle("Termin steht noch nicht fest (voraussichtlich)", isOn: $isTentative)
            }
            if isSchool || !topics.isEmpty { topicSection }
            Section("Notiz") {
                TextField("Notiz", text: $note, prompt: Text("Uhrzeit, Raum, Hilfsmittel …"), axis: .vertical)
                    .lineLimit(2...5)
                    .labelsHidden()
            }
        }
    }

    private var topicSection: some View {
        Section {
            ForEach($topics) { $topic in
                HStack {
                    TextField("Thema", text: $topic.text).labelsHidden()
                    Button { topics.removeAll { $0.id == topic.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Thema löschen")
                }
            }
            if course == nil {
                Text("Wähl oben ein Fach, dann kannst du Themengebiete eintragen.").foregroundStyle(.secondary)
            } else {
                TextField("Neue Themen", text: $newTopics, prompt: Text("Eins je Zeile, z. B.\nBruchrechnung\nTerme und Gleichungen"), axis: .vertical)
                    .lineLimit(3...8)
                    .labelsHidden()
            }
        } header: {
            Text("Themengebiete")
        } footer: {
            Text("Eine Liste lässt sich einfügen: Jede Zeile wird ein Thema zum Abhaken. Der \(semester?.mode.catchUp ?? "Aufholplan") verteilt sie auf die Tage davor.")
        }
    }

    private func save() {
        let name = course?.name ?? trimmedTitle
        let target = exam ?? semester.map { $0.addExam(title: name, date: date, course: course, in: context) }
        guard let target else { return }
        target.title = name
        target.course = course
        target.date = Calendar.semester.startOfDay(for: date)
        target.isTentative = isTentative
        target.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        target.kind = kind
        saveTopics(of: target)
        // Die Note folgt ihrer Prüfung, auch in ein anderes Fach.
        if let grade = target.grade {
            if let course { grade.course = course }
            grade.copyFromExam()
        }
    }

    private func saveTopics(of exam: Exam) {
        let kept = Set(topics.compactMap { $0.node?.persistentModelID })
        for node in exam.liveTopics where !kept.contains(node.persistentModelID) { node.removeTopic() }
        for topic in topics {
            guard let node = topic.node else { continue }
            let text = topic.text.trimmingCharacters(in: .whitespaces)
            // Leer geräumt heißt nicht gelöscht, dafür gibt es das Minus.
            if !text.isEmpty, node.topic != text { node.topic = text }
            course?.adopt(node, in: context)
        }
        course?.addTopics(newTopics, exam: exam, in: context)
    }
}

// MARK: Kanal

struct ChannelEditor: View {
    let channel: Channel?
    let course: Course?

    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var kind: ChannelKind
    @State private var rules: [RecurrenceRule]
    @State private var hasFixedCount: Bool
    @State private var count: Int
    @State private var singleDeadlines: [SingleDeadline]
    @State private var shiftOnCancel: Bool
    // Fristen: erste Frist + Rhythmus; der Wochentag kommt aus dem Datum.
    @State private var deadlineMode: DeadlineMode
    @State private var firstDeadline: Date
    @State private var deadlineTime: TimeOfDay?
    @State private var deadlineInterval: Int
    @State private var deadlineRuleID: UUID
    private let replacedDeadlineRules: String?
    // Ohne Termin: Freigabe-Rhythmus, jeden Sonntag wird die Woche freigeschaltet.
    @State private var hasRelease: Bool
    @State private var releasePerWeek: Int
    @State private var releaseStartWeek: Int
    @State private var releaseIntervalWeeks: Int
    @State private var releaseGraceDays: Int

    /// Eine einzeln eingetragene Frist. Der Node hält Haken und Thema an ihr fest, auch wenn sich die Nummern ändern.
    private struct SingleDeadline: Identifiable {
        let id = UUID()
        var node: Node?
        var date: Date
    }

    enum DeadlineMode: Hashable {
        case rhythm
        case single
    }

    static let nameSuggestions = ["VL", "ZÜ", "TÜ", "Übung", "Ex", "Abgabe", "Video", "Kapitel"]

    init(channel: Channel?, course: Course?) {
        self.channel = channel
        self.course = course
        let existingRules = channel?.rules ?? []
        _name = State(initialValue: channel?.name ?? "VL")
        _kind = State(initialValue: channel?.kind ?? .regular)
        _rules = State(initialValue: channel == nil ? [RecurrenceRule(weekdays: [])] : existingRules)
        _hasFixedCount = State(initialValue: channel?.kind == .unscheduled || channel?.plannedCount != nil)
        _count = State(initialValue: channel?.plannedCount ?? channel?.sortedNodes.count ?? 13)
        let deadlineNodes = channel?.kind == .deadlines ? channel?.sortedNodes ?? [] : []
        _singleDeadlines = State(initialValue: deadlineNodes.compactMap { node in node.date.map { SingleDeadline(node: node, date: $0) } })
        _shiftOnCancel = State(initialValue: channel?.shiftOnCancel ?? AppSettings.defaultShiftOnCancel)
        _hasRelease = State(initialValue: (channel?.releasePerWeek ?? 0) > 0)
        _releasePerWeek = State(initialValue: max(1, channel?.releasePerWeek ?? 1))
        _releaseStartWeek = State(initialValue: channel?.releaseStartWeek ?? 1)
        _releaseIntervalWeeks = State(initialValue: max(1, channel?.releaseIntervalWeeks ?? 1))
        _releaseGraceDays = State(initialValue: max(0, channel?.releaseGraceDays ?? 7))

        let isDeadlines = channel?.kind == .deadlines
        let firstRule = isDeadlines ? existingRules.first : nil
        let hasSingleDeadlines = isDeadlines && existingRules.isEmpty && !(channel?.sortedNodes.isEmpty ?? true)
        let firstDate = firstRule?.startDate ?? channel?.sortedNodes.first?.date ?? Date.now
        _deadlineMode = State(initialValue: hasSingleDeadlines ? .single : .rhythm)
        _firstDeadline = State(initialValue: firstDate)
        _deadlineTime = State(initialValue: isDeadlines ? firstRule?.time : TimeOfDay(hour: 23, minute: 59))
        _deadlineInterval = State(initialValue: firstRule?.intervalWeeks ?? 2)
        _deadlineRuleID = State(initialValue: firstRule?.id ?? UUID())

        // Alte Fristen-Regeln, die nicht in „erste Frist + Rhythmus“ passen.
        let calendar = Calendar.semester
        let fitsForm = existingRules.count <= 1 && (firstRule.map { rule in
            rule.weekdays.count == 1 && rule.startDate.map { calendar.isoWeekday(of: $0) == rule.weekdays[0] } == true
        } ?? true)
        replacedDeadlineRules = isDeadlines && !fitsForm
            ? "Bisher: \(existingRules.map(Channel.describe).joined(separator: " · ")) – beim Sichern gilt nur noch der Rhythmus oben."
            : nil
    }

    private var semesterCalendar: SemesterCalendar? { course?.semester?.calendar }

    /// Die Regeln, die beim Sichern gelten; Regeltermine ohne Wochentag zählen nicht.
    private var effectiveRules: [RecurrenceRule] {
        switch kind {
        case .regular: rules.filter { !$0.weekdays.isEmpty }
        case .deadlines: deadlineMode == .rhythm ? [deadlineRule] : []
        case .unscheduled: []
        }
    }

    private var deadlineRule: RecurrenceRule {
        let start = Calendar.semester.startOfDay(for: firstDeadline)
        return RecurrenceRule(id: deadlineRuleID, weekdays: [Calendar.semester.isoWeekday(of: start)],
                              intervalWeeks: deadlineInterval, startDate: start, time: deadlineTime)
    }

    private var usesSingleDeadlines: Bool { kind == .deadlines && deadlineMode == .single }

    private var effectiveCount: Int? {
        kind == .unscheduled || hasFixedCount ? count : nil
    }

    private var previewSlots: [ScheduledSlot?] {
        guard let semesterCalendar else { return [] }
        let usesShifting = shiftOnCancel && !effectiveRules.isEmpty
        return ChannelPlanner.slots(kind: kind, rules: effectiveRules, count: effectiveCount,
                                    cancelled: usesShifting ? channel?.cancelledDates ?? [] : [],
                                    extra: effectiveRules.isEmpty ? [] : channel?.extraDates ?? [],
                                    manualDates: singleDeadlines.map(\.date),
                                    releasePerWeek: kind == .unscheduled && hasRelease ? releasePerWeek : 0,
                                    releaseStartWeek: releaseStartWeek, releaseIntervalWeeks: releaseIntervalWeeks,
                                    in: semesterCalendar)
    }

    /// Erledigte Nodes, die durch die neue Anzahl wegfallen würden.
    private var lostDoneCount: Int {
        let done = (channel?.sortedNodes ?? []).filter(\.isDone)
        if usesSingleDeadlines {
            let kept = Set(singleDeadlines.compactMap { $0.node?.persistentModelID })
            return done.filter { !kept.contains($0.persistentModelID) }.count
        }
        // Bei fester Anzahl bleiben Nodes auch dann stehen, wenn die Termine nicht reichen.
        let newCount = max(previewSlots.count, effectiveCount ?? 0)
        return done.filter { $0.index > newCount }.count
    }

    var body: some View {
        EditorSheet(title: channel == nil ? "Neuer Kanal" : "Kanal bearbeiten",
                    canSave: canSave,
                    onSave: save) {
            Section {
                TextField("Name", text: $name)
                HStack(spacing: 6) {
                    ForEach(Self.nameSuggestions, id: \.self) { suggestion in
                        Button(suggestion) { applySuggestion(suggestion) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                Picker("Art", selection: $kind) {
                    ForEach(ChannelKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            switch kind {
            case .regular:
                rulesSections
                countSection
                cancelSection
            case .deadlines:
                deadlineSections
                if deadlineMode == .rhythm {
                    countSection
                    cancelSection
                }
            case .unscheduled:
                unscheduledSection
            }

            if lostDoneCount > 0 {
                Text("Achtung: \(counted(lostDoneCount, "erledigter Termin fällt", "erledigte Termine fallen")) weg.")
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var rulesSections: some View {
        ForEach($rules) { $rule in
            Section {
                RuleEditor(rule: $rule, semester: semesterCalendar)
            } header: {
                HStack {
                    Text("Regeltermin")
                    Spacer()
                    Button { rules.removeAll { $0.id == rule.id } } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Regel entfernen")
                }
            }
        }
        Section {
            Button("Regeltermin hinzufügen") {
                rules.append(RecurrenceRule(weekdays: []))
            }
        }
    }

    @ViewBuilder
    private var deadlineSections: some View {
        Section {
            Picker("Fristen", selection: $deadlineMode) {
                Text("Im Rhythmus").tag(DeadlineMode.rhythm)
                Text("Einzeln eintragen").tag(DeadlineMode.single)
            }
            .pickerStyle(.segmented)
        }
        if deadlineMode == .rhythm {
            Section {
                DatePicker("Erste Frist", selection: $firstDeadline, displayedComponents: .date)
                TimeField(title: "Uhrzeit", time: $deadlineTime, defaultTime: TimeOfDay(hour: 23, minute: 59))
                Picker("Danach", selection: $deadlineInterval) {
                    Text("jede Woche").tag(1)
                    Text("alle 2 Wochen").tag(2)
                    Text("alle 3 Wochen").tag(3)
                    Text("alle 4 Wochen").tag(4)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ab der ersten Frist im gewählten Abstand, am selben Wochentag. Fristen in der vorlesungsfreien Zeit entfallen. Einzelne Fristen verschiebst du danach per Klick auf die Abgabe.")
                    if let replacedDeadlineRules {
                        Text(replacedDeadlineRules).foregroundStyle(.orange)
                    }
                }
            }
        } else {
            manualDeadlinesSection
        }
    }

    private var manualDeadlinesSection: some View {
        Section {
            ForEach($singleDeadlines) { $deadline in
                HStack {
                    DatePicker(label(for: deadline), selection: $deadline.date, displayedComponents: .date)
                    Button { singleDeadlines.removeAll { $0.id == deadline.id } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Frist entfernen")
                }
            }
            Button("Einzelne Frist hinzufügen") {
                let last = singleDeadlines.map(\.date).max() ?? Date.now
                singleDeadlines.append(SingleDeadline(date: Calendar.semester.date(byAdding: .day, value: 14, to: last)!))
            }
        } header: {
            Text("Einzelne Fristen")
        } footer: {
            Text("Nummeriert wird nach Datum. Nicht erledigte Fristen in der Vergangenheit zählen zum Rückstand.")
        }
    }

    /// „Abgabe 2 · Thema“, mit der Nummer, die die Frist nach dem Datum bekommt.
    private func label(for deadline: SingleDeadline) -> String {
        let position = singleDeadlines.sorted { $0.date < $1.date }.firstIndex { $0.id == deadline.id } ?? 0
        return "\(name) \(position + 1)" + (deadline.node?.trimmedTopic.map { " · \($0)" } ?? "")
    }

    private var countSection: some View {
        Section {
            Toggle("Feste Anzahl", isOn: $hasFixedCount)
            if hasFixedCount {
                Stepper(value: $count, in: 1...80) { Text("Anzahl: \(count)") }
            }
        } footer: {
            previewText
        }
    }

    private var cancelSection: some View {
        Section {
            Toggle("Ausfall verschiebt Nummern", isOn: $shiftOnCancel)
                .disabled(effectiveRules.isEmpty)
        } footer: {
            Text(shiftOnCancel
                 ? "Fällt \(name) 5 aus, rückt \(name) 5 mit Thema und Notiz auf den nächsten Termin. Der ausgefallene Tag bleibt als Markierung in der Kette."
                 : "Fällt \(name) 5 aus, bleibt er als „ausgefallen“ stehen und zählt nicht mehr mit.")
        }
    }

    private var unscheduledSection: some View {
        Section {
            Stepper(value: $count, in: 1...100) { Text("Anzahl: \(count)") }
            Toggle("Freigabe-Rhythmus", isOn: $hasRelease)
            if hasRelease {
                Picker("Rhythmus", selection: $releaseIntervalWeeks) {
                    Text("Jede Woche").tag(1)
                    ForEach(2...4, id: \.self) { Text("Alle \($0) Wochen").tag($0) }
                }
                Stepper(value: $releasePerWeek, in: 1...10) {
                    Text(releaseIntervalWeeks > 1 ? "\(releasePerWeek) pro Freigabe" : "\(releasePerWeek) pro Woche")
                }
                Stepper(value: $releaseStartWeek, in: 1...max(1, semesterCalendar?.weekCount ?? 20)) {
                    Text("Ab Woche \(releaseStartWeek)")
                }
                Stepper(value: $releaseGraceDays, in: 0...28) {
                    Text(releaseGraceDays == 0 ? "Kein Puffer" : "Puffer: \(releaseGraceDays) Tage")
                }
            }
        } footer: {
            if hasRelease {
                VStack(alignment: .leading, spacing: 4) {
                    Text(releaseExplanation)
                    releasePreview
                }
            } else {
                Text("Z. B. Videos, Kapitel oder Blätter ohne festen Termin. Zählt zum Fortschritt, aber nie zum Rückstand.")
            }
        }
    }

    private var releaseExplanation: String {
        let rhythm = releaseIntervalWeeks > 1
            ? "Jeden \(releaseIntervalWeeks). Sonntag wird freigeschaltet, zum ersten Mal am Ende von Woche \(releaseStartWeek)."
            : "Jeden Sonntag wird die Woche freigeschaltet."
        var backlog = releaseGraceDays == 0
            ? "Was nicht abgehakt ist, zählt ab Montag zum Rückstand."
            : "Was nicht abgehakt ist, zählt nach \(releaseGraceDays) Tagen Puffer zum Rückstand."
        if let first = previewSlots.compactMap({ $0?.date }).first {
            let start = NodeStatus.overdueStart(for: first, graceDays: releaseGraceDays)
            backlog += " Freigabe \(DayFormat.short(first)) → Rückstand ab \(DayFormat.short(start))."
        }
        return [rhythm, backlog, "Wochen ganz in der vorlesungsfreien Zeit schalten nichts frei."].joined(separator: " ")
    }

    private var releasePreview: some View {
        let slots = previewSlots
        let dates = slots.compactMap { $0?.date }
        let undated = slots.count - dates.count
        return Group {
            if let first = dates.first, let last = dates.last {
                Text("Erste Freigabe \(DayFormat.short(first)), letzte \(DayFormat.short(last))"
                     + (undated > 0 ? " · \(undated) passen nicht mehr ins Semester" : ""))
            } else {
                Text("Keine Freigabe im Semester.")
            }
        }
    }

    private var previewText: some View {
        let dates = previewSlots.compactMap { $0?.date }
        return Group {
            if kind == .regular && effectiveRules.isEmpty {
                Text("Wähl in einem Regeltermin mindestens einen Wochentag.")
            } else if let first = dates.first, let last = dates.last {
                let missing = hasFixedCount && dates.count < count
                Text("\(counted(dates.count, "Termin", "Termine")): \(DayFormat.short(first)) – \(DayFormat.short(last))"
                     + (missing ? " · nur \(dates.count) von \(count) passen in den Zeitraum" : ""))
            } else {
                Text("Keine Termine im gewählten Zeitraum.")
            }
        }
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, course != nil else { return false }
        switch kind {
        case .regular: return !effectiveRules.isEmpty
        case .unscheduled: return count > 0
        case .deadlines: return true
        }
    }

    private func applySuggestion(_ suggestion: String) {
        name = suggestion
        switch suggestion {
        case "Abgabe":
            kind = .deadlines
        case "Video", "Kapitel":
            kind = .unscheduled
        default:
            break
        }
    }

    private func save() {
        guard let course else { return }
        let target = channel ?? Channel(name: name, kind: kind, sortOrder: course.nextChannelSortOrder)
        if channel == nil {
            context.insert(target)
            target.course = course
        }
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.kind = kind
        target.rules = effectiveRules
        target.plannedCount = usesSingleDeadlines ? nil : effectiveCount
        target.shiftOnCancel = shiftOnCancel
        target.releasePerWeek = kind == .unscheduled && hasRelease ? releasePerWeek : 0
        target.releaseStartWeek = releaseStartWeek
        target.releaseIntervalWeeks = releaseIntervalWeeks
        target.releaseGraceDays = releaseGraceDays
        if usesSingleDeadlines {
            target.setSingleDeadlines(singleDeadlines.map { ($0.node, $0.date) }, in: context)
        } else {
            target.rebuildNodes(in: context)
        }
    }
}

/// Ein Regeltermin: Wochentage, Rhythmus, optional Zeitraum und Uhrzeit.
private struct RuleEditor: View {
    @Binding var rule: RecurrenceRule
    let semester: SemesterCalendar?

    @AppStorage(AppSettings.weekStartsOnSundayKey) private var startsOnSunday = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Calendar.displayedWeekdays(startingOnSunday: startsOnSunday), id: \.self) { weekday in
                Toggle(DayFormat.weekdays([weekday]), isOn: Binding(
                    get: { rule.weekdays.contains(weekday) },
                    set: { isOn in
                        if isOn { rule.weekdays = (rule.weekdays + [weekday]).sorted() }
                        else { rule.weekdays.removeAll { $0 == weekday } }
                    }
                ))
                .toggleStyle(.button)
            }
        }

        Picker("Rhythmus", selection: $rule.intervalWeeks) {
            Text("wöchentlich").tag(1)
            Text("14-tägig").tag(2)
            Text("alle 3 Wochen").tag(3)
            Text("alle 4 Wochen").tag(4)
        }

        TimeField(title: "Uhrzeit", time: $rule.time, defaultTime: TimeOfDay(hour: 10, minute: 0))

        Toggle("Eigener Zeitraum", isOn: Binding(
            get: { rule.startDate != nil || rule.endDate != nil },
            set: { isOn in
                rule.startDate = isOn ? semester?.start ?? .now : nil
                rule.endDate = isOn ? semester?.end ?? .now : nil
            }
        ))
        if rule.startDate != nil || rule.endDate != nil {
            DatePicker("Von", selection: Binding(
                get: { rule.startDate ?? semester?.start ?? .now },
                set: { rule.startDate = Calendar.semester.startOfDay(for: $0) }
            ), displayedComponents: .date)
            DatePicker("Bis", selection: Binding(
                get: { rule.endDate ?? semester?.end ?? .now },
                set: { rule.endDate = Calendar.semester.startOfDay(for: $0) }
            ), displayedComponents: .date)
        }
    }
}

/// Schalter für eine optionale Uhrzeit, darunter die Uhrzeit selbst.
private struct TimeField: View {
    let title: String
    @Binding var time: TimeOfDay?
    let defaultTime: TimeOfDay

    var body: some View {
        Toggle(title, isOn: Binding(get: { time != nil }, set: { time = $0 ? defaultTime : nil }))
        if let current = time {
            DatePicker("Um", selection: Binding(
                get: { Calendar.semester.date(bySettingHour: current.hour, minute: current.minute, second: 0, of: .now) ?? .now },
                set: { newValue in
                    let parts = Calendar.semester.dateComponents([.hour, .minute], from: newValue)
                    time = TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)
        }
    }
}
