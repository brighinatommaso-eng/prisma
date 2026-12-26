import Foundation
import SwiftUI

// MARK: - Screens and lists

extension View {
    /// The screen's flat background, behind a List or a ScrollView.
    func themedScreenBackground() -> some View {
        scrollContentBackground(.hidden)
            .background {
                PrismaColor.background
                    .ignoresSafeArea()
            }
    }

    /// A plain list whose rows draw nothing behind themselves.
    func prismaList() -> some View {
        listStyle(.plain)
            .environment(\.defaultMinListRowHeight, RowMetrics.touchTarget)
    }

    /// The system grouped list of Impostazioni and of the sheets that ask a question:
    /// opaque groups on the screen's background, never glass. Put `prismaGroup()` on
    /// each Section.
    func prismaGroupedList() -> some View {
        listStyle(.insetGrouped)
            .environment(\.defaultMinListRowHeight, RowMetrics.setting)
            .themedScreenBackground()
    }

    /// A group's rows on the opaque surface.
    func prismaGroup() -> some View {
        listRowBackground(PrismaColor.surface)
    }

    /// A content row on the screen's background, 16 pt from each edge, with no
    /// separator: rows are told apart by their own spacing.
    func prismaRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l))
    }

    /// Glass on a functional element only: bars, the mini-player, controls. Never on a
    /// list or a cover. Opaque with Reduce Transparency.
    func prismaGlass<S: Shape>(_ shape: S) -> some View {
        modifier(PrismaGlass(shape: shape))
    }

    /// One line at the default sizes; at accessibility sizes the text wraps instead of
    /// being cut, because a title is what its row is for.
    func adaptiveLineLimit(_ limit: Int = 1) -> some View {
        modifier(AdaptiveLineLimit(limit: limit))
    }
}

struct AdaptiveLineLimit: ViewModifier {
    let limit: Int

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : limit)
    }
}

struct PrismaGlass<S: Shape>: ViewModifier {
    let shape: S

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(PrismaColor.opaqueBar, in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

// MARK: - Shared pieces

/// A heading above a group of rows, in sentence case.
struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(PrismaFont.section)
            .foregroundStyle(PrismaColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The system segmented control, for choosing what a screen shows.
struct FilterChips<Option: Hashable & Identifiable>: View {
    /// What VoiceOver calls the control.
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // The segmented control does not grow with the text, so at accessibility
            // sizes the same choice is a menu, whose text does.
            Picker(title, selection: $selection) {
                choices
            }
            .pickerStyle(.menu)
        } else {
            Picker(title, selection: $selection) {
                choices
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
        }
    }

    private var choices: some View {
        ForEach(options) { option in
            Text(label(option)).tag(option)
        }
    }
}

/// Two capsule buttons side by side, or one over the other at accessibility text
/// sizes, where side by side would cut their labels.
struct ButtonPair<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.s))
            : AnyLayout(HStackLayout(spacing: Spacing.s))
        layout {
            content
        }
    }
}

/// A filled capsule, at least 48 pt tall and growing with the text: accent for the one
/// action that matters most on a screen, the raised colour for the others. Filled
/// rather than glass, because it belongs to the content. Disabled, it turns flat and
/// faint.
struct CapsuleButton: View {
    enum Kind {
        case primary
        case secondary
    }

    let title: String
    let systemImage: String
    var kind = Kind.secondary
    var font = PrismaFont.button
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let fill = !isEnabled ? PrismaColor.surface : kind == .primary ? PrismaColor.accentFill : PrismaColor.raised
        let label = !isEnabled ? PrismaColor.glyph : kind == .primary ? PrismaColor.onAccentFill : PrismaColor.text
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(font)
                .foregroundStyle(label)
                // Grows with the text: a capped label would be cut at accessibility sizes.
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .frame(maxWidth: .infinity, minHeight: RowMetrics.button)
                .background(fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Riproduci and Casuale over a list of tracks.
struct PlayShufflePair: View {
    let isEnabled: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void

    var body: some View {
        ButtonPair {
            CapsuleButton(title: "Riproduci", systemImage: "play.fill", kind: .primary, action: onPlay)
            CapsuleButton(title: "Casuale", systemImage: "shuffle", action: onShuffle)
        }
        .disabled(!isEnabled)
    }
}

/// What an empty list says instead: the placeholder cover, what is missing, and how
/// to fill it.
struct EmptyState: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 0) {
            CoverPlaceholder(palette: nil, side: CoverSize.emptyState)
                .clipShape(RoundedRectangle(cornerRadius: Radius.largeCover))
                .padding(.bottom, Spacing.l + Spacing.xs)
            Text(title)
                .font(PrismaFont.section)
                .foregroundStyle(PrismaColor.text)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(PrismaColor.secondary)
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xxl + Spacing.s)
        .accessibilityElement(children: .combine)
    }
}

/// An action written as accent text, 44 pt tall: Chiudi, Riprova, Controlla ora.
struct TextAction: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(PrismaFont.action)
                .foregroundStyle(PrismaColor.accent)
                .frame(minWidth: RowMetrics.touchTarget, minHeight: RowMetrics.touchTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// A row's second line: the artist first, then the state only when it is not the
/// normal one ("Ida Corsari · solo sul server"). The artist gives way when space runs
/// out; the state never does.
struct RowSubtitle: View {
    let artist: String?
    let state: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Room to wrap: neither the artist nor the state is cut.
                Text([artist, state].compactMap { $0 }.joined(separator: " · "))
            } else {
                HStack(spacing: 0) {
                    if let artist {
                        Text(artist)
                            .lineLimit(1)
                    }
                    if let state {
                        Text(artist == nil ? state : " · " + state)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
        }
        .font(PrismaFont.detail)
        .foregroundStyle(PrismaColor.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Four accent bars for the playing track. Still when paused or with Reduce Motion.
struct EqualizerBars: View {
    let isAnimating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 14

    private static let restingHeights: [Double] = [0.55, 1.0, 0.4, 0.75]
    /// How far ahead each bar is in its cycle, in seconds, so they never move together.
    private static let leads: [Double] = [0.3, 0.9, 0.6, 0.1]
    /// Up and down: 1.1 s each way.
    private static let period = 2.2

    var body: some View {
        let animating = isAnimating && !reduceMotion
        TimelineView(.animation(minimumInterval: nil, paused: !animating)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: height / 7) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(PrismaColor.accent)
                        .frame(width: height * 3 / 14, height: height * CGFloat(scale(index, time: time, animating: animating)))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
        .accessibilityElement()
        .accessibilityLabel(isAnimating ? "In riproduzione" : "In pausa")
    }

    /// From 30% to full height and back, eased at both ends.
    private func scale(_ index: Int, time: Double, animating: Bool) -> Double {
        guard animating else { return Self.restingHeights[index] }
        let phase = (time + Self.leads[index]).truncatingRemainder(dividingBy: Self.period) / Self.period
        return 0.3 + 0.7 * (0.5 - 0.5 * cos(phase * 2 * .pi))
    }
}

/// Download progress as a ring. nil draws a spinner, for a transfer that has not
/// reported progress yet.
struct ProgressRing: View {
    let fraction: Double?
    let color: Color
    var side: CGFloat = 20

    @ScaledMetric(relativeTo: .footnote) private var scale: CGFloat = 1

    var body: some View {
        if let fraction {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: 2.4)
                Circle()
                    .trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: side * scale, height: side * scale)
            .accessibilityElement()
            .accessibilityLabel("Download")
            .accessibilityValue("\(Int((min(1, max(0, fraction)) * 100).rounded())) percento")
        } else {
            ProgressView()
                .tint(color)
                .frame(width: side * scale, height: side * scale)
                .accessibilityLabel("Download in corso")
        }
    }
}

// MARK: - Italian labels for the primary interface

extension Formatting {
    /// "3:07", or an empty string when the server sent no duration.
    static func trackTime(_ seconds: Int?) -> String {
        guard let seconds else { return "" }
        return duration(seconds)
    }

    /// "1 brano", "12 brani".
    static func trackCount(_ count: Int) -> String {
        count == 1 ? "1 brano" : "\(count) brani"
    }

    /// "48 min", "1 h 12 min". Tracks without a duration are left out of the sum.
    static func totalDuration(_ seconds: [Int?]) -> String {
        let total = seconds.compactMap { $0 }.reduce(0, +)
        let minutes = total == 0 ? 0 : max(1, Int((Double(total) / 60).rounded()))
        if minutes < 60 {
            return "\(minutes) min"
        }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    /// "12 brani · 48 min".
    static func trackSummary(_ tracks: [TrackRowData]) -> String {
        trackCount(tracks.count) + " · " + totalDuration(tracks.map(\.durationS))
    }
}
