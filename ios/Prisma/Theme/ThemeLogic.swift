import Foundation

// The theme's rules as plain values. Compiled on its own by `ios/LogicTests`
// (spec §8), so it must import nothing but Foundation.

/// An sRGB colour with components in 0...1.
nonisolated struct RGBColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    static let black = RGBColor(red: 0, green: 0, blue: 0)
    static let white = RGBColor(red: 1, green: 1, blue: 1)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// "#rrggbb", with or without the "#". nil for anything else.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else {
            return nil
        }
        red = Double((value >> 16) & 0xff) / 255
        green = Double((value >> 8) & 0xff) / 255
        blue = Double(value & 0xff) / 255
    }

    /// An album's palette: exactly four colours, most common first, as the backend's
    /// app/palette.py emits them. nil when any is missing or unreadable.
    static func palette(_ hexes: [String]?) -> [RGBColor]? {
        guard let hexes, hexes.count == 4 else { return nil }
        let colors = hexes.compactMap { RGBColor(hex: $0) }
        return colors.count == 4 ? colors : nil
    }

    /// HLS lightness and saturation, as Python's colorsys computes them on the backend.
    var lightness: Double {
        (max(red, green, blue) + min(red, green, blue)) / 2
    }

    var saturation: Double {
        let high = max(red, green, blue)
        let low = min(red, green, blue)
        guard high > low else { return 0 }
        return (high - low) / (lightness <= 0.5 ? high + low : 2 - high - low)
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, 1 to 21.
    func contrast(with other: RGBColor) -> Double {
        let a = relativeLuminance
        let b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The flat colour behind the cover in the player, taken from the cover's own palette.
nonisolated struct CoverField: Equatable, Sendable {
    /// The gates app/palette.py tries first. It lets a colour below them through only
    /// for a grey or near-black cover, and there the field stays off.
    static let minimumLightness = 0.15
    static let minimumSaturation = 0.20

    /// The field first, then the palette's other three in their order: the next two
    /// edge the field's hem.
    let bands: [RGBColor]

    var color: RGBColor { bands[0] }

    /// Black or white, whichever reads better. Pure black, not the app's text colour:
    /// with these two the worst flat colour still gives 4.58:1, so every cover passes AA.
    var ink: RGBColor {
        color.contrast(with: .white) >= color.contrast(with: .black) ? .white : .black
    }

    /// The most saturated of the three colours that are not the dominant one: the
    /// dominant one is usually the cover's own edge, and the cover would melt into it.
    /// nil, meaning no field, without a palette, with a malformed one, or when none of
    /// the three is colourful and light enough.
    init?(palette hexes: [String]?) {
        guard let palette = RGBColor.palette(hexes) else { return nil }
        let candidates = palette.indices.dropFirst().filter {
            palette[$0].lightness >= Self.minimumLightness && palette[$0].saturation >= Self.minimumSaturation
        }
        // max(by:) keeps the first of equals, as the mock's stable sort does.
        guard let pick = candidates.max(by: { palette[$0].saturation < palette[$1].saturation }) else {
            return nil
        }
        bands = [palette[pick]] + palette.indices.filter { $0 != pick }.map { palette[$0] }
    }
}

nonisolated enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Sistema"
        case .light: return "Chiaro"
        case .dark: return "Scuro"
        }
    }
}

/// What the Aspetto section saves.
nonisolated struct ThemeChoice: Equatable, Sendable {
    var appearance: AppAppearance
    var usesCoverField: Bool

    init(appearance: AppAppearance, usesCoverField: Bool) {
        self.appearance = appearance
        self.usesCoverField = usesCoverField
    }

    /// The saved choice or, before there is one, the nearest to what the four old
    /// modes drew: Bianco and Nero were flat, so their field is off; Adattivo and
    /// Preset were dark and coloured. A preset saved without a mode, or a mode no build
    /// knows, was drawn as Adattivo. Nothing saved is a new installation.
    init(appearance: String?, usesCoverField: Bool?, legacyMode: String?, legacyPreset: String?) {
        if let saved = appearance.flatMap(AppAppearance.init(rawValue:)) {
            self.init(appearance: saved, usesCoverField: usesCoverField ?? true)
            return
        }
        switch legacyMode {
        case "monoLight"?:
            self.init(appearance: .light, usesCoverField: false)
        case "monoDark"?:
            self.init(appearance: .dark, usesCoverField: false)
        case nil where legacyPreset == nil:
            self.init(appearance: .system, usesCoverField: true)
        default:
            self.init(appearance: .dark, usesCoverField: true)
        }
    }
}
