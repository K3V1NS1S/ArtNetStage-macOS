import SwiftUI

// MARK: - Campi di testo con bozza locale (4.19)

/// Registro dei campi di testo con bozza (4.19).
///
/// Ogni `FastBufferedTextField` / `FastBufferedTextEditor` si iscrive qui quando compare e si cancella quando scompare.
/// Prima di un salvataggio (o di qualsiasi operazione che legge il modello) si chiama `flushAll()`: tutte le bozze ancora
/// in attesa dello scadere del debounce vengono scritte subito nel modello, quindi il file contiene sempre l'ultima lettera
/// digitata. Va usato solo dal thread principale (le viste SwiftUI e i loro binding vivono lì).
final class TextBufferHub {
    static let shared = TextBufferHub()

    private var buffers: [UUID: FastTextBuffer] = [:]

    private init() {}

    func register(_ buffer: FastTextBuffer) { buffers[buffer.id] = buffer }

    func unregister(_ buffer: FastTextBuffer) { buffers[buffer.id] = nil }

    /// Numero di campi con una bozza non ancora scritta nel modello.
    var pendingCount: Int { buffers.values.filter { $0.isDirty }.count }

    /// Scrive subito nel modello tutte le bozze in sospeso.
    func flushAll() {
        for buffer in Array(buffers.values) { buffer.flush() }
    }
}

/// Stato di una bozza di testo, in una classe NON osservabile: aggiornarlo non ridisegna nessuna vista.
///
/// Il testo che l'utente digita vive nello `@State` locale della vista del campo; qui si tiene solo l'ultima bozza, il
/// valore già scritto nel modello e il timer del debounce. Il timer dorme su un thread a bassa priorità
/// (`Task(priority: .utility)`) e solo quando scade la scrittura nel modello (che pubblica `@Published` e deve avvenire sul
/// thread principale) passa al `MainActor`.
final class FastTextBuffer {
    /// Debounce predefinito: 400 ms dall'ultimo carattere digitato.
    static let defaultDebounce: Double = 0.4

    let id = UUID()
    /// Ultima bozza digitata.
    private(set) var latest = ""
    /// Ultimo valore noto del modello (letto o scritto da questo campo).
    private var committed = ""
    private var dirty = false
    private var write: ((String) -> Void)?
    private var pending: Task<Void, Never>?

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

    @State private var draft = ""
    @State private var buffer = FastTextBuffer()
    @FocusState private var focused: Bool

    /// - Parameter debounce: secondi di pausa prima di scrivere nel modello; `nil` = solo con Invio o perdita del focus.
    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal,
         lineLimit: ClosedRange<Int>? = nil, debounce: Double? = FastTextBuffer.defaultDebounce) {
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
        .focused($focused)
        .onAppear {
            draft = text
            buffer.adopt(text)
            TextBufferHub.shared.register(buffer)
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

/// Editor multilinea con la stessa bozza locale di `FastBufferedTextField` (4.19).
///
/// Usato per il testo unico del teleprompter, le annotazioni pre-testo e le note dei suggerimenti per l'IA: scrivere in un
/// testo lungo non tocca mai il modello finché non si smette di digitare.
struct FastBufferedTextEditor: View {
    @Binding private var text: String
    private let debounce: Double

    @State private var draft = ""
    @State private var buffer = FastTextBuffer()
    @FocusState private var focused: Bool

    init(text: Binding<String>, debounce: Double = FastTextBuffer.defaultDebounce) {
        self._text = text
        self.debounce = debounce
    }

    var body: some View {
        let _ = buffer.bind($text)
        TextEditor(text: $draft)
            .focused($focused)
            .onAppear {
                draft = text
                buffer.adopt(text)
                TextBufferHub.shared.register(buffer)
            }
            .onChange(of: draft) { newValue in
                guard buffer.draftChanged(newValue), focused else { return }
                buffer.schedule(after: debounce)
            }
            .onChange(of: text) { newValue in
                if !focused, newValue != draft {
                    buffer.adopt(newValue)
                    draft = newValue
                }
            }
            .onChange(of: focused) { isFocused in
                if !isFocused { buffer.flush() }
            }
            .onDisappear {
                buffer.flush()
                TextBufferHub.shared.unregister(buffer)
            }
    }
}
