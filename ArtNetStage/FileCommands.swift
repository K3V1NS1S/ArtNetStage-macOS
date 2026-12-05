import SwiftUI

// MARK: - Comandi file dell'app (4.17)

/// I tre comandi file: Apri…, Salva, Salva con nome…
///
/// Titolo, simbolo, scorciatoia e azione stanno qui, in un solo posto: il menu File (`ProjectCommands`), i pulsanti della
/// barra in alto (`ContentView`) e quello della schermata di avvio (`LauncherView`) li leggono da questo tipo, quindi
/// non possono divergere. Tutti passano da `AppViewModel.perform(_:)`.
enum FileCommand: CaseIterable, Identifiable {
    case open
    case save
    case saveAs

    var id: Self { self }

    /// Voce di menu e nome accessibile del pulsante.
    var title: String {
        switch self {
        case .open: return "Apri…"
        case .save: return "Salva"
        case .saveAs: return "Salva con nome…"
        }
    }

    /// Simbolo SF del pulsante nella barra in alto.
    var symbol: String {
        switch self {
        case .open: return "folder"
        case .save: return "square.and.arrow.down"
        case .saveAs: return "square.and.arrow.down.on.square"
        }
    }

    /// ⌘O, ⌘S, ⇧⌘S.
    var key: KeyEquivalent {
        switch self {
        case .open: return "o"
        case .save, .saveAs: return "s"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .open, .save: return .command
        case .saveAs: return [.command, .shift]
        }
    }

    /// Scorciatoia in forma di testo, per i suggerimenti dei pulsanti.
    var shortcutText: String {
        switch self {
        case .open: return "⌘O"
        case .save: return "⌘S"
        case .saveAs: return "⇧⌘S"
        }
    }

    /// Suggerimento (tooltip) del pulsante.
    var help: String {
        switch self {
        case .open: return "Apri un progetto .\(ProjectFileType.fileExtension) (\(shortcutText))"
        case .save: return "Salva il progetto nel file aperto; se è nuovo chiede dove salvarlo (\(shortcutText))"
        case .saveAs: return "Salva una copia del progetto con un altro nome (\(shortcutText))"
        }
    }
}
