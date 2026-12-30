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
        // 4.23: Password AutoFill spento fin dall'avvio, prima che esista qualunque campo di testo. L'euristica di AppKit
        // (`NSAutoFillHeuristicController`) a ogni click in un campo attraversava tutto l'albero di NSView di SwiftUI e
        // bloccava il thread principale per secondi (vedi `TextInputHardening`).
        TextInputHardening.registerDefaults()
    }

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            ContentView()
                .environmentObject(vm)
                .environmentObject(vm.patch)
                .environmentObject(vm.server)
                .environmentObject(vm.scene)
                .environmentObject(vm.previewStore)         // 4.19: sub-store dell'anteprima canale
                .environmentObject(vm.server.stats)         // 4.19: sub-store delle statistiche Art-Net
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
                .environmentObject(vm.previewStore)
                .environmentObject(vm.server.stats)
        }
        .windowStyle(.hiddenTitleBar)                        // titlebar trasparente, sfondo fino al bordo superiore
        .defaultSize(width: 1000, height: 820)
        .windowResizability(.contentMinSize)
    }
}

/// Voci del menu File (Nuovo Progetto ⌘N, Apri… ⌘O, Salva ⌘S, Salva con nome… ⇧⌘S), del menu Modifica (Annulla ⌘Z,
/// Ripristina ⇧⌘Z) e voce "Informazioni su ArtNet Stage".
///
/// 4.17: i comandi file sono scorciatoie globali dell'app, valide con qualunque finestra in primo piano (Stage 3D o
/// QLab). Titolo, tasto e azione vengono da `FileCommand`, lo stesso tipo che usano i pulsanti dell'interfaccia.
///
/// 4.19: le voci sono elencate esplicitamente nella tendina File (`CommandGroup(replacing: .newItem)` e
/// `CommandGroup(replacing: .saveItem)`), con «Nuovo Progetto» ⌘N. `ProjectCommands` non osserva più il ViewModel
/// (`let`, non `@ObservedObject`): nessuna voce dipende dal suo stato, quindi il menu non viene più ricostruito a ogni modifica
/// del progetto. ⌘S su un progetto senza file apre «Salva con nome…» (`AppViewModel.saveProject`).
struct ProjectCommands: Commands {
    let vm: AppViewModel

    init(vm: AppViewModel) {
        self.vm = vm
    }

    var body: some Commands {
        // Menu File: «Nuovo Progetto» e «Apri…» prendono il posto di `.newItem`; «Salva» e «Salva con nome…» quello di `.saveItem`.
        CommandGroup(replacing: .newItem) {
            Button(FileCommand.new.title) { vm.perform(.new) }
                .keyboardShortcut(FileCommand.new.key, modifiers: FileCommand.new.modifiers)
            Button(FileCommand.open.title) { vm.perform(.open) }
                .keyboardShortcut(FileCommand.open.key, modifiers: FileCommand.open.modifiers)
            Divider()
            Button("Schermata di Avvio…") { vm.presentLauncher() }
                .keyboardShortcut("0", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            // 4.37: voci sempre attive, collegate direttamente al ViewModel condiviso (nessun `@FocusedValue`). Le stesse scorciatoie
            // sono intercettate anche da `SaveShortcutMonitor` (monitor `keyDown` dell'app), così ⌘S e ⇧⌘S rispondono con qualunque
            // finestra in primo piano e con il cursore dentro un campo di testo, un editor o la scena 3D.
            Button("Salva") { vm.perform(.save) }
                .keyboardShortcut("s", modifiers: [.command])
            Button("Salva con nome…") { vm.perform(.saveAs) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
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
