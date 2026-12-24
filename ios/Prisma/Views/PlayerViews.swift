import AVKit
import Foundation
import SwiftData
import SwiftUI
import UIKit

/// Whether the full-screen player is showing, and where playback was started from.
/// Shared so any screen, including ones pushed inside a tab, can open the player.
@Observable
final class PlayerPresenter {
    var isPresented = false
    /// The playlist playback was started from, for "In riproduzione da". nil means
    /// the album of the playing track. Kept in memory only: after a relaunch the
    /// restored queue shows its album.
    var sourceName: String?
}

/// The mini player as the tab view's bottom accessory. The system draws its glass,
/// places it above the tab bar, and keeps the tabs' content clear of it, on pushed
/// screens too, so no screen adds an inset of its own.
struct MiniPlayerAccessory: ViewModifier {
    @Environment(PlaybackEngine.self) private var playback
    @Environment(PlayerPresenter.self) private var presenter

    func body(content: Content) -> some View {
        // A playback error shows even when nothing is loaded, so a failure is never
        // hidden along with the player.
        let shows = playback.currentTrackID != nil || playback.lastError != nil
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: shows) {
                MiniPlayerView { presenter.isPresented = true }
            }
        } else {
            // shortcut: 26.0 has no way to hide the accessory, so it stays up with
            // "Niente in riproduzione"; drop this branch when the target is 26.1.
            content.tabViewBottomAccessory {
                MiniPlayerView { presenter.isPresented = true }
            }
        }
    }
}

// MARK: - Mini player

/// Prototype `.mini`: cover, title and a second line, the heart, play/pause and next,
/// and a thin progress line. The second line is the artist, or while buffering or
/// after an error says so in its place, so the bar never changes height. Tapping the
/// track opens the full player.
struct MiniPlayerView: View {
    let openPlayer: () -> Void

    @Environment(PlaybackEngine.self) private var playback
    /// The heart is whether the playing track is in Preferiti, which only this says.
    @Query private var favourites: [FavouriteTrack]

    var body: some View {
        // The one place this view reads the store: the engine's fetch, projected
        // before anything below it sees the result.
        if let track = Projection.nowPlaying(playback.currentTrack, favourites: favourites) {
            HStack(spacing: 0) {
                Button(action: openPlayer) {
                    HStack(spacing: Spacing.m) {
                        CoverArt(cover: track.cover, side: CoverSize.mini, cornerRadius: Radius.cover)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(track.title)
                                .font(PrismaFont.action)
                                .foregroundStyle(PrismaColor.text)
                                .lineLimit(1)
                            secondLine(artist: track.artist)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Apre il player")

                FavouriteButton(draft: track.favouriteDraft, isFavourite: track.isFavourite)
                control(playback.isPlaying ? "pause.fill" : "play.fill", label: playback.isPlaying ? "Pausa" : "Riproduci") {
                    playback.togglePlayPause()
                }
                control("forward.fill", label: "Brano successivo", enabled: playback.hasNext) {
                    playback.next()
                }
            }
            .padding(.leading, Spacing.m)
            .overlay(alignment: .bottom) {
                progressLine
            }
        } else {
            Button(action: openPlayer) {
                HStack(spacing: Spacing.s) {
                    if playback.lastError != nil {
                        Image(systemName: "exclamationmark.triangle")
                            .accessibilityHidden(true)
                        Text("Errore · tocca per sapere perché")
                    } else {
                        Text("Niente in riproduzione")
                    }
                    Spacer(minLength: 0)
                }
                .font(PrismaFont.action)
                .foregroundStyle(playback.lastError != nil ? PrismaColor.error : PrismaColor.secondary)
                .padding(.horizontal, Spacing.l)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func secondLine(artist: String?) -> some View {
        if playback.lastError != nil {
            Text("Errore · tocca per sapere perché")
                .font(PrismaFont.caption)
                .foregroundStyle(PrismaColor.error)
                .lineLimit(1)
        } else if playback.isBuffering {
            // It cannot stay up: `PlaybackEngine`'s streaming deadline ends the wait,
            // in audio or in a sentence, within fifteen seconds.
            Text("In attesa dell'audio dal server…")
                .font(PrismaFont.caption)
                .foregroundStyle(PrismaColor.secondary)
                .lineLimit(1)
        } else if let artist {
            Text(artist)
                .font(PrismaFont.caption)
                .foregroundStyle(PrismaColor.secondary)
                .lineLimit(1)
        }
    }

    /// Each control is its own button with the whole square as its hit area; a plain
    /// button otherwise only responds on the glyph.
    private func control(_ systemName: String, label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(PrismaFont.glyph)
                .foregroundStyle(enabled ? PrismaColor.text : PrismaColor.glyph)
                .frame(minWidth: RowMetrics.touchTarget, minHeight: RowMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Prototype `.pr`.
    private var progressLine: some View {
        let fraction = playback.duration > 0 ? min(1, max(0, playback.elapsed / playback.duration)) : 0
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(PrismaColor.track)
                Rectangle()
                    .fill(PrismaColor.text)
                    .frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 2)
        .padding(.horizontal, Spacing.xl)
        .accessibilityHidden(true)
    }
}

// MARK: - Full player

/// Prototype player: the cover's field behind the status bar, the context line and
/// the cover, ending in the wavy hem; then title and artist with the heart, where the
/// audio comes from, the seek bar, transport, and queue and AirPlay at the bottom.
struct FullPlayerView: View {
    /// The app's scheme, read outside this presentation. The presentation itself
    /// takes the style the status bar needs (`PresentationStyle`), so the views
    /// inside are given this one back.
    let appScheme: ColorScheme

    @Environment(PlaybackEngine.self) private var playback
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(ThemeSettings.self) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// The heart is whether the playing track is in Preferiti, which only this says.
    @Query private var favourites: [FavouriteTrack]

    @State private var showingQueue = false
    @State private var addingToPlaylist = false
    /// The finger is on the seek bar, so the player must not scroll.
    @State private var isScrubbing = false

    @ScaledMetric(relativeTo: .largeTitle) private var playSide: CGFloat = 72
    @ScaledMetric(relativeTo: .title) private var skipSide: CGFloat = 56

    var body: some View {
        // The one place this screen reads the store.
        let track = Projection.nowPlaying(playback.currentTrack, favourites: favourites)
        // The palette arrives with the projected row, as a value.
        let field = theme.usesCoverField ? CoverField(palette: track?.cover.palette) : nil

        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header(track, field: field, size: proxy.size)
                    if let track {
                        details(track)
                            .padding(.top, field == nil ? Spacing.xl : Spacing.m)
                            .padding(.horizontal, Spacing.l)
                    } else {
                        EmptyState(
                            title: "Non c'è niente in riproduzione",
                            message: "Tocca un brano in Libreria: se è sul telefono parte subito, se è solo sul server parte in streaming quando il server risponde."
                        )
                    }
                    messages
                        .padding(.top, Spacing.l)
                        .padding(.horizontal, Spacing.l)
                    Spacer(minLength: Spacing.l)
                    bottomRow
                        .padding(.horizontal, Spacing.l)
                        .padding(.bottom, Spacing.m)
                }
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(isScrubbing)
        }
        .themedScreenBackground()
        // VoiceOver's two-finger Z closes the player, as it closes any sheet.
        .accessibilityAction(.escape) { dismiss() }
        // Reduce Motion: the field changes colour without a fade.
        .animation(reduceMotion ? nil : Motion.content, value: field)
        .environment(\.colorScheme, appScheme)
        .background {
            PresentationStyle(style: statusBarStyle(field))
        }
        .sheet(isPresented: $showingQueue) {
            QueueSheet()
                .environment(\.colorScheme, appScheme)
        }
        .sheet(isPresented: $addingToPlaylist) {
            // The id, which the engine holds anyway: the sheet outlives the track it
            // was opened for, and resolves it itself.
            if let id = playback.currentTrackID {
                AddToPlaylistSheet(trackID: id)
                    .environment(\.colorScheme, appScheme)
            }
        }
    }

    /// Dark content over a light field and light over a dark one; without a field,
    /// whatever the app's own scheme gives.
    private func statusBarStyle(_ field: CoverField?) -> UIUserInterfaceStyle {
        if let field {
            return field.ink == .white ? .dark : .light
        }
        return appScheme == .dark ? .dark : .light
    }

    /// The context line and the cover, on the field when there is one. The field's
    /// flat colour runs up behind the status bar; the hem is a view of its own below,
    /// so what follows is laid out after it rather than pushed down by an offset.
    @ViewBuilder
    private func header(_ track: TrackRowData?, field: CoverField?, size: CGSize) -> some View {
        VStack(spacing: 0) {
            topBar(source: track.map { presenter.sourceName ?? $0.albumTitle ?? "Libreria" }, ink: field?.ink.color)
            if let track {
                // Prototype `.hero`: narrower on the field, so the field shows round it.
                let inset = field == nil ? Spacing.l : Spacing.xxl
                CoverArt(cover: track.cover, side: max(120, min(size.width - 2 * inset, size.height * 0.45)), cornerRadius: Radius.largeCover)
                    .padding(.top, Spacing.l)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, field == nil ? 0 : Spacing.m)
        .background {
            if let field {
                field.color.color
                    .ignoresSafeArea(edges: .top)
            }
        }
        if let field {
            CoverFieldView(field: field)
                .frame(height: CoverFieldView.hemHeight)
        }
    }

    /// Close, where playback started, and more actions. On the field the words take
    /// the field's ink; the two buttons are glass, opaque with Reduce Transparency,
    /// where they take the app's text colour instead.
    private func topBar(source: String?, ink: Color?) -> some View {
        HStack(spacing: Spacing.s) {
            Button {
                dismiss()
            } label: {
                barGlyph("chevron.down", ink: ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chiudi il player")

            VStack(spacing: 0) {
                if let source {
                    Text("In riproduzione da")
                        .font(PrismaFont.detail)
                        .foregroundStyle(ink ?? PrismaColor.secondary)
                    Text(source)
                        .font(PrismaFont.detail.weight(.semibold))
                        .foregroundStyle(ink ?? PrismaColor.text)
                        .adaptiveLineLimit()
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)

            Menu {
                Button {
                    addingToPlaylist = true
                } label: {
                    Label("Aggiungi a playlist…", systemImage: "text.badge.plus")
                }
                .disabled(playback.currentTrack == nil)
                Button {
                    showingQueue = true
                } label: {
                    Label("Coda", systemImage: "list.bullet")
                }
            } label: {
                barGlyph("ellipsis", ink: ink)
            }
            .accessibilityLabel("Altre azioni")
        }
    }

    private func barGlyph(_ systemName: String, ink: Color?) -> some View {
        Image(systemName: systemName)
            .font(PrismaFont.glyph.weight(.semibold))
            .foregroundStyle(reduceTransparency ? PrismaColor.text : ink ?? PrismaColor.text)
            .frame(minWidth: RowMetrics.touchTarget, minHeight: RowMetrics.touchTarget)
            .contentShape(Circle())
            .prismaGlass(Circle())
    }

    @ViewBuilder
    private func details(_ track: TrackRowData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Prototype `.tt`.
            HStack(alignment: .top, spacing: Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(PrismaFont.title)
                        .foregroundStyle(PrismaColor.text)
                        .adaptiveLineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text(track.artist ?? "Artista sconosciuto")
                        .font(PrismaFont.rowTitle)
                        .foregroundStyle(PrismaColor.secondary)
                        .adaptiveLineLimit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                FavouriteButton(draft: track.favouriteDraft, isFavourite: track.isFavourite)
                    .padding(.trailing, -10)
            }

            // Where this track's audio is coming from, because it changes what happens
            // if the network goes: a file keeps playing, a stream does not.
            if playback.isStreaming {
                Label(
                    playback.isBuffering ? "In attesa dell'audio dal server…" : "In streaming dal server",
                    systemImage: "antenna.radiowaves.left.and.right"
                )
                .font(PrismaFont.detail)
                .foregroundStyle(PrismaColor.secondary)
                .padding(.top, Spacing.s)
            }

            SeekBar(
                elapsed: playback.elapsed,
                duration: playback.duration,
                entry: QueueEntry(index: playback.currentIndex, id: playback.currentTrackID),
                isScrubbing: $isScrubbing
            ) { seconds in
                playback.seek(to: seconds)
            }
            .padding(.top, Spacing.m)

            transport
                .padding(.top, Spacing.l)

            if let problem = playback.artworkProblem {
                ProblemBlock(problem)
                    .padding(.top, Spacing.m)
            }
        }
    }

    /// Prototype `.trn`: shuffle, previous, play, next, repeat.
    private var transport: some View {
        HStack(spacing: 0) {
            toggle("shuffle", active: playback.shuffle, label: playback.shuffle ? "Casuale attivo" : "Casuale disattivo") {
                playback.setShuffle(!playback.shuffle)
            }
            Spacer(minLength: 0)
            skip("backward.fill", label: "Brano precedente", enabled: true) {
                playback.previous()
            }
            Spacer(minLength: 0)
            Button {
                playback.togglePlayPause()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.largeTitle)
                    .foregroundStyle(PrismaColor.onAccentFill)
                    // Capped: five controls that all grew with the text would no longer
                    // fit across the screen at accessibility sizes.
                    .frame(width: min(playSide, 88), height: min(playSide, 88))
                    .contentShape(Circle())
            }
            .modifier(PlayButtonStyle())
            .buttonBorderShape(.circle)
            .tint(PrismaColor.accentFill)
            .accessibilityLabel(playback.isPlaying ? "Pausa" : "Riproduci")
            Spacer(minLength: 0)
            skip("forward.fill", label: "Brano successivo", enabled: playback.hasNext) {
                playback.next()
            }
            Spacer(minLength: 0)
            toggle(playback.repeatMode == .one ? "repeat.1" : "repeat", active: playback.repeatMode != .off, label: repeatLabel) {
                playback.setRepeat(nextRepeatMode)
            }
        }
        .padding(.horizontal, -10)
    }

    private var repeatLabel: String {
        switch playback.repeatMode {
        case .off: return "Ripeti disattivo"
        case .all: return "Ripeti la coda"
        case .one: return "Ripeti il brano"
        }
    }

    private var nextRepeatMode: PlaybackEngine.RepeatMode {
        switch playback.repeatMode {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    private func skip(_ systemName: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(PrismaFont.largeGlyph)
                .foregroundStyle(enabled ? PrismaColor.text : PrismaColor.glyph)
                .frame(width: min(skipSide, 64), height: min(skipSide, 64))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Shuffle and repeat: accent with a dot under the glyph while on, so the state is
    /// not told by colour alone.
    private func toggle(_ systemName: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(PrismaFont.glyph.weight(.semibold))
                .foregroundStyle(active ? PrismaColor.accent : PrismaColor.secondary)
                .frame(minWidth: RowMetrics.touchTarget, minHeight: RowMetrics.touchTarget)
                .overlay(alignment: .bottom) {
                    if active {
                        Circle()
                            .fill(PrismaColor.accent)
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// What the engine did on its own, and playback errors.
    private var messages: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let message = playback.message {
                Text(message)
                    .font(PrismaFont.detail)
                    .foregroundStyle(PrismaColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DismissLink { playback.clearMessage() }
            }
            if let error = playback.lastError {
                ProblemBlock(PlainLanguage.message(for: error))
                DismissLink { playback.clearError() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Prototype `.bot`: queue and AirPlay.
    private var bottomRow: some View {
        HStack {
            Button {
                showingQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(PrismaFont.glyph)
                    .foregroundStyle(PrismaColor.secondary)
                    .frame(minWidth: RowMetrics.touchTarget, minHeight: RowMetrics.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Coda")
            Spacer()
            AirPlayButton(tint: PrismaColor.secondaryUI)
                .frame(width: RowMetrics.touchTarget, height: RowMetrics.touchTarget)
                .accessibilityLabel("AirPlay")
        }
        .padding(.horizontal, -10)
    }
}

/// The status bar takes its colour from the style of the presentation it is shown
/// over. This gives the player's presentation the style that reads over what is
/// behind the status bar; the player's views are handed the app's scheme back
/// through the environment. The window is left alone: that is `WindowAppearance`'s.
private struct PresentationStyle: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> StyleView {
        StyleView()
    }

    func updateUIView(_ uiView: StyleView, context: Context) {
        uiView.style = style
    }

    final class StyleView: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        /// The controller this view is in, and up to the one that was presented.
        private func apply() {
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let current = responder, !(current is UIViewController) {
                responder = current.next
            }
            guard var controller = responder as? UIViewController else { return }
            while let parent = controller.parent {
                controller = parent
            }
            controller.overrideUserInterfaceStyle = style
            controller.setNeedsStatusBarAppearanceUpdate()
        }
    }
}

/// Glass for the play button; with Reduce Transparency the opaque prominent style, in
/// the same accent, so the button never depends on what is behind it.
private struct PlayButtonStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.glassProminent)
        }
    }
}

/// Which entry of the queue is playing: a drag begun on one never seeks another.
private struct QueueEntry: Equatable {
    let index: Int?
    let id: String?
}

/// Prototype `.seek`: a 6 pt track, 12 pt while touched, over a 44 pt touch area, and
/// the elapsed and remaining times. Adjustable with VoiceOver in 10 s steps.
private struct SeekBar: View {
    let elapsed: TimeInterval
    let duration: TimeInterval
    let entry: QueueEntry
    @Binding var isScrubbing: Bool
    let onSeek: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Not @State: when the scroll view takes the touch there is no onEnded, and only
    // this goes back to nil by itself.
    @GestureState private var dragFraction: Double? = nil
    /// The entry under the finger when the drag began. The point tells a new drag from
    /// a cancelled one, which leaves its own behind.
    @State private var start: (point: CGPoint, entry: QueueEntry)?

    var body: some View {
        // nil once the track has changed under the finger: the new one is shown as it is.
        let scrub = start?.entry == entry ? dragFraction : nil
        let shown = scrub.map { $0 * duration } ?? elapsed
        let fraction = duration > 0 ? min(1, max(0, shown / duration)) : 0
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(PrismaColor.track)
                    Capsule()
                        .fill(PrismaColor.text)
                        .frame(width: width * fraction)
                }
                .frame(width: width, height: scrub == nil ? 6 : 12)
                .animation(reduceMotion ? nil : Motion.quick, value: scrub == nil)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                // High priority and from the first point, or the player scrolls instead.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .updating($dragFraction) { value, state, _ in
                            state = min(1, max(0, value.location.x / width))
                        }
                        .onChanged { value in
                            if start?.point != value.startLocation {
                                start = (value.startLocation, entry)
                            }
                        }
                        .onEnded { value in
                            if start?.entry == entry {
                                onSeek(min(1, max(0, value.location.x / width)) * duration)
                            }
                            start = nil
                        },
                    including: duration > 0 ? .all : .subviews
                )
            }
            .frame(height: RowMetrics.touchTarget)

            HStack {
                Text(Formatting.clock(shown))
                Spacer()
                Text("-" + Formatting.clock(max(0, duration - shown)))
            }
            .font(PrismaFont.time)
            .foregroundStyle(PrismaColor.secondary)
        }
        // Follows the gesture state, so a cancelled drag clears it too.
        .onChange(of: dragFraction != nil) { _, touching in
            isScrubbing = touching
        }
        .onDisappear { isScrubbing = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Posizione nel brano")
        .accessibilityValue("\(Formatting.clock(shown)) di \(Formatting.clock(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                onSeek(min(duration, elapsed + 10))
            case .decrement:
                onSeek(max(0, elapsed - 10))
            @unknown default:
                break
            }
        }
    }
}

/// The play queue in order, the current track marked by the equaliser.
private struct QueueSheet: View {
    @Environment(PlaybackEngine.self) private var playback
    @Environment(ServerReachability.self) private var reachability
    @Environment(\.dismiss) private var dismiss
    @Query private var tracks: [StoredTrack]

    var body: some View {
        // The one place this sheet reads the store.
        let rows = Projection.queue(ids: playback.queue, tracks: tracks)
        let server = ServerState(reachability.isReachable)
        NavigationStack {
            List {
                if rows.isEmpty {
                    Text("La coda è vuota.")
                        .font(PrismaFont.rowTitle)
                        .foregroundStyle(PrismaColor.secondary)
                        .padding(.vertical, Spacing.l)
                        .prismaRow()
                }
                ForEach(rows) { row in
                    // A queue keeps its tracks when the server goes; what changes
                    // is which of them can play, so the ones that will be passed
                    // over say so after the artist rather than disappearing.
                    let state = row.skippedReason(server) ?? (row.source == .onServer ? "in streaming" : nil)
                    HStack(spacing: Spacing.m) {
                        Text("\(row.id + 1)")
                            .font(PrismaFont.time)
                            .foregroundStyle(PrismaColor.secondary)
                            .frame(minWidth: 24, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(PrismaFont.rowTitle)
                                .foregroundStyle(PrismaColor.text)
                                .adaptiveLineLimit()
                            RowSubtitle(artist: row.artist, state: state)
                        }
                        Spacer(minLength: Spacing.s)
                        if row.id == playback.currentIndex {
                            EqualizerBars(isAnimating: playback.isPlaying)
                                .modifier(SymbolFrame())
                        }
                    }
                    .frame(minHeight: RowMetrics.track)
                    .accessibilityElement(children: .combine)
                    .prismaRow()
                }
            }
            .prismaList()
            .themedScreenBackground()
            .navigationTitle("Coda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
        }
    }
}

/// The system AirPlay route picker.
private struct AirPlayButton: UIViewRepresentable {
    let tint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = tint
        view.activeTintColor = tint
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        uiView.activeTintColor = tint
    }
}
