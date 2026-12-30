import AppKit
import SemesterCore
import SwiftData

/// ⌘Z für das Datenmodell.
///
/// Das Undo von SwiftData ist nach dem Sichern nicht brauchbar: Es stellt Relationen falsch wieder her, der Kanal
/// zeigt danach nur noch einen Teil seiner Nodes, und die App stürzt ab. Gesichert wird automatisch, also praktisch
/// immer dazwischen. Hier werden deshalb nur einfache Werte gemerkt und zurückgesetzt: Nach jedem Ereignis wird
/// verglichen, was sich geändert hat, und genau diese Eigenschaften lassen sich widerrufen. Neu Angelegtes
/// verschwindet dabei über `removedAt`, Entferntes kommt darüber zurück.
@MainActor
final class UndoRecorder {
    static let shared = UndoRecorder()

    weak var undoManager: UndoManager?

    private struct Known {
        let model: any UndoTracked
        var values: [AnyHashable]
    }

    private struct Change {
        let model: any UndoTracked
        let field: UndoField
        let before: AnyHashable
        let after: AnyHashable
    }

    private weak var context: ModelContext?
    private var known: [ObjectIdentifier: Known] = [:]
    private var observer: CFRunLoopObserver?
    private var saveObserver: NSObjectProtocol?
    private var lastCheck = Date.distantPast
    private var saveTask: Task<Void, Never>?

    /// Ab jetzt gilt der aktuelle Stand als Ausgangspunkt; ältere Schritte entfallen.
    func start(_ context: ModelContext, undoManager: UndoManager?) {
        context.undoManager = nil
        self.context = context
        self.undoManager = undoManager
        undoManager?.removeAllActions(withTarget: self)
        known = [:]
        remember(Semester.self); remember(Course.self); remember(Channel.self); remember(Node.self)
        remember(TodoItem.self); remember(Exam.self); remember(Grade.self); remember(PlanItem.self)
        observe(context)
    }

    private func remember<Model: UndoTracked>(_ type: Model.Type) {
        for model in (try? context?.fetch(FetchDescriptor<Model>())) ?? [] {
            known[ObjectIdentifier(model)] = Known(model: model, values: Model.undoFields.map { $0.get(model) })
        }
    }

    private func observe(_ context: ModelContext) {
        // Vor dem Sichern stehen die geänderten Objekte noch alle in den Listen des Kontexts.
        if let saveObserver { NotificationCenter.default.removeObserver(saveObserver) }
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: context, queue: nil) { _ in
            MainActor.assumeIsolated { UndoRecorder.shared.record() }
        }
        guard observer == nil else { return }
        // Am Ende jedes Ereignisses, höchstens zehnmal je Sekunde und nur, wenn etwas zu sichern ist.
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated {
                let recorder = UndoRecorder.shared
                guard recorder.context?.hasChanges == true, Date.now.timeIntervalSince(recorder.lastCheck) > 0.1 else { return }
                recorder.record()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Was sich seit dem letzten Vergleich geändert hat, als einen Schritt eintragen.
    func record() {
        guard let context else { return }
        lastCheck = .now
        var changes: [Change] = []
        for case let model as any UndoTracked in context.insertedModelsArray + context.changedModelsArray where !model.isDeleted {
            changes += difference(of: model)
        }
        if !changes.isEmpty { saveSoon() }
        // Tippen widerruft das Textfeld selbst; hier käme es sich mit ihm in die Quere.
        let isTyping = changes.allSatisfy(\.field.isText) && Set(changes.map { ObjectIdentifier($0.model) }).count == 1
        guard !changes.isEmpty, !isTyping else { return }
        register(changes)
    }

    /// SwiftData sichert von allein teils erst nach etlichen Sekunden. Eine Sekunde nach der letzten Änderung reicht.
    private func saveSoon() {
        guard !AppSettings.isRunningTests else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    func saveNow() {
        guard let context, context.hasChanges else { return }
        try? context.save()
    }

    private func difference(of model: any UndoTracked) -> [Change] {
        let id = ObjectIdentifier(model)
        let fields = type(of: model).undoFields
        let values = fields.map { $0.get(model) }
        defer { known[id] = Known(model: model, values: values) }
        guard let old = known[id]?.values else {
            // Neu: Widerrufen heißt entfernen.
            let field = fields[0]
            return [Change(model: model, field: field, before: AnyHashable(Optional(Date.now)), after: values[0])]
        }
        return zip(fields, zip(old, values)).compactMap { field, pair in
            pair.0 == pair.1 ? nil : Change(model: model, field: field, before: pair.0, after: pair.1)
        }
    }

    private func register(_ changes: [Change]) {
        undoManager?.registerUndo(withTarget: self) { recorder in
            MainActor.assumeIsolated { recorder.revert(changes) }
        }
    }

    private func revert(_ changes: [Change]) {
        for change in changes where !change.model.isDeleted {
            change.field.set(change.model, change.before)
            known[ObjectIdentifier(change.model)] = Known(model: change.model, values: type(of: change.model).undoFields.map { $0.get(change.model) })
        }
        // Während des Widerrufens eingetragen, landet der umgekehrte Schritt unter „Wiederholen“.
        register(changes.map { Change(model: $0.model, field: $0.field, before: $0.after, after: $0.before) })
    }
}

/// Eine Eigenschaft, die sich widerrufen lässt.
struct UndoField {
    let isText: Bool
    let get: (any PersistentModel) -> AnyHashable
    let set: (any PersistentModel, AnyHashable) -> Void

    init<Model: PersistentModel, Value: Hashable>(_ keyPath: ReferenceWritableKeyPath<Model, Value>, isText: Bool = false) {
        self.isText = isText
        get = { AnyHashable(($0 as! Model)[keyPath: keyPath]) }
        set = { ($0 as! Model)[keyPath: keyPath] = $1.base as! Value }
    }
}

/// `undoFields[0]` ist immer `removedAt`.
protocol UndoTracked: Removable {
    static var undoFields: [UndoField] { get }
}

extension Semester: UndoTracked {
    static let undoFields = [UndoField(\Semester.removedAt), UndoField(\Semester.name), UndoField(\Semester.startDate), UndoField(\Semester.endDate),
                             UndoField(\Semester.breaksData), UndoField(\Semester.isActive), UndoField(\Semester.modeRaw), UndoField(\Semester.gradeScaleRaw), UndoField(\Semester.catchUpData), UndoField(\Semester.calendarSyncData), UndoField(\Semester.generalNotes, isText: true)]
}

extension Course: UndoTracked {
    static let undoFields = [UndoField(\Course.removedAt), UndoField(\Course.name), UndoField(\Course.shortName), UndoField(\Course.colorHex),
                             UndoField(\Course.ects), UndoField(\Course.isHidden), UndoField(\Course.sortOrder), UndoField(\Course.lessonWeekdays), UndoField(\Course.gradeWeightingData), UndoField(\Course.notes, isText: true)]
}

extension Channel: UndoTracked {
    // Ein- und Ausklappen ist kein Schritt zum Widerrufen.
    static let undoFields = [UndoField(\Channel.removedAt), UndoField(\Channel.name), UndoField(\Channel.kindRaw), UndoField(\Channel.rulesData),
                             UndoField(\Channel.cancelledDatesData), UndoField(\Channel.extraDatesData), UndoField(\Channel.shiftOnCancel),
                             UndoField(\Channel.isHidden), UndoField(\Channel.releasePerWeek), UndoField(\Channel.releaseStartWeek),
                             UndoField(\Channel.releaseIntervalWeeks), UndoField(\Channel.releaseGraceDays), UndoField(\Channel.plannedCount),
                             UndoField(\Channel.sortOrder)]
}

extension Node: UndoTracked {
    static let undoFields = [UndoField(\Node.removedAt), UndoField(\Node.index), UndoField(\Node.date), UndoField(\Node.startMinutes),
                             UndoField(\Node.isDone), UndoField(\Node.doneAt), UndoField(\Node.isCancelled), UndoField(\Node.isSkipped), UndoField(\Node.dateOverridden),
                             UndoField(\Node.exam), UndoField(\Node.channel),
                             UndoField(\Node.topic, isText: true), UndoField(\Node.note, isText: true)]
}

extension TodoItem: UndoTracked {
    static let undoFields = [UndoField(\TodoItem.removedAt), UndoField(\TodoItem.isDone), UndoField(\TodoItem.doneAt),
                             UndoField(\TodoItem.sortOrder), UndoField(\TodoItem.isHomework), UndoField(\TodoItem.dueDate),
                             UndoField(\TodoItem.course), UndoField(\TodoItem.semester), UndoField(\TodoItem.text, isText: true)]
}

extension Exam: UndoTracked {
    static let undoFields = [UndoField(\Exam.removedAt), UndoField(\Exam.title), UndoField(\Exam.date), UndoField(\Exam.isTentative),
                             UndoField(\Exam.note), UndoField(\Exam.course), UndoField(\Exam.kindRaw)]
}

extension Grade: UndoTracked {
    static let undoFields = [UndoField(\Grade.removedAt), UndoField(\Grade.value), UndoField(\Grade.isPoints), UndoField(\Grade.kindRaw),
                             UndoField(\Grade.title), UndoField(\Grade.date), UndoField(\Grade.course), UndoField(\Grade.exam)]
}

extension PlanItem: UndoTracked {
    static let undoFields = [UndoField(\PlanItem.removedAt), UndoField(\PlanItem.day), UndoField(\PlanItem.sortOrder),
                             UndoField(\PlanItem.isDone), UndoField(\PlanItem.isClosed), UndoField(\PlanItem.isAuto), UndoField(\PlanItem.startMinutes),
                             UndoField(\PlanItem.durationMinutes), UndoField(\PlanItem.text, isText: true)]
}
