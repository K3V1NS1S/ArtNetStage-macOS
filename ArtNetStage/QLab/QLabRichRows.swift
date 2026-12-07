import SwiftUI

// MARK: - Colori e allineamento sulle righe a schermo del Teleprompter (4.24)

/// Un intervallo di caratteri del Text Cue di QLab, con il suo colore (`hex == nil` = colore base). `offset` parte da 1,
/// come `rangeOffset` dei «text format record» di QLab 5.
struct QLabTextRange: Equatable {
    var offset: Int
    var length: Int
    var hex: String?
}

/// Il testo del Teleprompter com'è a schermo: righe dopo l'a-capo, con i colori scelti dall'utente, più l'allineamento che
/// QLab userà per il Text Cue.
struct QLabStyledRows: Equatable {
    /// Una voce per riga a schermo (le righe vuote hanno un elenco vuoto). Vuoto se nessuna parte ha un colore proprio
    /// oppure se i colori non si sono potuti riportare sulle righe (`colorsUnmapped`).
    var rows: [[RichTextRun]] = []
    /// Tratti con un colore proprio.
    var coloredRunCount = 0
    /// Vero se il formato ha colori ma le righe a schermo non corrispondono al testo (non dovrebbe succedere: in quel caso
    /// il testo esce tutto nel colore base).
    var colorsUnmapped = false
    /// Allineamento del Text Cue in QLab: uno solo per tutto il testo (quello prevalente tra i paragrafi).
    var alignment: RichAlignment = RichAlignment.automatic
    /// Più allineamenti diversi nel testo: QLab ne applica uno solo.
    var mixedAlignment = false
    /// Paragrafi con un allineamento diverso da quello usato.
    var differingParagraphs = 0

    /// `Color` di ogni `hex` usato nei tratti (letti una volta qui, non a ogni fotogramma dell'anteprima).
    var colors: [String: Color] = [:]

    var hasColors: Bool { !rows.isEmpty }
}

enum QLabRichRows {

    // MARK: Allineamento

    /// Allineamento effettivo del Text Cue: QLab 5 ha un solo `text alignment` per Text Cue, quindi con paragrafi allineati in
    /// modo diverso vale quello più frequente (a parità, centro, poi sinistra, poi destra). I paragrafi vuoti non contano.
    /// Un paragrafo senza allineamento esplicito vale come nella 4.23: centro.
    static func effectiveAlignment(text: String, format: RichTextFormat) -> (alignment: RichAlignment, mixed: Bool, differing: Int) {
        let list = format.alignmentList()
        var counts: [RichAlignment: Int] = [:]
        var total = 0
        var paragraph = 0
        var hasContent = false
        func closeParagraph() {
            if hasContent {
                var a: RichAlignment = RichAlignment.automatic
                if paragraph < list.count, let explicit = list[paragraph] { a = explicit }
                counts[a, default: 0] += 1
                total += 1
            }
            paragraph += 1
            hasContent = false
        }
        for ch in text {
            if ch == "\n" || ch == "\r\n" {
                closeParagraph()
            } else if !ch.isWhitespace {
                hasContent = true
            }
        }
        closeParagraph()
        guard total > 0 else { return (RichAlignment.automatic, false, 0) }
        let preference: [RichAlignment] = [.center, .left, .right]
        var best: RichAlignment = .center
        var bestCount = -1
        for candidate in preference {
            let n = counts[candidate] ?? 0
            if n > bestCount {
                best = candidate
                bestCount = n
            }
        }
        return (best, counts.count > 1, total - bestCount)
    }

    // MARK: Colori sulle righe

    /// Porta i colori del testo sorgente sulle righe a schermo.
    ///
    /// Le righe del piano sono il testo sorgente ripulito: righe tagliate agli estremi, separatori (`---`…) tolti, a-capo
    /// automatico solo sugli spazi. I caratteri **non bianchi**, nell'ordine, sono quindi gli stessi nel sorgente e nelle
    /// righe: il colore di ogni carattere si trasporta in quell'ordine. Se i due elenchi non coincidono (testo e piano non
    /// allineati) non si applica nessun colore: meglio il colore base che un colore sbagliato.
    /// - Parameter skipSeparators: `true` per il testo della canzone (le righe `---` non arrivano a schermo), `false` per
    ///   le annotazioni (le righe vengono tutte mostrate).
    static func style(text: String, format: RichTextFormat, rows: [String], skipSeparators: Bool) -> QLabStyledRows {
        var result = QLabStyledRows()
        let alignment = effectiveAlignment(text: text, format: format)
        result.alignment = alignment.alignment
        result.mixedAlignment = alignment.mixed
        result.differingParagraphs = alignment.differing
        guard format.hasColors, !rows.isEmpty else { return result }

        // 1) Caratteri non bianchi del sorgente, ognuno con l'indice del suo colore (-1 = colore base).
        let spans = format.colors.sorted { $0.location < $1.location }
        var palette: [String] = []
        var paletteIndex: [String: Int] = [:]
        var spanIndex = 0
        func colorIndex(atUTF16 offset: Int) -> Int {
            while spanIndex < spans.count, spans[spanIndex].location + spans[spanIndex].length <= offset { spanIndex += 1 }
            guard spanIndex < spans.count, spans[spanIndex].location <= offset else { return -1 }
            let hex = spans[spanIndex].hex
            if let known = paletteIndex[hex] { return known }
            paletteIndex[hex] = palette.count
            palette.append(hex)
            return palette.count - 1
        }

        var sourceChars: [Character] = []
        var sourceColors: [Int] = []
        var lineChars: [Character] = []
        var lineColors: [Int] = []
        func flushLine() {
            defer {
                lineChars.removeAll(keepingCapacity: true)
                lineColors.removeAll(keepingCapacity: true)
            }
            if lineChars.isEmpty { return }
            if skipSeparators, QLabTeleprompterText.isSeparator(String(lineChars)) { return }
            for (i, ch) in lineChars.enumerated() where !ch.isWhitespace {
                sourceChars.append(ch)
                sourceColors.append(lineColors[i])
            }
        }
        var offset = 0
        for ch in text {
            if ch == "\n" || ch == "\r\n" || ch == "\r" {
                flushLine()
            } else {
                lineChars.append(ch)
                lineColors.append(colorIndex(atUTF16: offset))
            }
            offset += ch.utf16.count
        }
        flushLine()

        // 2) Stessi caratteri non bianchi nelle righe a schermo?
        var rowCharCount = 0
        for row in rows {
            for ch in row where !ch.isWhitespace { rowCharCount += 1 }
        }
        guard rowCharCount == sourceChars.count else {
            result.colorsUnmapped = true
            return result
        }
        var check = 0
        for row in rows {
            for ch in row where !ch.isWhitespace {
                if sourceChars[check] != ch {
                    result.colorsUnmapped = true
                    return result
                }
                check += 1
            }
        }

        // 3) Tratti per riga. Uno spazio prende il colore del carattere che lo precede nella riga.
        var styled: [[RichTextRun]] = []
        styled.reserveCapacity(rows.count)
        var cursor = 0
        var colored = 0
        for row in rows {
            var runs: [RichTextRun] = []
            var lastHex: String? = nil
            for ch in row {
                var hex: String? = lastHex
                if !ch.isWhitespace {
                    let index = sourceColors[cursor]
                    cursor += 1
                    hex = index >= 0 ? palette[index] : nil
                    lastHex = hex
                }
                if let last = runs.last, last.hex == hex {
                    runs[runs.count - 1].text.append(ch)
                } else {
                    runs.append(RichTextRun(text: String(ch), hex: hex))
                    if hex != nil { colored += 1 }
                }
            }
            styled.append(runs)
        }
        if colored > 0 {
            result.rows = styled
            result.coloredRunCount = colored
            for hex in palette {
                if let color = RichColor.color(hex: hex) { result.colors[hex] = color }
            }
        }
        return result
    }

    // MARK: Intervalli per QLab

    /// Intervalli contigui che coprono tutto il testo del Text Cue (le righe unite da un a-capo), con il colore di ognuno.
    /// L'a-capo tra due righe prende il colore dell'ultimo tratto della riga che chiude.
    static func ranges(for rows: [[RichTextRun]]) -> [QLabTextRange] {
        var out: [QLabTextRange] = []
        var position = 1
        func add(_ length: Int, _ hex: String?) {
            guard length > 0 else { return }
            if let last = out.last, last.hex == hex {
                out[out.count - 1].length += length
            } else {
                out.append(QLabTextRange(offset: position, length: length, hex: hex))
            }
            position += length
        }
        for (i, row) in rows.enumerated() {
            for run in row { add(run.text.utf16.count, run.hex) }
            if i < rows.count - 1 {
                let hex: String?
                if let lastRun = row.last {
                    hex = lastRun.hex
                } else {
                    hex = out.last?.hex            // riga vuota: l'a-capo segue il colore di ciò che precede
                }
                add(1, hex)
            }
        }
        return out
    }
}
