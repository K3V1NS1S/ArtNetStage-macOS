import SwiftUI

// MARK: - Campi numerici con bozza locale (3.0, bufferizzati con debounce e registro dal 4.22)

/// Tempi dei campi numerici con bozza (4.22).
enum NumericFieldTiming {
    /// Pausa dall'ultimo carattere digitato dopo la quale un numero valido entra nel modello (mentre il campo ha ancora il focus).
    static let debounce: Double = 0.5
}

/// Bozza di un campo numerico: timer del debounce e blocchi che scrivono nel modello. Non ha proprietà `@Published`, quindi
/// aggiornarla non ridisegna nessuna vista; conforma a `ObservableObject` solo per stare in uno `@StateObject`, che la crea
/// una volta sola. Il timer dorme su un thread a bassa priorità; la scrittura nel modello (che pubblica `@Published`) avviene
/// sul thread principale. Va usata solo dal thread principale.
final class NumericDraftBuffer: ObservableObject {
    let id = UUID()
    /// Conferma la bozza nel modello. `true` = riscrive anche il testo normalizzato (`1,50` → `1,5`), `false` = lascia il testo
    /// com'è (mentre si sta ancora scrivendo).
    var commit: ((Bool) -> Void)?
    /// Vero se il testo digitato, una volta interpretato, differisce dal valore del modello.
    var isDirty: (() -> Bool)?

    private var pending: Task<Void, Never>?

    /// Programma la conferma dopo `seconds` dall'ultima modifica (ogni nuova digitazione riparte da zero).
    func schedule(after seconds: Double) {
        pending?.cancel()
        pending = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.fireDebounced() }
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    /// Conferma subito (Invio, perdita del focus, scomparsa della vista, salvataggio) e annulla il timer.
    func flush() {
        cancel()
        commit?(true)
    }

    private func fireDebounced() {
        pending = nil
        commit?(false)
    }
}

/// Campo numerico con digitazione libera (v3.0), bufferizzato (4.22).
///
/// Il testo mostrato è uno `@State` interno, separato dal valore `Double` del modello: mentre si scrive non viene
/// mai riformattato, quindi si possono digitare liberamente cifre, virgola `,`, punto `.` e segno `-`.
/// Il modello riceve il numero (con la virgola normalizzata in punto) solo
///  - con Invio (`onSubmit`),
///  - alla perdita del focus (`@FocusState`),
///  - dopo 500 ms senza digitare (timer su thread a bassa priorità, scrittura sul thread principale),
///  - quando la vista scompare,
///  - subito prima di un salvataggio o di una copia di script (`TextBufferHub.shared.flushAll()`).
/// **Mai** quando il campo riceve il focus né a ogni carattere. Se il numero è uguale a quello del modello non si scrive niente:
/// un click nel campo e un'uscita senza modifiche non toccano `FixtureProfile` e non scatenano ricalcoli. Un testo non
/// valido ripristina il valore precedente.
struct DecimalTextField: View {
    var title: String = ""
    @Binding var value: Double
    var minimum: Double? = nil
    var maximum: Double? = nil
    var maxFractionDigits: Int = 3
    var alignment: TextAlignment = .leading

    @State private var text = ""
    @FocusState private var isFocused: Bool
    @StateObject private var draft = NumericDraftBuffer()

    var body: some View {
        let _ = bindDraft()
        TextField(title, text: $text)
            .textFieldStyle(.glass)
            .plainTextInput()                           // 4.23: nessun Password AutoFill / correzione automatica
            .multilineTextAlignment(alignment)
            .focused($isFocused)
            .onSubmit { draft.flush() }
            .onChange(of: isFocused) { focused in
                // Il focus in ingresso non scrive nulla; l'uscita conferma la bozza.
                if !focused { draft.flush() }
            }
            .onChange(of: text) { newText in
                // Solo cifre, virgola, punto e segno meno: tutto il resto viene scartato mentre si scrive.
                let allowed = newText.filter { "0123456789.,-".contains($0) }
                if allowed != newText {
                    text = allowed
                    return
                }
                if isFocused { draft.schedule(after: NumericFieldTiming.debounce) }
            }
            .onChange(of: value) { newValue in
                if !isFocused { text = Self.format(newValue, digits: maxFractionDigits) }   // modifiche da slider / Gumball / Annulla
            }
            .onAppear {
                text = Self.format(value, digits: maxFractionDigits)
                bindDraft()
                let buffer = draft
                TextBufferHub.shared.registerNumeric(
                    id: buffer.id,
                    isDirty: { buffer.isDirty?() ?? false },
                    flush: { buffer.flush() }
                )
            }
            .onDisappear {
                draft.flush()
                TextBufferHub.shared.unregisterNumeric(id: draft.id)
                draft.commit = nil
                draft.isDirty = nil
            }
    }

    /// Collega la bozza a testo e modello. I blocchi catturano solo i binding e i limiti (non la vista, che possiede la bozza):
    /// nessun ciclo di riferimenti.
    private func bindDraft() {
        let textBinding = $text
        let valueBinding = $value
        let lo = minimum
        let hi = maximum
        let digits = maxFractionDigits
        draft.commit = { normalize in
            Self.commitDraft(text: textBinding, value: valueBinding, minimum: lo, maximum: hi, digits: digits, normalize: normalize)
        }
        draft.isDirty = {
            guard let parsed = Self.parse(textBinding.wrappedValue) else { return false }
            return Self.limited(parsed, minimum: lo, maximum: hi, digits: digits) != valueBinding.wrappedValue
        }
    }

    // MARK: Conferma

    private static func commitDraft(text: Binding<String>, value: Binding<Double>, minimum: Double?, maximum: Double?,
                                    digits: Int, normalize: Bool) {
        guard let parsed = parse(text.wrappedValue) else {
            // Testo non valido: si torna al valore attuale (solo a conferma esplicita, non durante la digitazione).
            if normalize { text.wrappedValue = format(value.wrappedValue, digits: digits) }
            return
        }
        let v = limited(parsed, minimum: minimum, maximum: maximum, digits: digits)
        if v != value.wrappedValue { value.wrappedValue = v }
        if normalize {
            let shown = format(v, digits: digits)
            if shown != text.wrappedValue { text.wrappedValue = shown }
        }
    }

    /// Numero scritto dall'utente (virgola o punto), nil se non è un numero finito.
    static func parse(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard let d = Double(normalized), d.isFinite else { return nil }
        return d
    }

    /// Numero arrotondato alle cifre decimali ammesse (0 = intero) e limitato a minimo e massimo.
    static func limited(_ v: Double, minimum: Double?, maximum: Double?, digits: Int) -> Double {
        var r = v
        if digits <= 0 { r = r.rounded() }
        if let minimum { r = Swift.max(r, minimum) }
        if let maximum { r = Swift.min(r, maximum) }
        return r
    }

    // MARK: Testo mostrato

    private static let formatterLock = NSLock()
    private static var formatters: [Int: NumberFormatter] = [:]

    /// Un formattatore per numero di cifre decimali: crearne uno a ogni valutazione costa molto più del formato stesso.
    private static func formatter(digits: Int) -> NumberFormatter {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let f = formatters[digits] { return f }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = digits
        formatters[digits] = f
        return f
    }

    /// Testo mostrato a riposo: numero con la virgola della lingua di sistema, senza separatore delle migliaia.
    static func format(_ v: Double, digits: Int) -> String {
        formatter(digits: digits).string(from: NSNumber(value: v)) ?? String(v)
    }
}

/// Campo numerico intero con bozza (4.22), per i valori DMX (`Da – A`, punti delle curve, numero di copie…): stessa bozza,
/// stesso debounce e stessa conferma di `DecimalTextField`, ma il modello riceve un `Int` già limitato a `minimum…maximum`.
/// Sostituisce i `TextField(value:format:)` della scheda Luci, che scrivevano nel modello a ogni uscita dal campo anche senza
/// cambiare il numero.
struct IntTextField: View {
    var title: String = ""
    @Binding var value: Int
    var minimum: Int = 0
    var maximum: Int = 255
    var alignment: TextAlignment = .trailing

    var body: some View {
        DecimalTextField(
            title: title,
            value: doubleValue,
            minimum: Double(minimum),
            maximum: Double(maximum),
            maxFractionDigits: 0,
            alignment: alignment
        )
    }

    private var doubleValue: Binding<Double> {
        Binding<Double>(
            get: { Double(value) },
            set: { newValue in
                let n = Int(newValue.rounded())
                if n != value { value = n }
            }
        )
    }
}
