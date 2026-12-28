import AppKit
import SwiftUI

enum Palette {
    static let hexes = [
        "#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EF4444",
        "#14B8A6", "#EAB308", "#EC4899", "#6366F1", "#84CC16",
    ]

    static func color(at index: Int) -> String {
        hexes[index % hexes.count]
    }
}

extension Color {
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var hexString: String {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return "#3B82F6" }
        let r = Int((color.redComponent * 255).rounded())
        let g = Int((color.greenComponent * 255).rounded())
        let b = Int((color.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
