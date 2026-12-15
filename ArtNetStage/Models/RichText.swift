import SwiftUI
import AppKit

// MARK: - Testo con colori parziali e allineamento (4.24)

/// Allineamento di un paragrafo. I nomi coincidono con i valori della proprietà `text alignment` dei Text Cue di QLab 5
/// (`"left"`, `"center"`, `"right"`; QLab accetta anche `"justify"`, che qui non serve).
enum RichAlignment: String, CaseIterable, Identifiable {
    case left
    case center
    case right

    var id: String { rawValue }

    /// Un carattere per paragrafo in `RichTextFormat.alignments`.
    var code: Character {
        switch self {
        case .left: return "l"
        case .center: return "c"
        case .right: return "r"
        }
    }

    init?(code: Character) {
        switch code {
        case "l": self = .left
        case "c": self = .center
        case "r": self = .right
        default: return nil
        }
    }

    var nsAlignment: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }

    var symbolName: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }

    var title: String {
        switch self {
        case .left: return "Sinistra"
        case .center: return "Centro"
        case .right: return "Destra"
        }
    }

    /// Valore di `text alignment` per QLab 5.
    var qlabName: String { rawValue }

    /// Un paragrafo senza allineamento esplicito si comporta come nella 4.23: il Text Cue è centrato.
    static let automatic: RichAlignment = .center
}

/// Tipo di riga del testo unico (4.25): riga di **testo** della canzone oppure riga di **accordi**. Decide font, corpo e colore
/// di base della riga (le impostazioni di ciascuna casella sorgente).
enum RichLineKind: Equatable {
    case lyrics
    case chords

    /// Un carattere per paragrafo in `RichTextFormat.kinds`: `a` = accordi, `-` = testo.
    var code: Character { self == .chords ? "a" : "-" }

    init(code: Character) { self = (code == "a") ? .chords : .lyrics }
}

/// Parte di testo con un colore proprio. `location` e `length` sono in unità UTF-16 (le stesse di `NSRange`).
struct RichColorSpan: Equatable {
    var location: Int
    var length: Int
    /// `#RRGGBB` maiuscolo.
    var hex: String
}

/// Formattazione di un testo semplice, tenuta a parte dal testo: i colori delle singole parti e l'allineamento dei
/// paragrafi. Il testo resta la `String` di sempre (piano di scorrimento, script, pacchetto per l'IA lo leggono così).
struct RichTextFormat: Equatable {
    /// Colori espliciti, ordinati per posizione e senza sovrapposizioni. Il testo non coperto usa il colore base.
    var colors: [RichColorSpan] = []
    /// Un carattere per paragrafo (i paragrafi sono separati da `\n`): `l`, `c`, `r` oppure `-` (automatico). Può essere
    /// più corta del numero di paragrafi: quelli che mancano sono automatici. Stringa vuota = tutto automatico.
    var alignments: String = ""
    /// Tipo di ogni paragrafo (4.25): `a` = riga di accordi, `-` = riga di testo. Più corta del numero di paragrafi (o vuota)
    /// = i paragrafi che mancano sono testo. Serve a dare a ogni riga il suo font, corpo e colore di base.
    var kinds: String = ""

    static let empty = RichTextFormat()

    var isEmpty: Bool { colors.isEmpty && alignments.isEmpty && kinds.isEmpty }

    /// Tipo di ogni paragrafo.
    func kindList() -> [RichLineKind] {
        kinds.map { RichLineKind(code: $0) }
    }

    /// Almeno una riga di accordi.
    var hasChordLines: Bool { kinds.contains("a") }
    var hasColors: Bool { !colors.isEmpty }

    /// Fine (esclusa) dell'ultimo intervallo colorato.
    var maxEnd: Int { colors.map { $0.location + $0.length }.max() ?? 0 }

    /// Allineamenti paragrafo per paragrafo (nil = automatico).
    func alignmentList() -> [RichAlignment?] {
        alignments.map { RichAlignment(code: $0) }
    }

    /// Toglie ciò che sfora da un testo lungo `length` unità UTF-16 (usato quando il testo cambia senza il suo formato).
    func clamped(toUTF16Length length: Int) -> RichTextFormat {
        var kept: [RichColorSpan] = []
        for span in colors.sorted(by: { $0.location < $1.location }) {
            guard span.location >= 0, span.location < length else { continue }
            let end = min(span.location + span.length, length)
            guard end > span.location else { continue }
            kept.append(RichColorSpan(location: span.location, length: end - span.location, hex: span.hex))
        }
        return RichTextFormat(colors: kept, alignments: alignments, kinds: kinds)
    }
}

/// Testo e formato insieme: è ciò che l'editor legge e scrive in un colpo solo.
struct RichContent: Equatable {
    var text: String
    var format: RichTextFormat

    init(text: String, format: RichTextFormat = .empty) {
        self.text = text
        self.format = format
    }
}

// MARK: - File del progetto

/// Tratto di testo con il suo colore. `hex == nil` = colore base (quello del selettore «Colore testo attivo»).
struct RichTextRun: Codable, Equatable {
    var text: String
    var hex: String?
}

/// Testo formattato come sta nel file `.artnetstage` (4.24): tratti `{ text, hex }` in ordine, più gli allineamenti per
/// paragrafo. È un campo **in più** accanto al testo semplice (`teleprompterText`, `annotationText`): una versione precedente
/// lo ignora e legge il testo semplice; la 4.24 lo usa solo se il testo dei tratti coincide con il testo semplice (se il file è
/// stato modificato con una versione precedente, vale il testo semplice e la formattazione si scarta).
struct RichTextDocument: Codable, Equatable {
    var runs: [RichTextRun]
    /// Vedi `RichTextFormat.alignments`. Omessa quando vuota.
    var alignments: String
    /// Vedi `RichTextFormat.kinds` (4.25). Omessa quando vuota: i file ≤ 4.24 non l'hanno.
    var kinds: String

    private enum CodingKeys: String, CodingKey { case runs, alignments, kinds }

    init(runs: [RichTextRun], alignments: String = "", kinds: String = "") {
        self.runs = runs
        self.alignments = alignments
        self.kinds = kinds
    }

    /// Tollerante: ogni campo è facoltativo.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = try c.decodeIfPresent([RichTextRun].self, forKey: .runs) ?? []
        alignments = try c.decodeIfPresent(String.self, forKey: .alignments) ?? ""
        kinds = try c.decodeIfPresent(String.self, forKey: .kinds) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(runs, forKey: .runs)
        if !alignments.isEmpty { try c.encode(alignments, forKey: .alignments) }
        if !kinds.isEmpty { try c.encode(kinds, forKey: .kinds) }
    }

    /// Testo semplice contenuto nei tratti.
    var plain: String { runs.map { $0.text }.joined() }

    /// Dal testo e dal formato in memoria ai tratti del file.
    init(content: RichContent) {
        let ns = content.text as NSString
        let total = ns.length
        var built: [RichTextRun] = []
        var position = 0
        for span in content.format.colors {
            guard span.location >= position, span.length > 0, span.location + span.length <= total else { continue }
            if span.location > position {
                let gap = NSRange(location: position, length: span.location - position)
                built.append(RichTextRun(text: ns.substring(with: gap), hex: nil))
            }
            let range = NSRange(location: span.location, length: span.length)
            built.append(RichTextRun(text: ns.substring(with: range), hex: span.hex))
            position = span.location + span.length
        }
        if position < total {
            built.append(RichTextRun(text: ns.substring(from: position), hex: nil))
        }
        self.runs = built
        self.alignments = content.format.alignments
        self.kinds = content.format.kinds
    }

    /// Dai tratti del file al testo e al formato in memoria.
    func content() -> RichContent {
        var text = ""
        var spans: [RichColorSpan] = []
        var position = 0
        for run in runs {
            let length = run.text.utf16.count
            if length > 0, let hex = run.hex.flatMap({ RichColor.normalizedHex($0) }) {
                if let last = spans.last, last.hex == hex, last.location + last.length == position {
                    spans[spans.count - 1].length += length
                } else {
                    spans.append(RichColorSpan(location: position, length: length, hex: hex))
                }
            }
            text += run.text
            position += length
        }
        let cleaned = String(alignments.filter { $0 == "-" || RichAlignment(code: $0) != nil })
        let cleanedKinds = String(kinds.filter { $0 == "-" || $0 == "a" })
        return RichContent(text: text, format: RichTextFormat(colors: spans, alignments: cleaned, kinds: cleanedKinds))
    }
}

// MARK: - Colori

/// Colori esadecimali `#RRGGBB` e tavolozza rapida dell'editor.
enum RichColor {

    /// Tavolozza rapida (bianco, giallo, verde, ciano, arancione, rosso, magenta): colori ad alta leggibilità su palco.
    static let palette: [(name: String, hex: String)] = [
        (name: "Bianco", hex: "#FFFFFF"),
        (name: "Giallo", hex: "#FFEB00"),
        (name: "Verde", hex: "#00E676"),
        (name: "Ciano", hex: "#00E5FF"),
        (name: "Arancione", hex: "#FF9100"),
        (name: "Rosso", hex: "#FF3B30"),
        (name: "Magenta", hex: "#FF00FF")
    ]

    /// `#RRGGBB` maiuscolo da `RRGGBB`, `#RRGGBB` o `#RGB`; nil se non è un colore valido.
    static func normalizedHex(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, s.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "#" + s
    }

    private static func components(of hex: String) -> (r: Double, g: Double, b: Double)? {
        guard let normalized = normalizedHex(hex) else { return nil }
        let digits = normalized.dropFirst()
        guard let value = UInt32(digits, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    static func nsColor(hex: String) -> NSColor? {
        guard let c = components(of: hex) else { return nil }
        return NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
    }

    static func color(hex: String) -> Color? {
        guard let c = components(of: hex) else { return nil }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    static func qlabRGB(hex: String) -> QLabRGB? {
        guard let c = components(of: hex) else { return nil }
        return QLabRGB(r: c.r, g: c.g, b: c.b)
    }

    static func hex(of color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255))
    }

    static func hex(of color: Color) -> String {
        hex(of: NSColor(color))
    }

    static func hex(of rgb: QLabRGB) -> String {
        let r = Int((rgb.r * 255).rounded())
        let g = Int((rgb.g * 255).rounded())
        let b = Int((rgb.b * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    static func nsColor(from rgb: QLabRGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.r), green: CGFloat(rgb.g), blue: CGFloat(rgb.b), alpha: 1)
    }
}
