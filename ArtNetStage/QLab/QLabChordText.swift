import SwiftUI
import AppKit

// MARK: - Testo + Accordi (4.25)

/// Font disponibili per le righe di testo e di accordi, con l'altezza di riga di ciascuno.
///
/// Le famiglie sono quelle installate sul Mac tra quelle proposte (sans-serif e monospazio). Il nome è lo stesso che finisce in
/// `fontFamily` dei `text format` di QLab 5, quindi QLab lo trova se è installato anche sul computer dello show.
enum QLabFonts {

    static let defaultFamily = "Helvetica Neue"

    /// Famiglie proposte nei selettori (prima le sans-serif, poi i monospazio, utili per allineare gli accordi alle sillabe).
    static let candidates: [String] = [
        "Helvetica Neue", "Arial", "Avenir Next", "Verdana", "Trebuchet MS", "Georgia",
        "Menlo", "Monaco", "Courier New", "SF Mono"
    ]

    private static let installedLock = NSLock()
    private static var installedCache: Set<String>?

    private static func installed() -> Set<String> {
        installedLock.lock()
        defer { installedLock.unlock() }
        if let cache = installedCache { return cache }
        let set = Set(NSFontManager.shared.availableFontFamilies)
        installedCache = set
        return set
    }

    /// Famiglie proposte e installate; sempre almeno quella predefinita.
    static var available: [String] {
        let present = installed()
        let list = candidates.filter { present.contains($0) }
        return list.isEmpty ? [defaultFamily] : list
    }

    /// Elenco per un selettore: le famiglie proposte più, se serve, quella già scelta (di un progetto aperto su un altro Mac).
    static func options(including current: String) -> [String] {
        var list = available
        if !list.contains(current) { list.append(current) }
        return list
    }

    static func isMonospaced(_ family: String) -> Bool {
        ["Menlo", "Monaco", "Courier New", "SF Mono"].contains(family)
    }

    /// Font del nome dato; se non esiste, il font di sistema.
    static func nsFont(family: String, size: Double) -> NSFont {
        let pt = CGFloat(max(size, 1))
        return NSFont(name: family, size: pt) ?? NSFont.systemFont(ofSize: pt)
    }

    private static let factorLock = NSLock()
    private static var factorCache: [String: Double] = [:]

    /// Altezza di una riga in multipli del corpo. Helvetica Neue vale quanto la costante di sempre (`QLabTeleGeometry.lineFactor`,
    /// 1,2); gli altri font in proporzione alle loro metriche (ascendente + discendente + interlinea) rispetto a Helvetica Neue.
    static func lineFactor(family: String) -> Double {
        if family == defaultFamily { return QLabTeleGeometry.lineFactor }
        factorLock.lock()
        defer { factorLock.unlock() }
        if let known = factorCache[family] { return known }
        let reference = nsFont(family: defaultFamily, size: 100)
        let font = NSFont(name: family, size: 100) ?? reference
        func height(_ f: NSFont) -> Double { Double(f.ascender - f.descender + f.leading) }
        let ratio = height(font) / max(height(reference), 1)
        let value = min(max(QLabTeleGeometry.lineFactor * ratio, 1.0), 1.7)
        factorCache[family] = value
        return value
    }
}

/// Font, corpo e colore di un tipo di riga (testo, accordi, annotazioni).
struct QLabLineStyle: Equatable {
    var family: String
    var size: Double
    var color: QLabRGB
}

/// Impostazioni del piano che non sono né testo né regioni (4.25): tipo di ogni paragrafo, font, corpo degli accordi e
/// interlinea tra le coppie. Fanno parte degli ingressi del piano (`QLabPlanKey`).
struct QLabPlanLayout: Equatable {
    /// Tipo di ogni paragrafo del testo unico (`RichTextFormat.kinds`).
    var kinds: String = ""
    var lyricsFamily: String = QLabFonts.defaultFamily
    var chordsFamily: String = QLabFonts.defaultFamily
    var chordsSize: Double = 60
    /// Spazio verticale tra una coppia (Accordi + Testo) e la successiva, in righe del testo (0…3).
    var spacing: Double = 0
}

// MARK: Fusione a coppie di righe

/// Unisce la casella **Testo** e la casella **Accordi** riga per riga, nell'ordine
/// `Accordi 1 → Testo 1 → Accordi 2 → Testo 2 → …`.
///
/// Gli spazi all'inizio di una riga si conservano così come sono (servono a tenere gli accordi sopra le sillabe giuste);
/// si tolgono solo quelli in fondo, invisibili. Una riga fatta di soli spazi vale come vuota. Se in una coppia c'è solo uno
/// dei due elementi (un accordo senza testo, come in un'intro, o un testo senza accordi) viene scritto solo quello, senza una
/// riga vuota al suo posto; se sono vuoti entrambi resta una riga vuota (separa le strofe, come nel testo semplice).
enum QLabChordMerge {

    /// Righe di un testo (a-capo unificati; l'ultimo a-capo non crea una riga in più).
    static func lines(of text: String) -> [String] {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var parts = unified.components(separatedBy: "\n")
        if let last = parts.last, last.isEmpty { parts.removeLast() }
        return parts
    }

    static func isBlank(_ line: String) -> Bool {
        line.allSatisfy { $0.isWhitespace }
    }

    /// Toglie gli spazi in fondo alla riga e porta le tabulazioni a 4 spazi.
    static func cleaned(_ line: String) -> String {
        var s = line.replacingOccurrences(of: "\t", with: "    ")
        while let last = s.last, last == " " { s.removeLast() }
        return s
    }

    static func merge(lyrics: String, chords: String) -> RichContent {
        let lyricLines = lines(of: lyrics)
        let chordLines = lines(of: chords)
        let count = max(lyricLines.count, chordLines.count)
        var out: [String] = []
        var codes: [Character] = []
        out.reserveCapacity(count * 2)
        for i in 0..<count {
            let lyric = i < lyricLines.count ? lyricLines[i] : ""
            let chord = i < chordLines.count ? chordLines[i] : ""
            let lyricBlank = isBlank(lyric)
            let chordBlank = isBlank(chord)
            if lyricBlank && chordBlank {
                out.append("")
                codes.append("-")
                continue
            }
            if !chordBlank {
                out.append(cleaned(chord))
                codes.append(RichLineKind.chords.code)
            }
            if !lyricBlank {
                out.append(cleaned(lyric))
                codes.append(RichLineKind.lyrics.code)
            }
        }
        while let last = codes.last, last == "-" { codes.removeLast() }
        return RichContent(text: out.joined(separator: "\n"),
                           format: RichTextFormat(colors: [], alignments: "", kinds: String(codes)))
    }
}

// MARK: Salvataggio nel file

/// Testo e accordi come stanno nel file `.artnetstage` (4.25), campo opzionale `chordSheet` di `QLabProjectData`.
///
/// Il testo mostrato a schermo e inviato a QLab resta quello di `teleprompterText` / `teleprompterRich` (il **risultato**, che si
/// può modificare a mano): qui stanno le due caselle sorgente, gli stili e l'interlinea. I file ≤ 4.24 non hanno questo campo: si
/// aprono con il loro testo nella casella Testo, nessun accordo e il risultato com'era.
struct QLabChordSheet: Codable, Equatable {
    var lyrics: String
    var chords: String
    var lyricsFont: String
    var chordsFont: String
    var chordsSize: Double
    var chordsColor: QLabRGB
    var pairSpacing: Double
    /// Il risultato è stato modificato a mano (le caselle sorgente lo rigenerano).
    var resultEdited: Bool

    init(lyrics: String, chords: String, lyricsFont: String, chordsFont: String, chordsSize: Double,
         chordsColor: QLabRGB, pairSpacing: Double, resultEdited: Bool) {
        self.lyrics = lyrics
        self.chords = chords
        self.lyricsFont = lyricsFont
        self.chordsFont = chordsFont
        self.chordsSize = chordsSize
        self.chordsColor = chordsColor
        self.pairSpacing = pairSpacing
        self.resultEdited = resultEdited
    }

    private enum CodingKeys: String, CodingKey {
        case lyrics, chords, lyricsFont, chordsFont, chordsSize, chordsColor, pairSpacing, resultEdited
    }

    /// Tollerante: ogni campo mancante riprende il valore di partenza.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lyrics = try c.decodeIfPresent(String.self, forKey: .lyrics) ?? ""
        chords = try c.decodeIfPresent(String.self, forKey: .chords) ?? ""
        lyricsFont = try c.decodeIfPresent(String.self, forKey: .lyricsFont) ?? QLabFonts.defaultFamily
        chordsFont = try c.decodeIfPresent(String.self, forKey: .chordsFont) ?? QLabFonts.defaultFamily
        chordsSize = try c.decodeIfPresent(Double.self, forKey: .chordsSize) ?? 60
        chordsColor = try c.decodeIfPresent(QLabRGB.self, forKey: .chordsColor) ?? QLabRGB.chordTeal
        pairSpacing = try c.decodeIfPresent(Double.self, forKey: .pairSpacing) ?? 0
        resultEdited = try c.decodeIfPresent(Bool.self, forKey: .resultEdited) ?? false
    }
}

// MARK: Stili dell'editor

/// Font, corpo (nell'editor) e colore di base di un tipo di riga nell'editor del risultato.
struct RichKindStyle: Equatable {
    var fontName: String
    var fontSize: CGFloat
    var hex: String

    var nsFont: NSFont { QLabFonts.nsFont(family: fontName, size: Double(fontSize)) }
    var nsColor: NSColor { RichColor.nsColor(hex: hex) ?? NSColor.white }
}

/// Stili di base delle righe di testo e di accordi nell'editor del risultato.
struct RichKindStyles: Equatable {
    var lyrics: RichKindStyle
    var chords: RichKindStyle

    func style(for kind: RichLineKind) -> RichKindStyle {
        kind == .chords ? chords : lyrics
    }

    /// Corpo del testo nelle caselle di scrittura: sul palco i corpi sono di decine di pixel; nell'editor il testo della canzone
    /// si vede a 16 pt e le altre righe in proporzione (accordi più grandi o più piccoli del testo restano tali).
    static let editorLyricsSize: CGFloat = 16

    static func editorSize(_ size: Double, relativeTo lyricsSize: Double) -> CGFloat {
        let scale = Double(editorLyricsSize) / max(lyricsSize, 1)
        return CGFloat(min(max(size * scale, 9), 40))
    }

    /// Stili per il testo unico, dalle impostazioni del Teleprompter.
    static func forText(lyrics: QLabLineStyle, chords: QLabLineStyle) -> RichKindStyles {
        RichKindStyles(
            lyrics: RichKindStyle(fontName: lyrics.family, fontSize: editorLyricsSize, hex: RichColor.hex(of: lyrics.color)),
            chords: RichKindStyle(fontName: chords.family,
                                  fontSize: editorSize(chords.size, relativeTo: lyrics.size),
                                  hex: RichColor.hex(of: chords.color)))
    }

    /// Stili per le annotazioni: un solo tipo di riga, monospazio e ambra (come nella 4.24).
    static let annotations: RichKindStyles = {
        let style = RichKindStyle(fontName: "Menlo", fontSize: 12, hex: RichColor.hex(of: QLabRGB.annotationAmber))
        return RichKindStyles(lyrics: style, chords: style)
    }()
}

extension QLabRGB {
    /// Colore predefinito degli accordi (4.25): verde acqua / teal-cyan.
    static let chordTeal = QLabRGB(r: 0.18, g: 0.83, b: 0.75)
}

// MARK: Tavolozza dei selettori di colore (4.25)

/// Colori rapidi delle caselle Testo e Accordi: la tavolozza dell'editor (bianco, giallo, verde, ciano, arancione, rosso,
/// magenta) più il verde acqua predefinito degli accordi, subito dopo il bianco.
enum QLabSwatches {
    static let all: [(name: String, value: QLabRGB)] = {
        var list: [(name: String, value: QLabRGB)] = []
        for entry in RichColor.palette {
            guard let rgb = RichColor.qlabRGB(hex: entry.hex) else { continue }
            list.append((name: entry.name, value: rgb))
            if entry.name == "Bianco" { list.append((name: "Verde acqua", value: QLabRGB.chordTeal)) }
        }
        return list
    }()
}
