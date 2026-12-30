import SwiftUI
import AppKit

/// Contenuto della finestra macOS indipendente «ArtNet Stage — QLab» (v4.6).
///
/// Usa gli stessi oggetti condivisi della finestra principale (`AppViewModel`, `PatchManager`, `ArtNetServer`, `SceneModel`),
/// passati come `@EnvironmentObject` dalla scena `WindowGroup(id:)` in `ArtNetStageApp`. Tutto il modulo QLab (audio, waveform,
/// marker, genere, luci con le loro opzioni, pacchetto per l'IA) vive solo qui. Le luci non sono comandate da questa
/// finestra: arrivano da QLab 5 via Art-Net nello stesso `DMXStore` letto dalla viewport 3D della finestra principale,
/// quindi le due finestre, affiancate, restano sincronizzate in tempo reale senza ridimensionamenti.
///
/// 4.16: nella barra superiore, a destra, i pulsanti Annulla / Ripristina della finestra QLab (⌘Z / ⇧⌘Z).
///
/// 4.7: barra del titolo trasparente (lo sfondo sale fino al bordo superiore, semafori integrati) e contenuto a
/// larghezza e altezza piene, senza limiti fissi, anche a schermo intero; la forma d'onda cresce con l'altezza.
struct QLabWindowView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("blackoutUI") private var blackout = false

    /// Altezza della barra superiore integrata (semafori + titolo).
    private static let headerHeight: CGFloat = 38

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                WindowBackdrop(section: .qlab, blackout: blackout)
                VStack(spacing: 0) {
                    header.boundedFocus()                // 4.23: barra superiore = sezione di focus a sé
                    QLabSyncView(model: vm.qlab, waveformHeight: waveformHeight(for: geo.size.height))
                        .sectionStyled(.qlab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 760, minHeight: 620)
        .overlay { SavedFlashBadge() }                   // 4.37: conferma visiva dopo ⌘S
        .background(WindowAccessor { window in
            vm.qlabWindowAttached(window)           // 4.19: la finestra resta in memoria (nascosta, non distrutta, alla chiusura)
            Self.integrateTitlebar(window, attempts: 8)
        })
        .preferredColorScheme(.dark)
        .onDisappear { vm.qlab.stop() }        // chiudendo la finestra la riproduzione dell'audio si ferma
    }

    /// Titlebar integrata con lo sfondo (4.7). `.windowStyle(.hiddenTitleBar)` fa già la parte importante (contenuto
    /// sotto i semafori); qui, solo DOPO che la finestra è davvero visibile (riprovando qualche volta a brevi
    /// intervalli), si rende trasparente la barra. Mai prima dell'apertura e mai su `styleMask`.
    private static func integrateTitlebar(_ window: NSWindow?, attempts: Int) {
        guard let window, attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak window] in
            guard let window else { return }
            guard window.isVisible else {
                integrateTitlebar(window, attempts: attempts - 1)
                return
            }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
    }

    /// Forma d'onda: 240 pt nelle finestre piccole, fino a 520 pt in quelle alte o a schermo intero.
    private func waveformHeight(for windowHeight: CGFloat) -> CGFloat {
        min(max(windowHeight * 0.30, 240), 520)
    }

    /// Spazio per i semafori, titolo e area di trascinamento della finestra.
    private var header: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 62, height: 1)          // semafori della finestra
            Image(systemName: "music.note.list")
                .foregroundStyle(PanelSection.qlab.theme.accent)
            Text(QLabWindow.title)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
            QLabUndoRedoButtons(history: vm.qlab.history,
                                onUndo: { vm.undoQLab() },
                                onRedo: { vm.redoQLab() })
        }
        .padding(.horizontal, 12)
        .frame(height: Self.headerHeight)
        .background(WindowDragArea())
    }
}
