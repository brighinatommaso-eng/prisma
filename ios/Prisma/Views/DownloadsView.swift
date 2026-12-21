import Foundation
import SwiftData
import SwiftUI

/// The download queue, rendered from the local store. No network call.
///
/// One list from the tap in Search to a playable track: acquisitions still in the
/// server phase come first in "In corso", followed by device downloads, and each
/// row says which phase it is in. Above them, one line per imported playlist whose
/// tracks are still arriving.
struct DownloadsView: View {
    @Environment(DownloadManager.self) private var downloads
    @Environment(DemusImporter.self) private var importer
    @Query(sort: \PendingAcquisition.createdAt) private var acquisitions: [PendingAcquisition]

    @Query private var tracks: [StoredTrack]
    @Query private var favourites: [FavouriteTrack]
    @Query(sort: \PlaylistImport.startedAt) private var imports: [PlaylistImport]

    var body: some View {
        // The one place this screen reads the store.
        let data = Projection.downloads(
            tracks: tracks, acquisitions: acquisitions, favourites: favourites, imports: imports
        )
        // A device download the server's absence stopped is started again when the
        // server is back, so it belongs with what is on its way, not with what failed.
        let inProgress = data.tracks(in: [.downloading, .queued]) + data.tracks(in: [.failed]).filter(\.isWaitingForServer)
        let failed = data.tracks(in: [.failed]).filter { !$0.isWaitingForServer }
        let cancelled = data.tracks(in: [.cancelled])
        let downloaded = data.tracks(in: [.downloaded])
        let acquiring = data.acquisitions.filter(\.isActive)
        let acquisitionsFailed = data.acquisitions.filter { !$0.isActive }

        List {
            AcquisitionCoordinatorError()
                .prismaRow()
                .listRowSeparator(.hidden)

            ForEach(data.imports) { line in
                ImportProgressLine(data: line)
                    .prismaRow()
            }

            if data.isEmpty {
                EmptyState(
                    title: "Nessun download",
                    message: "Tocca un brano in Cerca, o la freccia accanto a un brano in Libreria."
                )
                .prismaRow()
                .listRowSeparator(.hidden)
            }

            group("In corso", inProgress, acquisitions: acquiring)
            group("Non riuscito", failed, acquisitions: acquisitionsFailed)
            group("Annullati", cancelled)
            group("Scaricati", downloaded)

            transferFooter
                .padding(.top, Spacing.xl)
                .prismaRow()
                .listRowSeparator(.hidden)
        }
        .prismaList()
        .navigationTitle("Download")
        // An import whose every track is on the phone has no line left to show; its
        // record is forgotten the moment the projection sees that. By id, like every
        // action: the projection's values, never the records themselves.
        .task(id: data.completedImportIDs) {
            importer.forget(data.completedImportIDs)
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ matching: [TrackRowData], acquisitions: [AcquisitionData] = []) -> some View {
        if !matching.isEmpty || !acquisitions.isEmpty {
            SectionLabel(title)
                .prismaRow()
                .listRowSeparator(.hidden, edges: .top)
            ForEach(acquisitions) { record in
                AcquisitionRow(record: record)
                    .prismaRow()
            }
            ForEach(matching) { track in
                DownloadRow(data: track)
                    .prismaRow()
            }
        }
    }

    /// What the download machinery did on its own, e.g. transfers restarted after
    /// the app was closed, and the manual transfer check.
    @ViewBuilder
    private var transferFooter: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if !downloads.notices.isEmpty {
                SectionLabel("Avvisi")
                ForEach(downloads.notices) { notice in
                    Text(notice.date.formatted(date: .omitted, time: .shortened) + " · " + notice.text)
                        .font(PrismaFont.detail)
                        .foregroundStyle(PrismaColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DismissLink { downloads.clearNotices() }
            }
            if downloads.isChecking {
                // Plain text, not a disabled action: the system dims a disabled one
                // below AA, and this line says what is happening.
                HStack(spacing: Spacing.s) {
                    Text("Controllo dei trasferimenti…")
                        .font(PrismaFont.action)
                        .foregroundStyle(PrismaColor.secondary)
                    ProgressView()
                        .tint(PrismaColor.secondary)
                }
                .frame(minHeight: RowMetrics.touchTarget)
                .accessibilityElement(children: .combine)
            } else {
                TextAction("Controlla i trasferimenti") {
                    downloads.checkTransfers(reason: "controllo manuale")
                }
            }
            Text("Riavvia i download che iOS ha perso, per esempio dopo aver chiuso l'app dal selettore. Succede anche da solo a ogni apertura.")
                .font(PrismaFont.detail)
                .foregroundStyle(PrismaColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, Spacing.m)
    }

}

/// The shared track row with the phase spelled out after the artist, since this tab
/// is where the phases are told apart: "download sul telefono 62%", "annullato".
/// On the right, the state symbol, except a queued download, which can be called
/// off, and a cancelled one, which can be started again.
private struct DownloadRow: View {
    let data: TrackRowData

    @Environment(DownloadManager.self) private var downloads
    @Environment(\.modelContext) private var context

    var body: some View {
        TrackRow(data: data, stateWords: phase, showsDuration: false) {
            TrackArtwork(data: data)
        } trailing: {
            trailing
        }
    }

    /// Only where the words differ from the other screens; nil leaves the row's own.
    private var phase: String? {
        guard downloads.preflights[data.id] == nil else { return nil }
        switch data.downloadState {
        case .downloading:
            guard let fraction = DownloadProgress.fraction(of: data, in: downloads) else { return "download sul telefono" }
            return "download sul telefono \(Int((fraction * 100).rounded()))%"
        case .cancelled:
            return "annullato"
        default:
            return nil
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if downloads.preflights[data.id] == nil, data.downloadState == .queued {
            Button {
                guard let track = ModelLookup.track(data.id, in: context) else { return }
                downloads.cancel(track)
            } label: {
                Image(systemName: "xmark")
                    .font(PrismaFont.glyph)
                    .foregroundStyle(PrismaColor.secondary)
                    .modifier(SymbolFrame())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Annulla download")
        } else if downloads.preflights[data.id] == nil, data.downloadState == .cancelled {
            TextAction("Riprova") {
                guard let track = ModelLookup.track(data.id, in: context) else { return }
                downloads.download(track)
            }
        } else {
            TrackStateSlot(data: data)
        }
    }
}
