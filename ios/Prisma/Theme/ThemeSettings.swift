import Foundation
import Observation
import SwiftUI
import UIKit

/// The Aspetto choices, saved as they change.
@Observable
final class ThemeSettings {
    /// One for the app, so that `PrismaColor.accent` reads the same choice the settings
    /// screen writes.
    static let shared = ThemeSettings()

    private static let accentKey = "appearance.accent"
    private static let appearanceKey = "appearance.mode"
    private static let coverFieldKey = "appearance.coverField"

    private var choice: ThemeChoice

    var accent: AccentChoice {
        didSet { save() }
    }

    private init() {
        let defaults = UserDefaults.standard
        accent = AccentChoice(saved: defaults.string(forKey: Self.accentKey))
        // The old keys are read and left in place: a build from before the redesign,
        // put back on the phone, finds its theme as it was.
        choice = ThemeChoice(
            appearance: defaults.string(forKey: Self.appearanceKey),
            usesCoverField: defaults.object(forKey: Self.coverFieldKey) as? Bool,
            legacyMode: defaults.string(forKey: "theme.mode"),
            legacyPreset: defaults.string(forKey: "theme.preset")
        )
        save()
    }

    var appearance: AppAppearance {
        get { choice.appearance }
        set {
            choice.appearance = newValue
            save()
        }
    }

    /// "Colori della copertina nel player".
    var usesCoverField: Bool {
        get { choice.usesCoverField }
        set {
            choice.usesCoverField = newValue
            save()
        }
    }

    private func save() {
        UserDefaults.standard.set(choice.appearance.rawValue, forKey: Self.appearanceKey)
        UserDefaults.standard.set(choice.usesCoverField, forKey: Self.coverFieldKey)
        UserDefaults.standard.set(accent.rawValue, forKey: Self.accentKey)
    }
}

/// Puts the chosen interface style on the window this view is in, once, for
/// everything the window presents.
///
/// Not `.preferredColorScheme`: a sheet or cover given a scheme does not reliably go
/// back to the system's when the value returns to nil, and every presentation needs
/// its own copy. On the window, Sistema is `.unspecified`, which UIKit defines as
/// following the system, and the player, sheets and alerts inherit it.
struct WindowAppearance: UIViewRepresentable {
    let appearance: AppAppearance

    func makeUIView(context: Context) -> StyleView {
        StyleView()
    }

    func updateUIView(_ uiView: StyleView, context: Context) {
        switch appearance {
        case .system: uiView.style = .unspecified
        case .light: uiView.style = .light
        case .dark: uiView.style = .dark
        }
    }

    final class StyleView: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { window?.overrideUserInterfaceStyle = style }
        }

        /// The first update comes before there is a window; this comes before the first
        /// frame, so the app does not open in the wrong mode.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}
