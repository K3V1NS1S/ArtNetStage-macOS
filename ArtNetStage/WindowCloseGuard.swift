import SwiftUI
import AppKit

// MARK: - Chiusura finestra / app con modifiche non salvate (v2.4)

/// `NSApplicationDelegate`: intercetta ⌘Q e «Esci» (`applicationShouldTerminate`) e chiude l'app quando si chiude la finestra.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Impostato da `ContentView` appena la vista compare.
    static weak var viewModel: AppViewModel?
    /// La finestra è già stata approvata (Salva / Non salvare): la terminazione successiva non chiede di nuovo.
    static var closeApproved = false
    /// Finestra principale (Stage 3D), impostata da `WindowCloseGuard` (4.6).
    static weak var mainWindow: NSWindow?
    /// Vero dopo che l'app ha accettato di terminare: la chiusura delle finestre non rilancia `terminate`.
    static var terminating = false

    /// 4.23: il default che spegne Password AutoFill viene registrato di nuovo qui (idempotente), prima che compaia qualunque
    /// finestra, e il monitor locale dei click prepara ogni campo di testo prima che AppKit gestisca `mouseDown:`.
    func applicationWillFinishLaunching(_ notification: Notification) {
        TextInputHardening.registerDefaults()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        TextInputHardening.installMouseMonitor()
        SaveShortcutMonitor.install()            // 4.37: ⌘S e ⇧⌘S sempre attivi, in qualunque finestra e campo di testo
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        TextBufferHub.shared.flushAll()          // 4.19: l'ultima frase digitata (ancora nel debounce) conta come modifica
        guard let vm = AppDelegate.viewModel, vm.hasUnsavedChanges, !AppDelegate.closeApproved else {
            AppDelegate.terminating = true
            return .terminateNow
        }
        if vm.confirmClose() {
            AppDelegate.terminating = true
            return .terminateNow
        }
        return .terminateCancel
    }

    /// Un'unica finestra: chiuderla (già confermata) chiude anche l'app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// `NSWindowDelegate` per la finestra principale. Inoltra tutti gli altri messaggi al delegate originale di SwiftUI,
/// così ridimensionamento, salvataggio del frame e il resto continuano a funzionare come prima.
final class WindowCloseDelegate: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    weak var viewModel: AppViewModel?

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let o = original, o.responds(to: aSelector) { return o }
        return super.forwardingTarget(for: aSelector)
    }

    /// Chiusa la finestra principale (già approvata) l'app termina anche se la finestra QLab è ancora aperta (4.6).
    func windowWillClose(_ notification: Notification) {
        if let o = original, o.responds(to: #selector(NSWindowDelegate.windowWillClose(_:))) {
            o.windowWillClose?(notification)
        }
        guard !AppDelegate.terminating else { return }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// X rossa, ⌘W: nessuna richiesta se tutto è salvato; altrimenti Salva / Non salvare / Annulla.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let o = original, o.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:))),
           o.windowShouldClose?(sender) == false {
            return false
        }
        guard let vm = viewModel else { return true }
        if vm.confirmClose() {
            AppDelegate.closeApproved = true
            return true
        }
        return false
    }
}

/// Aggancia il delegate alla finestra che contiene la vista e tiene allineato `isDocumentEdited`
/// (il punto interno al pallino rosso della finestra) con `hasUnsavedChanges`.
struct WindowCloseGuard: NSViewRepresentable {
    let viewModel: AppViewModel
    let hasUnsavedChanges: Bool

    final class Coordinator {
        let delegate = WindowCloseDelegate()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        let vm = viewModel
        let edited = hasUnsavedChanges
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            AppDelegate.mainWindow = window
            coordinator.delegate.viewModel = vm
            if window.delegate !== coordinator.delegate {
                coordinator.delegate.original = window.delegate
                window.delegate = coordinator.delegate
            }
            window.isDocumentEdited = edited
        }
    }
}

/// Comunica la finestra che contiene la vista (4.6): serve a riconoscere la finestra QLab.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class TrackingView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let w = window
            DispatchQueue.main.async { [weak self] in self?.onWindow?(w) }
        }
    }

    func makeNSView(context: Context) -> TrackingView {
        let v = TrackingView(frame: .zero)
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onWindow = onWindow
    }
}

// MARK: - Finestra QLab sempre in memoria (4.19)

/// Tiene viva la finestra «ArtNet Stage — QLab» e la rende istantanea da riaprire.
///
/// - **Chiusura = nascondi**: la X rossa e ⌘W non distruggono più la finestra, la nascondono (e fermano l'audio, come prima).
///   Il pulsante «QLab» la rimostra con `reveal`, senza ricostruire nulla: nessun caricamento visibile.
/// - Chiusura vera solo quando l'app sta per terminare.
/// - **4.25: nessuna pre-inizializzazione.** La 4.19 creava la finestra un istante dopo l'apertura di ogni progetto e la nascondeva
///   subito; SwiftUI la mostrava per qualche fotogramma prima che si potesse nasconderla (flash all'apertura o alla creazione di
///   un progetto). Ora la finestra esiste solo dopo il primo click sul pulsante «QLab»; la prima apertura costruisce il contenuto
///   (forma d'onda, schede Luci e Testo) e può richiedere un istante in più, le successive sono istantanee.
///
/// Inoltra tutti gli altri messaggi al delegate originale di SwiftUI, come `WindowCloseDelegate`.
final class QLabWindowKeeper: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    weak var window: NSWindow?
    /// Chiamata quando la finestra viene nascosta (ferma la riproduzione).
    var onHide: (() -> Void)?

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let o = original, o.responds(to: aSelector) { return o }
        return super.forwardingTarget(for: aSelector)
    }

    /// Aggancia il delegate alla finestra appena creata (dal click su «QLab»).
    func attach(_ window: NSWindow) {
        self.window = window
        // 4.25: la finestra QLab non entra mai nel ripristino delle finestre di macOS: si apre solo da «QLab».
        window.isRestorable = false
        if window.delegate !== self {
            original = window.delegate
            window.delegate = self
        }
    }

    /// Rimostra la finestra (nascosta con la X) e la porta in primo piano.
    func reveal(_ window: NSWindow) {
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Titlebar integrata con lo sfondo (come `QLabWindowView.integrateTitlebar`).
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }

    /// X rossa, ⌘W: la finestra si nasconde invece di chiudersi.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let o = original, o.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:))),
           o.windowShouldClose?(sender) == false {
            return false
        }
        guard !AppDelegate.terminating else { return true }
        sender.orderOut(nil)
        onHide?()
        return false
    }
}
