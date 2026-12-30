import SwiftUI

// MARK: - Colori e allineamento sulle righe a schermo del Teleprompter (4.24)

/// Un intervallo di caratteri del Text Cue di QLab con il suo stile (famiglia, corpo e colore). `offset` parte da 1, come
/// `rangeOffset` dei «text format record» di QLab 5; `length` è in unità UTF-16.
struct QLabStyleRange: Equatable {
    var offset: Int
    var length: Int
    var family: String
    var size: Double
    var color: QLabRGB
    /// 4.32: l'intervallo è il solo a-capo che chiude una riga. L'a-capo ha un intervallo suo, **mai** unito a quello dei
    /// caratteri visibili: `rangeLength` di «F#m» è 3, non 4. Tenerlo nello stile della riga serve all'altezza (la riga di
    /// accordi resta alta 100 pt e non 150 pt) e agli spaziatori, che sono solo un a-capo.
    var lineBreak: Bool = false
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
    ///
    /// 4.25: `automatic` è l'allineamento dei paragrafi senza scelta esplicita: centro, ma sinistra quando il testo ha righe di
    /// accordi (gli accordi sono allineati con gli spazi: centrarli riga per riga li sposterebbe).
    static func effectiveAlignment(text: String, format: RichTextFormat,
                                   automatic: RichAlignment = RichAlignment.automatic) -> (alignment: RichAlignment, mixed: Bool, differing: Int) {
        let list = format.alignmentList()
        var counts: [RichAlignment: Int] = [:]
        var total = 0
        var paragraph = 0
        var hasContent = false
        func closeParagraph() {
            if hasContent {
                var a: RichAlignment = automatic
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
        guard total > 0 else { return (automatic, false, 0) }
        var preference: [RichAlignment] = [automatic]
        for candidate in [RichAlignment.center, RichAlignment.left, RichAlignment.right] where candidate != automatic {
            preference.append(candidate)
        }
        var best: RichAlignment = automatic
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
    static func style(text: String, format: RichTextFormat, rows: [String], skipSeparators: Bool,
                      automatic: RichAlignment = RichAlignment.automatic) -> QLabStyledRows {
        var result = QLabStyledRows()
        let alignment = effectiveAlignment(text: text, format: format, automatic: automatic)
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

    /// Intervalli contigui che coprono tutto il testo del Text Cue (le righe unite da un a-capo), ognuno con famiglia, corpo e
    /// colore. Lo stile di una riga viene dal suo tipo (testo / accordi / spaziatore, `QLabRowInfo`) e dai colori scelti a
    /// mano (`styled`).
    ///
    /// 4.32: i caratteri visibili di una riga e il suo a-capo sono intervalli **separati**. Il primo ha esattamente la
    /// lunghezza del testo («F#m» = 3, «Bm» = 2, «C#» = 2: `rangeOffset + rangeLength − 1` non supera mai l'ultimo carattere
    /// visibile); il secondo (`lineBreak`) dura 1 e ha lo stile dell'ultimo tratto della riga (per una riga vuota, quello di
    /// base), perché è l'a-capo a dare l'altezza alle righe-spaziatore e a non alzare le righe di accordi. Le righe sono già NFC.
    /// - Parameters:
    ///   - infos: una voce per riga; se mancano, le righe sono tutte di testo.
    ///   - lyrics: stile di base delle righe di testo (e degli spaziatori).
    ///   - chords: stile di base delle righe di accordi.
    ///   - units: unità con cui si contano gli indici (vedi `QLabRangeUnits`); a-capo e spazi valgono sempre 1.
    static func styleRanges(rows: [String], infos: [QLabRowInfo], styled: QLabStyledRows,
                            lyrics: QLabLineStyle, chords: QLabLineStyle,
                            units: QLabRangeUnits = QLabRangeUnits.utf16) -> [QLabStyleRange] {
        var out: [QLabStyleRange] = []
        var position = 1
        func add(_ length: Int, family: String, size: Double, color: QLabRGB, lineBreak: Bool) {
            guard length > 0 else { return }
            if !lineBreak, let last = out.last, !last.lineBreak, last.family == family, last.size == size, last.color == color {
                out[out.count - 1].length += length
            } else {
                out.append(QLabStyleRange(offset: position, length: length, family: family, size: size, color: color,
                                          lineBreak: lineBreak))
            }
            position += length
        }
        let useRuns = styled.hasColors && styled.rows.count == rows.count
        for (i, row) in rows.enumerated() {
            let info: QLabRowInfo = i < infos.count ? infos[i] : QLabRowInfo.blank(size: lyrics.size)
            let base: QLabLineStyle = info.kind == .chords ? chords : lyrics
            let size: Double = info.isSpacer ? info.size : (info.kind == .chords ? chords.size : lyrics.size)
            let runs: [RichTextRun] = useRuns ? styled.rows[i] : (row.isEmpty ? [] : [RichTextRun(text: row, hex: nil)])
            var lastColor = base.color
            for run in runs {
                let color: QLabRGB = run.hex.flatMap { RichColor.qlabRGB(hex: $0) } ?? base.color
                add(units.length(of: QLabText.nfc(run.text)), family: base.family, size: size, color: color, lineBreak: false)
                lastColor = color
            }
            if i < rows.count - 1 {
                add(1, family: base.family, size: size, color: runs.isEmpty ? base.color : lastColor, lineBreak: true)
            }
        }
        return out
    }
}
