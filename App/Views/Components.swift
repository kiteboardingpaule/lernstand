import SemesterCore
import SwiftUI

struct ProgressRing: View {
    var fraction: Double
    var color: Color
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.snappy, value: fraction)
    }
}

/// Großer Ring mit Prozentzahl in der Mitte.
struct PercentRing: View {
    var summary: ProgressSummary
    var color: Color
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            ProgressRing(fraction: summary.fraction, color: color, lineWidth: size / 10)
            Text("\(summary.percent) %")
                .font(.system(size: size / 4.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: size, height: size)
    }
}

/// Rote Zahl für alles Offene: Rückstand und noch laufende Fristen.
struct OverdueBadge: View {
    var count: Int

    var body: some View {
        Text("\(count)")
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.red))
            .help("\(count) offen")
    }
}

extension NodeStatus {
    /// Rot erscheint der Rückstand und bei Fristen schon alles, was noch offen ist.
    func isRed(isDeadline: Bool) -> Bool {
        switch self {
        case .overdue: true
        case .today, .available, .upcoming: isDeadline
        case .done, .cancelled, .skipped, .unscheduled: false
        }
    }
}

/// Der Kreis eines Nodes, je nach Status. Offene Fristen sind rot, bis sie abgehakt sind.
struct NodeCircle: View {
    var status: NodeStatus
    var color: Color
    var size: CGFloat = 24
    var isDeadline = false

    var body: some View {
        ZStack {
            switch status {
            case .done:
                Circle().fill(color)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
            case .overdue:
                Circle().fill(Color.red.opacity(0.12))
                Circle().strokeBorder(Color.red, lineWidth: 2)
            case .available:
                Circle().fill(tint.opacity(0.15))
                Circle().strokeBorder(tint, lineWidth: 2)
            case .today:
                Circle().strokeBorder(tint, lineWidth: 2.5)
                Circle().fill(tint).frame(width: size * 0.3, height: size * 0.3)
            case .upcoming where isDeadline:
                // Wie der Rückstand, nur ohne Füllung: noch nicht abgelaufen.
                Circle().strokeBorder(Color.red, lineWidth: 2)
            case .upcoming:
                Circle().strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.5)
            case .unscheduled:
                Circle().strokeBorder(color.opacity(0.8), lineWidth: 2)
            case .skipped:
                Circle().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.5)
                Image(systemName: "minus")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.secondary)
            case .cancelled:
                Circle().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.35, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }

    private var tint: Color { isDeadline ? .red : color }
}

/// Reiht Kinder nebeneinander auf und bricht um, wenn die Breite nicht reicht.
struct FlowLayout: Layout {
    var spacing: CGFloat = 0
    var lineSpacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: result.width, height: result.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                          proposal: Self.proposal(for: subview, width: bounds.width))
        }
    }

    /// Was allein schon breiter als die Zeile ist, wird auf sie gekürzt statt überzustehen.
    private static func proposal(for subview: LayoutSubview, width: CGFloat) -> ProposedViewSize {
        subview.sizeThatFits(.unspecified).width > width ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(Self.proposal(for: subview, width: width))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (origins, maxX, y + rowHeight)
    }
}

extension View {
    /// Hervorgehobene Kachel: leicht eingefärbt, mit Rand in derselben Farbe.
    func tintedCard(_ color: Color) -> some View {
        padding(14)
            // Volle Höhe, damit Kacheln nebeneinander gleich hoch sind.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.35)))
    }
}

struct SectionHeader: View {
    var title: String
    var systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(.secondary)
    }
}
