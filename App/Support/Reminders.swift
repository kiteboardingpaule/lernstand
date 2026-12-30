import Foundation
import SemesterCore
import SwiftData
import UserNotifications

/// Erinnert 2 Tage und 1 Tag vor Fristen und am Vortag an Hausaufgaben, die noch nicht abgehakt sind.
@MainActor
enum ReminderScheduler {
    static let identifierPrefix = "deadline-"

    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private static var pendingRefresh: Task<Void, Never>?

    /// Nach dem Speichern: schnelle Änderungen zusammenfassen, damit sich zwei Durchgänge nicht überholen.
    static func scheduleRefresh(in context: ModelContext) {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await refresh(in: context)
        }
    }

    /// Alle ausstehenden Erinnerungen neu planen, passend zum aktuellen Stand.
    static func refresh(in context: ModelContext) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard AppSettings.remindersEnabled else { return }

        let calendar = Calendar.semester
        let time = AppSettings.reminderTime
        let reminders = ReminderPlanner.reminders(for: deadlines(in: context), now: .now, at: time)
            + ReminderPlanner.homeworkReminders(for: homework(in: context), now: .now, at: time)
        // macOS hält nur 64 ausstehende Mitteilungen.
        for reminder in reminders.sorted(by: { $0.fireDate < $1.fireDate }).prefix(60) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let request = UNNotificationRequest(identifier: identifierPrefix + reminder.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            try? await center.add(request)
        }
    }

    private static func homework(in context: ModelContext) -> [HomeworkInfo] {
        context.liveSemesters().flatMap(\.openHomework).compactMap { todo in
            todo.dueDate.map { HomeworkInfo(subject: todo.course?.displayShortName, text: todo.text, due: $0) }
        }
    }

    private static func deadlines(in context: ModelContext) -> [DeadlineInfo] {
        let semesters = context.liveSemesters()
        return semesters.flatMap(\.visibleCourses).flatMap { course in
            course.visibleChannels.filter { $0.kind == .deadlines }.flatMap(\.sortedNodes).compactMap { node in
                guard let date = node.date else { return nil }
                return DeadlineInfo(id: "\(course.name)-\(node.title)", title: "\(course.displayShortName) · \(node.title)",
                                    date: date, time: node.time, isDone: node.isDone, isCancelled: !node.counts)
            }
        }
    }
}

/// Zeigt Erinnerungen auch, wenn die App gerade vorne ist.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
