import SwiftUI
import AppKit

// MARK: - Editor di testo con colori parziali e allineamento (4.24)

extension NSAttributedString.Key {
    /// Colore scelto dall'utente per un tratto di testo (`#RRGGBB`). Dove manca, il testo ha il colore base.
    static let artnetRichColor = NSAttributedString.Key("it.artnetstage.richColor")
    /// Allineamento scelto per un paragrafo (`l`, `c`, `r`). Dove manca, l'allineamento è automatico.
    static let artnetRichAlign = NSAttributedString.Key("it.artnetstage.richAlign")
    /// Tipo di riga di un paragrafo (4.25): `a` = riga di accordi. Dove manca, è una riga di testo.
    static let artnetRichKind = NSAttributedString.Key("it.artnetstage.richKind")
}

// MARK: Conversione tra il modello e il testo dell'editor

/// Dal testo e dal formato in memoria all'`NSAttributedString` dell'editor, e ritorno. Dell'editor si salvano solo tre cose:
/// il colore scelto per i tratti (attributo `artnetRichColor`), l'allineamento dei paragrafi (`artnetRichAlign`) e, dalla 4.25,
/// il tipo di riga (`artnetRichKind`: testo o accordi). Font, corpo e colore di base di una riga vengono sempre dal suo tipo
/// (`RichKindStyles`).
enum RichTextCodec {

    static func attributedString(for content: RichContent, styles: RichKindStyles) -> NSAttributedString {
        let text = content.text
        let units = Array(text.utf16)
        let total = units.count
        let lyrics = styles.lyrics
        let result = NSMutableAttributedString(string: text, attributes: [.font: lyrics.nsFont, .foregroundColor: lyrics.nsColor])

        let kinds = content.format.kindList()
        let alignments = content.format.alignmentList()
        if !kinds.isEmpty || !alignments.isEmpty {
            var paragraph = 0
            var start = 0
            while true {
                var end = start
                while end < total, units[end] != 10 { end += 1 }
                let hasNewline = end < total
                let upper = hasNewline ? end + 1 : end
                if upper > start {
                    let range = NSRange(location: start, length: upper - start)
                    if paragraph < kinds.count, kinds[paragraph] == .chords {
                        let chords = styles.chords
                        result.addAttributes([.font: chords.nsFont, .foregroundColor: chords.nsColor, .artnetRichKind: "a"],
                                             range: range)
                    }
                    if paragraph < alignments.count, let alignment = alignments[paragraph] {
                        let style = NSMutableParagraphStyle()
                        style.alignment = alignment.nsAlignment
                        result.addAttributes([.paragraphStyle: style, .artnetRichAlign: String(alignment.code)], range: range)
                    }
                }
                paragraph += 1
                if !hasNewline { break }
                start = end + 1
            }
        }

        // I colori scelti a mano si applicano per ultimi: vincono sul colore di base del tipo di riga.
        for span in content.format.colors {
            guard span.location >= 0, span.length > 0, span.location + span.length <= total,
                  let color = RichColor.nsColor(hex: span.hex) else { continue }
            result.addAttributes([.foregroundColor: color, .artnetRichColor: span.hex],
                                 range: NSRange(location: span.location, length: span.length))
        }
        return result
    }

    static func content(from storage: NSTextStorage) -> RichContent {
        let text = storage.string
        let units = Array(text.utf16)
        let total = units.count

        var spans: [RichColorSpan] = []
        if total > 0 {
            storage.enumerateAttribute(.artnetRichColor, in: NSRange(location: 0, length: total), options: []) { value, range, _ in
                guard let hex = value as? String, range.length > 0 else { return }
                if let last = spans.last, last.hex == hex, last.location + last.length == range.location {
                    spans[spans.count - 1].length += range.length
                } else {
                    spans.append(RichColorSpan(location: range.location, length: range.length, hex: hex))
                }
            }
        }

        var codes: [Character] = []
        var kindCodes: [Character] = []
        var start = 0
        while true {
            var end = start
            while end < total, units[end] != 10 { end += 1 }
            let hasNewline = end < total
            var code: Character = "-"
            var kindCode: Character = "-"
            if start < total {
                if let raw = storage.attribute(.artnetRichAlign, at: start, effectiveRange: nil) as? String,
                   let first = raw.first, RichAlignment(code: first) != nil {
                    code = first
                }
                if let raw = storage.attribute(.artnetRichKind, at: start, effectiveRange: nil) as? String, raw == "a" {
                    kindCode = "a"
                }
            }
            codes.append(code)
            kindCodes.append(kindCode)
            if !hasNewline { break }
            start = end + 1
        }
        while let last = codes.last, last == "-" { codes.removeLast() }
        while let last = kindCodes.last, last == "-" { kindCodes.removeLast() }
        return RichContent(text: text, format: RichTextFormat(colors: spans, alignments: String(codes), kinds: String(kindCodes)))
    }
}

// MARK: NSTextView

/// `NSTextView` di testo formattato, ma che incolla sempre testo semplice: font, colori e stili di altre app non entrano
/// nell'editor (si salvano solo colori e allineamenti scelti qui).
final class RichEditorTextView: NSTextView {
    override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }
}

// MARK: Bozza

/// Bozza dell'editor: come `FastTextBuffer` ma per testo e formato insieme. Tiene solo un flag e il timer del debounce.
final class RichTextDraft {
    let id = UUID()
    private(set) var isDirty = false
    /// Legge testo e formato dall'editor e li scrive nel modello.
    var commit: (() -> Void)?
    private var pending: Task<Void, Never>?

    func touch() { isDirty = true }

    /// Programma la scrittura nel modello dopo `seconds` dall'ultima modifica (ogni nuova modifica riparte da zero).
    func schedule(after seconds: Double) {
        pending?.cancel()
        guard isDirty else { pending = nil; return }
        pending = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.commitNow() }
        }
    }

    /// Scrive subito nel modello (se c'è qualcosa) e annulla il timer.
    func flush() {
        pending?.cancel()
        pending = nil
        commitNow()
    }

    /// Il testo viene dal modello: non è una bozza dell'utente.
    func reset() {
        pending?.cancel()
        pending = nil
        isDirty = false
    }

    private func commitNow() {
        pending = nil
        guard isDirty else { return }
        isDirty = false
        commit?()
    }
}

// MARK: Coordinatore

/// Delegate dell'`NSTextView` e proprietario della bozza. Applica colori, allineamenti e tipo di riga **solo** a ciò che è
/// selezionato (o, senza selezione, al testo che verrà digitato) passando da `shouldChangeText` / `didChangeText`, così ⌘Z li
/// annulla.
final class RichTextEditorCoordinator: NSObject, NSTextViewDelegate {
    let draft = RichTextDraft()
    weak var textView: RichEditorTextView?
    weak var controller: RichTextEditorController?
    /// Font, corpo e colore di base di ogni tipo di riga (4.25).
    var styles = RichKindStyles.annotations
    var debounce: Double = FastTextBuffer.editorDebounce
    /// Scrive nel modello testo e formato.
    var write: ((RichContent) -> Void)?
    /// Ultimo contenuto noto del modello (letto da questo editor o scritto da lui).
    private(set) var lastModel = RichContent(text: "")
    private var applying = false
    /// Vero solo mentre l'editor stesso cambia colori o allineamenti: i cambi di attributi che arrivano da fuori (pannello
    /// Font, menu Formato, ⌘B / ⌘I) vengono rifiutati, perché del testo si salvano solo colori e allineamenti.
    private var allowAttributeChange = false

    // MARK: Delegate

    /// A ogni battitura: solo un flag e il timer del debounce, nessuna copia del testo.
    func textDidChange(_ notification: Notification) {
        guard !applying else { return }
        draft.touch()
        draft.schedule(after: debounce)
    }

    /// Perdita del focus: la bozza entra subito nel modello.
    func textDidEndEditing(_ notification: Notification) {
        draft.flush()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !applying else { return }
        publishSelectionState()
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        // `replacementString == nil` = cambio di soli attributi (font, grassetto, sottolineato…).
        if replacementString == nil {
            // Annulla / Ripristina di un colore o di un allineamento passano da qui come cambi di soli attributi.
            let manager = textView.undoManager
            return allowAttributeChange || (manager?.isUndoing ?? false) || (manager?.isRedoing ?? false)
        }
        return true
    }

    // MARK: Dal modello

    /// Il contenuto cambia dal modello (apertura file, nuovo progetto) mentre l'editor non ha il focus.
    func applyExternal(_ content: RichContent) {
        guard let textView, let storage = textView.textStorage else { return }
        applying = true
        storage.setAttributedString(RichTextCodec.attributedString(for: content, styles: styles))
        textView.typingAttributes = Self.typingAttributes(for: .lyrics, styles: styles)
        // La cronologia di digitazione dell'editor riguarda il testo di prima: non va applicata a quello nuovo.
        textView.undoManager?.removeAllActions(withTarget: textView)
        lastModel = content
        draft.reset()
        applying = false
        publishSelectionState()
    }

    /// Attributi di base di un tipo di riga (font, colore, tipo) per il testo che si digita.
    static func typingAttributes(for kind: RichLineKind, styles: RichKindStyles) -> [NSAttributedString.Key: Any] {
        let style = styles.style(for: kind)
        var attributes: [NSAttributedString.Key: Any] = [.font: style.nsFont, .foregroundColor: style.nsColor]
        if kind == .chords { attributes[.artnetRichKind] = "a" }
        return attributes
    }

    /// Cambiano font, corpo o colore di base di un tipo di riga (selettori delle due caselle, Testo / Accordi): ogni riga segue
    /// subito il suo tipo; i tratti con un colore scelto a mano lo conservano.
    func updateStyles(_ newStyles: RichKindStyles) {
        guard newStyles != styles else { return }
        styles = newStyles
        guard let textView, let storage = textView.textStorage else { return }
        applying = true
        applyBaseStyles(to: storage, force: true)
        let kind = kindAtCursor()
        var typing = textView.typingAttributes
        let base = Self.typingAttributes(for: kind, styles: newStyles)
        typing[.font] = base[.font]
        if typing[.artnetRichColor] == nil { typing[.foregroundColor] = base[.foregroundColor] }
        textView.typingAttributes = typing
        applying = false
    }

    /// Porta ogni paragrafo al font e al colore di base del suo tipo (il tipo è quello del primo carattere del paragrafo: se
    /// il resto del paragrafo ne ha un altro, per esempio dopo aver tolto un a capo, si allinea).
    /// - Parameter force: `false` modifica solo ciò che non coincide (uso dopo la digitazione); `true` riscrive tutto.
    /// - Returns: se ha cambiato qualcosa.
    @discardableResult
    private func applyBaseStyles(to storage: NSTextStorage, force: Bool) -> Bool {
        let total = storage.length
        guard total > 0 else { return false }
        let text = storage.mutableString
        var changed = false
        storage.beginEditing()
        var start = 0
        while start < total {
            var end = start
            while end < total, text.character(at: end) != 10 { end += 1 }
            let upper = end < total ? end + 1 : end
            let range = NSRange(location: start, length: upper - start)
            let isChord = (storage.attribute(.artnetRichKind, at: start, effectiveRange: nil) as? String) == "a"
            let style = isChord ? styles.chords : styles.lyrics
            let font = style.nsFont
            let color = style.nsColor
            let hex = style.hex

            // Tipo coerente su tutto il paragrafo.
            var kindMismatch = false
            storage.enumerateAttribute(.artnetRichKind, in: range, options: []) { value, _, stop in
                let chordHere = (value as? String) == "a"
                if chordHere != isChord { kindMismatch = true; stop.pointee = true }
            }
            if kindMismatch || force {
                if isChord { storage.addAttribute(.artnetRichKind, value: "a", range: range) }
                else { storage.removeAttribute(.artnetRichKind, range: range) }
                if kindMismatch { changed = true }
            }
            // Font.
            var fontMismatch = force
            if !fontMismatch {
                storage.enumerateAttribute(.font, in: range, options: []) { value, _, stop in
                    if let f = value as? NSFont, f.fontName == font.fontName, f.pointSize == font.pointSize { return }
                    fontMismatch = true
                    stop.pointee = true
                }
            }
            if fontMismatch {
                storage.addAttribute(.font, value: font, range: range)
                changed = true
            }
            // Colore di base sulle parti senza un colore proprio.
            var plain: [NSRange] = []
            storage.enumerateAttribute(.artnetRichColor, in: range, options: []) { value, sub, _ in
                guard value == nil else { return }
                if force {
                    plain.append(sub)
                    return
                }
                storage.enumerateAttribute(.foregroundColor, in: sub, options: []) { inner, innerRange, _ in
                    if let existing = inner as? NSColor, RichColor.hex(of: existing) == hex { return }
                    plain.append(innerRange)
                }
            }
            for sub in plain {
                storage.addAttribute(.foregroundColor, value: color, range: sub)
                changed = true
            }
            start = upper
        }
        storage.endEditing()
        return changed
    }

    // MARK: Verso il modello

    func commitToModel() {
        guard let textView, let storage = textView.textStorage else { return }
        normalizeAttributes(of: storage)
        let content = RichTextCodec.content(from: storage)
        guard content != lastModel else { return }
        lastModel = content
        write?(content)
    }

    /// Riporta al font e al colore di base del loro tipo le parti che non vengono da qui (testo trascinato da altre app, a capo
    /// tolti tra righe di tipo diverso).
    private func normalizeAttributes(of storage: NSTextStorage) {
        guard storage.length > 0 else { return }
        applying = true
        applyBaseStyles(to: storage, force: false)
        applying = false
    }

    // MARK: Colore

    /// Tipo della riga in cui sta il cursore (o dove inizia la selezione).
    private func kindAtCursor() -> RichLineKind {
        guard let textView, let storage = textView.textStorage else { return .lyrics }
        let text = storage.mutableString
        var start = min(textView.selectedRange().location, text.length)
        while start > 0, text.character(at: start - 1) != 10 { start -= 1 }
        let raw: String?
        if start < text.length {
            raw = storage.attribute(.artnetRichKind, at: start, effectiveRange: nil) as? String
        } else {
            raw = textView.typingAttributes[.artnetRichKind] as? String
        }
        return raw == "a" ? .chords : .lyrics
    }

    /// Colora la selezione (`hex == nil` = colore base del tipo di riga) e il testo che verrà digitato da ora in poi.
    func applyColor(hex: String?, refocus: Bool) {
        guard let textView, let storage = textView.textStorage else { return }
        let normalized: String? = hex.flatMap { RichColor.normalizedHex($0) }
        let explicit: NSColor? = normalized.flatMap { RichColor.nsColor(hex: $0) }
        let selection = textView.selectedRange()

        var changedText = false
        if selection.length > 0, NSMaxRange(selection) <= storage.length {
            allowAttributeChange = true
            if textView.shouldChangeText(in: selection, replacementString: nil) {
                storage.beginEditing()
                if let color = explicit, let value = normalized {
                    storage.addAttribute(.foregroundColor, value: color, range: selection)
                    storage.addAttribute(.artnetRichColor, value: value, range: selection)
                } else {
                    // Torna al colore di base: quello del tipo di ogni paragrafo toccato.
                    storage.removeAttribute(.artnetRichColor, range: selection)
                    for paragraph in Self.paragraphRanges(covering: selection, in: storage.mutableString) {
                        let part = NSIntersectionRange(paragraph, selection)
                        guard part.length > 0 else { continue }
                        let isChord = (storage.attribute(.artnetRichKind, at: paragraph.location, effectiveRange: nil) as? String) == "a"
                        let style = isChord ? styles.chords : styles.lyrics
                        storage.addAttribute(.foregroundColor, value: style.nsColor, range: part)
                    }
                }
                storage.endEditing()
                textView.didChangeText()
                changedText = true
            }
            allowAttributeChange = false
        }

        // Il testo digitato da ora in poi prende lo stesso colore (anche senza selezione).
        var typing = textView.typingAttributes
        if let color = explicit, let value = normalized {
            typing[.foregroundColor] = color
            typing[.artnetRichColor] = value
        } else {
            typing[.foregroundColor] = styles.style(for: kindAtCursor()).nsColor
            typing.removeValue(forKey: .artnetRichColor)
        }
        textView.typingAttributes = typing

        if changedText { draft.flush() }
        if refocus { textView.window?.makeFirstResponder(textView) }
        publishSelectionState()
    }

    // MARK: Tipo di riga (4.25)

    /// Segna come riga di testo o di accordi i paragrafi toccati dalla selezione: da quel momento hanno il font, il corpo e il
    /// colore di base del loro tipo (i tratti colorati a mano restano come sono).
    func setKind(_ requested: RichLineKind) {
        guard let textView, let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let style = styles.style(for: requested)
        let paragraphs = Self.paragraphRanges(covering: selection, in: storage.mutableString).filter { $0.length > 0 }

        if let first = paragraphs.first, let last = paragraphs.last {
            let union = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
            allowAttributeChange = true
            if textView.shouldChangeText(in: union, replacementString: nil) {
                storage.beginEditing()
                for range in paragraphs {
                    if requested == .chords { storage.addAttribute(.artnetRichKind, value: "a", range: range) }
                    else { storage.removeAttribute(.artnetRichKind, range: range) }
                    storage.addAttribute(.font, value: style.nsFont, range: range)
                    var plain: [NSRange] = []
                    storage.enumerateAttribute(.artnetRichColor, in: range, options: []) { value, sub, _ in
                        if value == nil { plain.append(sub) }
                    }
                    for sub in plain { storage.addAttribute(.foregroundColor, value: style.nsColor, range: sub) }
                }
                storage.endEditing()
                textView.didChangeText()
            }
            allowAttributeChange = false
        }

        // Paragrafo ancora senza caratteri (fine del testo, o riga vuota senza a capo): vale per ciò che si scrive da ora.
        if selection.length == 0 {
            var typing = textView.typingAttributes
            typing[.font] = style.nsFont
            if typing[.artnetRichColor] == nil { typing[.foregroundColor] = style.nsColor }
            if requested == .chords { typing[.artnetRichKind] = "a" } else { typing.removeValue(forKey: .artnetRichKind) }
            textView.typingAttributes = typing
        }
        draft.flush()
        textView.window?.makeFirstResponder(textView)
        publishSelectionState()
    }

    // MARK: Allineamento

    /// Allinea i paragrafi toccati dalla selezione. Cliccando l'allineamento già attivo si torna all'automatico.
    func toggleAlignment(_ requested: RichAlignment) {
        guard let textView, let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let target: RichAlignment? = (currentAlignment() == requested) ? nil : requested
        let paragraphs = Self.paragraphRanges(covering: selection, in: storage.mutableString).filter { $0.length > 0 }

        if let first = paragraphs.first, let last = paragraphs.last {
            let union = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
            allowAttributeChange = true
            if textView.shouldChangeText(in: union, replacementString: nil) {
                storage.beginEditing()
                for range in paragraphs {
                    if let target {
                        let style = NSMutableParagraphStyle()
                        style.alignment = target.nsAlignment
                        storage.addAttribute(.paragraphStyle, value: style, range: range)
                        storage.addAttribute(.artnetRichAlign, value: String(target.code), range: range)
                    } else {
                        storage.addAttribute(.paragraphStyle, value: NSParagraphStyle.default, range: range)
                        storage.removeAttribute(.artnetRichAlign, range: range)
                    }
                }
                storage.endEditing()
                textView.didChangeText()
            }
            allowAttributeChange = false
        }

        // Paragrafo ancora senza caratteri (fine del testo): l'allineamento vale per ciò che si scrive da ora.
        if selection.length == 0 {
            var typing = textView.typingAttributes
            if let target {
                let style = NSMutableParagraphStyle()
                style.alignment = target.nsAlignment
                typing[.paragraphStyle] = style
                typing[.artnetRichAlign] = String(target.code)
            } else {
                typing[.paragraphStyle] = NSParagraphStyle.default
                typing.removeValue(forKey: .artnetRichAlign)
            }
            textView.typingAttributes = typing
        }
        draft.flush()
        textView.window?.makeFirstResponder(textView)
        publishSelectionState()
    }

    /// Paragrafi (separati da `\n`, `\n` incluso) toccati dalla selezione. Con una selezione che finisce subito dopo un `\n`
    /// il paragrafo successivo non è incluso.
    static func paragraphRanges(covering selection: NSRange, in text: NSString) -> [NSRange] {
        let total = text.length
        var start = min(selection.location, total)
        while start > 0, text.character(at: start - 1) != 10 { start -= 1 }
        let limit: Int = selection.length > 0 ? selection.location + selection.length : selection.location
        var ranges: [NSRange] = []
        var cursor = start
        while true {
            var end = cursor
            while end < total, text.character(at: end) != 10 { end += 1 }
            let hasNewline = end < total
            let upper = hasNewline ? end + 1 : end
            ranges.append(NSRange(location: cursor, length: upper - cursor))
            if !hasNewline || upper >= limit { break }
            cursor = upper
        }
        return ranges
    }

    /// Allineamento esplicito del paragrafo in cui sta il cursore (o dove inizia la selezione); nil = automatico.
    private func currentAlignment() -> RichAlignment? {
        guard let textView, let storage = textView.textStorage else { return nil }
        let text = storage.mutableString
        var start = min(textView.selectedRange().location, text.length)
        while start > 0, text.character(at: start - 1) != 10 { start -= 1 }
        let raw: String?
        if start < text.length {
            raw = storage.attribute(.artnetRichAlign, at: start, effectiveRange: nil) as? String
        } else {
            raw = textView.typingAttributes[.artnetRichAlign] as? String
        }
        guard let code = raw?.first else { return nil }
        return RichAlignment(code: code)
    }

    /// Dice alla barra qual è il colore e l'allineamento sotto il cursore (o all'inizio della selezione).
    func publishSelectionState() {
        guard let textView, let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let hex: String?
        if selection.length > 0, selection.location < storage.length {
            hex = storage.attribute(.artnetRichColor, at: selection.location, effectiveRange: nil) as? String
        } else {
            hex = textView.typingAttributes[.artnetRichColor] as? String
        }
        controller?.updateState(alignment: currentAlignment(), colorHex: hex, kind: kindAtCursor())
    }
}

// MARK: Controller per la barra

/// Ponte tra la barra degli strumenti (SwiftUI) e l'editor (AppKit). Pubblica solo ciò che serve alla barra: colore e
/// allineamento sotto il cursore.
final class RichTextEditorController: ObservableObject {
    @Published private(set) var alignment: RichAlignment?
    @Published private(set) var colorHex: String?
    /// Tipo della riga sotto il cursore (4.25).
    @Published private(set) var kind: RichLineKind = .lyrics
    weak var coordinator: RichTextEditorCoordinator?
    private var colorTask: Task<Void, Never>?

    func applyColor(hex: String?) {
        colorTask?.cancel()
        coordinator?.applyColor(hex: hex, refocus: true)
    }

    /// Il selettore libero emette molti valori vicini mentre si trascina: se ne applica uno ogni 120 ms circa, senza togliere il
    /// focus al pannello colori.
    func scheduleFreeColor(_ hex: String) {
        colorTask?.cancel()
        if hex == colorHex { return }           // è già il colore sotto il cursore (cambio venuto da noi, non dall'utente)
        colorTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            self?.coordinator?.applyColor(hex: hex, refocus: false)
        }
    }

    func toggleAlignment(_ value: RichAlignment) {
        coordinator?.toggleAlignment(value)
    }

    func setKind(_ value: RichLineKind) {
        coordinator?.setKind(value)
    }

    /// Aggiorna la barra al ciclo successivo: la chiamata può arrivare mentre SwiftUI sta ancora valutando una vista.
    func updateState(alignment newAlignment: RichAlignment?, colorHex newHex: String?, kind newKind: RichLineKind) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.alignment != newAlignment { self.alignment = newAlignment }
            if self.colorHex != newHex { self.colorHex = newHex }
            if self.kind != newKind { self.kind = newKind }
        }
    }
}

// MARK: Vista AppKit

/// `NSScrollView` + `NSTextView` di testo formattato, con le stesse ottimizzazioni dell'editor semplice (4.20 / 4.23):
/// stack TextKit 1 con layout non contiguo, nessun controllo automatico di macOS, nessuna attivazione di Password AutoFill
/// (`TextInputHardening.configure`: `contentType = nil`, `isAutomaticTextCompletionEnabled = false`), digitazione che non
/// passa da SwiftUI, scrittura nel modello dopo 1,2 s, alla perdita del focus, alla scomparsa della vista e prima di
/// salvataggi e script (`TextBufferHub.shared.flushAll()`). Il testo del modello non viene mai sovrascritto mentre si scrive.
struct RichTextEditorRepresentable: NSViewRepresentable {
    @Binding var content: RichContent
    /// Font, corpo e colore di base del testo e degli accordi (4.25).
    let styles: RichKindStyles
    let controller: RichTextEditorController
    var debounce: Double = FastTextBuffer.editorDebounce

    func makeCoordinator() -> RichTextEditorCoordinator { RichTextEditorCoordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        coordinator.styles = styles
        let font = styles.lyrics.nsFont
        let base = styles.lyrics.nsColor
        coordinator.debounce = debounce
        coordinator.controller = controller
        controller.coordinator = coordinator

        let textView = Self.makeTextView(font: font, base: base)
        textView.delegate = coordinator
        coordinator.textView = textView

        let scrollView = NSScrollView(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        coordinator.write = { [binding = $content] value in binding.wrappedValue = value }
        coordinator.draft.commit = { [weak coordinator] in coordinator?.commitToModel() }
        coordinator.applyExternal(content)
        let draft = coordinator.draft
        TextBufferHub.shared.registerNumeric(id: draft.id, isDirty: { draft.isDirty }, flush: { draft.flush() })
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.debounce = debounce
        coordinator.write = { [binding = $content] value in binding.wrappedValue = value }
        guard let textView = coordinator.textView else { return }

        // Font, corpo o colore di base cambiati: le righe seguono il loro tipo, le parti colorate a mano no (anche mentre si scrive).
        coordinator.updateStyles(styles)
        // Mai sovrascrivere il testo mentre l'utente sta scrivendo (né con una bozza ancora da scrivere nel modello).
        if textView.window?.firstResponder === textView { return }
        if coordinator.draft.isDirty { return }
        if content != coordinator.lastModel {
            coordinator.applyExternal(content)
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: RichTextEditorCoordinator) {
        coordinator.draft.flush()
        TextBufferHub.shared.unregisterNumeric(id: coordinator.draft.id)
        coordinator.textView?.delegate = nil
        coordinator.controller?.coordinator = nil
    }

    /// Stesso stack dell'editor semplice (TextKit 1, layout non contiguo, nessun controllo automatico), ma con testo formattato.
    private static func makeTextView(font: NSFont, base: NSColor) -> RichEditorTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = RichEditorTextView(frame: .zero, textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true

        // Testo formattato (serve per colori e allineamenti per parte), ma niente immagini, pannello Font né righello.
        textView.isRichText = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesRuler = false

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

        textView.font = font
        textView.textColor = base
        textView.insertionPointColor = NSColor.textColor
        textView.typingAttributes = [.font: font, .foregroundColor: base]
        return textView
    }
}

// MARK: Barra degli strumenti

/// Mini-barra sopra l'editor: tavolozza rapida (bianco, giallo, verde, ciano, arancione, rosso, magenta), selettore libero,
/// ritorno al colore base, i tre allineamenti e (4.25, se `showsKinds`) i pulsanti Testo / Accordi per il tipo di riga.
struct RichTextToolbar: View {
    @ObservedObject var controller: RichTextEditorController
    let styles: RichKindStyles
    let showsKinds: Bool
    @Environment(\.sectionTheme) private var theme
    @State private var freeColor: Color = Color.white

    private var freeBinding: Binding<Color> {
        Binding<Color>(
            get: { freeColor },
            set: { newValue in
                freeColor = newValue
                controller.scheduleFreeColor(RichColor.hex(of: newValue))
            }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("Colore")
                .font(.caption2)
                .foregroundColor(.secondary)
            paletteButtons
            ColorPicker("Colore libero", selection: freeBinding, supportsOpacity: false)
                .labelsHidden()
                .help("Colore libero per il testo selezionato (o per quello che scrivi da ora)")
            baseButton
            Divider().frame(height: 14)
            alignmentButtons
            if showsKinds {
                Divider().frame(height: 14)
                kindButtons
            }
            Spacer(minLength: 0)
        }
        .onChange(of: controller.colorHex) { newValue in
            if let hex = newValue, let color = RichColor.color(hex: hex) { freeColor = color }
        }
    }

    private var paletteButtons: some View {
        HStack(spacing: 5) {
            ForEach(0..<RichColor.palette.count, id: \.self) { index in
                paletteButton(index)
            }
        }
    }

    private func paletteButton(_ index: Int) -> some View {
        let entry = RichColor.palette[index]
        let selected = controller.colorHex == entry.hex
        return Button {
            controller.applyColor(hex: entry.hex)
        } label: {
            Circle()
                .fill(RichColor.color(hex: entry.hex) ?? Color.white)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.95 : 0.28), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help("\(entry.name): colora il testo selezionato (⌘A = tutto) o quello che scrivi da ora")
    }

    private var baseButton: some View {
        Button {
            controller.applyColor(hex: nil)
        } label: {
            HStack(spacing: 4) {
                Circle().fill(Color(nsColor: styles.style(for: controller.kind).nsColor)).frame(width: 10, height: 10)
                Text("Base").font(.caption2)
            }
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
        .help("Toglie il colore proprio: la selezione torna al colore base della sua riga (testo o accordi)")
    }

    private var kindButtons: some View {
        HStack(spacing: 4) {
            kindButton(.lyrics, title: "Testo", symbol: "textformat", help: "Segna le righe selezionate come testo della canzone: prendono il font, il corpo e il colore della casella «Testo della canzone»")
            kindButton(.chords, title: "Accordi", symbol: "music.note", help: "Segna le righe selezionate come accordi: prendono il font, il corpo e il colore della casella «Accordi»")
        }
    }

    private func kindButton(_ kind: RichLineKind, title: String, symbol: String, help: String) -> some View {
        let active = controller.kind == kind
        return Button {
            controller.setKind(kind)
        } label: {
            Label(title, systemImage: symbol).font(.caption2)
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.accent.opacity(active ? 0.9 : 0), lineWidth: 1.5)
        )
        .help(help)
    }

    private var alignmentButtons: some View {
        HStack(spacing: 4) {
            ForEach(RichAlignment.allCases) { alignment in
                alignmentButton(alignment)
            }
        }
    }

    private func alignmentButton(_ alignment: RichAlignment) -> some View {
        let active = controller.alignment == alignment
        return Button {
            controller.toggleAlignment(alignment)
        } label: {
            Image(systemName: alignment.symbolName)
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.accent.opacity(active ? 0.9 : 0), lineWidth: 1.5)
        )
        .help("Allinea a \(alignment.title.lowercased()) il paragrafo (o i paragrafi selezionati). Un secondo clic torna all'allineamento automatico: senza allineamento esplicito il Text Cue è centrato.")
    }
}

// MARK: Editor completo

/// Editor di testo formattato con la sua barra: è ciò che sostituisce `FastBufferedTextEditor` nei box del Teleprompter e delle
/// Annotazioni Pre-Testo. Con `showsKinds` (4.25, solo il risultato Testo + Accordi) la barra ha anche i pulsanti Testo /
/// Accordi per il tipo di riga.
struct QLabRichTextEditor: View {
    @Binding private var content: RichContent
    private let styles: RichKindStyles
    private let showsKinds: Bool
    private let height: CGFloat
    private let borderColor: Color
    @StateObject private var controller = RichTextEditorController()

    init(content: Binding<RichContent>, styles: RichKindStyles, showsKinds: Bool = false, height: CGFloat, borderColor: Color) {
        self._content = content
        self.styles = styles
        self.showsKinds = showsKinds
        self.height = height
        self.borderColor = borderColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RichTextToolbar(controller: controller, styles: styles, showsKinds: showsKinds)
            RichTextEditorRepresentable(content: $content, styles: styles, controller: controller)
                .frame(height: height)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(borderColor))
        }
    }
}
