import Foundation
import SwiftData
import SwiftUI

/// The Cerca tab.
struct SearchView: View {
    var body: some View {
        SearchScreen(playlistID: nil)
    }
}

/// Cerca opened over a playlist, from its +: the same screen as the tab, in a sheet
/// of its own, with the playlist as the place a chosen result also goes.
///
/// Presented rather than switched to, so the playlist is still underneath when it
/// closes. The background and the tint are applied here again because a sheet is a
/// presentation of its own.
struct PlaylistSearchSheet: View {
    /// By id: the sheet stays up while the playlist changes behind it, and says so if
    /// it is deleted meanwhile.
    let playlistID: UUID

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SearchScreen(playlistID: playlistID)
                .themedScreenBackground()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fine") { dismiss() }
                    }
                }
        }
        .tint(PrismaColor.accent)
    }
}

/// The one search screen, for the tab and for a playlist.
///
/// A result is the same row in both places and a tap does the same thing: a result
/// in the library plays, one that is not asks where to keep it (Telefono, Server,
/// Entrambi) and acquires it. Over a playlist, two things change and nothing else.
/// The chosen result also goes into that playlist — the destination sheet writes
/// the slot at the tap, then starts the acquisition. And the row's one action on
/// the right is a plus that puts the result in the playlist *and* in Preferiti,
/// downloading nothing: the one way to fill a playlist with tracks that are not
/// fetched yet.
struct SearchScreen: View {
    /// The playlist results are added to, or nil for the tab.
    let playlistID: UUID?

    @Environment(AppSettings.self) private var settings
    @State private var model = SearchModel()
    /// Favourites, playlists and downloads refer to tracks in the local library, so
    /// a result offers them only once its video id is in the library.
    @Query private var libraryTracks: [StoredTrack]
    /// Results already being acquired, so a second tap cannot queue them again.
    @Query private var acquisitions: [PendingAcquisition]
    /// Preferiti, so the long press knows whether it would add or remove.
    @Query private var favourites: [FavouriteTrack]
    /// Over a playlist, what it already holds. The tab queries them too — a query
    /// cannot be left out conditionally — and the projection ignores them there.
    @Query private var playlists: [Playlist]
    @Query private var entries: [PlaylistEntry]

    var body: some View {
        // The one place this screen reads the store.
        let index = Projection.search(
            tracks: libraryTracks,
            favourites: favourites,
            acquisitions: acquisitions,
            playlistID: playlistID,
            playlists: playlists,
            entries: entries
        )

        List {
            if playlistID != nil {
                if index.playlist == nil {
                    ProblemBlock("Questa playlist non esiste più, quindi i brani scelti qui non entrano in nessuna playlist: questa ricerca funziona come quella della scheda Cerca.")
                        .prismaRow()
                }
                // What the last addition did, and anything that went wrong with it,
                // where the tap happened rather than behind the sheet.
                PlaylistStoreMessages()
            }

            AcquisitionCoordinatorError()
                .prismaRow()

            switch model.state {
            case .idle:
                if let target = index.playlist {
                    message("Cerca un brano da aggiungere a “\(target.name)”. Toccalo per scegliere dove scaricarlo: entra nella playlist e nei preferiti. Il + lo aggiunge senza scaricare niente.")
                } else {
                    message("Cerca un brano, un artista o un album.")
                }
            case .loading:
                HStack(spacing: Spacing.s) {
                    ProgressView()
                        .tint(PrismaColor.secondary)
                    Text("Ricerca in corso…")
                        .font(PrismaFont.detail)
                        .foregroundStyle(PrismaColor.secondary)
                }
                .frame(minHeight: RowMetrics.touchTarget)
                .accessibilityElement(children: .combine)
                .prismaRow()
            case .failed(let error):
                ProblemBlock("La ricerca non è riuscita. " + PlainLanguage.message(for: error))
                    .prismaRow()
            case .loaded(let results):
                let songs = results.response.value
                if songs.isEmpty {
                    message("Nessun risultato per “\(results.query)”.")
                } else {
                    // Indexed rather than keyed by video_id: nothing guarantees
                    // the results contain no duplicates.
                    ForEach(Array(songs.enumerated()), id: \.offset) { _, song in
                        SongRow(
                            song: song,
                            client: results.client,
                            localTrack: index.tracks[song.videoID],
                            pending: index.acquisitions[song.videoID],
                            isFavourite: index.favourites.contains(song.videoID),
                            playlist: index.playlist?.slot(for: song.videoID)
                        )
                        .prismaRow()
                    }
                }
            }
        }
        .prismaList()
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Brano, artista o album")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        // On Return, as before: a search is a request to the server, not a filter.
        .onSubmit(of: .search) {
            model.search(settings: settings)
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(index.playlist.map { "Aggiungi a “\($0.name)”" } ?? "Cerca")
        .navigationBarTitleDisplayMode(playlistID == nil ? .automatic : .inline)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(PrismaFont.rowTitle)
            .foregroundStyle(PrismaColor.secondary)
            .padding(.vertical, Spacing.m)
            .prismaRow()
    }
}

/// A search result. Titles take the whole width: no duration, and one action on
/// the right — the state symbol every track row has, or over a playlist (`playlist`
/// set) a plus that adds to the playlist and to Preferiti, downloading nothing, and
/// turns into a check once the playlist holds the track. Preferito lives in the long
/// press and the leading swipe, as on every other row.
///
/// A result in the library is the shared track row. One that is not has a row of
/// its own: tapping asks where to keep it and never plays, and its long press holds
/// only what needs no library track — Preferito and Scarica….
///
/// The only `@State` is the destination sheet, and it changes on a tap and never on
/// its own. That matters because `RemoteImage` reports a failure whenever the
/// network answers, unattended and with nothing else changing; the one piece that
/// would re-render for that reason is the thumbnail, which owns the failure itself
/// and holds a client and a URL string. Nothing here re-renders because the network
/// spoke.
private struct SongRow: View {
    let song: SongResult
    let client: APIClient
    let localTrack: TrackRowData?
    let pending: AcquisitionData?
    let isFavourite: Bool
    /// The playlist this result would join, when Cerca is open over one.
    let playlist: PlaylistSlotTarget?

    @Environment(PlaylistStore.self) private var store
    @Environment(AcquisitionCoordinator.self) private var acquisitions
    @Environment(\.modelContext) private var context

    /// By value, so it stays up while the library changes behind it.
    @State private var destination: AcquisitionRequest?

    var body: some View {
        Group {
            if let localTrack {
                if let playlist {
                    TrackRow(data: localTrack, artistLine: artistLine, note: membership, showsDuration: false) {
                        thumbnail
                    } trailing: {
                        playlistPlus(playlist)
                    }
                } else {
                    TrackRow(data: localTrack, artistLine: artistLine, showsDuration: false) {
                        thumbnail
                    } trailing: {
                        TrackStateSlot(data: localTrack)
                    }
                }
            } else {
                remoteRow
            }
        }
        .sheet(item: $destination) { request in
            DestinationSheet(request: request, reason: nil, joining: playlist)
        }
    }

    /// Not in the library: the same layout as a track row, drawn from the result.
    private var remoteRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    destination = request
                } label: {
                    HStack(spacing: Spacing.m) {
                        thumbnail
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title ?? "Senza titolo")
                                .font(PrismaFont.rowTitle)
                                .foregroundStyle(PrismaColor.text)
                                .adaptiveLineLimit()
                            RowSubtitle(artist: artistLine, state: remoteState)
                        }
                        Spacer(minLength: Spacing.s)
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: RowMetrics.track)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(pending == nil ? "Scegli dove scaricare il brano" : "")
                // What the long press and the swipe offer, for VoiceOver's Actions.
                .accessibilityActions {
                    favouriteButton
                    if pending == nil {
                        Button("Scarica…") { destination = request }
                    }
                }

                if let playlist {
                    playlistPlus(playlist)
                } else {
                    AcquisitionStateIcon(record: pending) { destination = request }
                }
            }
            if let pending, pending.stage == .failed {
                AcquisitionProblem(record: pending)
            }
        }
        .contextMenu {
            favouriteButton
            if pending == nil {
                Button {
                    destination = request
                } label: {
                    Label("Scarica…", systemImage: "arrow.down.circle.dotted")
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            favouriteButton
                .tint(.pink)
        }
    }

    /// "artist · album", or nil when the result names neither.
    private var artistLine: String? {
        let line = [song.artist, song.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// A result outside the library is normal when nothing is happening to it, so
    /// it says nothing then; the chain says where it is while it runs.
    private var remoteState: String? {
        var words: [String] = []
        if let pending {
            if AcquisitionText.isWaitingForServer(pending, pollFailures: acquisitions.pollFailures) {
                words.append("in attesa del server")
            } else {
                words.append(AcquisitionText.rowState(of: pending))
            }
        }
        if let membership {
            words.append(membership)
        }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    /// Over a playlist, whether the result is already there. The tab says nothing.
    private var membership: String? {
        guard let playlist else { return nil }
        if playlist.holdsTrack { return "già in questa playlist" }
        return isFavourite ? "nei preferiti" : nil
    }

    private var favouriteButton: some View {
        Button {
            store.toggleFavourite(draft)
        } label: {
            Label(isFavourite ? "Rimuovi dai preferiti" : "Preferito",
                  systemImage: isFavourite ? "heart.slash" : "heart")
        }
    }

    /// Over a playlist: adds the result to the playlist and to Preferiti at once,
    /// and downloads nothing. A check, not a button, once the playlist holds it.
    private func playlistPlus(_ playlist: PlaylistSlotTarget) -> some View {
        Button {
            guard let stored = ModelLookup.playlist(playlist.playlistID, in: context) else { return }
            store.add([draft], to: stored)
        } label: {
            Image(systemName: playlist.holdsTrack ? "checkmark" : "plus")
                .font(PrismaFont.glyph)
                .foregroundStyle(playlist.holdsTrack ? PrismaColor.glyph : PrismaColor.text)
                .modifier(SymbolFrame())
        }
        .buttonStyle(.borderless)
        .disabled(playlist.holdsTrack)
        .accessibilityLabel(playlist.holdsTrack
            ? "Già in “\(playlist.playlistName)”"
            : "Aggiungi a “\(playlist.playlistName)” e ai preferiti, senza scaricare")
    }

    private var draft: FavouriteDraft {
        FavouriteDraft(
            videoID: song.videoID,
            title: song.title,
            artist: song.artist,
            albumName: song.album,
            artworkURL: song.artworkURLSmall ?? song.artworkURL,
            durationS: song.durationS
        )
    }

    private var request: AcquisitionRequest {
        AcquisitionRequest(
            videoID: song.videoID,
            title: song.title,
            artist: song.artist,
            albumName: song.album,
            durationS: song.durationS,
            artworkURL: song.artworkURLSmall ?? song.artworkURL
        )
    }

    private var thumbnail: some View {
        SearchThumbnail(client: client, reference: song.artworkURLSmall)
    }
}

/// The 44 pt result artwork, with what went wrong with the image under it.
///
/// The artwork failure lives here, at the bottom of the row rather than at the top,
/// because `RemoteImage` writes it from its own `.task`: whenever the network
/// answers, with no parent involved and nothing else invalidated. A view that
/// renders again for that reason must hold nothing from the store, and this one
/// holds a client and a URL string.
///
/// That is why the message appears in the thumbnail's column instead of across the
/// row: the row above holds a library track, so it cannot be the one to own the
/// failure and print it.
private struct SearchThumbnail: View {
    let client: APIClient
    let reference: String?

    @State private var failure: APIError?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteImage(client: client, reference: reference, side: CoverSize.row, failure: $failure)
                .clipShape(RoundedRectangle(cornerRadius: Radius.cover))
            if let problem {
                ProblemBlock(error: problem)
            }
        }
        .accessibilityHidden(problem == nil)
    }

    /// Search artwork comes from YouTube's image servers, not the Prisma backend, so a
    /// failure is about the internet connection rather than the server address.
    private var problem: APIError? {
        guard let failure else { return nil }
        var problem = failure
        problem.message = failure.kind == .transport
            ? "La copertina di questo risultato non si è caricata: controlla la connessione a internet. Il brano si può comunque scaricare."
            : "La copertina di questo risultato non è un'immagine valida: il brano si può comunque scaricare."
        return problem
    }
}
