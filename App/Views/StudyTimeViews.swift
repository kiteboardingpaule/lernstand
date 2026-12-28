import SemesterCore
import SwiftData
import SwiftUI

extension Semester {
    /// Aufholplan-Einstellungen ändern, ohne sie jedes Mal von Hand zurückzuschreiben.
    func updateCatchUp(_ change: (inout CatchUpSettings) -> Void) {
        var settings = catchUp
        change(&settings)
        catchUp = settings
    }

    func updateCalendarSync(_ change: (inout CalendarSyncSettings) -> Void) {
        var settings = calendarSync
        change(&settings)
        calendarSync = settings
    }
}

/// Uhrzeit zum Eintippen, ohne Pfeile. Gespeichert wird nur Stunde und Minute.
struct ClockField: View {
    let label: String
    @Binding var time: TimeOfDay

    var body: some View {
        DatePicker(label, selection: Binding(
            get: { Calendar.semester.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? .now },
            set: { value in
                let parts = Calendar.semester.dateComponents([.hour, .minute], from: value)
                time = TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
        .datePickerStyle(.field)
        .labelsHidden()
        .fixedSize()
    }
}

/// „16:00 bis 18:00“
struct TimeRangeFields: View {
    @Binding var time: StudyTime

    var body: some View {
        HStack(spacing: 6) {
            // Der Beginn verschiebt den Termin, das Ende ändert die Dauer.
            ClockField(label: "Beginn", time: Binding(get: { time.start }, set: { time = StudyTime(start: $0, minutes: time.minutes) }))
            Text("bis")
            ClockField(label: "Ende", time: Binding(
                get: { TimeOfDay(minutes: (time.start.minutes + time.minutes) % (24 * 60)) },
                set: { end in
                    // Ein Ende vor dem Beginn meint den nächsten Tag, aber höchstens bis Mitternacht.
                    let minutes = end.minutes - time.start.minutes
                    time = StudyTime(start: time.start, minutes: minutes > 0 ? minutes : 24 * 60 - time.start.minutes)
                }
            ))
        }
    }
}

/// Zähler, dessen Pfeile stehen bleiben: Die Zahl hat feste Breite, und Text mit wechselnder Länge steht dahinter.
struct SteadyStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var suffix = ""
    var isStrong = false

    var body: some View {
        HStack(spacing: 5) {
            Text("\(value)")
                .monospacedDigit()
                .fontWeight(isStrong ? .semibold : .regular)
                .frame(width: 22, alignment: .trailing)
            Stepper(label, value: $value, in: range)
                .labelsHidden()
                .fixedSize()
            if !suffix.isEmpty { Text(suffix) }
        }
    }
}

/// Montag bis Sonntag: Lerntag, Menge und Lernzeit, jede Zeile für sich.
struct WeekdayPlanTable: View {
    let semester: Semester

    private static let names = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]

    static func name(_ weekday: Int) -> String { names[weekday - 1] }

    var body: some View {
        let plan = semester.catchUp
        let sync = semester.calendarSync
        Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 7) {
            GridRow {
                Text("Lerntag")
                Text("Menge").help("So viel verteilt der Aufholplan auf den Tag")
                Text("Lernzeit").help("Wann der Termin im Kalender steht")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            ForEach(1...7, id: \.self) { weekday in
                let isWorkday = plan.weekdays.contains(weekday)
                GridRow {
                    Toggle(Self.name(weekday), isOn: Binding(
                        get: { isWorkday },
                        set: { isOn in semester.updateCatchUp { if isOn { $0.weekdays.insert(weekday) } else { $0.weekdays.remove(weekday) } } }
                    ))
                    .toggleStyle(.checkbox)
                    // Mindestens ein Tag muss bleiben.
                    .disabled(plan.weekdays == [weekday])

                    // Bleibt auch an freien Tagen stehen, damit die Zeilen nicht springen.
                    SteadyStepper(label: "Menge am \(Self.name(weekday))", value: Binding(
                        get: { plan.amount(weekday: weekday) },
                        set: { value in semester.updateCatchUp { $0.setAmount(value, weekday: weekday) } }
                    ), range: 1...Semester.maxPerDay, isStrong: plan.weekdayAmounts[weekday] != nil)
                    .help(plan.weekdayAmounts[weekday] == nil ? "Wie die allgemeine Menge" : "Eigene Menge für diesen Wochentag")
                    .disabled(!isWorkday)
                    .opacity(isWorkday ? 1 : 0.35)

                    TimeRangeFields(time: Binding(
                        get: { sync.time(weekday: weekday) },
                        set: { value in semester.updateCalendarSync { $0.weekdays[weekday] = value } }
                    ))
                }
            }
        }
    }
}

/// Ein einzelner Tag: Lernzeit und Menge, abweichend vom Wochentag.
struct DayStudySettings: View {
    let semester: Semester
    let day: Date

    @Environment(\.modelContext) private var context
    @Environment(\.today) private var today

    var body: some View {
        let sync = semester.calendarSync
        let plan = semester.catchUp
        let time = sync.time(on: day)
        let amount = plan.amount(on: day)
        VStack(alignment: .leading, spacing: 10) {
            row("Lernzeit", isOwn: sync.hasOwnTime(on: day), reset: { set(nil) }) {
                TimeRangeFields(time: Binding(get: { time }, set: { set($0) }))
                    .disabled(sync.style == .allDay)
            }
            row("Aufholplan", isOwn: plan.hasOwnAmount(on: day), reset: { semester.updateCatchUp { $0.setAmount(nil, on: day) } }) {
                SteadyStepper(label: "Menge an diesem Tag", value: Binding(get: { amount }, set: { value in semester.updateCatchUp { $0.setAmount(value, on: day) } }),
                              range: 0...Semester.maxPerDay, suffix: amount == 1 ? "Sache" : "Sachen")
                    .help("So viel verteilt der Aufholplan auf diesen Tag, selbst Geplantes zählt mit")
            }
            Toggle("Diesen Tag im Kalender zeigen", isOn: Binding(get: { !sync.isOff(day) }, set: { isOn in semester.updateCalendarSync { $0.setOff(!isOn, on: day) } }))
                .toggleStyle(.checkbox)
                .disabled(!sync.isEnabled)
                .help(sync.isEnabled ? "Nur dieser Tag. Geplant bleibt alles." : "Der Abgleich mit dem Kalender ist ausgeschaltet")
            // Hinweise ganz unten und mit festem Platz: So rückt darüber nichts.
            notes(time: time, sync: sync, plan: plan)
                .font(.callout)
                .frame(minHeight: 22, alignment: .topLeading)
        }
    }

    private func row(_ title: String, isOwn: Bool, reset: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 76, alignment: .leading)
            content()
            Spacer(minLength: 0)
            Button("Wie sonst", action: reset)
                .buttonStyle(.link)
                .help("Zurück zu dem, was für diesen Wochentag gilt")
                .opacity(isOwn ? 1 : 0)
                .disabled(!isOwn)
        }
    }

    @ViewBuilder
    private func notes(time: StudyTime, sync: CalendarSyncSettings, plan: CatchUpSettings) -> some View {
        let hasBlock = semester.plan(on: day).contains { $0.studyTime == nil && !$0.isClosed && !$0.isLinkedDone }
        let conflicts = CalendarSync.shared.events(on: day).filter { $0.isBusy && CalendarPlanner.overlaps($0.interval, time.interval(on: day)) }
        if plan.isActive, semester.differs(from: preview(plan)) {
            HStack(spacing: 8) {
                Text("Der Aufholplan ist noch auf dem alten Stand.").foregroundStyle(.secondary)
                Button("Neu verteilen") { withAnimation(.snappy) { semester.applyCatchUp(preview(plan), today: today, in: context) } }
                    .controlSize(.small)
            }
        } else if hasBlock, sync.style != .allDay, !sync.isOff(day), let conflict = conflicts.first {
            HStack(spacing: 8) {
                Label("Überschneidet sich mit „\(conflict.title)“" + (conflicts.count > 1 ? " und \(conflicts.count - 1) mehr" : ""), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                let free = freeStart(for: time)
                Button(free.map { "Auf \($0.string) legen" } ?? "Keine freie Zeit") { if let free { set(StudyTime(start: free, minutes: time.minutes)) } }
                    .controlSize(.small)
                    .disabled(free == nil)
                    .help("Nächste freie Zeit am selben Tag zwischen 7 und 23 Uhr")
            }
        } else if !semester.plan(on: day).contains(where: { !$0.isClosed }) {
            Text("Noch nichts vorgenommen, deshalb steht hier noch kein Termin.").foregroundStyle(.secondary)
        }
    }

    private func preview(_ plan: CatchUpSettings) -> CatchUpPreview {
        semester.catchUpPreview(today: today, start: Semester.catchUpStart(today: today), settings: plan)
    }

    private func set(_ time: StudyTime?) {
        semester.updateCalendarSync { $0.setTime(time, on: day) }
    }

    private func freeStart(for time: StudyTime) -> TimeOfDay? {
        let busy = CalendarSync.shared.events(on: day).filter(\.isBusy).map(\.interval)
        return CalendarPlanner.freeStart(minutes: time.minutes, on: day, busy: busy, preferred: time.start, notBefore: .now)
    }
}

/// Alles zum Abgleich mit dem Kalender, in den Einstellungen und als Blatt auf der Kalenderseite.
struct CalendarSyncForm: View {
    let semester: Semester

    @Environment(\.today) private var today

    var body: some View {
        let sync = CalendarSync.shared
        let settings = semester.calendarSync
        Form {
            Section {
                Toggle("Lernzeiten in den Kalender eintragen", isOn: Binding(get: { settings.isEnabled }, set: setEnabled))
                if settings.isEnabled || sync.permission != .granted { status(sync, settings: settings) }
            } footer: {
                Text("Die App legt einen eigenen Kalender „\(CalendarSync.calendarName)“ an und hält ihn aktuell: Zieht etwas im Plan um, zieht der Termin mit; fällt es weg, verschwindet er. Deine anderen Kalender werden nur gelesen. Es gilt der Plan in der App: Was du in der Kalender-App an diesen Terminen änderst, stellt sie wieder zurück.")
            }

            Section("Wochentage") {
                WeekdayPlanTable(semester: semester)
            }

            Section {
                Picker("Darstellung", selection: binding(\.style)) {
                    Text("Ein Termin am Tag").tag(CalendarSyncSettings.Style.block)
                    Text("Jede Sache einzeln").tag(CalendarSyncSettings.Style.single)
                    Text("Ganztägig").tag(CalendarSyncSettings.Style.allDay)
                }
                .help("Gilt für alles ohne eigene Uhrzeit")
                Picker("Erinnerung", selection: binding(\.alarmMinutes)) {
                    Text("Keine").tag(Int?.none)
                    Text("Zu Beginn").tag(Int?.some(0))
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\(DayFormat.duration(minutes: $0)) vorher").tag(Int?.some($0)) }
                }
                .disabled(settings.style == .allDay)
                Toggle("Klausuren eintragen", isOn: binding(\.includesExams))
                Toggle("Offene Fristen eintragen", isOn: binding(\.includesDeadlines))
            } footer: {
                Text(styleNote(settings.style))
            }

            let own = Set(settings.dates.keys).union(settings.offDates).union(semester.catchUp.dateAmounts.keys)
                .compactMap { BackupCodec.day(from: $0) }.filter { $0 >= Calendar.semester.startOfDay(for: today) }.sorted()
            if !own.isEmpty {
                Section("Einzelne Tage") {
                    ForEach(own, id: \.self) { day in
                        LabeledContent(DayFormat.long(day)) {
                            HStack(spacing: 10) {
                                Text(summary(of: day)).monospacedDigit()
                                Button("Wie sonst") { reset(day) }.buttonStyle(.link)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func status(_ sync: CalendarSync, settings: CalendarSyncSettings) -> some View {
        switch sync.permission {
        case .denied:
            HStack {
                Label("macOS lässt die App nicht an deine Kalender.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Button("Systemeinstellungen öffnen") { sync.openPrivacySettings() }
            }
        case .unknown:
            HStack {
                Text("Die App braucht einmal deine Erlaubnis für den Kalender.").foregroundStyle(.secondary)
                Spacer()
                Button("Erlauben …") { Task { await sync.requestAccess() } }
            }
        case .granted:
            if let error = sync.lastError {
                Label("Eintragen fehlgeschlagen: \(error)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if let lastSync = sync.lastSync {
                LabeledContent("Zuletzt abgeglichen") {
                    Text(lastSync.formatted(.dateTime.hour().minute()) + (sync.account.map { " · \($0)" } ?? ""))
                }
            }
            if sync.isLocalOnly {
                Label("Der Kalender liegt nur auf diesem Mac. Schalte in den Systemeinstellungen iCloud → Kalender ein und lösch ihn in der Kalender-App: Dann legt die App ihn in iCloud neu an.", systemImage: "exclamationmark.icloud")
                    .foregroundStyle(.orange)
            }
            if semester.calendarEntries(today: today).isEmpty {
                Text("Ab heute ist noch nichts vorgenommen. Sobald der Aufholplan eingetragen ist oder du dir an einem Tag etwas vornimmst, erscheint es im Kalender.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func setEnabled(_ isOn: Bool) {
        semester.updateCalendarSync { $0.isEnabled = isOn }
        guard isOn else { return }
        Task { await CalendarSync.shared.requestAccess() }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CalendarSyncSettings, Value>) -> Binding<Value> {
        Binding(get: { semester.calendarSync[keyPath: keyPath] }, set: { value in semester.updateCalendarSync { $0[keyPath: keyPath] = value } })
    }

    private func styleNote(_ style: CalendarSyncSettings.Style) -> String {
        switch style {
        case .block: "Ein Termin über die ganze Lernzeit. Was dran ist, steht in der Notiz."
        case .single: "Die Lernzeit wird gleichmäßig auf die Sachen des Tags verteilt, in der Reihenfolge des Tagesplans."
        case .allDay: "Ein ganztägiger Eintrag ohne Uhrzeit. Die Lernzeit spielt dann keine Rolle."
        }
    }

    private func summary(of day: Date) -> String {
        let settings = semester.calendarSync
        var parts: [String] = []
        if settings.isOff(day) { parts.append("nicht im Kalender") } else if settings.hasOwnTime(on: day) {
            let time = settings.time(on: day)
            parts.append("\(time.start.string), \(DayFormat.duration(minutes: time.minutes))")
        }
        if semester.catchUp.hasOwnAmount(on: day) { parts.append("Menge \(semester.catchUp.amount(on: day))") }
        return parts.joined(separator: " · ")
    }

    private func reset(_ day: Date) {
        semester.updateCalendarSync { $0.setTime(nil, on: day); $0.setOff(false, on: day) }
        semester.updateCatchUp { $0.setAmount(nil, on: day) }
    }
}

/// Als Blatt auf der Kalenderseite.
struct CalendarSyncSheet: View {
    let semester: Semester
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            CalendarSyncForm(semester: semester)
            Divider()
            HStack {
                Spacer()
                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 580, height: 660)
    }
}
