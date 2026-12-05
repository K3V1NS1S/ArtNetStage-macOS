import SwiftUI

@main
struct ArtNetStageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var vm = AppViewModel()

    init() {
        // 4.11: nessun ripristino automatico delle finestre all'avvio. All'apertura compare sempre e solo la finestra
        // principale; la finestra QLab si apre dal pulsante «QLab». Evita che un avvio ricostruisca subito una finestra
        // QLab rimasta aperta nella sessione precedente.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
    }

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            ContentView()
                .environmentObject(vm)
                .environmentObject(vm.patch)
                .environmentObject(vm.server)
                .environmentObject(vm.scene)
                .frame(minWidth: 1240, minHeight: 720)
                .preferredColorScheme(.dark)
                .onOpenURL { url in vm.open(url: url) }     // doppio click su un file .artnetstage nel Finder
        }
        .handlesExternalEvents(matching: ["*"])             // un'unica finestra anche aprendo file dal Finder
        .windowStyle(.hiddenTitleBar)                        // v2.0: scena a tutta finestra, nessuna barra del titolo
        .windowResizability(.contentMinSize)
        .commands {
            ProjectCommands(vm: vm)
        }

        // Finestra QLab indipendente (4.6). 4.8: `WindowGroup(id:)`, disponibile su tutto macOS 13 (niente `Window`).
        // Riceve esplicitamente gli stessi oggetti condivisi della finestra principale fin dal primo frame.
        // L'apertura passa dal pulsante «QLab» (`ContentView.openQLabWindow`), che riusa la finestra già aperta.
        WindowGroup(QLabWindow.title, id: QLabWindow.id) {
            QLabWindowView()
                .environmentObject(vm)
                .environmentObject(vm.patch)
                .environmentObject(vm.server)
                .environmentObject(vm.scene)
        }
        .windowStyle(.hiddenTitleBar)                        // titlebar trasparente, sfondo fino al bordo superiore
        .defaultSize(width: 1000, height: 820)
        .windowResizability(.contentMinSize)
    }
}

/// Voci del menu File (Apri… ⌘O, Salva ⌘S, Salva con nome… ⇧⌘S), del menu Modifica (Annulla ⌘Z, Ripristina ⇧⌘Z) e voce
/// "Informazioni su ArtNet Stage".
///
/// 4.17: i tre comandi file sono scorciatoie globali dell'app, valide con qualunque finestra in primo piano (Stage 3D o
/// QLab). Titolo, tasto e azione vengono da `FileCommand`, lo stesso tipo che usano i pulsanti dell'interfaccia.
struct ProjectCommands: Commands {
    @ObservedObject var vm: AppViewModel

    init(vm: AppViewModel) {
        self.vm = vm
    }

    /// Voce di menu di un comando file, con la sua scorciatoia da tastiera.
    private func fileItem(_ command: FileCommand) -> some View {
        Button(command.title) { vm.perform(command) }
            .keyboardShortcut(command.key, modifiers: command.modifiers)
    }

    var body: some Commands {
        // Menu File: «Apri…» prende il posto di «Nuovo» (`.newItem`); «Salva» e «Salva con nome…» quello di `.saveItem`.
        CommandGroup(replacing: .newItem) {
            fileItem(.open)
            Button("Schermata di Avvio…") { vm.presentLauncher() }
                .keyboardShortcut("0", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            fileItem(.save)
            fileItem(.saveAs)
        }
        // Menu Modifica: Annulla ⌘Z / Ripristina ⇧⌘Z. Dalla 4.16 non sono mai disattivati: ⌘Z può essere l'undo nativo di un
        // campo di testo (che nessuna cronologia conosce), l'Annulla della finestra QLab (`QLabHistory`) o quello della
        // scena (`SceneHistory`), a seconda di focus e finestra in primo piano (`AppViewModel.performUndo`).
        CommandGroup(replacing: .undoRedo) {
            Button("Annulla") { vm.performUndo() }
                .keyboardShortcut("z", modifiers: .command)
            Button("Ripristina") { vm.performRedo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appInfo) {
            Button("Informazioni su \(AppInfo.name)") { vm.showAbout() }
        }
    }
}
