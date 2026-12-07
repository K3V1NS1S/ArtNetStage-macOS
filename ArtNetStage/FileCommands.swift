import SwiftUI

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
