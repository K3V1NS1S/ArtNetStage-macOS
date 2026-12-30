import SwiftUI
import AppKit

/// 4.23 — Campi di testo senza Password AutoFill e senza ricerche del «key view» su tutta la finestra.
///
/// Problema (campionamento `sample` della 4.22): ogni click in un `TextField` faceva eseguire ad AppKit
/// `-[NSTextView mouseDown:]` → `-[NSAutoFillHeuristicController _showPasswordAutoFillIfNecessaryForView:withCompletionHandler:]`
/// → `-[NSView previousValidKeyView]` → `_NSComputeFirstKeyViewVisuallyInDirection`. L'euristica cerca, nella finestra, un campo
/// «nome utente» e uno «password» vicini a quello cliccato e per farlo attraversa tutto l'albero di `NSView` ospitato da SwiftUI
/// (migliaia di confronti `AnyHashable.==`): sul thread principale, per secondi, a ogni click. ArtNet Stage non ha campi di
/// credenziali, quindi l'euristica non serve a nulla.
///
/// Difese, dalla più forte alla più leggera (nessuna sostituisce le altre):
///  1. `registerDefaults()`: il default utente `NSAutoFillHeuristicControllerEnabled = false`, registrato prima che esista
///     qualunque campo. È l'interruttore globale usato anche da altre app (Zed, Chromium/Electron, Ghostty): AppKit non
///     istanzia più l'euristica, quindi niente ricerca. Nessuna API pubblica lo documenta: se una futura versione di macOS lo
///     ignorasse, restano le difese 2 e 3.
///  2. `plainTextInput()`: `textContentType(nil)` + `autocorrectionDisabled(true)` su ogni `TextField` (e, per ereditarietà
///     dall'ambiente, sul contenuto di ogni scheda e della finestra QLab).
///  3. `installMouseMonitor()`: un solo monitor locale di `leftMouseDown`. Prima che AppKit consegni il click, trova il
///     `NSTextField` / `NSTextView` sotto il cursore e porta `contentType` a `nil` e `isAutomaticTextCompletionEnabled` a
///     `false` (anche sull'editor condiviso del campo). Costa un `hitTest` per click.
///
/// `boundedFocus()` (`focusSection()`) è un'ottimizzazione di contorno: delimita la navigazione del focus di SwiftUI per le
/// sezioni con molti controlli ripetuti. Non governa la ricerca del key view di AppKit (difese 1–3), ma non costa nulla.
enum TextInputHardening {
    /// Chiave del default utente che spegne l'`NSAutoFillHeuristicController` (non documentata da Apple).
    static let autoFillDefaultKey = "NSAutoFillHeuristicControllerEnabled"

    /// Interruttore unico per `boundedFocus()`: `false` lo rende un no-op in tutta l'app, senza toccare le viste.
    static let focusSectionsEnabled = true

    private static var monitor: Any?

    /// Va chiamato il prima possibile (`ArtNetStageApp.init()` e `applicationWillFinishLaunching`): prima che esista un campo.
    /// `register(defaults:)` ha la priorità più bassa: se un dominio più alto (per esempio `defaults write -g … -bool true`)
    /// riattivasse l'euristica, il valore `false` viene scritto anche nel dominio dell'app, che ha la precedenza.
    static func registerDefaults() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [autoFillDefaultKey: false])
        if defaults.object(forKey: autoFillDefaultKey) as? Bool != false {
            defaults.set(false, forKey: autoFillDefaultKey)
        }
    }

    /// Monitor locale (idempotente) che prepara il campo sotto il cursore prima che AppKit gestisca il click.
    static func installMouseMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            prepareTextInput(under: event)
            return event                                   // l'evento passa sempre invariato
        }
    }

    /// Cerca (al massimo 12 livelli) un campo di testo nella catena di superview della vista colpita dal click.
    private static func prepareTextInput(under event: NSEvent) {
        guard let window = event.window,
              let content = window.contentView,
              let frameView = content.superview else { return }
        var view: NSView? = content.hitTest(frameView.convert(event.locationInWindow, from: nil))
        var level = 0
        while let current = view, level < 12 {
            if let textView = current as? NSTextView {
                configure(textView)
                return
            }
            if let field = current as? NSTextField {
                configure(field)
                // L'editor condiviso del campo è un NSTextView creato da AppKit: lo si prepara prima che diventi first responder.
                if let editor = window.fieldEditor(true, for: field) as? NSTextView { configure(editor) }
                return
            }
            view = current.superview
            level += 1
        }
    }

    /// Un `NSTextField` non è mai un campo di credenziali: nessun tipo di contenuto semantico.
    static func configure(_ field: NSTextField) {
        clearContentType(of: field)
    }

    /// Un `NSTextView` (editor multilinea o editor condiviso di un campo): nessun tipo di contenuto, nessun completamento
    /// automatico.
    static func configure(_ textView: NSTextView) {
        clearContentType(of: textView)
        if textView.isAutomaticTextCompletionEnabled { textView.isAutomaticTextCompletionEnabled = false }
    }

    /// `NSTextContent.contentType` (macOS 11+). Passa dal protocollo perché non tutte le versioni dell'SDK lo dichiarano
    /// come proprietà diretta di entrambe le classi.
    private static func clearContentType(of object: AnyObject) {
        guard let content = object as? NSTextContent else { return }
        if content.contentType != nil { content.contentType = nil }
    }
}

extension View {
    /// 4.23: campo di testo semplice. Nessun tipo di contenuto (quindi nessun suggerimento di credenziali / Password
    /// AutoFill) e nessuna correzione automatica. `textContentType` ha un parametro opzionale: si passa un `nil` tipizzato
    /// per non dipendere dalla risoluzione dell'overload (su macOS esiste solo la versione `NSTextContentType?`).
    func plainTextInput() -> some View {
        let noContentType: NSTextContentType? = nil
        return self
            .textContentType(noContentType)
            .autocorrectionDisabled(true)
    }

    /// 4.23: `focusSection()` su pannelli e sezioni con molti controlli ripetuti (elenchi di canali, gobo, marker QLab,
    /// barra comandi). Disattivabile con `TextInputHardening.focusSectionsEnabled`.
    @ViewBuilder
    func boundedFocus() -> some View {
        if TextInputHardening.focusSectionsEnabled {
            self.focusSection()
        } else {
            self
        }
    }
}
