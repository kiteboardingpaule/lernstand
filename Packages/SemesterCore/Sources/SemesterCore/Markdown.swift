import Foundation

/// Ein Block einer Notiz in Markdown. Zeilen innerhalb von Text bleiben erhalten (Notizen, kein Fließtext).
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case bullet(indent: Int, text: String)
    /// `line` ist die Zeile im Quelltext, damit sich das Kästchen abhaken lässt.
    case task(indent: Int, isDone: Bool, text: String, line: Int)
    case numbered(indent: Int, number: Int, text: String)
    case quote(text: String)
    case code(text: String)
    case rule
    case paragraph(text: String)
    /// Leerzeile zwischen Blöcken.
    case spacer
}

/// Kleiner Markdown-Leser für Notizen: Überschriften, Listen, Aufgaben, Zitate, Code und Trennlinien.
/// Fett, kursiv, Code und Links innerhalb einer Zeile übernimmt die Anzeige.
public enum Markdown {
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var codeLines: [String]?

        for (number, rawLine) in lines(of: text).enumerated() {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if let code = codeLines {
                    blocks.append(.code(text: code.joined(separator: "\n")))
                    codeLines = nil
                } else {
                    codeLines = []
                }
                continue
            }
            if codeLines != nil {
                codeLines?.append(line)
                continue
            }

            if trimmed.isEmpty {
                if let last = blocks.last, last != .spacer { blocks.append(.spacer) }
                continue
            }
            if ["---", "***", "___"].contains(trimmed) {
                blocks.append(.rule)
                continue
            }
            if let match = trimmed.firstMatch(of: /^(#{1,6})\s+(.*)$/) {
                blocks.append(.heading(level: match.1.count, text: String(match.2)))
                continue
            }
            if trimmed.hasPrefix(">") {
                let content = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let previous) = blocks.last {
                    blocks[blocks.count - 1] = .quote(text: previous + "\n" + content)
                } else {
                    blocks.append(.quote(text: content))
                }
                continue
            }

            let indent = indentLevel(of: line)
            if let match = trimmed.firstMatch(of: /^[-*+]\s+\[([ xX])\]\s*(.*)$/) {
                blocks.append(.task(indent: indent, isDone: match.1 != " ", text: String(match.2), line: number))
                continue
            }
            if let match = trimmed.firstMatch(of: /^[-*+]\s+(.*)$/) {
                blocks.append(.bullet(indent: indent, text: String(match.1)))
                continue
            }
            if let match = trimmed.firstMatch(of: /^(\d+)[.)]\s+(.*)$/), let value = Int(match.1) {
                blocks.append(.numbered(indent: indent, number: value, text: String(match.2)))
                continue
            }

            if case .paragraph(let previous) = blocks.last {
                blocks[blocks.count - 1] = .paragraph(text: previous + "\n" + trimmed)
            } else {
                blocks.append(.paragraph(text: trimmed))
            }
        }
        if let code = codeLines { blocks.append(.code(text: code.joined(separator: "\n"))) }
        if blocks.last == .spacer { blocks.removeLast() }
        return blocks
    }

    /// Hakt die Aufgabe in Zeile `line` ab oder nimmt den Haken weg.
    public static func toggleTask(in text: String, line: Int) -> String {
        var all = lines(of: text).map(String.init)
        guard all.indices.contains(line) else { return text }
        let current = all[line]
        if let range = current.range(of: "[ ]") {
            all[line] = current.replacingCharacters(in: range, with: "[x]")
        } else if let range = current.range(of: "[x]") ?? current.range(of: "[X]") {
            all[line] = current.replacingCharacters(in: range, with: "[ ]")
        }
        return all.joined(separator: "\n")
    }

    private static func lines(of text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// Zwei Leerzeichen oder ein Tab je Ebene, höchstens 4.
    private static func indentLevel(of line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " { width += 1 } else if character == "\t" { width += 2 } else { break }
        }
        return min(width / 2, 4)
    }
}
