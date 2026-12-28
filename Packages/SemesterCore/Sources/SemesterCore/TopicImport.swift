import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

public enum TopicAssigner {
    /// Spalten-Überschriften, die keine Themen sind.
    static let headerWords: Set<String> = [
        "datum", "date", "thema", "themen", "topic", "topics", "inhalt", "inhalte", "content",
        "vorlesung", "vorlesungen", "lecture", "termin", "termine", "nr", "nr.", "woche", "week",
        "raum", "room", "uhrzeit", "zeit", "time", "dozent", "dozentin", "lecturer", "tag", "day",
    ]

    /// Vorspann, der vor dem eigentlichen Thema steht: Datum, Wochentag, Uhrzeit, Nummerierung.
    static let prefixPatterns = [
        #"^\d{1,2}\.\s?\d{1,2}\.(\d{2,4})?"#,
        #"^\d{4}-\d{2}-\d{2}"#,
        #"^(mo|di|mi|do|fr|sa|so|mon|tue|wed|thu|fri|sat|sun)\b\.?,?"#,
        #"^\d{1,2}[:.]\d{2}\s*(-|–)\s*\d{1,2}[:.]\d{2}(\s*uhr)?"#,
        #"^(vl|v|vorlesung|lecture|übung|ü|zü|tü|ex|exercise|kap|kapitel|chapter|woche|week|w)\.?\s*\d{1,2}\b[.:)]?"#,
        #"^\d{1,2}([.:)]|\s)"#,
        #"^[-–—:·|•*]+"#,
    ]

    /// Macht aus erkanntem Rohtext eine Liste möglicher Themen.
    public static func candidates(from rawLines: [String]) -> [String] {
        rawLines.compactMap(clean)
    }

    static func clean(_ line: String) -> String? {
        let regexes = prefixPatterns.compactMap { try? Regex($0).ignoresCase() }
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed {
            changed = false
            for regex in regexes {
                guard let match = text.firstMatch(of: regex), !match.range.isEmpty else { continue }
                text.removeSubrange(match.range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        guard text.filter(\.isLetter).count >= 3 else { return nil }
        // Tabellenkopf wie „Datum  Thema“: alle Wörter sind Überschriften.
        let words = text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "|" })
        guard !words.allSatisfy({ headerWords.contains(String($0)) }) else { return nil }
        return text
    }

    /// Ordnet Zeilen der Reihe nach Nodes zu, beginnend bei `startIndex`.
    /// Leere Zeilen überspringen einen Node; Zeilen ohne passenden Node fallen weg.
    public static func assign(_ lines: [String], to nodeIndices: [Int], startingAt startIndex: Int) -> [Int: String] {
        let targets = nodeIndices.sorted().filter { $0 >= startIndex }
        var result: [Int: String] = [:]
        for (line, index) in zip(lines, targets) {
            let topic = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !topic.isEmpty { result[index] = topic }
        }
        return result
    }
}

/// Ein erkannter Textschnipsel mit Position (normiert, Ursprung unten links wie bei Vision).
public struct TextFragment: Sendable {
    public var text: String
    public var rect: CGRect

    public init(text: String, rect: CGRect) {
        self.text = text
        self.rect = rect
    }
}

public enum TextExtractorError: LocalizedError {
    case unreadable
    case unsupportedType

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Die Datei konnte nicht gelesen werden."
        case .unsupportedType: "Nur PDFs und Bilder werden unterstützt."
        }
    }
}

public enum TextExtractor {
    public static func lines(from url: URL) throws -> [String] {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true { return try lines(fromPDF: url) }
        if type?.conforms(to: .image) == true { return try lines(fromImageAt: url) }
        throw TextExtractorError.unsupportedType
    }

    public static func lines(fromPDF url: URL) throws -> [String] {
        guard let document = PDFDocument(url: url) else { throw TextExtractorError.unreadable }
        let text = document.string ?? ""
        // Gescannte PDFs haben keinen Textlayer: dann Seiten als Bild erkennen lassen.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try (0..<document.pageCount).flatMap { index -> [String] in
                guard let page = document.page(at: index), let image = render(page) else { return [] }
                return try lines(fromImage: image)
            }
        }
        return text.components(separatedBy: .newlines)
    }

    public static func lines(fromImageAt url: URL) throws -> [String] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw TextExtractorError.unreadable
        }
        return try lines(fromImage: image)
    }

    public static func lines(fromImage image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let fragments = (request.results ?? []).compactMap { observation -> TextFragment? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return TextFragment(text: text, rect: observation.boundingBox)
        }
        return groupIntoLines(fragments)
    }

    /// Fasst Schnipsel auf gleicher Höhe zu Zeilen zusammen (Tabellenzeilen), von oben nach unten.
    public static func groupIntoLines(_ fragments: [TextFragment]) -> [String] {
        var rows: [[TextFragment]] = []
        for fragment in fragments.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let last = rows.last?.first,
               abs(last.rect.midY - fragment.rect.midY) < min(last.rect.height, fragment.rect.height) * 0.5 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { row in
            row.sorted { $0.rect.minX < $1.rect.minX }.map(\.text).joined(separator: "  ")
        }
    }

    static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let width = Int(bounds.width * scale)
        let height = Int(bounds.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }
}
