import Foundation
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeSettings.self) private var theme
    @Environment(ServerReachability.self) private var reachability
    @Environment(CollectionSync.self) private var collection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var draft = ""
    @State private var draftLoaded = false
    @State private var saveResult: SaveResult?
    @State private var test: LoadState<APIResponse<Health>> = .idle
    @State private var testGeneration = 0

    private let buildInfo = BuildInfo(bundle: .main)

    /// Favourites and playlists against the server: when the last sync worked. Why
    /// the last one failed, when it did, is a sentence under the group.
    private var collectionValue: String {
        if collection.problem != nil {
            return "Non riuscita"
        }
        guard let last = collection.lastSyncedAt else {
            return "Non ancora eseguita"
        }
        return last.formatted(date: .abbreviated, time: .shortened)
    }

    /// The recorded reachability answer, short enough for a value row. The whole
    /// sentence, with the reason, is `ServerReachability.statusLine`, which
    /// Preferiti shows when it changes what the user can do.
    private var reachabilityValue: String {
        if reachability.isProbing, reachability.isReachable == nil {
            return "Controllo in corso…"
        }
        let when = reachability.checkedAt.map { " · " + Formatting.time($0) } ?? ""
        switch reachability.isReachable {
        case nil: return "Non ancora controllato"
        case true?: return "Disponibile" + when
        case false?: return "Non disponibile" + when
        }
    }

    private enum SaveResult {
        case saved(String)
        case failed(APIError)
    }

    var body: some View {
        List {
            serverSection
            appearanceSection
            Section {
                valueRow("Versione", "\(buildInfo.version) (build \(buildInfo.build))")
                    .textSelection(.enabled)
                valueRow("Revisione", Self.localised(buildInfo.commit))
                    .textSelection(.enabled)
            } header: {
                header("Info")
            }
            .prismaGroup()
        }
        .prismaGroupedList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Impostazioni")
        .onAppear {
            if !draftLoaded {
                draft = settings.savedAddress
                draftLoaded = true
            }
        }
    }

    // MARK: - Server

    private var serverSection: some View {
        Section {
            rowLayout {
                Text("Indirizzo")
                    .foregroundStyle(PrismaColor.text)
                    // The field below carries the name, so VoiceOver says it once.
                    .accessibilityHidden(true)
                TextField("http://nome-server:8000", text: $draft)
                    .accessibilityLabel("Indirizzo")
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { save() }
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .foregroundStyle(PrismaColor.secondary)
            }
            .font(PrismaFont.field)

            valueRow("Stato") {
                statusValue
            }
            // What the rest of the app is acting on: the recorded answer that
            // decides whether a track only the server has can be streamed.
            valueRow("Streaming", reachabilityValue)
            valueRow("Sincronizzazione", collectionValue)

            if case .loaded(let response) = test {
                let health = response.value
                valueRow("YouTube Music", health.youtubeMusicReachable ? "Raggiungibile" : "Non raggiungibile")
                valueRow("Catalogo", "\(Formatting.trackCount(health.trackCount)), \(health.albumCount == 1 ? "1 album" : "\(health.albumCount) album")")
                valueRow("Spazio libero sul server", ByteCountFormatter.string(fromByteCount: Int64(health.musicFreeBytes), countStyle: .file))
                valueRow("yt-dlp", health.ytdlpVersion)
            }

            action("Salva") { save() }
            action("Verifica connessione") { testConnection() }
        } header: {
            header("Server")
        } footer: {
            messages
        }
        .prismaGroup()
    }

    @ViewBuilder
    private var statusValue: some View {
        switch test {
        case .idle:
            Text(settings.savedAddress.isEmpty ? "Nessun indirizzo" : "Non verificato")
                .foregroundStyle(PrismaColor.secondary)
        case .loading:
            HStack(spacing: Spacing.s) {
                ProgressView()
                    .tint(PrismaColor.secondary)
                Text("Verifica…")
                    .foregroundStyle(PrismaColor.secondary)
            }
        case .failed:
            Text("Non raggiungibile")
                .foregroundStyle(PrismaColor.error)
        case .loaded:
            Text("Connesso")
                .fontWeight(.semibold)
                .foregroundStyle(PrismaColor.accent)
        }
    }

    /// Save confirmation and failures, each a complete sentence, under the group.
    @ViewBuilder
    private var messages: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch saveResult {
            case .saved(_)?:
                Text("Indirizzo salvato su questo telefono.")
                    .font(PrismaFont.detail)
                    .foregroundStyle(PrismaColor.secondary)
            case .failed(let error)?:
                ProblemBlock("L'indirizzo non è stato salvato. " + PlainLanguage.message(for: error))
            case nil:
                EmptyView()
            }
            if case .failed(let error) = test, !saveFailed {
                ProblemBlock("La verifica della connessione non è riuscita. " + PlainLanguage.message(for: error))
            }
            if case .loaded(let response) = test, !response.value.youtubeMusicReachable {
                ProblemBlock("Il server è raggiungibile, ma non raggiunge YouTube Music: ricerche e nuovi download non riusciranno finché la sua connessione a internet non torna.")
            }
            if let problem = collection.problem {
                ProblemBlock(PlainLanguage.message(for: problem))
            }
        }
        .textCase(nil)
    }

    private var saveFailed: Bool {
        if case .failed(_)? = saveResult {
            return true
        }
        return false
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        @Bindable var theme = theme
        return Section {
            FilterChips(title: "Aspetto", options: AppAppearance.allCases, selection: $theme.appearance) { $0.label }
            accentPicker
            Toggle("Colori della copertina nel player", isOn: $theme.usesCoverField)
                .font(PrismaFont.field)
                .foregroundStyle(PrismaColor.text)
                .tint(PrismaColor.accentFill)
        } header: {
            header("Aspetto")
        }
        .prismaGroup()
    }

    private var accentPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            valueRow("Colore di accento", theme.accent.label)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: RowMetrics.touchTarget), spacing: Spacing.s)],
                spacing: Spacing.s
            ) {
                ForEach(AccentChoice.allCases) { swatch($0) }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func swatch(_ choice: AccentChoice) -> some View {
        let isChosen = theme.accent == choice
        return Button {
            theme.accent = choice
        } label: {
            Circle()
                .fill(PrismaColor.fill(of: choice))
                // The light fills would have no edge on the light surface.
                .overlay { Circle().strokeBorder(PrismaColor.glyph, lineWidth: 1) }
                .overlay {
                    // The tick, so the choice is not told by colour alone.
                    if isChosen {
                        Image(systemName: "checkmark")
                            .font(PrismaFont.detail.weight(.bold))
                            .foregroundStyle(PrismaColor.ink(of: choice))
                            // The circle does not grow, so the tick must stop inside it.
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                .frame(width: Spacing.xxl, height: Spacing.xxl)
                .frame(maxWidth: .infinity, minHeight: RowMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        // Plain, or a tap on the list row would press every swatch in it.
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: - Info

    /// BuildInfo's placeholders, in Italian.
    private static func localised(_ value: String) -> String {
        switch value {
        case "unknown": return "sconosciuta"
        case "local": return "build locale"
        default: return value
        }
    }

    // MARK: - Pieces

    /// Prototype `.gh`: sentence case, not the system's capitals.
    private func header(_ title: String) -> some View {
        Text(title)
            .font(PrismaFont.action)
            .foregroundStyle(PrismaColor.secondary)
            .textCase(nil)
    }

    private func valueRow(_ label: String, _ value: String) -> some View {
        valueRow(label) {
            Text(value)
                .foregroundStyle(PrismaColor.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func valueRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        rowLayout {
            Text(label)
                .foregroundStyle(PrismaColor.text)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            value()
        }
        .font(PrismaFont.field)
        .accessibilityElement(children: .combine)
    }

    /// Label and value side by side, or one over the other at accessibility sizes,
    /// where half a row each would break long words such as "Sincronizzazione".
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Spacing.l))
    }

    /// Prototype `.f.act`: an accent action filling its row.
    private func action(_ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(PrismaFont.field.weight(.semibold))
                .foregroundStyle(PrismaColor.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    // MARK: - Actions

    @discardableResult
    private func save() -> ServerAddress? {
        do {
            let address = try settings.save(draft)
            draft = address.url.absoluteString
            saveResult = .saved(address.url.absoluteString)
            return address
        } catch {
            saveResult = .failed(.from(error))
            return nil
        }
    }

    private func testConnection() {
        testGeneration += 1
        let current = testGeneration

        guard let address = save() else {
            // save() has already put the reason on screen, above.
            test = .failed(.invalidInput("Connessione non verificata", detail: "Prima correggi l'indirizzo."))
            return
        }

        test = .loading(since: Date())
        let client = APIClient(address: address)
        Task {
            let outcome: LoadState<APIResponse<Health>>
            do {
                outcome = .loaded(try await client.health())
            } catch {
                outcome = .failed(.from(error))
            }
            // A newer tap owns the result.
            guard current == testGeneration else { return }
            test = outcome
        }
        // The same tap answers the question the rest of the app asks, so a user who
        // has just brought the server back does not have to wait for another event
        // before a streamed track becomes playable.
        reachability.retry()
    }
}
