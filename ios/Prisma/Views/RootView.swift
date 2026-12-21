import SwiftData
import SwiftUI

struct RootView: View {
    let model: AppModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var presenter = PlayerPresenter()

    var body: some View {
        if let services = model.services {
            // Read here, in the body, so this view is drawn again when a file
            // arrives or the import ends, and the sheet below follows.
            let importing = services.importer.isActive
            // Prototype tab bar order: Libreria, Cerca, Download, Impostazioni.
            TabView {
                Tab("Libreria", systemImage: "books.vertical") {
                    NavigationStack { tabRoot(LibraryView()) }
                }
                Tab("Cerca", systemImage: "magnifyingglass") {
                    NavigationStack { tabRoot(SearchView()) }
                }
                Tab("Download", systemImage: "arrow.down.circle") {
                    NavigationStack { tabRoot(DownloadsView()) }
                }
                Tab("Impostazioni", systemImage: "gearshape") {
                    NavigationStack { tabRoot(SettingsView()) }
                }
            }
            .fullScreenCover(isPresented: $presenter.isPresented) {
                FullPlayerView()
                    .tint(PrismaColor.accent)
                    .environment(model.settings)
                    .environment(services.downloads)
                    .environment(services.playback)
                    .environment(services.theme)
                    .environment(services.playlists)
                    .environment(services.deletion)
                    .environment(services.reachability)
                    .environment(services.collection)
                    .environment(services.importer)
                    .environment(presenter)
                    .modelContainer(services.container)
            }
            // The preview of a Demus playlist, here rather than in a tab because the
            // file may arrive from another app with any tab showing. Presented from
            // the root like the player, so it is given the same environment by hand.
            .sheet(isPresented: Binding(
                get: { importing },
                set: { if !$0 { services.importer.cancel() } }
            )) {
                DemusImportSheet()
                    .tint(PrismaColor.accent)
                    .environment(model.settings)
                    .environment(services.downloads)
                    .environment(services.sync)
                    .environment(services.playback)
                    .environment(services.theme)
                    .environment(services.playlists)
                    .environment(services.acquisitions)
                    .environment(services.deletion)
                    .environment(services.reachability)
                    .environment(services.collection)
                    .environment(services.importer)
                    .environment(presenter)
                    .modelContainer(services.container)
            }
            // A `.playlist` file shared from Demus, or opened from Files: iOS hands
            // over its URL because Info.plist declares the type. The player is put
            // away first, since a sheet cannot be shown from under it; what is
            // playing goes on playing.
            .onOpenURL { url in
                guard url.isFileURL else { return }
                presenter.isPresented = false
                services.importer.open(url)
            }
            .environment(services.downloads)
            .environment(services.sync)
            .environment(services.playback)
            .environment(services.theme)
            .environment(services.playlists)
            .environment(services.acquisitions)
            .environment(services.deletion)
            .environment(services.reachability)
            .environment(services.collection)
            .environment(services.importer)
            .environment(presenter)
            .modelContainer(services.container)
            .tint(PrismaColor.accent)
            // Sistema, Chiaro or Scuro, for the window and everything it presents.
            .background {
                WindowAppearance(appearance: services.theme.appearance)
            }
            // onChange does not fire for the scene phase at launch: continue any
            // acquisition left unfinished by the last run.
            .task {
                services.acquisitions.resume()
                // The interface is on screen. A background launch never gets here,
                // so nothing is synced by one.
                services.collection.appBecameActive()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    services.downloads.checkTransfers(reason: "apertura dell'app")
                    services.acquisitions.resume()
                    services.collection.appBecameActive()
                    // Coming back is an event, so the server is asked again — but
                    // only if the last answer is older than the freshness window,
                    // so switching apps twice in a row costs one request.
                    services.reachability.appBecameActive()
                case .background:
                    services.playback.persist()
                    services.acquisitions.pause()
                default:
                    break
                }
            }
        } else {
            NavigationStack {
                List {
                    Text("La libreria sul telefono non si è aperta, quindi l'app non può partire: riavvia l'app; se si ripete, libera spazio sul telefono o reinstalla l'app.")
                }
                .navigationTitle("Prisma non si avvia")
            }
        }
    }

    /// A tab's root screen: the screen background behind it, and the mini-player
    /// above the tab bar.
    ///
    /// The mini-player shrinks the safe area of the screen beneath it so the last row
    /// of a list scrolls clear of it. Applied inside each NavigationStack: outside,
    /// the inset stops at the navigation stack (a UIKit container) and never reaches
    /// the List, which is how build 8 drew the bar over the last row. When nothing
    /// is loaded MiniPlayerView renders no view, so the inset is zero.
    private func tabRoot<Content: View>(_ content: Content) -> some View {
        content
            .miniPlayerInset()
            .themedScreenBackground()
    }
}
