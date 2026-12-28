import AppKit
import SemesterCore
import SwiftUI

/// Zeigt eine Notiz als Markdown. Aufgaben („- [ ]“) lassen sich direkt abhaken, Links öffnen sich per Klick.
struct MarkdownView: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let content):
            Text(MarkdownInline.attributed(content))
                .font(level == 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.bold())
                .padding(.top, 2)
        case .paragraph(let content):
            Text(MarkdownInline.attributed(content))
                .textSelection(.enabled)
        case .bullet(let indent, let content):
            listRow(indent: indent) {
                Text("•").foregroundStyle(.secondary)
            } content: {
                Text(MarkdownInline.attributed(content)).textSelection(.enabled)
            }
        case .numbered(let indent, let number, let content):
            listRow(indent: indent) {
                Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            } content: {
                Text(MarkdownInline.attributed(content)).textSelection(.enabled)
            }
        case .task(let indent, let isDone, let content, let line):
            listRow(indent: indent) {
                Button {
                    text = Markdown.toggleTask(in: text, line: line)
                } label: {
                    Image(systemName: isDone ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isDone ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(isDone ? "Als offen markieren" : "Abhaken")
            } content: {
                Text(MarkdownInline.attributed(content))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? .secondary : .primary)
            }
        case .quote(let content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.secondary.opacity(0.4))
                    .frame(width: 3)
                Text(MarkdownInline.attributed(content))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let content):
            Text(content)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
        case .rule:
            Divider().padding(.vertical, 4)
        case .spacer:
            Color.clear.frame(height: 4)
        }
    }

    private func listRow(indent: Int, @ViewBuilder marker: () -> some View, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            marker()
                .frame(minWidth: 14, alignment: .trailing)
            content()
        }
        .padding(.leading, CGFloat(indent) * 18)
    }
}

/// Fett, kursiv, Code und Links innerhalb einer Zeile; nackte URLs werden ebenfalls zu Links.
enum MarkdownInline {
    static func attributed(_ text: String) -> AttributedString {
        var result = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        let plain = String(result.characters)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let range = Range(match.range, in: plain) else { continue }
            let lower = result.characters.index(result.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let upper = result.characters.index(lower, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
            if result[lower..<upper].link == nil {
                result[lower..<upper].link = url
            }
        }
        return result
    }
}
