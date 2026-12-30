import SwiftUI
import AppKit

// MARK: - Comandi file dell'app (4.17, 4.19)

/// I comandi file: Nuovo Progetto, Apri…, Salva, Salva con nome…
///
/// Titolo, simbolo, scorciatoia e azione stanno qui, in un solo posto: il menu File (`ProjectCommands`) e i pulsanti della
/// barra in alto (`ContentView`) li leggono da questo tipo, quindi non possono divergere. Tutti passano da
/// `AppViewModel.perform(_:)`, che prima porta nel modello il testo ancora in digitazione.
enum FileCommand: CaseIterable, Identifiable {
    case new
    case open
    case save
    case saveAs

    var id: Self { self }

    /// I tre comandi con un pulsante nella barra in alto (Nuovo Progetto è nel menu File e nella schermata di avvio).
    static let barCommands: [FileCommand] = [.open, .save, .saveAs]

    /// Voce di menu e nome accessibile del pulsante.
    var title: String {
        switch self {
        case .new: return "Nuovo Progetto"
        case .open: return "Apri…"
        case .save: return "Salva"
        case .saveAs: return "Salva con nome…"
        }
    }

    /// Simbolo SF del pulsante nella barra in alto.
    var symbol: String {
        switch self {
        case .new: return "doc.badge.plus"
        case .open: return "folder"
        case .save: return "square.and.arrow.down"
        case .saveAs: return "square.and.arrow.down.on.square"
        }
    }

    /// ⌘N, ⌘O, ⌘S, ⇧⌘S.
    var key: KeyEquivalent {
        switch self {
        case .new: return "n"
        case .open: return "o"
        case .save, .saveAs: return "s"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .new, .open, .save: return .command
        case .saveAs: return [.command, .shift]
        }
    }

    /// Scorciatoia in forma di testo, per i suggerimenti dei pulsanti.
    var shortcutText: String {
        switch self {
        case .new: return "⌘N"
        case .open: return "⌘O"
        case .save: return "⌘S"
        case .saveAs: return "⇧⌘S"
        }
    }

    /// Suggerimento (tooltip) del pulsante.
    var help: String {
        switch self {
        case .new: return "Crea un progetto vuoto; se ci sono modifiche non salvate chiede prima se salvarle (\(shortcutText))"
        case .open: return "Apri un progetto .\(ProjectFileType.fileExtension) (\(shortcutText))"
        case .save: return "Salva il progetto nel file aperto; se è nuovo chiede dove salvarlo (\(shortcutText))"
        case .saveAs: return "Salva una copia del progetto con un altro nome (\(shortcutText))"
        }
    }
}

// MARK: - ⌘S e ⇧⌘S garantiti (4.37)

/// Monitor locale della tastiera per **⌘S** (Salva) e **⇧⌘S** (Salva con nome…).
///
/// Si installa una sola volta all'avvio dell'app (`AppDelegate.applicationDidFinishLaunching`), non dipende da nessuna vista né da
/// `@FocusedValue`, e vede i tasti prima del menu e di qualunque campo di testo: funziona con la finestra principale o con la
/// finestra QLab in primo piano, anche con il cursore dentro un campo di testo, un editor ricco o la scena 3D. Le voci del menu File
/// (`ProjectCommands`) restano per il mouse; qui l'evento viene consumato, quindi non c'è un secondo salvataggio e nemmeno il bip.
enum SaveShortcutMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            SaveShortcutMonitor.handle(event) ? nil : event
        }
    }

    /// `true` se l'evento era ⌘S o ⇧⌘S ed è stato eseguito (l'evento va consumato).
    private static func handle(_ event: NSEvent) -> Bool {
        guard event.charactersIgnoringModifiers?.lowercased() == "s" else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).intersection([.command, .shift, .option, .control])
        let saveAs: Bool
        if flags == [.command] {
            saveAs = false
        } else if flags == [.command, .shift] {
            saveAs = true
        } else {
            return false
        }
        guard let vm = AppDelegate.viewModel else { return false }
        // Un pannello (Salva con nome, Apri, avviso) è già in primo piano: il tasto resta suo.
        if NSApp.modalWindow != nil { return false }
        if let window = NSApp.keyWindow, window is NSPanel { return false }
        // Schermata di avvio: nessun progetto aperto.
        if vm.showLauncher { return false }
        // Tenere premuto il tasto non deve riaprire il pannello a ripetizione.
        if event.isARepeat { return true }
        vm.performSaveShortcut(saveAs: saveAs)
        return true
    }
}

/// Conferma visiva di un salvataggio riuscito: una pillola «Salvato» in basso per un paio di secondi, in tutte e due le finestre.
struct SavedFlashBadge: View {
    @EnvironmentObject var vm: AppViewModel

    var body: some View {
        ZStack {
            if vm.savedFlash {
                Label("Salvato", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.green.opacity(0.85)))
                    .shadow(radius: 6)
                    .padding(.bottom, 40)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeOut(duration: 0.2), value: vm.savedFlash)
        .allowsHitTesting(false)
    }
}
