import Foundation
import XCTest
@testable import PrismaLogic

// macOS also has a QuickDraw RGBColor, which XCTest brings into scope.
private typealias RGBColor = PrismaLogic.RGBColor

final class ThemeLogicTests: XCTestCase {
    private func rgb(_ hex: String) throws -> RGBColor {
        try XCTUnwrap(RGBColor(hex: hex), hex)
    }

    // MARK: - Colours

    func testHexParsing() throws {
        XCTAssertEqual(RGBColor(hex: "#ff0000"), RGBColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(try rgb("00FF00"), try rgb(" #00ff00 "))
        for bad in ["", "#", "#fff", "#12345", "#1234567", "#zzzzzz", "+12345", "red"] {
            XCTAssertNil(RGBColor(hex: bad), bad)
        }
    }

    func testLuminanceAndContrast() throws {
        XCTAssertEqual(RGBColor.white.relativeLuminance, 1, accuracy: 1e-9)
        XCTAssertEqual(RGBColor.black.relativeLuminance, 0)
        XCTAssertEqual(RGBColor.black.contrast(with: .white), 21, accuracy: 1e-6)
        // The label on Riproduci.
        XCTAssertEqual(try rgb("#1B1200").contrast(with: rgb("#FBA402")), 9.19, accuracy: 0.01)
    }

    // MARK: - The field behind the cover

    func testFieldIsTheMostSaturatedOfTheThreeThatAreNotDominant() throws {
        let field = try XCTUnwrap(CoverField(palette: ["#cb946f", "#255b7a", "#32414b", "#536a76"]))
        XCTAssertEqual(field.bands, try ["#255b7a", "#cb946f", "#32414b", "#536a76"].map(rgb))
        XCTAssertEqual(field.ink, .white)

        // The dominant colour loses even when it is the most saturated.
        let vivid = try XCTUnwrap(CoverField(palette: ["#ff0000", "#8a6d4b", "#f4c431", "#93a4d2"]))
        XCTAssertEqual(vivid.color, try rgb("#f4c431"))
        XCTAssertEqual(vivid.ink, .black)
    }

    func testNoFieldWithoutAUsablePalette() {
        let unusable: [[String]?] = [
            nil,
            [],
            ["#255b7a", "#cb946f", "#32414b"],
            ["#255b7a", "#cb946f", "#32414b", "#536a76", "#111111"],
            ["#255b7a", "#nothex", "#32414b", "#536a76"],
            // Grey, near-black, and grey but for the dominant colour.
            ["#808080", "#6f7070", "#b2b2b0", "#404040"],
            ["#050201", "#0a0502", "#120301", "#1a0500"],
            ["#e5482f", "#77766f", "#96958e", "#b2b2b2"],
        ]
        for palette in unusable {
            XCTAssertNil(CoverField(palette: palette), "\(palette ?? [])")
        }
    }

    /// A colour too dark to carry a field does not win on saturation alone.
    func testADarkColourIsPassedOver() throws {
        let field = try XCTUnwrap(CoverField(palette: ["#101010", "#1a0000", "#926d4b", "#808080"]))
        XCTAssertEqual(field.color, try rgb("#926d4b"))
    }

    /// Whatever the cover, the text on the field reaches AA.
    func testInkOnAnyFieldReachesAA() {
        var worst = Double.infinity
        var fields = 0
        for red in stride(from: 0, through: 255, by: 15) {
            for green in stride(from: 0, through: 255, by: 15) {
                for blue in stride(from: 0, through: 255, by: 15) {
                    let hex = String(format: "#%02x%02x%02x", red, green, blue)
                    guard let field = CoverField(palette: ["#000000", hex, "#000000", "#000000"]) else { continue }
                    fields += 1
                    worst = min(worst, field.ink.contrast(with: field.color))
                }
            }
        }
        XCTAssertGreaterThan(fields, 1000)
        XCTAssertGreaterThanOrEqual(worst, 4.5)
    }

    // MARK: - Accents

    func testAmberIsTheOneTheAppHasAlwaysHad() throws {
        for dark in [true, false] {
            XCTAssertEqual(AccentChoice.ambra.tint(dark: dark), try rgb(dark ? "#FBA402" : "#AD4800"))
            XCTAssertEqual(AccentChoice.ambra.fill(dark: dark), try rgb("#FBA402"))
            XCTAssertEqual(AccentChoice.ambra.ink(dark: dark), try rgb("#1B1200"))
        }
    }

    /// As text on the background, the surface and the raised colour of Tokens.swift, and
    /// under its own label.
    func testEveryAccentReachesAAInBothModes() throws {
        for accent in AccentChoice.allCases {
            for dark in [true, false] {
                let grounds = dark ? ["#0B0C0E", "#17181B", "#232529"] : ["#FFFFFF", "#F2F3F5", "#E6E8EB"]
                for ground in grounds {
                    XCTAssertGreaterThanOrEqual(accent.tint(dark: dark).contrast(with: try rgb(ground)), 4.5, "\(accent) \(ground)")
                }
                let ink = accent.ink(dark: dark)
                XCTAssertGreaterThanOrEqual(ink.contrast(with: accent.fill(dark: dark)), 4.5, "\(accent)")
                if accent != .ambra {
                    XCTAssertTrue(ink == .black || ink == .white, "\(accent)")
                }
            }
        }
    }

    /// The error red and the heart are 22 apart; no added accent comes closer than 20 to
    /// either. Amber is exempt: its light text is 12 from the error red, and stays as it was.
    func testNoAccentLooksLikeAnErrorOrTheHeart() throws {
        // The scale: the two reserved colours themselves.
        XCTAssertEqual(try difference(rgb("#FF7161"), rgb("#E73B86")), 22.28, accuracy: 0.1)
        for accent in AccentChoice.allCases where accent != .ambra {
            for dark in [true, false] {
                for reserved in dark ? ["#FF7161", "#E73B86"] : ["#C4281C", "#D92B77"] {
                    for color in [accent.tint(dark: dark), accent.fill(dark: dark)] {
                        XCTAssertGreaterThanOrEqual(difference(color, try rgb(reserved)), 20, "\(accent) \(reserved)")
                    }
                }
            }
        }
    }

    func testSavedAccent() {
        for accent in AccentChoice.allCases {
            XCTAssertEqual(AccentChoice(saved: accent.rawValue), accent)
        }
        XCTAssertEqual(AccentChoice(saved: nil), .ambra)
        XCTAssertEqual(AccentChoice(saved: "fucsia"), .ambra)
    }

    /// CIEDE2000, how different two colours look.
    private func difference(_ first: RGBColor, _ second: RGBColor) -> Double {
        func lab(_ color: RGBColor) -> (l: Double, a: Double, b: Double) {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
            let r = linear(color.red), g = linear(color.green), b = linear(color.blue)
            let x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047)
            let y = f(0.2126 * r + 0.7152 * g + 0.0722 * b)
            let z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
            return (116 * y - 16, 500 * (x - y), 200 * (y - z))
        }
        func cosine(_ degrees: Double) -> Double { cos(degrees * .pi / 180) }
        func hue(_ b: Double, _ a: Double) -> Double {
            let degrees = atan2(b, a) * 180 / .pi
            return degrees < 0 ? degrees + 360 : degrees
        }
        /// How much a chroma counts towards the formula's corrections for greys and blues.
        func weight(_ chroma: Double) -> Double { sqrt(pow(chroma, 7) / (pow(chroma, 7) + pow(25, 7))) }

        let p = lab(first), q = lab(second)
        let stretch = 1.5 - 0.5 * weight((hypot(p.a, p.b) + hypot(q.a, q.b)) / 2)
        let c1 = hypot(p.a * stretch, p.b), c2 = hypot(q.a * stretch, q.b)
        let h1 = hue(p.b, p.a * stretch), h2 = hue(q.b, q.a * stretch)
        var turn = h2 - h1
        if turn > 180 { turn -= 360 } else if turn < -180 { turn += 360 }
        let l = (p.l + q.l) / 2, c = (c1 + c2) / 2
        var h = h1 + turn / 2
        if h < 0 { h += 360 } else if h >= 360 { h -= 360 }
        let t1 = 1 - 0.17 * cosine(h - 30) + 0.24 * cosine(2 * h)
        let t = t1 + 0.32 * cosine(3 * h + 6) - 0.20 * cosine(4 * h - 63)
        let dl = (q.l - p.l) / (1 + 0.015 * pow(l - 50, 2) / sqrt(20 + pow(l - 50, 2)))
        let dc = (c2 - c1) / (1 + 0.045 * c)
        let dh = 2 * sqrt(c1 * c2) * sin(turn / 2 * .pi / 180) / (1 + 0.015 * c * t)
        let spread = 60 * exp(-pow((h - 275) / 25, 2))
        let rotation = -2 * weight(c) * sin(spread * .pi / 180)
        return sqrt(dl * dl + dc * dc + dh * dh + rotation * dc * dh)
    }

    // MARK: - Saved settings

    private func choice(
        _ appearance: String? = nil, field: Bool? = nil, mode: String? = nil, preset: String? = nil
    ) -> ThemeChoice {
        ThemeChoice(appearance: appearance, usesCoverField: field, legacyMode: mode, legacyPreset: preset)
    }

    func testMigrationFromTheOldModes() {
        XCTAssertEqual(choice(mode: "monoLight", preset: "neon"), ThemeChoice(appearance: .light, usesCoverField: false))
        XCTAssertEqual(choice(mode: "monoDark"), ThemeChoice(appearance: .dark, usesCoverField: false))
        XCTAssertEqual(choice(mode: "adaptive"), ThemeChoice(appearance: .dark, usesCoverField: true))
        XCTAssertEqual(choice(mode: "preset", preset: "laguna"), ThemeChoice(appearance: .dark, usesCoverField: true))
        XCTAssertEqual(choice(preset: "laguna"), ThemeChoice(appearance: .dark, usesCoverField: true))
        XCTAssertEqual(choice(mode: "retired"), ThemeChoice(appearance: .dark, usesCoverField: true))
        XCTAssertEqual(choice(), ThemeChoice(appearance: .system, usesCoverField: true))
    }

    func testASavedChoiceWinsOverTheOldKeys() {
        XCTAssertEqual(choice("light", field: true, mode: "monoDark"), ThemeChoice(appearance: .light, usesCoverField: true))
        XCTAssertEqual(choice("system", field: false, mode: "preset"), ThemeChoice(appearance: .system, usesCoverField: false))
        XCTAssertEqual(choice("dark"), ThemeChoice(appearance: .dark, usesCoverField: true))
        // An unreadable saved value is as good as none.
        XCTAssertEqual(choice("sepia", field: false, mode: "monoLight"), ThemeChoice(appearance: .light, usesCoverField: false))
    }
}
