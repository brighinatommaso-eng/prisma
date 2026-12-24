import SwiftUI
import UIKit

// The design tokens: every colour, font, distance and duration the app draws with.

/// Each colour has a dark and a light value and follows the interface style by
/// itself, so no view ever asks which one is showing.
nonisolated enum PrismaColor {
    static let background = color(dark: 0x0B0C0E, light: 0xFFFFFF)
    /// Grouped rows in Impostazioni, sheets, a disabled button.
    static let surface = color(dark: 0x17181B, light: 0xF2F3F5)
    /// Casuale, the filter, the search field, an empty cover.
    static let raised = color(dark: 0x232529, light: 0xE6E8EB)
    /// What glass becomes with Reduce Transparency.
    static let opaqueBar = color(dark: 0x1D1F23, light: 0xF7F7F9)

    static let text = color(dark: 0xF3F4F6, light: 0x131417)
    static let secondary = Color(uiColor: secondaryUI)
    /// The same, for the AirPlay picker, which is UIKit.
    static let secondaryUI = uiColor(dark: 0xA3A7AF, light: 0x5C6068)
    /// Symbols and disabled labels only: too faint for text that must be read.
    static let glyph = color(dark: 0x7B8089, light: 0x767B84)
    static let hairline = text.opacity(0.1)
    /// The empty part of a progress bar or ring.
    static let track = text.opacity(0.18)

    /// The accent chosen in Impostazioni, as text and symbols. Computed, not stored: a
    /// view that reads it in its body is drawn again when the choice changes.
    @MainActor static var accent: Color { dynamic(ThemeSettings.shared.accent.tint) }
    /// The accent as a fill, always under `onAccentFill`.
    @MainActor static var accentFill: Color { fill(of: ThemeSettings.shared.accent) }
    @MainActor static var onAccentFill: Color { ink(of: ThemeSettings.shared.accent) }

    /// Any accent's fill and what is drawn on it, for the swatches in Impostazioni.
    static func fill(of choice: AccentChoice) -> Color { dynamic(choice.fill) }
    static func ink(of choice: AccentChoice) -> Color { dynamic(choice.ink) }
    /// The heart, and nothing else.
    static let heart = color(dark: 0xE73B86, light: 0xD92B77)
    /// Errors, and nothing else.
    static let error = color(dark: 0xFF7161, light: 0xC4281C)

    private static func dynamic(_ value: (_ dark: Bool) -> RGBColor) -> Color {
        Color(uiColor: uiColor(dark: UIColor(value(true).color), light: UIColor(value(false).color)))
    }

    private static func color(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: uiColor(dark: dark, light: light))
    }

    private static func uiColor(dark: UInt32, light: UInt32) -> UIColor {
        uiColor(dark: fixed(dark), light: fixed(light))
    }

    private static func uiColor(dark: UIColor, light: UIColor) -> UIColor {
        // @Sendable and nonisolated: SwiftUI may resolve a colour off the main thread.
        UIColor(dynamicProvider: { @Sendable traits in
            traits.userInterfaceStyle == .light ? light : dark
        })
    }

    private static func fixed(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension RGBColor {
    /// A colour from a cover's palette: the same in both modes.
    nonisolated var color: Color {
        Color(red: red, green: green, blue: blue)
    }
}

/// System text styles only, so every size follows Dynamic Type. A symbol takes one of
/// these too and grows with the text beside it.
nonisolated enum PrismaFont {
    static let screenTitle = Font.largeTitle.bold()
    /// A playlist's name, the title in the player.
    static let title = Font.title2.bold()
    /// Section headings, empty states.
    static let section = Font.title3.weight(.semibold)
    /// Fields and rows in Impostazioni, the search field.
    static let field = Font.body
    static let rowTitle = Font.callout
    static let button = Font.callout.weight(.semibold)
    /// Text actions, the filter, group headings.
    static let action = Font.subheadline.weight(.semibold)
    /// Artist, duration, errors, notes.
    static let detail = Font.footnote
    static let time = Font.footnote.monospacedDigit()
    static let caption = Font.caption
    /// A symbol in a row or a bar, 20 pt at the default size.
    static let glyph = Font.title3
    /// Previous and next in the player.
    static let largeGlyph = Font.title
}

nonisolated enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    /// The screen margin.
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

nonisolated enum Radius {
    static let cover: CGFloat = 4
    static let largeCover: CGFloat = 8
    /// Groups in Impostazioni. Buttons and fields are capsules.
    static let group: CGFloat = 24
}

nonisolated enum CoverSize {
    static let mini: CGFloat = 32
    static let row: CGFloat = 44
    static let playlistRow: CGFloat = 56
    static let emptyState: CGFloat = 88
    static let header: CGFloat = 128
}

/// Minimum heights: a row grows past them with Dynamic Type.
nonisolated enum RowMetrics {
    static let touchTarget: CGFloat = 44
    static let track: CGFloat = 56
    static let playlist: CGFloat = 72
    static let setting: CGFloat = 48
    static let button: CGFloat = 48
}

/// Callers pass nil instead when Reduce Motion is on.
nonisolated enum Motion {
    static let quick = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.15)
    static let content = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.25)
}
