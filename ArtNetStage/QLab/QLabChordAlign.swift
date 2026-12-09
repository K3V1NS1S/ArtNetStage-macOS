import Foundation
import AppKit
import CoreText

// MARK: - Allineamento degli accordi in pixel e unità degli intervalli (4.32)

/// Font e corpi con cui si allineano gli accordi al testo: gli stessi che finiscono in anteprima e nello script QLab.
struct QLabChordLayout: Equatable {
    var lyricsFamily: String
    var lyricsSize: Double
    var chordsFamily: String
    var chordsSize: Double
}

/// Normalizzazione del testo che va a QLab (4.32).
enum QLabText {
    /// Forma NFC (lettere accentate in un'unica unità): è quella con cui si contano gli indici e che si scrive nello script.
    static func nfc(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
    }

    /// Caratteri fuori dall'ASCII (lettere accentate, ¿ ¡, trattini lunghi…).
    static func nonASCIICount(in text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1.value > 0x7E ? 1 : 0) }
    }
}

/// Unità con cui si contano `rangeOffset` e `rangeLength` dei `text format` di QLab 5.
///
/// Il dizionario di QLab dice solo «1-based». Sul video reale della 4.31 gli intervalli slittavano di una posizione per ogni
/// lettera accentata incontrata: QLab contava più unità di quante ne contasse lo script. Lo script ora contiene fino a tre
/// varianti degli intervalli (le uguali si fondono) e a runtime tiene quella che dà il Text Cue più basso (`text output size`):
/// con gli intervalli sbagliati l'a-capo di una riga di accordi resta nel corpo grande e la riga si alza.
enum QLabRangeUnits: CaseIterable {
    /// Unità UTF-16 del testo NFC: una lettera accentata vale 1. È la variante di riferimento.
    case utf16
    /// Unità UTF-16 del testo scomposto (NFD): una lettera accentata vale 2.
    case decomposed
    /// Byte UTF-8 del testo NFC: una lettera accentata vale 2, un trattino lungo 3.
    case utf8

    func length(of text: String) -> Int {
        switch self {
        case .utf16: return text.utf16.count
        case .decomposed: return text.decomposedStringWithCanonicalMapping.utf16.count
        case .utf8: return text.utf8.count
        }
    }

    var title: String {
        switch self {
        case .utf16: return "UTF-16, testo NFC"
        case .decomposed: return "UTF-16, lettere accentate scomposte"
        case .utf8: return "byte UTF-8"
        }
    }
}

/// Posiziona gli accordi sopra le sillabe giuste misurando il testo in pixel (4.32).
///
/// Le caselle sorgente sono a spaziatura fissa: gli spazi digitati prima di un accordo sono colonne. Nell'anteprima e in QLab
/// il testo è proporzionale (Helvetica Neue…), con il testo a 150 pt e gli accordi a 100 pt: le colonne non valgono più. Qui,
/// per ogni accordo, si misura con AppKit la X (in pixel) dell'inizio del carattere del testo alla stessa colonna e si
/// calcola quanti spazi **al corpo degli accordi** servono perché l'accordo parta da quella X. Il risultato è la riga di
/// accordi definitiva, usata tale e quale dall'anteprima e dallo script (un'unica fonte).
///
/// Precisione: gli spazi sono interi, quindi l'accordo cade a ±½ spazio (a 100 pt ≈ ±14 px) dalla X del testo; l'errore non si
/// accumula da un accordo al successivo perché ogni posizione è ricalcolata dall'inizio della riga.
enum QLabChordAligner {

    struct Token: Equatable {
        var text: String
        /// Colonna (in caratteri) dell'inizio dell'accordo nella riga digitata.
        var column: Int
    }

    /// Gli accordi di una riga, separati da spazi, con la colonna in cui iniziano.
    static func tokens(of line: String) -> [Token] {
        var out: [Token] = []
        var column = 0
        var current = ""
        var start = 0
        for ch in line {
            if ch == " " {
                if !current.isEmpty {
                    out.append(Token(text: current, column: start))
                    current = ""
                }
            } else {
                if current.isEmpty { start = column }
                current.append(ch)
            }
            column += 1
        }
        if !current.isEmpty { out.append(Token(text: current, column: start)) }
        return out
    }

    /// Larghezza in pixel, spazi finali compresi (larghezza tipografica di CoreText).
    static func width(of text: String, font: NSFont) -> Double {
        if text.isEmpty { return 0 }
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attributed)
        return Double(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// Riga di accordi riscritta: stessi accordi, spazi ricalcolati sulle larghezze reali.
    /// - Parameters:
    ///   - chord: riga di accordi ripulita (tabulazioni espanse, NFC, senza spazi in fondo).
    ///   - lyric: riga di testo ripulita (NFC) che sta sotto gli accordi.
    static func align(chord: String, over lyric: String, layout: QLabChordLayout) -> String {
        let found = tokens(of: chord)
        guard !found.isEmpty else { return chord }
        let lyricFont = QLabTextWrapper.measuringFont(family: layout.lyricsFamily, size: layout.lyricsSize)
        let chordFont = QLabTextWrapper.measuringFont(family: layout.chordsFamily, size: layout.chordsSize)
        let spaceWidth = width(of: " ", font: chordFont)
        guard spaceWidth > 0.5 else { return chord }
        let lyricChars = Array(lyric)

        /// X (px, dal bordo sinistro) del carattere del testo alla colonna `column`; oltre la fine della riga il testo si
        /// considera prolungato con spazi del suo corpo.
        func lyricX(_ column: Int) -> Double {
            if column <= 0 { return 0 }
            var prefix = String(lyricChars.prefix(column))
            if lyricChars.count < column { prefix += String(repeating: " ", count: column - lyricChars.count) }
            return width(of: prefix, font: lyricFont)
        }

        var out = ""
        for (index, token) in found.enumerated() {
            let current = width(of: out, font: chordFont)
            var count = Int(((lyricX(token.column) - current) / spaceWidth).rounded())
            // Il primo accordo può partire dal bordo; gli altri sono sempre separati da almeno uno spazio.
            count = index == 0 ? max(count, 0) : max(count, 1)
            out += String(repeating: " ", count: count) + token.text
        }
        return out
    }
}
