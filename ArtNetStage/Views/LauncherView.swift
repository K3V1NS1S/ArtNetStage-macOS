import SwiftUI
import AppKit

/// Schermata di avvio / Project Launcher (v4.7): compare all'apertura dell'app, al posto dell'ultimo lavoro, e si può
/// riaprire da File → «Schermata di Avvio…». A sinistra icona, titolo e azioni principali (Nuovo Progetto, Apri da
/// File…); a destra i progetti recenti con nome, data di ultima modifica e numero di luci in catena.
struct LauncherView: View {
    @EnvironmentObject var vm: AppViewModel
    @ObservedObject var recents: RecentProjectsStore
    @AppStorage("blackoutUI") private var blackout = false

    @State private var hovered: UUID?
    /// Voci già controllate (4.8): il corpo della vista non accede mai al disco, legge solo questo array.
    @State private var entries: [RecentEntry] = []

    var body: some View {
        ZStack {
            WindowBackdrop(section: .network, blackout: blackout)
            // Il launcher copre tutta la finestra e assorbe i click: la viewport sotto non riceve eventi.
            Color.black.opacity(0.35).contentShape(Rectangle())

            VStack(spacing: 0) {
                Color.clear.frame(height: 38).background(WindowDragArea())     // semafori + trascinamento finestra
                HStack(spacing: 0) {
                    mainColumn
                        .frame(width: 400)
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 1)
                        .padding(.vertical, 24)
                    recentColumn
                        .frame(maxWidth: .infinity)
                }
                .padding(.bottom, 12)
            }
        }
        .sectionStyled(.network)
        .environment(\.panelActive, true)
        // Elenco provvisorio subito (senza I/O), poi controllo reale dei file su una coda in background.
        .onReceive(recents.$items) { items in refreshEntries(items) }
    }

    private func refreshEntries(_ items: [RecentProject]) {
        entries = items.map { $0.provisionalEntry }
        RecentProjectsStore.resolve(items) { resolved in entries = resolved }
    }

    // MARK: Colonna principale

    private var mainColumn: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            VStack(spacing: 4) {
                Text("\(AppInfo.name) \(AppInfo.version)")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                Text("Nodo Art-Net virtuale e visualizzatore 3D")
                    .font(.system(.callout, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
            }
            VStack(spacing: 10) {
                Button { vm.newProject() } label: {
                    actionLabel("plus.square.fill", "Nuovo Progetto", "Scena pulita con palco standard")
                }
                .buttonStyle(GlassButtonStyle(prominent: true))
                Button { vm.perform(.open) } label: {
                    actionLabel("folder.fill", "Apri da File…", "Scegli un file .\(ProjectFileType.fileExtension)")
                }
                .buttonStyle(GlassButtonStyle())
            }
            .padding(.horizontal, 44)
            .padding(.top, 6)
            Spacer(minLength: 0)
            Button("Continua senza aprire un progetto") { vm.dismissLauncher() }
                .buttonStyle(.plain)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.bottom, 14)
        }
        .padding(.horizontal, 20)
    }

    private func actionLabel(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(.body, design: .rounded).weight(.bold))
                Text(subtitle).font(.system(.caption, design: .rounded)).opacity(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Progetti recenti

    private var recentColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Progetti recenti")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                if entries.contains(where: { !$0.exists }) {
                    Button("Rimuovi non trovati") {
                        recents.remove(ids: Set(entries.filter { !$0.exists }.map(\.id)))
                    }
                        .controlSize(.small)
                        .help("Toglie dall'elenco i file che non esistono più")
                }
            }
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 34))
                        .foregroundStyle(.white.opacity(0.35))
                    Text("Nessun progetto recente")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("I progetti che apri o salvi compariranno qui.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(entries) { entry in row(entry) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func row(_ entry: RecentEntry) -> some View {
        let item = entry.item
        let exists = entry.exists
        let url = entry.url
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [PanelSection.network.theme.start.opacity(0.9), PanelSection.stage.theme.end.opacity(0.9)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: exists ? "theatermasks.fill" : "questionmark.folder.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                Text(url.deletingLastPathComponent().path)
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if exists {
                    Text("Modificato \(entry.modified.formatted(date: .abbreviated, time: .shortened)) · \(item.lightCount) \(item.lightCount == 1 ? "luce" : "luci") in catena")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                } else {
                    Text("File non trovato")
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(Color(rgb: 0xFF6B6B))
                }
            }
            Spacer(minLength: 8)

            if hovered == item.id || !exists {
                Button { recents.remove(item.id) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.6))
                    .help("Rimuovi dall'elenco")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 14)
        .opacity(exists ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture { if exists { vm.openRecent(item) } }
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
    }
}
