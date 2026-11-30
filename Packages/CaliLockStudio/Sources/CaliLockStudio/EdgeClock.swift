import SwiftUI

/// A rounded-rectangle perimeter path that starts at the top centre and runs clockwise, so trimming it
/// `0...progress` draws a clock around the edge of the screen.
public struct EdgePerimeterShape: Shape {
    /// Corner radius of the perimeter, before the inset.
    public var cornerRadius: CGFloat
    /// Distance from the bounds to the stroke centre line.
    public var inset: CGFloat

    public init(cornerRadius: CGFloat, inset: CGFloat) {
        self.cornerRadius = cornerRadius
        self.inset = inset
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        let radius = max(0, min(cornerRadius - inset, min(r.width, r.height) / 2))
        var path = Path()
        path.move(to: CGPoint(x: r.midX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
        path.addArc(center: CGPoint(x: r.maxX - radius, y: r.minY + radius), radius: radius,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        path.addArc(center: CGPoint(x: r.maxX - radius, y: r.maxY - radius), radius: radius,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        path.addArc(center: CGPoint(x: r.minX + radius, y: r.maxY - radius), radius: radius,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        path.addArc(center: CGPoint(x: r.minX + radius, y: r.minY + radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// How the edge clock is drawn.
public enum EdgeClockStyle: Equatable, Sendable {
    /// A track with a solid progress stroke.
    case progress
    /// A broken (dashed) full ring: the "fix it" state.
    case dashed
    /// A closed ring: the verified finish.
    case closed
}

/// The Pulse edge clock: the screen edge itself is the timer. Bone for the heads-up, Volt for work,
/// Ember for rest, a dashed Coral ring for a fit problem and a closed Volt ring for the finish.
public struct EdgeClock: View {
    public var progress: Double
    public var color: Color
    public var style: EdgeClockStyle
    public var cornerRadius: CGFloat
    public var lineWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        progress: Double,
        color: Color,
        style: EdgeClockStyle = .progress,
        cornerRadius: CGFloat,
        lineWidth: CGFloat = 4
    ) {
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0
        self.color = color
        self.style = style
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
    }

    public var body: some View {
        let shape = EdgePerimeterShape(cornerRadius: cornerRadius, inset: lineWidth / 2 + 1)
        ZStack {
            switch style {
            case .progress:
                shape.stroke(color.opacity(0.16), lineWidth: lineWidth)
                shape
                    .trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .animation(StudioMotion.resolved(StudioMotion.settle, reduceMotion: reduceMotion), value: progress)
            case .dashed:
                shape.stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [lineWidth * 0.4, lineWidth * 3.2]))
            case .closed:
                shape.stroke(color, lineWidth: lineWidth)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
