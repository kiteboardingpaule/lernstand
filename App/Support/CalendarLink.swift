import Foundation
import Observation
import SemesterCore

/// Ein Klick auf die Adresse in einem Termin (`semesterprogress://lernen/2026-12-30`) öffnet die App an diesem Tag.
@MainActor
@Observable
final class CalendarLink {
    static let shared = CalendarLink()

    /// Wartet, bis die Kalenderseite da ist und den Tag übernimmt.
    var day: Date?
}

/// Seite, die das Hauptfenster zeigen soll, z. B. nach einem Klick im Fenster am Menüleisten-Symbol.
@MainActor
@Observable
final class PageLink {
    static let shared = PageLink()

    /// Wartet, bis das Hauptfenster da ist und die Seite übernimmt.
    var page: SidebarItem?
}

extension Semester {
    /// Tag zu einer Adresse aus dem Kalender; `nil`, wenn sie nicht von dieser App ist oder es die Sache nicht mehr gibt.
    func day(for url: URL) -> Date? {
        guard let key = CalendarSync.key(of: url) else { return nil }
        let parts = key.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        switch parts[0] {
        case "lernen", "termin":
            return BackupCodec.day(from: parts[1])
        case "sache":
            // Vergangenes steht nicht mehr in der Liste, hat aber noch seinen Tag.
            return timedItems(today: .now)[key]?.day ?? allPlanItems.first { $0.calendarKey == parts[1] }?.day
        default:
            return nil
        }
    }
}
