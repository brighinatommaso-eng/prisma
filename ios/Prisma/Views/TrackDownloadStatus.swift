import Foundation
import SwiftData
import SwiftUI
import UIKit

/// An album cover read from Application Support/Artwork. Never touches the network.
/// Without a file it draws `CoverPlaceholder`; an unreadable file is reported through
/// `problem`.
struct LocalCoverImage: View {
    let cover: AlbumCover
    let side: CGFloat
    @Binding var problem: String?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                CoverPlaceholder(palette: cover.palette, side: side)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .task(id: cover.loadKey) {
            load()
        }
        .accessibilityHidden(true)
    }

    private func load() {
        image = nil
        problem = nil
        guard let fileName = cover.fileName else { return }
        do {
            let url = try LocalFiles.url(.artwork, fileName)
            guard let loaded = UIImage(contentsOfFile: url.path(percentEncoded: false)) else {
                problem = "Il file della copertina di questo album manca o è illeggibile: viene riscaricato alla prossima sincronizzazione."
                return
            }
            image = loaded
        } catch {
            problem = "La copertina di questo album non si è potuta leggere. " + PlainLanguage.message(for: .from(error))
        }
    }
}

/// A local cover, or the placeholder for a track without an album, with rounded
/// corners. `AlbumCover.none` draws the placeholder, which is what a cover with no
/// file and no palette comes to anyway.
struct CoverArt: View {
    let cover: AlbumCover
    let side: CGFloat
    let cornerRadius: CGFloat

    /// Read by nothing: this cover is decoration beside a row that reports its own
    /// problems. `LocalCoverImage` needs somewhere to put it.
    @State private var problem: String?

    var body: some View {
        LocalCoverImage(cover: cover, side: side, problem: $problem)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// The 2×2 cover of a playlist, from the first four distinct albums in playlist
/// order. With fewer albums the covers repeat across the grid.
struct PlaylistMosaic: View {
    /// Four covers at most, as values: see `AlbumCover.distinct(in:)`, which the
    /// caller runs while it still has the entries.
    let covers: [AlbumCover]
    let side: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let cell = side / 2
        Group {
            if covers.isEmpty {
                CoverPlaceholder(palette: nil, side: side)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        tile(0, cell)
                        tile(1, cell)
                    }
                    HStack(spacing: 0) {
                        tile(2, cell)
                        tile(3, cell)
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }

    private func tile(_ index: Int, _ cell: CGFloat) -> some View {
        // Two albums sit on the diagonal; three repeat the first in the corner.
        let order: [Int] = covers.count == 2 ? [0, 1, 1, 0] : [0, 1, 2, 0]
        let pick = covers.count >= 4 ? index : order[index] % covers.count
        return CoverArt(cover: covers[pick], side: cell, cornerRadius: 0)
    }
}
