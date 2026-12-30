import Foundation
import SemesterCore
import SwiftData

// Entfernen heißt hier: markieren. Endgültig gelöscht wird beim nächsten Start (`Migration.purgeRemoved`).
// So kann ⌘Z alles zurückholen, siehe `UndoRecorder`.

protocol Removable: PersistentModel {
    var removedAt: Date? { get set }
}

extension Removable {
    func remove() { removedAt = .now }

    /// Weder entfernt noch gelöscht.
    var isPresent: Bool { removedAt == nil && !isDeleted }
}

extension Semester: Removable {}
extension Course: Removable {}
extension Channel: Removable {}
extension Node: Removable {}
extension TodoItem: Removable {}
extension Exam: Removable {}
extension Grade: Removable {}
extension PlanItem: Removable {}

extension Node {
    /// Das Semester über Kanal und Fach; `nil`, sobald der Node oder etwas darüber entfernt ist.
    var semester: Semester? {
        guard isPresent, let channel, channel.isPresent, let course = channel.course, course.isPresent else { return nil }
        return course.semester
    }
}

extension TodoItem {
    /// Eigenes Semester (allgemein) oder das des Fachs; `nil`, sobald etwas davon entfernt ist.
    var owningSemester: Semester? {
        guard isPresent else { return nil }
        if let course { return course.isPresent ? course.semester : nil }
        return semester
    }
}

extension Exam {
    /// Das Fach, solange es nicht entfernt ist. Die Klausur bleibt dann mit ihrem Namen stehen.
    var liveCourse: Course? { course?.isPresent == true ? course : nil }

    /// Themengebiete in ihrer Reihenfolge, ohne entfernte.
    var liveTopics: [Node] {
        (topics ?? []).filter { $0.semester != nil }.sorted { $0.index < $1.index }
    }
}

extension Node {
    /// Die Prüfung, solange sie nicht entfernt ist.
    var liveExam: Exam? { exam?.isPresent == true ? exam : nil }
}

extension PlanItem {
    /// Nicht entfernt, und das Verknüpfte ist auch noch da.
    var isAttached: Bool {
        guard isPresent else { return false }
        if let node { return node.semester != nil }
        if let todo { return todo.owningSemester != nil }
        return true
    }
}

extension ModelContext {
    /// Alle Semester außer entfernten.
    func liveSemesters() -> [Semester] {
        ((try? fetch(FetchDescriptor<Semester>())) ?? []).filter(\.isPresent)
    }
}
