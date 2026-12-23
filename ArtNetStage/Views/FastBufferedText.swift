import SwiftUI
import AppKit

// MARK: - Campi di testo con bozza locale (4.19, editor nativo 4.20)

/// Registro dei campi di testo con bozza (4.19).
///
/// Ogni `FastBufferedTextField` / `FastBufferedTextEditor` si iscrive qui quando compare e si cancella quando scompare.
/// Prima di un salvataggio (o di qualsiasi operazione che legge il modello: copia del pacchetto per l'IA, copia dello
/// script Text Cue) si chiama `flushAll()`: tutte le bozze ancora in attesa dello scadere del debounce vengono scritte subito
/// nel modello, quindi il file e gli script contengono sempre l'ultima lettera digitata. Va usato solo dal thread
/// principale (le viste SwiftUI e i loro binding vivono lì).
final class TextBufferHub {
    static let shared = TextBufferHub()

    private var buffers: [UUID: FastTextBuffer] = [:]
    /// Campi numerici con bozza (4.22, `DecimalTextField` / `IntTextField`): ciascuno registra un blocco che scrive nel modello
    /// il numero digitato, se è cambiato, e rilegge il valore normalizzato.
    private var numericFlushers: [UUID: () -> Void] = [:]
    private var numericPending: [UUID: () -> Bool] = [:]

    private init() {}

    func register(_ buffer: FastTextBuffer) { buffers[buffer.id] = buffer }

    func unregister(_ buffer: FastTextBuffer) { buffers[buffer.id] = nil }

    /// Iscrive un campo numerico con bozza (4.22): `flush` conferma la bozza, `isDirty` dice se ce n'è una da confermare.
    func registerNumeric(id: UUID, isDirty: @escaping () -> Bool, flush: @escaping () -> Void) {
        numericFlushers[id] = flush
        numericPending[id] = isDirty
    }

    func unregisterNumeric(id: UUID) {
        numericFlushers[id] = nil
        numericPending[id] = nil
    }

    /// Numero di campi con una bozza non ancora scritta nel modello (testi e numeri).
    var pendingCount: Int {
        buffers.values.filter { $0.isDirty }.count + numericPending.values.filter { $0() }.count
    }

    /// Scrive subito nel modello tutte le bozze in sospeso: testi e campi numerici (4.22).
    func flushAll() {
        for buffer in Array(buffers.values) { buffer.flush() }
        for flush in Array(numericFlushers.values) { flush() }
    }
}

/// Stato di una bozza di testo, in una classe NON osservabile nei fatti (non ha proprietà `@Published`): aggiornarlo non
/// ridisegna nessuna vista. Conforma a `ObservableObject` solo per poter stare in uno `@StateObject`, che crea l'oggetto
/// una volta sola (4.20) invece di istanziarne uno nuovo a ogni valutazione del `body` del campo.
///
/// Il testo che l'utente digita vive nello `@State` locale della vista del campo (o direttamente nell'`NSTextView` dell'editor
/// nativo); qui si tiene solo l'ultima bozza, il valore già scritto nel modello e il timer del debounce. Il timer dorme su
/// un thread a bassa priorità (`Task(priority: .utility)`) e solo quando scade la scrittura nel modello (che pubblica
/// `@Published` e deve avvenire sul thread principale) passa al `MainActor`.
final class FastTextBuffer: ObservableObject {
    /// Debounce dei campi a riga singola: 400 ms dall'ultimo carattere digitato.
    static let defaultDebounce: Double = 0.4
    /// Debounce degli editor multilinea (4.20): 1,2 s, così il passaggio al modello non scatta a metà frase mentre si scrive.
    static let editorDebounce: Double = 1.2

    let id = UUID()
    /// Ultima bozza digitata (per l'editor nativo: aggiornata solo al momento della scrittura, vedi `liveSource`).
    private(set) var latest = ""
    /// Ultimo valore noto del modello (letto o scritto da questo campo).
    private var committed = ""
    private var dirty = false
    private var write: ((String) -> Void)?
    private var pending: Task<Void, Never>?
    /// Editor nativo (4.20): invece di copiare il testo a ogni battitura, la bozza viene letta dall'`NSTextView` solo quando
    /// serve scriverla nel modello.
    var liveSource: (() -> String)?

    var isDirty: Bool { dirty }

    /// Aggiorna la scrittura verso il modello (a ogni valutazione del body: i binding degli elementi di una lista
    /// possono cambiare identità).
    func bind(_ binding: Binding<String>) {
        write = { binding.wrappedValue = $0 }
    }

    /// Il testo viene dal modello (apertura, Annulla, modifica esterna): non è una bozza dell'utente.
    func adopt(_ value: String) {
        pending?.cancel()
        pending = nil
        latest = value
        committed = value
        dirty = false
    }

    /// L'utente ha cambiato la bozza. Restituisce `true` se c'è davvero qualcosa da scrivere nel modello.
    @discardableResult
    func draftChanged(_ value: String) -> Bool {
        guard value != latest else { return false }
        latest = value
        dirty = (value != committed)
        return dirty
    }

    /// Editor nativo: qualcosa è cambiato, senza copiare il testo (lo si leggerà da `liveSource` alla scrittura).
    func touch() {
        dirty = true
    }

    /// Programma la scrittura nel modello dopo `seconds` dall'ultima modifica (ogni nuova digitazione riparte da zero).
    func schedule(after seconds: Double) {
        pending?.cancel()
        guard dirty else { pending = nil; return }
        pending = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.commitNow() }
        }
    }

    /// Scrive subito la bozza nel modello (se è cambiata) e annulla il timer.
    func flush() {
        pending?.cancel()
        pending = nil
        commitNow()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func commitNow() {
        pending = nil
        guard dirty else { return }
        dirty = false
        if let liveSource { latest = liveSource() }
        // Il testo è tornato com'era prima della digitazione: niente da scrivere (e nessuna modifica al progetto).
        guard latest != committed else { return }
        committed = latest
        write?(latest)
    }
}

/// Campo di testo con bozza locale: digitazione istantanea (4.19, evoluzione del campo con bozza `BufferedTextField` della 4.2).
///
/// Ogni battitura cambia solo lo `@State` del componente: il modello (`@Published` di `AppViewModel`, `PatchManager`,
/// `QLabSyncModel`…), e quindi tutta la gerarchia SwiftUI e i listener Combine che lo osservano, riceve il testo
///  - dopo 400 ms senza digitare (`debounce`, timer su thread a bassa priorità, scrittura sul thread principale),
///  - quando il campo perde il focus (`@FocusState`),
///  - con Invio (`onSubmit`),
///  - quando la vista scompare,
///  - e comunque subito prima di un salvataggio (`TextBufferHub.flushAll()`).
/// Così la storia di Annulla/Ripristina registra una modifica per frase, non una per lettera.
struct FastBufferedTextField: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    private let lineLimit: ClosedRange<Int>?
    private let debounce: Double?
    private let autoFocus: Bool

    @State private var draft = ""
    /// 4.20: `@StateObject` crea il buffer una sola volta (l'autoclosure non viene rivalutata), non a ogni valutazione del body.
    @StateObject private var buffer = FastTextBuffer()
    @FocusState private var focused: Bool

    /// - Parameter debounce: secondi di pausa prima di scrivere nel modello; `nil` = solo con Invio o perdita del focus.
    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal,
         lineLimit: ClosedRange<Int>? = nil, debounce: Double? = FastTextBuffer.defaultDebounce,
         autoFocus: Bool = false) {
        self.autoFocus = autoFocus
        self.title = title
        self._text = text
        self.axis = axis
        self.lineLimit = lineLimit
        self.debounce = debounce
    }

    var body: some View {
        let _ = buffer.bind($text)
        Group {
            if axis == .vertical {
                if let lineLimit {
                    TextField(title, text: $draft, axis: .vertical).lineLimit(lineLimit)
                } else {
                    TextField(title, text: $draft, axis: .vertical)
                }
            } else {
                // Riga singola: lo stesso TextField di sempre, con la stessa larghezza flessibile.
                TextField(title, text: $draft)
            }
        }
        .plainTextInput()                               // 4.23: nessun Password AutoFill / correzione automatica
        .focused($focused)
        .onAppear {
            draft = text
            buffer.adopt(text)
            TextBufferHub.shared.register(buffer)
            if autoFocus {
                // 4.39: il campo prende il focus appena il popover è visibile (con il testo selezionato per sovrascriverlo).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
            }
        }
        .onChange(of: draft) { newValue in
            guard buffer.draftChanged(newValue), focused, let debounce else { return }
            buffer.schedule(after: debounce)
        }
        .onChange(of: text) { newValue in
            // Modifiche dall'esterno (apertura file, Annulla…) solo se non si sta scrivendo qui.
            if !focused, newValue != draft {
                buffer.adopt(newValue)
                draft = newValue
            }
        }
        .onChange(of: focused) { isFocused in
            if !isFocused { flush() }
        }
        .onSubmit { flush() }
        .onDisappear {
            buffer.flush()
            TextBufferHub.shared.unregister(buffer)
        }
    }

    /// Scrive subito la bozza nel modello e rilegge il valore normalizzato (es. tempo `1:5` → `00:01.50`).
    private func flush() {
        buffer.flush()
        DispatchQueue.main.async {
            guard !focused, text != draft else { return }
            buffer.adopt(text)
            draft = text
        }
    }
}

// MARK: - Editor multilinea nativo (4.20)

/// Carattere dell'editor multilinea: `NSViewRepresentable` non legge `.font(...)` dall'ambiente SwiftUI, quindi si sceglie qui.
enum FastEditorFont {
    case body
    case callout
    case monospaced

    var nsFont: NSFont {
        switch self {
        case .body: return NSFont.systemFont(ofSize: NSFont.systemFontSize)
        case .callout: return NSFont.systemFont(ofSize: NSFont.systemFontSize - 1)
        case .monospaced: return NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }
    }
}

/// Editor multilinea con bozza locale e `NSTextView` nativo (4.20).
///
/// Il `TextEditor` di SwiftUI su macOS 13 ridisegna e rivaluta troppo a ogni carattere con i testi lunghi (testo unico del
/// Teleprompter, annotazioni, indicazioni per l'IA). Qui il campo è un `NSScrollView` + `NSTextView` (stack TextKit 1, con
/// layout non contiguo) e la digitazione non passa mai da SwiftUI: nessuno `@State`, nessun `body` rivalutato, nessuna
/// copia del testo per battitura.
///
/// - **Controlli automatici disattivati**: correzione ortografica e grammaticale continue, correzioni automatiche, sostituzione
///   di virgolette, trattini e testo, rilevamento di dati e link, testo formattato: macOS li esegue a ogni battitura.
/// - **Mai sovrascritto mentre si scrive**: `updateNSView` aggiorna `string` dal binding solo quando l'editor non ha il
///   focus (apertura di un file, ⌘Z / ⇧⌘Z della finestra QLab), mai mentre l'utente digita.
/// - **Scrittura nel modello**: dopo 1,2 s senza digitare (`debounce`), alla perdita del focus (`textDidEndEditing`), quando la
///   vista scompare e prima di salvataggi e copie di script/pacchetto (`TextBufferHub.shared.flushAll()`).
/// - Il buffer (`FastTextBuffer`) vive nel `Coordinator`, creato una volta sola per vista.
///
/// 4.25: `style` sostituisce font e colore (famiglia, corpo e colore scelti per la casella Testo o Accordi, che cambiano dal
/// vivo) e `wraps = false` toglie l'a capo automatico (con scorrimento orizzontale): le righe restano quelle scritte, così
/// gli spazi all'inizio delle righe e l'accostamento riga per riga tra le due caselle si vedono com'è.
struct FastBufferedTextEditor: NSViewRepresentable {
    @Binding private var text: String
    private let debounce: Double
    private let font: FastEditorFont
    private let style: RichKindStyle?
    private let wraps: Bool

    init(text: Binding<String>, debounce: Double = FastTextBuffer.editorDebounce, font: FastEditorFont = .body,
         style: RichKindStyle? = nil, wraps: Bool = true) {
        self._text = text
        self.debounce = debounce
        self.font = font
        self.style = style
        self.wraps = wraps
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let textView = Self.makeTextView(font: font, style: style, wraps: wraps)
        textView.delegate = coordinator
        coordinator.textView = textView
        coordinator.debounce = debounce
        coordinator.appliedStyle = style

        let scrollView = NSScrollView(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !wraps
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        textView.string = text
        coordinator.buffer.bind($text)
        coordinator.buffer.adopt(text)
        coordinator.buffer.liveSource = { [weak textView] in textView?.string ?? "" }
        TextBufferHub.shared.register(coordinator.buffer)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.debounce = debounce
        coordinator.buffer.bind($text)
        guard let textView = coordinator.textView else { return }
        // 4.25: font, corpo e colore cambiano dal vivo (anche mentre si scrive: non toccano il testo).
        if let style, style != coordinator.appliedStyle {
            coordinator.appliedStyle = style
            let nsFont = style.nsFont
            let nsColor = style.nsColor
            textView.font = nsFont
            textView.textColor = nsColor
            textView.typingAttributes = [.font: nsFont, .foregroundColor: nsColor]
        }
        // Mai sovrascrivere il testo mentre l'utente sta scrivendo (né con una bozza ancora da scrivere nel modello).
        if textView.window?.firstResponder === textView { return }
        if coordinator.buffer.isDirty { return }
        if textView.string != text {
            coordinator.applyExternal(text)
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.buffer.flush()
        TextBufferHub.shared.unregister(coordinator.buffer)
        coordinator.textView?.delegate = nil
    }

    /// `NSTextView` con stack TextKit 1 (layout non contiguo: i testi lunghi si impaginano solo nella parte visibile) e senza
    /// nessuno dei controlli automatici di macOS.
    private static func makeTextView(font: FastEditorFont, style: RichKindStyle?, wraps: Bool) -> NSTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container: NSTextContainer
        if wraps {
            container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = true
        } else {
            // Senza a capo automatico: il contenitore è larghissimo e la vista cresce in orizzontale con la riga più lunga.
            container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = false
        }
        layoutManager.addTextContainer(container)

        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = !wraps
        textView.autoresizingMask = wraps ? [.width] : []
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true

        // Testo semplice: niente formattazione, immagini, pannello font.
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFontPanel = false

        // Controlli automatici costosi di macOS, eseguiti a ogni battitura: tutti spenti.
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        // 4.23: niente completamento automatico né tipo di contenuto semantico (Password AutoFill).
        TextInputHardening.configure(textView)

        let nsFont: NSFont = style?.nsFont ?? font.nsFont
        let nsColor: NSColor = style?.nsColor ?? NSColor.textColor
        textView.font = nsFont
        textView.textColor = nsColor
        textView.insertionPointColor = NSColor.textColor
        textView.typingAttributes = [.font: nsFont, .foregroundColor: nsColor]
        return textView
    }

    /// Delegate dell'`NSTextView` e proprietario del buffer della bozza.
    final class Coordinator: NSObject, NSTextViewDelegate {
        let buffer = FastTextBuffer()
        weak var textView: NSTextView?
        var debounce: Double = FastTextBuffer.editorDebounce
        /// Stile (famiglia, corpo, colore) attualmente applicato (4.25).
        var appliedStyle: RichKindStyle?
        private var applyingExternalChange = false

        /// A ogni battitura: solo un flag e il timer del debounce, nessuna copia del testo.
        func textDidChange(_ notification: Notification) {
            guard !applyingExternalChange else { return }
            buffer.touch()
            buffer.schedule(after: debounce)
        }

        /// Perdita del focus: la bozza entra subito nel modello.
        func textDidEndEditing(_ notification: Notification) {
            buffer.flush()
        }

        /// Il testo cambia dal modello (apertura file, Annulla / Ripristina) mentre l'editor non ha il focus.
        func applyExternal(_ value: String) {
            guard let textView else { return }
            applyingExternalChange = true
            textView.string = value
            // La cronologia di digitazione dell'editor riguarda il testo di prima: non va applicata a quello nuovo.
            textView.undoManager?.removeAllActions(withTarget: textView)
            buffer.adopt(value)
            applyingExternalChange = false
        }
    }
}
