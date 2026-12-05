import SwiftUI

/// Campo di testo con bozza locale (v4.2). Ogni battitura cambia solo lo `@State` del componente: il modello dati
/// (e quindi Catena, effetti vetro, Annulla/Ripristina…) riceve il testo dopo una breve pausa nella digitazione
/// (`debounce`, 0.35 s), con Invio o quando il campo perde il focus. Così la scrittura resta fluida e la storia
/// di Annulla registra una modifica per frase, non una per lettera.
struct BufferedTextField: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    private let lineLimit: ClosedRange<Int>?
    private let debounce: Double?

    @State private var draft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focused: Bool

    /// - Parameter debounce: secondi di pausa prima di scrivere nel modello; `nil` = solo con Invio o perdita del focus.
    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal,
         lineLimit: ClosedRange<Int>? = nil, debounce: Double? = 0.35) {
        self.title = title
        self._text = text
        self.axis = axis
        self.lineLimit = lineLimit
        self.debounce = debounce
    }

    var body: some View {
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
        .onAppear { draft = text }
        .onChange(of: draft) { newValue in
            guard let debounce, focused else { return }
            pending?.cancel()
            let work = DispatchWorkItem { if text != newValue { text = newValue } }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
        }
        .onChange(of: text) { newValue in
            // Modifiche dall'esterno (apertura file, Annulla…) solo se non si sta scrivendo qui.
            if !focused, newValue != draft { draft = newValue }
        }
        .onChange(of: focused) { isFocused in
            if !isFocused { flush() }
        }
        .onSubmit { flush() }
        .onDisappear { flush() }
    }

    /// Scrive subito la bozza nel modello e rilegge il valore normalizzato (es. tempo `1:5` → `00:01.50`).
    private func flush() {
        pending?.cancel()
        pending = nil
        if text != draft { text = draft }
        DispatchQueue.main.async { if !focused, text != draft { draft = text } }
    }
}

/// Editor multilinea con la stessa bozza locale di `BufferedTextField`.
struct BufferedTextEditor: View {
    @Binding private var text: String
    private let debounce: Double

    @State private var draft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focused: Bool

    init(text: Binding<String>, debounce: Double = 0.4) {
        self._text = text
        self.debounce = debounce
    }

    var body: some View {
        TextEditor(text: $draft)
            .focused($focused)
            .onAppear { draft = text }
            .onChange(of: draft) { newValue in
                guard focused else { return }
                pending?.cancel()
                let work = DispatchWorkItem { if text != newValue { text = newValue } }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
            }
            .onChange(of: text) { newValue in
                if !focused, newValue != draft { draft = newValue }
            }
            .onChange(of: focused) { isFocused in
                if !isFocused { flush() }
            }
            .onDisappear { flush() }
    }

    private func flush() {
        pending?.cancel()
        pending = nil
        if text != draft { text = draft }
    }
}
