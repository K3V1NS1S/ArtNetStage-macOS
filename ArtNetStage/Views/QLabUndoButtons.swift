import SwiftUI

/// Pulsanti Annulla / Ripristina nella barra superiore della finestra QLab (v4.16).
///
/// `arrow.uturn.backward` annulla l'ultima azione della finestra (⌘Z), `arrow.uturn.forward` la ripristina (⇧⌘Z). Si
/// attivano e si disattivano in base agli stack della `QLabHistory`, così si vede subito se c'è qualcosa da annullare o da
/// ripetere. Le scorciatoie da tastiera stanno nel menu Modifica (`ProjectCommands`): qui non se ne dichiarano altre.
struct QLabUndoRedoButtons: View {
    @ObservedObject var history: QLabHistory
    var onUndo: () -> Void
    var onRedo: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            historyButton(systemName: "arrow.uturn.backward",
                          enabled: history.canUndo,
                          help: "Annulla l'ultima azione della finestra QLab (⌘Z)",
                          action: onUndo)
            historyButton(systemName: "arrow.uturn.forward",
                          enabled: history.canRedo,
                          help: "Ripristina l'azione annullata (⇧⌘Z)",
                          action: onRedo)
        }
    }

    private func historyButton(systemName: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(enabled ? 0.92 : 0.28))
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(enabled ? 0.12 : 0.04)))
        .disabled(!enabled)
        .help(help)
    }
}
