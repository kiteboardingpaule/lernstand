import Foundation

/// Version nach dem Muster 1.2.3: großer Umbau, neue Funktionen, Fehlerbehebungen.
struct AppVersion: Comparable, CustomStringConvertible {
    let major, minor, patch: Int

    /// Liest „1.2.3“ und „v1.2.3“. Die früheren einfachen Nummern („v36“) sind keine solche Version.
    init?(_ text: String) {
        let parts = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy(\.isNumber) ? Int(part) : nil }
        guard parts.count == 3, numbers.count == 3 else { return nil }
        (major, minor, patch) = (numbers[0], numbers[1], numbers[2])
    }

    var description: String { "\(major).\(minor).\(patch)" }

    /// Interne Nummer (`CFBundleVersion`), an der Installationen erkennen, was neuer ist. 1.2.3 → 10203,
    /// und damit größer als alle früheren einfachen Nummern (bis 38).
    var build: Int { major * 10_000 + minor * 100 + patch }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    static let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
        ?? AppVersion("0.0.0")!
}
