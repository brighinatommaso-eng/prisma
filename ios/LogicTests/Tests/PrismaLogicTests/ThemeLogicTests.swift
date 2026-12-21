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
