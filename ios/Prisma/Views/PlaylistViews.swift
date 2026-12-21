import Foundation
import SwiftData
import SwiftUI

/// The two halves of the Library tab.
///
/// There is no album segment: albums are still what a cover and an artist name come
/// from, but they are not browsed. Preferiti is the collection, and a track reaches
/// it from Cerca or from the library it was already in.
enum LibraryFilter: String, CaseIterable, Identifiable {
    case favourites
    case playlists

    var id: String { rawValue }

    var label: String {
        switch self {
        case .favourites: return "Preferiti"
        case .playlists: return "Playlist"
        }
    }
}

/// A heart that adds the track to Preferiti or takes it out, with the whole
/// `hitSize` area tappable (a plain button otherwise responds only on the drawn
/// glyph).
///
/// Takes a draft rather than an id: a favourite is keyed by the video id and needs
/// no track, so this works on a search result that is in no library at all.
struct FavouriteButton: View {
    let draft: FavouriteDraft
    let isFavourite: Bool
    var hitSize = CGSize(width: 44, height: 44)
    var glyphSize: CGFloat = 19

    @Environment(PlaylistStore.self) private var store
    @Environment(\.prismaInk) private var ink

    var body: some View {
        Button {
            store.toggleFavourite(draft)
        } label: {
            Image(systemName: isFavourite ? "heart.fill" : "heart")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(isFavourite ? ink.favourite : ink.secondary)
                .frame(width: hitSize.width, height: hitSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavourite ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti")
    }
}

/// Errors and notices from playlist actions, with a way to dismiss them. What the
/// collection sync did to the collection has a line of its own here, so the next
/// playlist action cannot replace it before it has been read.
struct PlaylistStoreMessages: View {
    @Environment(PlaylistStore.self) private var store
    @Environment(CollectionSync.self) private var collection

    var body: some View {
        if let error = store.lastError {
            VStack(alignment: .leading, spacing: 0) {
                ProblemBlock(error: error)
                DismissLink { store.clearError() }
            }
            .prismaRow()
        }
        if let notice = store.notice {
            message(notice) { store.clearNotice() }
        }
        if let notice = collection.notice {
            message(notice) { collection.clearNotice() }
        }
    }

    private func message(_ text: String, dismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .font(PrismaFont.detail)
                .foregroundStyle(PrismaColor.secondary)
                .padding(.top, Spacing.s)
            DismissLink(action: dismiss)
        }
        .prismaRow()
    }
}

/// Chiudi, under a message the user has read.
struct DismissLink: View {
    let action: () -> Void

    var body: some View {
        TextAction("Chiudi", action: action)
    }
}

// MARK: - Playlists filter

struct PlaylistsContent: View {
    @Environment(PlaylistStore.self) private var store
    @Environment(\.modelContext) private var context
    @Query(sort: \Playlist.sortPosition) private var playlists: [Playlist]
    @Query private var entries: [PlaylistEntry]
    /// A slot may name a track that has no library row yet, so the summary resolves
    /// it the same way the playlist's own screen does.
    @Query private var tracks: [StoredTrack]
    @Query private var favourites: [FavouriteTrack]

    @State private var creating = false
    @State private var newName = ""
    @State private var renaming: PlaylistSummaryData?
    @State private var renameText = ""
    @State private var confirmation: DestructiveConfirmation?

    var body: some View {
        // The one place this filter reads the store.
        let summaries = Projection.playlistSummaries(playlists, entries: entries, tracks: tracks, favourites: favourites)

        ButtonPair {
            CapsuleButton(title: "Nuova playlist", systemImage: "plus", font: PrismaFont.action) {
                newName = ""
                creating = true
            }
            DemusImportButton()
        }
        .padding(.top, Spacing.l)
        .padding(.bottom, Spacing.s)
        .prismaRow()
        .alert("Nuova playlist", isPresented: $creating) {
            TextField("Nome", text: $newName)
            Button("Crea") { store.createPlaylist(named: newName) }
            Button("Annulla", role: .cancel) {}
        }
        .alert("Rinomina playlist", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Nome", text: $renameText)
            Button("Rinomina") {
                if let renaming, let playlist = ModelLookup.playlist(renaming.id, in: context) {
                    store.rename(playlist, to: renameText)
                }
            }
            Button("Annulla", role: .cancel) {}
        }
        .destructiveConfirmation($confirmation)

        PlaylistStoreMessages()

        if summaries.isEmpty {
            EmptyState(
                title: "Nessuna playlist",
                message: "Tocca Nuova playlist per crearne una, oppure importane una da Demus."
            )
            .prismaRow()
        }

        ForEach(summaries) { summary in
            NavigationLink {
                PlaylistDetailView(playlistID: summary.id, name: summary.name)
            } label: {
                PlaylistSummaryRow(summary: summary)
            }
            .swipeActions(edge: .trailing) {
                // Asks first, like every other destructive action: the swipe only
                // opens the question, and the playlist goes on Elimina playlist.
                // Red by tint rather than by role: a destructive role makes the
                // list animate the row away before the question is answered.
                Button("Elimina") {
                    confirmation = .deletePlaylist(summary.id, named: summary.name, store: store, context: context)
                }
                .tint(.red)
                Button("Rinomina") {
                    renameText = summary.name
                    renaming = summary
                }
            }
            .prismaRow()
        }
        // No onDelete: its edit-mode button would read "Delete". Swipe offers Elimina.
        .onMove { source, destination in
            // The offsets belong to the list as projected, so the resolved playlists
            // must still be that same list; if one has gone the list is about to be
            // drawn again and the drop is simply not applied.
            let resolved = ModelLookup.playlists(summaries.map(\.id), in: context)
            guard resolved.count == summaries.count else { return }
            store.movePlaylists(resolved, from: source, to: destination)
        }
    }
}

extension DestructiveConfirmation {
    /// Deleting a playlist, from the swipe on its row in the list and from its own
    /// screen's menu: the same question in both places, naming the playlist and
    /// saying what goes and what stays.
    ///
    /// By id, resolved at the tap, like every action here. `then` runs after the
    /// deletion; the playlist's own screen uses it to go back to the list.
    static func deletePlaylist(
        _ id: UUID,
        named name: String,
        store: PlaylistStore,
        context: ModelContext,
        then done: @escaping () -> Void = {}
    ) -> DestructiveConfirmation {
        DestructiveConfirmation(
            title: "Eliminare la playlist “\(name)”?",
            message: "Si cancellano la playlist e il suo elenco di brani, nient'altro. I brani restano nei preferiti e dove sono adesso, sul telefono o sul server: nessun file viene eliminato.",
            button: "Elimina playlist"
        ) {
            store.delete(ModelLookup.playlists([id], in: context))
            done()
        }
    }
}

/// A playlist in the list: its mosaic, name and length. The navigation link adds the
/// chevron.
private struct PlaylistSummaryRow: View {
    let summary: PlaylistSummaryData

    var body: some View {
        HStack(spacing: Spacing.m) {
            PlaylistMosaic(covers: summary.covers, side: CoverSize.playlistRow, cornerRadius: Radius.cover)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .font(PrismaFont.rowTitle.weight(.medium))
                    .foregroundStyle(PrismaColor.text)
                    .lineLimit(1)
                Text(Formatting.trackSummary(summary.tracks))
                    .font(PrismaFont.detail)
                    .foregroundStyle(PrismaColor.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
        .frame(minHeight: RowMetrics.playlist)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Playlist detail

struct PlaylistDetailView: View {
    let playlistID: UUID
    /// The name the list screen knew when it pushed this, so the title is right even
    /// in the moment before the first projection.
    let name: String

    @Environment(PlaylistStore.self) private var store
    @Environment(PlaybackEngine.self) private var playback
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(ServerReachability.self) private var reachability
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \Playlist.sortPosition) private var playlists: [Playlist]
    @Query private var allEntries: [PlaylistEntry]
    /// A slot added from Cerca has no library row until its track is acquired, and
    /// until then it is its favourite that knows the title: both are read here, once.
    @Query private var tracks: [StoredTrack]
    @Query private var favourites: [FavouriteTrack]

    @State private var renaming = false
    @State private var renameText = ""
    @State private var editMode: EditMode = .inactive
    /// Which of the two sources the + opened, each its own sheet.
    @State private var addingFrom: AddTrackSource?
    @State private var confirmation: DestructiveConfirmation?

    var body: some View {
        // The one place this screen reads the store.
        let data = Projection.playlist(
            id: playlistID, playlists: playlists, entries: allEntries,
            tracks: tracks, favourites: favourites
        )

        List {
            if let data {
                content(data)
            }
        }
        .prismaList()
        .environment(\.editMode, $editMode)
        .navigationTitle(data?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditModeButton(editMode: $editMode)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(AddTrackSource.allCases) { source in
                        Button {
                            addingFrom = source
                        } label: {
                            Label(source.label, systemImage: source.symbol)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(PrismaFont.glyph)
                }
                .accessibilityLabel("Aggiungi brani")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        renameText = data?.name ?? name
                        renaming = true
                    } label: {
                        Label("Rinomina…", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        // Back to the list once it is gone: this screen would
                        // otherwise stay open on a playlist that no longer exists.
                        let dismiss = self.dismiss
                        confirmation = .deletePlaylist(
                            playlistID,
                            named: data?.name ?? name,
                            store: store,
                            context: context
                        ) {
                            dismiss()
                        }
                    } label: {
                        Label("Elimina playlist", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(PrismaFont.glyph)
                }
                .accessibilityLabel("Altre azioni")
            }
        }
        .sheet(item: $addingFrom) { source in
            // By id: each sheet stays up on its own while this screen changes
            // behind it, and says so if the playlist is deleted meanwhile.
            switch source {
            case .favourites:
                AddFavouritesToPlaylistSheet(playlistID: playlistID)
            case .search:
                PlaylistSearchSheet(playlistID: playlistID)
            }
        }
        .destructiveConfirmation($confirmation)
        // A slot chosen in Cerca names its track by video id until the sync writes
        // the library row; the moment the projection sees that row, the slot is
        // linked to it, so it behaves like any other slot from then on.
        .task(id: data?.awaitsAdoption ?? false) {
            guard data?.awaitsAdoption == true,
                  let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
            store.adoptLibraryRows(in: playlist)
        }
        .alert("Rinomina playlist", isPresented: $renaming) {
            TextField("Nome", text: $renameText)
            Button("Rinomina") {
                guard let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
                store.rename(playlist, to: renameText)
            }
            Button("Annulla", role: .cancel) {}
        }
        // Pushed inside a tab, so it needs the mini player inset itself.
        .miniPlayerInset()
        .themedScreenBackground()
    }

    @ViewBuilder
    private func content(_ data: PlaylistData) -> some View {
        header(data)
            .prismaRow()

        PlaylistStoreMessages()

        if data.rows.isEmpty {
            EmptyState(
                title: "Playlist vuota",
                message: "Tocca + qui sopra per aggiungere brani dai preferiti o cercandoli, oppure tieni premuto su un brano in Libreria o Cerca."
            )
            .prismaRow()
        }

        ForEach(Array(data.rows.enumerated()), id: \.element.id) { index, row in
            // The cover takes the number's place; VoiceOver still says where it is.
            let position = "\(index + 1) di \(data.rows.count)"
            Group {
                if let track = row.track {
                    TrackRow(
                        data: track,
                        position: position,
                        placement: PlaylistPlacement(playlistID: data.id, entryID: row.entryID),
                        // A track on neither the phone nor the server — added with
                        // the plus — asks where to keep it when tapped, as it does
                        // in Preferiti and in Cerca, instead of doing nothing.
                        choosesDestination: track.favouriteState == .notAcquired,
                        play: {
                            presenter.sourceName = data.name
                            play(fromEntryAt: index)
                        }
                    ) {
                        TrackArtwork(data: track)
                    }
                } else {
                    MissingEntryRow(
                        playlistID: data.id,
                        entryID: row.entryID,
                        reason: row.missing ?? .leftTheLibrary,
                        position: position
                    )
                }
            }
            .prismaRow()
        }
        .onMove { source, destination in
            move(rows: data.rows, from: source, to: destination)
        }

        // Two different kinds of missing, and only one of them is a download this
        // screen can start: the server has to have the file.
        if data.downloadableCount > 0 {
            TextAction(data.downloadableCount == 1 ? "Scarica 1 brano mancante" : "Scarica \(data.downloadableCount) brani mancanti") {
                guard let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
                store.downloadMissing(in: playlist)
            }
            .padding(.top, Spacing.s)
            .prismaRow()
        }

        // Not what Scarica can fetch, so said apart from it — and pointing at the
        // rows themselves, which ask where to keep the track when tapped.
        if data.notAcquiredCount > 0 {
            Text(data.notAcquiredCount == 1
                 ? "1 brano non è né sul telefono né sul server: toccalo per scegliere dove scaricarlo"
                 : "\(data.notAcquiredCount) brani non sono né sul telefono né sul server: tocca ciascuno per scegliere dove scaricarlo")
                .font(PrismaFont.detail)
                .foregroundStyle(PrismaColor.secondary)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.l)
                .prismaRow()
        }
    }

    /// Mosaic on the left, name and length on the right (one over the other at
    /// accessibility text sizes), then Riproduci and Casuale. Long press on the
    /// mosaic and name offers the playlist-wide actions of `CollectionMenu`; the
    /// buttons keep their own press.
    private func header(_ data: PlaylistData) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.m))
            : AnyLayout(HStackLayout(spacing: Spacing.l))
        // What can play now, which with the server answering includes the entries
        // that are only on it.
        let playable = data.playable(ServerState(reachability.isReachable))
        return VStack(alignment: .leading, spacing: 0) {
            layout {
                PlaylistMosaic(covers: data.covers, side: CoverSize.header, cornerRadius: Radius.largeCover)
                VStack(alignment: .leading, spacing: 6) {
                    Text(data.name)
                        .font(PrismaFont.title)
                        .foregroundStyle(PrismaColor.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(Formatting.trackSummary(data.tracks))
                        .font(PrismaFont.detail)
                        .foregroundStyle(PrismaColor.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xs)
            .modifier(CollectionMenu(
                tracks: data.tracks,
                name: data.name,
                problemKey: "playlist-\(data.id.uuidString)"
            ))

            PlayShufflePair(isEnabled: !playable.isEmpty) {
                guard let first = playable.first else { return }
                // Riproduci plays in playlist order, even if shuffle was left on.
                playback.setShuffle(false)
                presenter.sourceName = data.name
                play(fromEntryAt: first)
            } onShuffle: {
                // The smart shuffle chooses the first track too, so none is picked here.
                guard let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
                presenter.sourceName = data.name
                store.playShuffled(playlist)
            }
            .padding(.vertical, Spacing.m)
        }
    }

    private func play(fromEntryAt index: Int) {
        guard let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
        store.play(playlist, fromEntryAt: index)
    }

    private func move(rows: [PlaylistRowData], from source: IndexSet, to destination: Int) {
        // The offsets belong to the list as projected, so the resolved entries must
        // still be that same list; if one has gone the list is about to be drawn
        // again and the drop is simply not applied.
        guard let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
        let resolved = ModelLookup.playlistEntries(rows.map(\.entryID), in: context)
        guard resolved.count == rows.count else { return }
        store.moveEntries(in: playlist, ordered: resolved, from: source, to: destination)
    }
}

/// A slot with nothing left to show. Not a track row: there is no track to act on,
/// only the slot to remove. `reason` says which of the two ways it happened — the
/// library row went, or the slot names a video id that is in neither the library nor
/// Preferiti.
private struct MissingEntryRow: View {
    let playlistID: UUID
    let entryID: UUID
    let reason: MissingEntryReason
    /// "3 di 53", for VoiceOver, like the track rows around it.
    let position: String

    @Environment(PlaylistStore.self) private var store
    @Environment(\.modelContext) private var context

    var body: some View {
        HStack(spacing: Spacing.m) {
            CoverPlaceholder(palette: nil, side: CoverSize.row)
                .clipShape(RoundedRectangle(cornerRadius: Radius.cover))
                .opacity(0.45)
            Text(reason.text)
                .font(PrismaFont.rowTitle)
                .foregroundStyle(PrismaColor.secondary)
                .accessibilityLabel("\(position), \(reason.text)")
            Spacer(minLength: Spacing.s)
            TextAction("Rimuovi") { remove() }
        }
        .padding(.vertical, 6)
        .frame(minHeight: RowMetrics.track)
        .swipeActions(edge: .trailing) {
            Button("Rimuovi", role: .destructive) {
                remove()
            }
        }
    }

    private func remove() {
        guard let playlist = ModelLookup.playlist(playlistID, in: context),
              let entry = ModelLookup.playlistEntry(entryID, in: context) else { return }
        store.remove([entry], from: playlist)
    }
}

// MARK: - Add to playlist

/// Adds a track to a playlist. A track may be added to the same playlist again.
struct AddToPlaylistSheet: View {
    /// The track by id: this sheet stays open by itself, so the row it was opened
    /// from can be deleted underneath it.
    let trackID: String

    @Environment(PlaylistStore.self) private var store
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Playlist.sortPosition) private var playlists: [Playlist]
    @Query private var tracks: [StoredTrack]
    @Query private var entries: [PlaylistEntry]
    @Query private var favourites: [FavouriteTrack]

    @State private var newName = ""

    var body: some View {
        // The one place this sheet reads the store.
        let data = Projection.addToPlaylist(
            trackID: trackID, tracks: tracks, playlists: playlists, entries: entries, favourites: favourites
        )

        NavigationStack {
            List {
                if let track = data.track {
                    content(track, albumLine: data.albumLine, targets: data.targets)
                } else {
                    Section {
                        Text("Questo brano non è più in libreria, quindi non si può aggiungere a una playlist.")
                    }
                }
            }
            .navigationTitle("Aggiungi a playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ track: TrackRowData, albumLine: String?, targets: [PlaylistTargetData]) -> some View {
        Section {
            Text(track.title)
            if let albumLine {
                Text(albumLine)
                    .font(PrismaFont.detail)
                    .foregroundStyle(PrismaColor.secondary)
            }
        }

        Section {
            TextField("Nome della playlist", text: $newName)
            Button("Crea e aggiungi") {
                guard let stored = ModelLookup.track(trackID, in: context),
                      let playlist = store.createPlaylist(named: newName) else { return }
                store.add(stored, to: playlist)
                dismiss()
            }
        } header: {
            Text("Nuova playlist").textCase(nil)
        }

        Section {
            if targets.isEmpty {
                Text("Nessuna playlist.")
            }
            ForEach(targets) { target in
                Button {
                    add(to: target.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.name)
                        Text(Formatting.trackCount(target.entryCount)
                             + (target.holdsTrack ? " · contiene già questo brano, verrà aggiunto di nuovo" : ""))
                            .font(PrismaFont.detail)
                            .foregroundStyle(PrismaColor.secondary)
                    }
                }
            }
        } header: {
            Text("Aggiungi a").textCase(nil)
        }

        if let error = store.lastError {
            Section {
                ProblemBlock(error: error)
                Button("Chiudi") { store.clearError() }
            }
        }
    }

    private func add(to playlistID: UUID) {
        guard let stored = ModelLookup.track(trackID, in: context),
              let playlist = ModelLookup.playlist(playlistID, in: context) else { return }
        store.add(stored, to: playlist)
        dismiss()
    }
}

// MARK: - Preferiti

/// Preferiti: the collection. A flat list of tracks, newest favourite first, with no
/// album grouping — each row's icon is the cover of the album its track belongs to.
///
/// A favourite is in one of three states and the row says which: on the phone,
/// where it plays with or without a network; on the server, where it plays by
/// streaming while the server answers and not at all when it does not; and not
/// acquired, where it is on neither. The last two are still real rows with a real
/// title, because a favourite added from Cerca with the plus downloads nothing.
struct FavouritesContent: View {
    @Environment(ServerReachability.self) private var reachability
    @Query private var favourites: [FavouriteTrack]
    @Query private var tracks: [StoredTrack]
    @Query private var acquisitions: [PendingAcquisition]

    var body: some View {
        // The one place this filter reads the store.
        let rows = Projection.favourites(favourites: favourites, tracks: tracks, acquisitions: acquisitions)
        let server = ServerState(reachability.isReachable)

        if rows.isEmpty {
            EmptyState(
                title: "Nessun preferito",
                message: "Cerca un brano e tocca la freccia per scaricarlo: entra da solo nei preferiti."
            )
            .prismaRow()
        } else {
            Text(Self.summary(of: rows, server: server))
                .font(PrismaFont.detail)
                .foregroundStyle(PrismaColor.secondary)
                .padding(.top, Spacing.l)
                .prismaRow()

            PlayShuffleButtons(tracks: rows, sourceName: "Preferiti")
                .padding(.vertical, Spacing.m)
                .prismaRow()
        }

        PlaylistStoreMessages()

        // Said only when it changes what the user can do: some favourites are only
        // on the server, and the server is not answering, so those rows will not
        // play until it does.
        if server == .unreachable, rows.contains(where: { $0.isOnServerOnly }) {
            ProblemBlock(reachability.statusLine)
                .prismaRow()
        }

        ForEach(rows) { row in
            TrackRow(data: row, choosesDestination: true) {
                TrackArtwork(data: row)
            }
            .prismaRow()
        }
    }

    /// How the collection is spread over the three states, counted from the values
    /// the projection produced, and what the server's state makes of it.
    static func summary(of rows: [TrackRowData], server: ServerState) -> String {
        let onPhone = rows.filter { $0.favouriteState == .onPhone }.count
        let onServer = rows.filter { $0.favouriteState == .onServer }.count
        let missing = rows.filter { $0.favouriteState == .notAcquired }.count
        var parts = [Formatting.trackCount(rows.count)]
        if onPhone > 0 { parts.append("\(onPhone) sul telefono") }
        if onServer > 0 {
            parts.append(server == .unreachable ? "\(onServer) solo sul server" : "\(onServer) in streaming")
        }
        if missing > 0 { parts.append(missing == 1 ? "1 mancante" : "\(missing) mancanti") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Riproduci and Casuale

/// Riproduci and Casuale over a list of tracks, in the order given: the queue is
/// the ones that can play now. Riproduci turns shuffle off and starts at the
/// first; Casuale hands the list to `PlaybackEngine.playShuffled`.
struct PlayShuffleButtons: View {
    let tracks: [TrackRowData]
    let sourceName: String

    @Environment(PlaybackEngine.self) private var playback
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(ServerReachability.self) private var reachability
    @Environment(\.modelContext) private var context

    var body: some View {
        // Enabled by what can play now; the engine decides again at the tap, over
        // the tracks it reads back then, so a server that went away in between
        // simply produces a shorter queue rather than a dead button.
        let playable = tracks.contains { $0.canPlay(ServerState(reachability.isReachable)) }
        // The buttons are tapped long after this body, so their closures keep the
        // ids and read the tracks back then.
        let ids = tracks.map(\.id)
        PlayShufflePair(isEnabled: playable) {
            let live = ModelLookup.tracks(ids, in: context)
            guard let first = live.firstIndex(where: { playback.canPlayNow($0) }) else { return }
            playback.setShuffle(false)
            presenter.sourceName = sourceName
            playback.play(playlistTracks: live, startingAt: first)
        } onShuffle: {
            // The engine reads the tracks back and picks the first one itself.
            presenter.sourceName = sourceName
            playback.playShuffled(trackIDs: ids, source: "list-\(sourceName)")
        }
    }
}
