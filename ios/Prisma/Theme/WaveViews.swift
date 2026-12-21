import SwiftUI

// The wavy bands of the app's icon, as flat colour: no gradient, no blur.

/// What stands where a cover is missing: four upright bands in the album's palette,
/// or in greys without one.
struct CoverPlaceholder: View {
    let palette: [String]?
    let side: CGFloat

    /// #8B9099, #5C6068, #A3A7AF, #3C4047.
    private static let neutral = [
        RGBColor(red: 0.545, green: 0.565, blue: 0.600),
        RGBColor(red: 0.361, green: 0.376, blue: 0.408),
        RGBColor(red: 0.639, green: 0.655, blue: 0.686),
        RGBColor(red: 0.235, green: 0.251, blue: 0.278),
    ]

    var body: some View {
        let colors = RGBColor.palette(palette) ?? Self.neutral
        ZStack {
            colors[3].color
            band(upTo: 0.74, phase: 0.12).fill(colors[2].color)
            band(upTo: 0.51, phase: 0.06).fill(colors[1].color)
            band(upTo: 0.26, phase: 0).fill(colors[0].color)
        }
        .frame(width: side, height: side)
        .clipped()
        .accessibilityHidden(true)
    }

    /// From the left edge to a wavy line around `edge`, a fraction of the side.
    private func band(upTo edge: Double, phase: Double) -> Path {
        Path { path in
            path.move(to: .zero)
            for step in 0...24 {
                let t = Double(step) / 24
                let x = edge + 0.055 * sin((t * 1.55 + phase) * 2 * .pi)
                path.addLine(to: CGPoint(x: CGFloat(x) * side, y: CGFloat(t) * side))
            }
            path.addLine(to: CGPoint(x: 0, y: side))
            path.closeSubpath()
        }
    }
}

/// The field behind the player's cover. It fills the space it is given, and its last
/// `hemHeight` is the hem: three wavy edges, one under the other.
struct CoverFieldView: View {
    static let hemHeight: CGFloat = 56

    let field: CoverField

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                band(downTo: 45, phase: 0.12, in: proxy.size).fill(field.bands[2].color)
                band(downTo: 31, phase: 0.06, in: proxy.size).fill(field.bands[1].color)
                band(downTo: 14, phase: 0, in: proxy.size).fill(field.color.color)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func band(downTo edge: Double, phase: Double, in size: CGSize) -> Path {
        let base = Double(size.height - Self.hemHeight) + edge
        return Path { path in
            path.move(to: .zero)
            for step in 0...48 {
                let t = Double(step) / 48
                let wave = sin((t * 2.6 + phase) * 2 * .pi) + 0.22 * sin((t * 1.3 + phase) * 2 * .pi)
                path.addLine(to: CGPoint(x: t * Double(size.width), y: base + 8.5 * wave))
            }
            path.addLine(to: CGPoint(x: size.width, y: 0))
            path.closeSubpath()
        }
    }
}
