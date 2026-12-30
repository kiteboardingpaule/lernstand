import SemesterCore
import SwiftData
import SwiftUI

/// Uni oder Schule, als zwei Karten zum Anklicken.
struct ModeCards: View {
    @Binding var mode: StudyMode

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(StudyMode.allCases, id: \.self) { option in
                ModeCard(mode: option, isOn: option == mode) { withAnimation(.snappy) { mode = option } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ModeCard: View {
    let mode: StudyMode
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Label(mode.name, systemImage: mode.systemImage)
                    .font(.headline)
                    .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                Text(mode.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(isOn ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isOn ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isOn ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Übliche Schulfächer zum Anklicken, dazu eigene.
struct SubjectPicker: View {
    /// Schon angelegte Fächer werden nicht noch einmal angeboten.
    var existing: [String] = []
    @Binding var selection: [String]

    @State private var custom = ""

    var body: some View {
        let known = Semester.commonSubjects.filter { name in !existing.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(known + selection.filter { !known.contains($0) }, id: \.self) { name in
                    let isOn = selection.contains(name)
                    Button { toggle(name) } label: {
                        Label(name, systemImage: isOn ? "checkmark" : "plus")
                            .font(.callout)
                            .foregroundStyle(isOn ? .primary : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(isOn ? 0.35 : 0.08)))
                            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(isOn ? 0.9 : 0.3)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            HStack {
                TextField("Anderes Fach", text: $custom, prompt: Text("Anderes Fach"))
                    .labelsHidden()
                    .onSubmit(addCustom)
                Button("Dazu", action: addCustom)
                    .disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func toggle(_ name: String) {
        if let index = selection.firstIndex(of: name) { selection.remove(at: index) } else { selection.append(name) }
    }

    private func addCustom() {
        let name = custom.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, !(selection + existing).contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { selection.append(name) }
        custom = ""
    }
}

/// Auf der leeren Übersicht: Fächer auswählen, dann den Stundenplan.
struct SubjectSetupCard: View {
    let semester: Semester

    @Environment(\.modelContext) private var context
    @Environment(\.presentSheet) private var presentSheet
    @State private var selection: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Welche Fächer hast du?", systemImage: "books.vertical").font(.headline)
            SubjectPicker(existing: semester.sortedCourses.map(\.name), selection: $selection)
            Button(selection.isEmpty ? "Fächer anlegen" : "\(counted(selection.count, "Fach", "Fächer")) anlegen") {
                withAnimation(.snappy) { _ = semester.addCourses(named: selection, in: context) }
                presentSheet(.timetable(semester))
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.isEmpty)
        }
        .tintedCard(.accentColor)
    }
}

/// Welches Fach an welchem Tag. Mehr braucht die App nicht, um „bis zur nächsten Stunde“ zu kennen.
struct TimetableSheet: View {
    let semester: Semester

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Stundenplan").font(.headline)
                Text("Klick an, an welchen Tagen welches Fach dran ist. Neue Hausaufgaben sind dann von selbst bis zur nächsten Stunde fällig; Ferien überspringt die App.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(semester.visibleCourses) { course in
                        GridRow {
                            HStack(spacing: 7) {
                                Circle().fill(course.color).frame(width: 9, height: 9)
                                Text(course.name).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            LessonDays(course: course)
                        }
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520)
        .frame(minHeight: 260, idealHeight: min(620, 190 + CGFloat(semester.visibleCourses.count) * 36))
    }
}

/// Mo bis Sa zum An- und Abwählen.
private struct LessonDays: View {
    @Bindable var course: Course

    var body: some View {
        WeekdayButtons(weekdays: $course.lessonWeekdays, color: course.color, name: course.name)
    }
}

struct WeekdayButtons: View {
    @Binding var weekdays: [Int]
    var color = Color.accentColor
    var name = ""

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...6, id: \.self) { weekday in
                let isOn = weekdays.contains(weekday)
                Button {
                    weekdays = Set(weekdays).symmetricDifference([weekday]).sorted()
                } label: {
                    Text(DayFormat.weekdays([weekday]))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(isOn ? .primary : .secondary)
                        .frame(width: 34, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(isOn ? 0.45 : 0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(isOn ? 0.95 : 0.25)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name) \(DayFormat.weekdays([weekday]))")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
