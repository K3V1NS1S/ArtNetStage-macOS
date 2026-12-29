import SwiftUI
import AppKit

// MARK: - Colore del testo attivo (v4.14)

/// Sfondo del testo (4.26): colore e opacità (0 = trasparente / nessuno). Nel file `.artnetstage` è il campo opzionale
/// `teleprompterBackground`: i file ≤ 4.25 non lo hanno e si aprono senza sfondo.
struct QLabTextBackground: Codable, Equatable {
    var color: QLabRGB
    var alpha: Double

    static let clear = QLabTextBackground(color: QLabRGB(r: 0, g: 0, b: 0), alpha: 0)
    static let black = QLabTextBackground(color: QLabRGB(r: 0, g: 0, b: 0), alpha: 1)

    init(color: QLabRGB, alpha: Double) {
        self.color = color
        self.alpha = min(max(alpha, 0), 1)
    }

    private enum CodingKeys: String, CodingKey { case color, alpha }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let color = try c.decodeIfPresent(QLabRGB.self, forKey: .color) ?? QLabRGB(r: 0, g: 0, b: 0)
        let alpha = try c.decodeIfPresent(Double.self, forKey: .alpha) ?? 0
        self.init(color: color, alpha: alpha)
    }

    var isVisible: Bool { alpha > 0.004 }

    /// Colore SwiftUI con l'opacità (anteprima).
    var swiftUIColor: Color { Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: alpha) }

    var appleScriptRecord: String { color.appleScriptRecord(alpha: isVisible ? alpha : 0) }

    func isClose(to other: QLabTextBackground) -> Bool {
        abs(alpha - other.alpha) < 0.01 && (!isVisible || color.isClose(to: other.color))
    }

    init(_ swiftUI: Color) {
        let ns = NSColor(swiftUI).usingColorSpace(.sRGB) ?? NSColor.black
        self.init(color: QLabRGB(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent)),
                  alpha: Double(ns.alphaComponent))
    }
}

/// Colore RGB 0…1 salvato nel progetto. Serve sia per la selezione nell'interfaccia (preset e ColorPicker) sia per
/// il `rgbaColor` del Text Cue di QLab 5.
struct QLabRGB: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double

    static let brightYellow = QLabRGB(r: 1.00, g: 0.92, b: 0.00)
    static let cyan = QLabRGB(r: 0.00, g: 0.90, b: 1.00)
    static let lime = QLabRGB(r: 0.60, g: 1.00, b: 0.00)
    static let pureWhite = QLabRGB(r: 1.00, g: 1.00, b: 1.00)
    /// Colore delle Annotazioni Pre-Testo (v4.15): ambra, lo stesso della regione sulla forma d'onda.
    static let annotationAmber = QLabRGB(r: 1.00, g: 0.72, b: 0.15)

    /// Preset ad alta leggibilità su palco.
    static let presets: [(name: String, value: QLabRGB)] = [
        (name: "Giallo brillante", value: QLabRGB.brightYellow),
        (name: "Ciano", value: QLabRGB.cyan),
        (name: "Verde lime", value: QLabRGB.lime),
        (name: "Bianco puro", value: QLabRGB.pureWhite)
    ]

    init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    /// Tollerante: componenti mancanti = 1.
    private enum CodingKeys: String, CodingKey { case r, g, b }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let red = try c.decodeIfPresent(Double.self, forKey: .r) ?? 1
        let green = try c.decodeIfPresent(Double.self, forKey: .g) ?? 1
        let blue = try c.decodeIfPresent(Double.self, forKey: .b) ?? 1
        self.init(r: red, g: green, b: blue)
    }

    func isClose(to other: QLabRGB) -> Bool {
        abs(r - other.r) < 0.012 && abs(g - other.g) < 0.012 && abs(b - other.b) < 0.012
    }

    /// Record AppleScript con alpha scelto (4.26: sfondo del testo, `backgroundRgbaColor`).
    func appleScriptRecord(alpha: Double) -> String {
        "{red:\(Self.num(r)), green:\(Self.num(g)), blue:\(Self.num(b)), alpha:\(Self.num(min(max(alpha, 0), 1)))}"
    }

    /// Record AppleScript per `rgbaColor` (valori 0…1).
    var appleScriptRecord: String {
        "{red:\(Self.num(r)), green:\(Self.num(g)), blue:\(Self.num(b)), alpha:1}"
    }

    var rgb255Text: String {
        let r8 = Int((r * 255).rounded())
        let g8 = Int((g * 255).rounded())
        let b8 = Int((b * 255).rounded())
        return "\(r8), \(g8), \(b8)"
    }

    private static func num(_ v: Double) -> String { String(format: "%.3f", v) }
}

// MARK: - Formato schermo e modalità Stage (v4.15)

/// Proporzioni predefinite del «Formato Schermo». Ogni preset ha una dimensione in pixel di riferimento (altezza 1080,
/// tranne il verticale 9:16 che è 1080 × 1920).
enum QLabAspectPreset: String, Codable, CaseIterable, Identifiable {
    case r16x9 = "16:9"
    case r4x3 = "4:3"
    case r21x9 = "21:9"
    case r16x10 = "16:10"
    case r9x16 = "9:16"

    var id: String { rawValue }

    var pixelWidth: Int {
        switch self {
        case .r16x9: return 1920
        case .r4x3: return 1440
        case .r21x9: return 2520
        case .r16x10: return 1728
        case .r9x16: return 1080
        }
    }

    var pixelHeight: Int {
        switch self {
        case .r9x16: return 1920
        default: return 1080
        }
    }

    var title: String { self == .r9x16 ? "9:16 vert." : rawValue }
}

/// Formato dello schermo / Video Stage del Teleprompter: un preset di proporzioni oppure pixel manuali (larghezza ×
/// altezza). Con i pixel manuali valgono sempre quelli. Salvato nel progetto (campo opzionale `screenFormat`).
struct QLabScreenFormat: Codable, Equatable {
    var usesManualPixels: Bool
    var preset: QLabAspectPreset
    var manualWidth: Int
    var manualHeight: Int

    static let minPixels = 64
    static let maxPixels = 16384

    static func clampPixels(_ value: Int) -> Int { min(max(value, minPixels), maxPixels) }

    init(usesManualPixels: Bool = false, preset: QLabAspectPreset = .r16x9, manualWidth: Int = 1920, manualHeight: Int = 1080) {
        self.usesManualPixels = usesManualPixels
        self.preset = preset
        self.manualWidth = Self.clampPixels(manualWidth)
        self.manualHeight = Self.clampPixels(manualHeight)
    }

    private enum CodingKeys: String, CodingKey { case usesManualPixels, preset, manualWidth, manualHeight }

    /// Tollerante: campi mancanti o preset sconosciuto = 16:9 · 1920 × 1080.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let manual = try c.decodeIfPresent(Bool.self, forKey: .usesManualPixels) ?? false
        let presetName = try c.decodeIfPresent(String.self, forKey: .preset) ?? ""
        let presetValue: QLabAspectPreset = QLabAspectPreset(rawValue: presetName) ?? .r16x9
        let w = try c.decodeIfPresent(Int.self, forKey: .manualWidth) ?? 1920
        let h = try c.decodeIfPresent(Int.self, forKey: .manualHeight) ?? 1080
        self.init(usesManualPixels: manual, preset: presetValue, manualWidth: w, manualHeight: h)
    }

    /// Pixel effettivi dello stage.
    var width: Int { usesManualPixels ? manualWidth : preset.pixelWidth }
    var height: Int { usesManualPixels ? manualHeight : preset.pixelHeight }
    var aspect: Double { Double(width) / Double(max(height, 1)) }

    var summary: String {
        let size = "\(width) × \(height) px"
        return usesManualPixels ? size : "\(preset.rawValue) · \(size)"
    }
}

/// Modalità Stage del Teleprompter, analoga a «Fill Stage» di QLab 5 (Fill / Fit).
/// - `fill`: il testo occupa tutta la larghezza utile del frame; a-capo e calcolo dello scorrimento verticale usano la
///   larghezza piena dello schermo scelto.
/// - `fit`: il blocco di testo resta contenuto nel frame con margini, senza forzare la larghezza piena.
enum QLabStageMode: String, Codable, CaseIterable, Identifiable {
    case fill
    case fit

    var id: String { rawValue }

    var title: String { self == .fill ? "Fill" : "Fit" }

    var detail: String {
        switch self {
        case .fill:
            let pct = Int((QLabTeleGeometry.fillWidthFraction * 100).rounded())
            return "Fill: il testo occupa tutta la larghezza utile dello schermo (\(pct)%, margine di sicurezza ai lati); a-capo e scorrimento sono calcolati su tutto il frame."
        case .fit:
            let pct = Int((QLabTeleGeometry.fitWidthFraction * 100).rounded())
            return "Fit: il blocco di testo resta contenuto nel frame con i margini (\(pct)% della larghezza), senza forzare la larghezza piena."
        }
    }
}

// MARK: - Geometria condivisa tra anteprima e script

/// Numeri usati sia dall'anteprima nell'app sia dallo script QLab: così la posizione e la velocità che vedi
/// nell'anteprima sono quelle che calcola lo script. Dalla 4.15 larghezza e altezza dello stage vengono dal
/// «Formato Schermo» e la larghezza utile del testo dalla modalità Fill / Fit.
struct QLabTeleGeometry: Equatable {
    /// Pixel dello stage.
    var width: Double
    var height: Double
    var mode: QLabStageMode

    /// Altezza di una riga = corpo del font × questo fattore.
    static let lineFactor = 1.2
    /// La riga di lettura sta sopra il centro dello schermo di questa frazione dell'altezza (fascia centrale / alta).
    static let readFraction = 0.12
    /// All'inizio il testo parte sotto la riga di lettura di questa frazione dell'altezza (parte bassa dello schermo).
    static let entryFraction = 0.27
    /// Durata massima dello scorrimento di ingresso (dal basso alla riga di lettura).
    static let entryMaxDuration = 4.0
    /// Il Text Cue resta in onda fino a fine dell'ultima regione cantata più questi secondi.
    static let tailAfterEnd = 1.0
    /// Larghezza utile del testo, in frazione della larghezza dello stage: Fill = quasi tutto il frame (margine di
    /// sicurezza del 2% per lato), Fit = blocco contenuto con margini del 10% per lato.
    static let fillWidthFraction = 0.96
    static let fitWidthFraction = 0.80
    /// Durata minima delle Annotazioni Pre-Testo sullo schermo.
    static let minAnnotationDuration = 0.5
    /// Durata massima del riallineamento al blocco successivo quando la velocità di una regione non è 1,0× (v4.16).
    static let catchUpMax = 1.0

    init(width: Double, height: Double, mode: QLabStageMode) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        self.mode = mode
    }

    init(format: QLabScreenFormat, mode: QLabStageMode) {
        self.init(width: Double(format.width), height: Double(format.height), mode: mode)
    }

    var aspect: Double { width / max(height, 1) }

    /// Larghezza massima di una riga di testo (a-capo automatico).
    var wrapWidth: Double {
        width * (mode == .fill ? Self.fillWidthFraction : Self.fitWidthFraction)
    }

    /// Altezza della riga di lettura sopra il centro dello stage.
    var readY: Double { Self.readFraction * height }

    /// Valore di `fixed width` del Text Cue. 4.26: sempre la larghezza utile dell'a-capo (`wrapWidth`), in Fill e in Fit. Prima
    /// Fill usava tutto il frame e Fit la larghezza automatica: con testo a sinistra o a destra QLab lo metteva ai bordi dello
    /// stage, l'anteprima ai margini della larghezza utile. Così blocco, a-capo e allineamento hanno la stessa geometria.
    var qlabFixedWidth: Double { wrapWidth }

    /// Altezza di una riga del testo (4.29: misurata sul font predefinito, non più `corpo × 1,2`).
    func rowHeight(fontSize: Double) -> Double { QLabFonts.lineHeight(family: QLabFonts.defaultFamily, size: fontSize) }

    /// Quante righe sotto la riga di lettura parte il testo.
    func entryRows(fontSize: Double) -> Double {
        Self.entryFraction * height / max(rowHeight(fontSize: fontSize), 1)
    }

    /// Quante righe stanno in tutta l'altezza dello schermo.
    func screenRows(fontSize: Double) -> Int {
        Int((height / max(rowHeight(fontSize: fontSize), 1)).rounded(.down))
    }
}

// MARK: - A capo automatico (v4.15)

/// Spezza le righe del testo in righe «a schermo» che stanno nella larghezza utile dello stage, misurando le parole con
/// il font del Text Cue (Helvetica Neue). Così anteprima e script usano le stesse righe e il calcolo dello scorrimento
/// verticale conta le righe visive, non quelle scritte. Le righe vuote restano vuote.
///
/// 4.20: le larghezze misurate si ricordano per `(corpo del font, stringa)` in una cache in memoria (`NSCache`, thread-safe):
/// a ogni ricalcolo del piano cambia al massimo qualche riga, quindi quasi tutte le misure sono già note e non si crea più un
/// `NSAttributedString` per ogni riga e parola. Il piano si costruisce anche in background (`QLabTeleprompterStore`), perciò
/// la misura vera (che usa AppKit) è serializzata da un lucchetto; le letture dalla cache no.
enum QLabTextWrapper {

    /// Larghezze già misurate. Chiave: corpo del font arrotondato al decimo + separatore + stringa.
    private static let widthCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 20_000
        return cache
    }()
    /// Serializza la misura vera (`NSAttributedString`), che può essere chiesta da thread diversi.
    private static let measureLock = NSLock()

    static func measuringFont(size: Double) -> NSFont {
        measuringFont(family: QLabFonts.defaultFamily, size: size)
    }

    /// Font con cui si misura (4.25: la famiglia scelta per il testo o per gli accordi).
    static func measuringFont(family: String, size: Double) -> NSFont {
        let pt = CGFloat(max(size, 1))
        if family == QLabFonts.defaultFamily {
            return NSFont(name: "HelveticaNeue", size: pt) ?? NSFont.systemFont(ofSize: pt)
        }
        return QLabFonts.nsFont(family: family, size: Double(pt))
    }

    /// Larghezza misurata, senza cache.
    static func width(of text: String, font: NSFont) -> Double {
        if text.isEmpty { return 0 }
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        return Double(attributed.size().width)
    }

    private static func cacheKey(_ text: String, fontSize: Double, family: String) -> NSString {
        let tenths = Int((fontSize * 10).rounded())
        return "\(tenths)\u{1}\(family)\u{1}\(text)" as NSString
    }

    /// Larghezza di `text` con il font del Text Cue al corpo `fontSize`, dalla cache se già misurata.
    static func cachedWidth(of text: String, fontSize: Double, font: NSFont, family: String = QLabFonts.defaultFamily) -> Double {
        if text.isEmpty { return 0 }
        let key = cacheKey(text, fontSize: fontSize, family: family)
        if let known = widthCache.object(forKey: key) { return known.doubleValue }
        measureLock.lock()
        let measured = width(of: text, font: font)
        measureLock.unlock()
        widthCache.setObject(NSNumber(value: measured), forKey: key)
        return measured
    }

    /// Svuota la cache (non serve nell'uso normale: le chiavi comprendono il corpo del font).
    static func clearCache() {
        widthCache.removeAllObjects()
    }

    /// - Returns: le righe a schermo e quante contengono una sola parola più larga della larghezza utile (non
    ///   spezzabile: in QLab verrebbe tagliata o spezzata a metà).
    ///
    /// 4.25: gli spazi **all'inizio** di una riga si conservano (la prima riga a schermo li mantiene; servono a tenere
    /// l'allineamento); si tolgono solo quelli in fondo. Una riga fatta di soli spazi vale come vuota.
    static func wrap(_ lines: [String], maxWidth: Double, fontSize: Double,
                     family: String = QLabFonts.defaultFamily) -> (rows: [String], overflow: Int) {
        let font = measuringFont(family: family, size: fontSize)
        var rows: [String] = []
        var overflow = 0
        for line in lines {
            if line.allSatisfy({ $0.isWhitespace }) {
                rows.append("")
                continue
            }
            let leading = String(line.prefix(while: { $0 == " " }))
            var body = String(line.dropFirst(leading.count))
            while let last = body.last, last.isWhitespace { body.removeLast() }
            let whole = leading + body
            if cachedWidth(of: whole, fontSize: fontSize, font: font, family: family) <= maxWidth {
                rows.append(whole)
                continue
            }
            let words: [String] = body.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
            var current = ""
            var isFirstRow = true
            for word in words {
                let head: String = isFirstRow ? leading : ""
                let candidate: String = current.isEmpty ? head + word : current + " " + word
                if cachedWidth(of: candidate, fontSize: fontSize, font: font, family: family) <= maxWidth {
                    current = candidate
                    continue
                }
                if !current.isEmpty {
                    rows.append(current)
                    current = ""
                    isFirstRow = false
                }
                if cachedWidth(of: word, fontSize: fontSize, font: font, family: family) > maxWidth {
                    overflow += 1
                    rows.append((isFirstRow ? leading : "") + word)
                    isFirstRow = false
                } else {
                    current = word
                }
            }
            if !current.isEmpty { rows.append(current) }
        }
        return (rows, overflow)
    }
}

// MARK: - Testo unico → blocchi

/// Lettura del testo unico della canzone (v4.14).
///
/// Delimitatori dei blocchi: una riga vuota oppure una riga di separatore (`---`, `===`, `***`, `___`, `~~~`, `###`,
/// `///`: tre o più caratteri uguali). Se nel testo c'è almeno un separatore, delimitano i blocchi **solo** i separatori
/// e le righe vuote restano spazi dentro il blocco; altrimenti ogni riga vuota (anche più di una) inizia un nuovo blocco.
///
/// 4.25: ogni riga porta il suo tipo (testo o accordi, da `RichTextFormat.kinds`) e gli spazi all'inizio della riga **non si
/// tolgono** (si tolgono solo quelli in fondo): servono a tenere gli accordi sopra le sillabe giuste.
enum QLabTeleprompterText {

    /// Riga scritta, pulita degli spazi in fondo, con il suo tipo.
    struct Line: Equatable {
        var text: String
        var kind: RichLineKind

        init(_ text: String, _ kind: RichLineKind = .lyrics) {
            self.text = text
            self.kind = kind
        }
    }

    struct Parsed {
        var blocks: [[Line]]
        var usesSeparators: Bool
        /// Almeno una riga di accordi non vuota.
        var hasChords: Bool
    }

    static func isSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count >= 3, let first = t.first else { return false }
        guard "-=*_~#/".contains(first) else { return false }
        return t.allSatisfy { $0 == first }
    }

    /// - Parameter kinds: tipo di ogni paragrafo di `text` (`RichTextFormat.kinds`); i paragrafi che mancano sono testo.
    static func parse(_ text: String, kinds: String = "") -> Parsed {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let codes: [Character] = Array(kinds)
        var lines: [Line] = []
        for (index, raw) in unified.components(separatedBy: "\n").enumerated() {
            let kind: RichLineKind = index < codes.count ? RichLineKind(code: codes[index]) : .lyrics
            let cleaned: String = QLabChordMerge.isBlank(raw) ? "" : QLabChordMerge.cleaned(raw)
            lines.append(Line(cleaned, kind))
        }
        let usesSeparators = lines.contains { isSeparator($0.text) }

        var blocks: [[Line]] = []
        var current: [Line] = []

        func flush() {
            while let first = current.first, first.text.isEmpty { current.removeFirst() }
            while let last = current.last, last.text.isEmpty { current.removeLast() }
            if !current.isEmpty { blocks.append(current) }
            current = []
        }

        for line in lines {
            if isSeparator(line.text) {
                flush()
            } else if line.text.isEmpty {
                if usesSeparators { current.append(Line("", .lyrics)) } else { flush() }
            } else {
                current.append(line)
            }
        }
        flush()
        let hasChords = blocks.contains { block in block.contains { $0.kind == .chords && !$0.text.isEmpty } }
        return Parsed(blocks: blocks, usesSeparators: usesSeparators, hasChords: hasChords)
    }

    /// Righe delle Annotazioni Pre-Testo (v4.15): il testo così com'è, senza righe vuote all'inizio e alla fine.
    /// 4.25: gli spazi all'inizio delle righe si conservano.
    static func annotationLines(_ text: String) -> [String] {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = unified.components(separatedBy: "\n").map {
            QLabChordMerge.isBlank($0) ? "" : QLabChordMerge.cleaned($0)
        }
        while let first = lines.first, first.isEmpty { lines.removeFirst() }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return lines
    }
}

// MARK: - Fase dello schermo

/// Cosa si vede sullo schermo in un istante: nulla (prima dell'inizio), le annotazioni, il testo che scorre, nulla (dopo
/// la fine del Text Cue).
enum QLabTelePhase {
    case waiting
    case annotation
    case text
    case finished
}

// MARK: - Riga a schermo (4.25)

/// Com'è fatta una riga a schermo: tipo (testo / accordi), corpo del font, altezza in unità (1 = una riga di testo) e se è una
/// riga-spaziatore dell'interlinea tra le coppie (vuota, con il solo scopo di dare altezza).
struct QLabRowInfo: Equatable {
    var kind: RichLineKind
    /// Corpo del font della riga, in pt = pixel dello stage.
    var size: Double
    var height: Double
    var isSpacer: Bool

    static func blank(size: Double) -> QLabRowInfo {
        QLabRowInfo(kind: .lyrics, size: size, height: 1, isSpacer: false)
    }
}

// MARK: - Piano di scorrimento

/// Come scorre il testo unico: quale riga sta sulla «riga di lettura» in ogni istante.
///
/// Le righe sono numerate dall'alto (0 = prima) e sono le righe **a schermo** (dopo l'a-capo sulla larghezza dello stage).
/// `row` è la riga che si trova sulla riga di lettura (un numero frazionario durante lo scorrimento). Ogni regione
/// cantata ha un blocco di testo: durante la regione `row` va da `fromRow` (prima riga del suo blocco) a `toRow` (prima
/// riga del blocco successivo), quindi la **velocità è righe-del-blocco / durata-della-regione** e cambia da regione a
/// regione. Nelle regioni strumentali, e fuori da ogni regione, lo scorrimento resta fermo. L'anticipo sposta l'intera
/// animazione indietro di `lead` secondi.
///
/// Dalla 4.25 le righe possono avere altezze diverse (righe di accordi con un corpo proprio, righe-spaziatore per l'interlinea
/// tra le coppie Accordi + Testo): la «riga» di lettura (`row`, `fromRow`, `endRow`…) è una **posizione verticale in unità**, dove
/// 1 unità = l'altezza di una riga di testo (`unitPx`). Con tutte le righe alte 1 unità (nessun accordo, nessuna interlinea) è
/// il numero di riga frazionario di sempre. `rowTops[i]` è la posizione dell'inizio della riga `i`.
///
/// Dalla 4.15 una regione «Annotazioni» (al massimo una) mostra prima le Annotazioni Pre-Testo, centrate sullo schermo;
/// il Text Cue del testo parte subito dopo (`mainStart`).
///
/// Dalla 4.16 ogni regione cantata ha una **velocità** (`speed`, 0,25×…3,0×): lo spostamento base del blocco
/// (`toRow − fromRow`) viene moltiplicato per la velocità, quindi nella regione `row` va da `fromRow` a
/// `endRow = fromRow + speed × (toRow − fromRow)` nella stessa durata. Con 1,0× `endRow == toRow` (come nella 4.15). Se
/// `endRow` non coincide con l'inizio del blocco successivo, subito dopo la fine della regione il testo si riallinea
/// (`catchUp`, al massimo 1 s, dentro lo spazio libero fino alla regione seguente): ogni blocco parte sempre dalla sua riga.
struct QLabTelePlan {

    struct Segment: Identifiable {
        var id: UUID { regionID }
        var regionID: UUID
        var label: String
        /// Inizio e fine della regione (secondi, tempo nominale).
        var start: Double
        var end: Double
        var firstRow: Int
        /// Righe a schermo del blocco.
        var rowCount: Int
        /// Righe di testo scritte (non vuote) del blocco, senza a-capo automatico: servono ai marker di testo.
        var lines: [String]
        var fromRow: Double
        /// Prima riga del blocco successivo (fine del blocco): lo spostamento base è `toRow − fromRow`.
        var toRow: Double
        /// Velocità della regione (v4.16) e riga a cui arriva davvero lo scorrimento: `fromRow + speed × (toRow − fromRow)`.
        var speed: Double
        var endRow: Double
        /// Riallineamento al blocco successivo, solo se `endRow` non coincide con la sua prima riga.
        var catchUp: CatchUp?
        /// Istanti dello scorrimento (già con l'anticipo): `begin = max(0, inizio − anticipo)`.
        var begin: Double
        var finish: Double

        var duration: Double { finish - begin }
        var rowsPerSecond: Double { duration > 0.0001 ? (endRow - fromRow) / duration : 0 }
        /// Righe che scorrono davvero nella regione (con velocità 1,0× = tutte quelle del blocco).
        var travelRows: Double { endRow - fromRow }
    }

    /// Riallineamento al blocco successivo (v4.16): dopo la fine di una regione con velocità ≠ 1,0× il testo va alla
    /// prima riga del blocco seguente, in `finish − begin` secondi (0 = scatto immediato).
    struct CatchUp {
        var begin: Double
        var finish: Double
        var toRow: Double
        var duration: Double { finish - begin }
    }

    struct Entry {
        var begin: Double
        var finish: Double
        var duration: Double { finish - begin }
    }

    /// Annotazioni Pre-Testo sullo schermo da `begin` a `finish` (anticipo già applicato).
    struct Annotation {
        var regionID: UUID
        var rows: [String]
        var start: Double
        var end: Double
        var begin: Double
        var finish: Double
        var duration: Double { finish - begin }
    }

    private struct Key {
        var t: Double
        var row: Double
    }

    /// Modello geometrico condiviso da anteprima e script (4.29).
    var metrics = TeleprompterLayoutMetrics()
    var rows: [String] = []
    /// Una voce per riga di `rows` (4.25): tipo, corpo e altezza in unità.
    var rowInfos: [QLabRowInfo] = []
    /// Posizione verticale (in unità) dell'inizio di ogni riga, più la fine dell'ultima: `rows.count + 1` valori.
    var rowTops: [Double] = [0]
    /// Altezza totale del blocco di testo, in unità.
    var totalUnits: Double = 0
    /// Altezza in pixel dello stage di una unità (una riga di testo): corpo × altezza di riga del font del testo.
    var unitPx: Double = 72
    /// Nel testo ci sono righe di accordi: le righe non vanno a capo da sole e il Text Cue ha larghezza automatica.
    var chordMode = false
    /// Larghezza in pixel della riga più larga (solo con gli accordi): serve a posizionare il blocco allineato a sinistra.
    var maxRowWidth: Double = 0
    /// Larghezza del Text Cue con gli accordi (4.26): riga più larga + 2 % + 16 px, uguale in anteprima e in QLab (`fixed width`
    /// esplicito invece di 0, perché la larghezza automatica di QLab e la misura dell'app possono differire).
    var chordBoxWidth: Double = 0
    var lyricsFamily = QLabFonts.defaultFamily
    var chordsFamily = QLabFonts.defaultFamily
    var chordsSize: Double = 60
    var segments: [Segment] = []
    var entry: Entry?
    var annotation: Annotation?
    /// Riga sulla riga di lettura a t = 0 e quante righe sotto parte il testo se c'è l'ingresso.
    var startRow: Double = 0
    var entryRows: Double = 0
    /// Istante in cui parte il Text Cue del testo (0 se non ci sono annotazioni, altrimenti la fine delle annotazioni).
    var mainStart: Double = 0
    var endTime: Double = 0
    var lead: Double = 0
    var fontSize: Double = 60
    var geometry = QLabTeleGeometry(width: 1920, height: 1080, mode: .fill)

    // Diagnostica per l'interfaccia.
    var blockCount = 0
    var sungRegionCount = 0
    var instrumentalCount = 0
    var surplusBlocks = 0
    var missingBlocks = 0
    var usesSeparators = false
    /// Righe di testo scritte (non vuote), prima dell'a-capo automatico.
    var sourceLineCount = 0
    /// Senza accordi: righe con una parola sola più larga della larghezza utile (non spezzabili). Con gli accordi: righe scritte
    /// più larghe della larghezza utile (non vanno a capo da sole).
    var overflowRows = 0
    var hasAnnotationRegion = false
    var annotationLineCount = 0
    var annotationNote: String?
    var annotationWarn = false

    var isPlayable: Bool { !segments.isEmpty }
    var textRowCount: Int { rows.filter { !$0.isEmpty }.count }

    /// Indice della riga che contiene la posizione verticale `position` (in unità); -1 prima della prima, `rows.count - 1`
    /// oltre l'ultima.
    func rowIndex(atPosition position: Double) -> Int {
        guard !rows.isEmpty, rowTops.count == rows.count + 1 else { return -1 }
        if position < rowTops[0] { return -1 }
        var lo = 0
        var hi = rows.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if rowTops[mid] <= position { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
    /// Quanti riallineamenti servono (regioni con velocità ≠ 1,0× seguite da un'altra regione cantata).
    var catchUpCount: Int { segments.filter { $0.catchUp != nil }.count }

    // MARK: Costruzione

    static func build(regions: [QLabRegion], text: String, annotationText: String, lead rawLead: Double,
                      fontSize: Double, geometry: QLabTeleGeometry,
                      layout: QLabPlanLayout = QLabPlanLayout()) -> QLabTelePlan {
        var plan = QLabTelePlan()
        let lead = min(max(rawLead, 0), 5)
        plan.lead = lead
        plan.fontSize = fontSize
        plan.geometry = geometry
        plan.lyricsFamily = layout.lyricsFamily
        plan.chordsFamily = layout.chordsFamily
        plan.chordsSize = layout.chordsSize

        // Unità di misura verticale: l'altezza di una riga di testo. Le righe di accordi hanno la loro altezza, in unità.
        // 4.29: altezze reali di AppKit (`QLabFonts.lineHeight`), per il corpo esatto di ogni tipo di riga.
        let unitPx = max(QLabFonts.lineHeight(family: layout.lyricsFamily, size: fontSize), 1)
        plan.unitPx = unitPx
        let chordUnits = QLabFonts.lineHeight(family: layout.chordsFamily, size: layout.chordsSize) / unitPx
        let spacing = min(max(layout.spacing, 0), 3)
        let spacerSize = max(spacing * fontSize, 1)
        let spacerUnits = QLabFonts.lineHeight(family: layout.lyricsFamily, size: spacerSize) / unitPx

        let parsed = QLabTeleprompterText.parse(text, kinds: layout.kinds)
        plan.usesSeparators = parsed.usesSeparators
        plan.blockCount = parsed.blocks.count
        plan.chordMode = parsed.hasChords

        let ordered: [QLabRegion] = regions.sorted { $0.start < $1.start }
        let annotationRegions: [QLabRegion] = ordered.filter { $0.annotation }
        let timed: [QLabRegion] = ordered.filter { !$0.annotation }
        let sung: [QLabRegion] = timed.filter { !$0.instrumental }
        plan.sungRegionCount = sung.count
        plan.instrumentalCount = timed.count - sung.count
        plan.hasAnnotationRegion = !annotationRegions.isEmpty

        // I blocchi in più confluiscono nell'ultima regione cantata (nessun testo viene perso).
        var blocks: [[QLabTeleprompterText.Line]] = parsed.blocks
        if !sung.isEmpty, blocks.count > sung.count {
            plan.surplusBlocks = blocks.count - sung.count
            var merged: [QLabTeleprompterText.Line] = []
            for (j, b) in blocks[(sung.count - 1)...].enumerated() {
                if j > 0 { merged.append(QLabTeleprompterText.Line("", .lyrics)) }
                merged.append(contentsOf: b)
            }
            blocks = Array(blocks[..<(sung.count - 1)]) + [merged]
        }
        if sung.count > blocks.count { plan.missingBlocks = sung.count - blocks.count }

        // Righe a schermo. Senza accordi: a capo automatico sulla larghezza utile dello stage (Fill / Fit). Con gli accordi
        // ogni riga scritta resta una riga (un a capo separato romperebbe l'allineamento tra accordi e sillabe) e si conta
        // quante superano la larghezza. Tra una coppia Accordi + Testo e la successiva va una riga-spaziatore.
        let lyricsMeasure = QLabTextWrapper.measuringFont(family: layout.lyricsFamily, size: fontSize)
        let chordsMeasure = QLabTextWrapper.measuringFont(family: layout.chordsFamily, size: layout.chordsSize)
        var rows: [String] = []
        var infos: [QLabRowInfo] = []
        var firstRows: [Int] = []
        var blockRowCounts: [Int] = []
        var visibleCounts: [Int] = []
        var overflow = 0
        var sourceLines = 0
        var widest = 0.0
        for (i, block) in blocks.enumerated() {
            if i > 0 {
                rows.append("")
                infos.append(QLabRowInfo.blank(size: fontSize))
            }
            firstRows.append(rows.count)
            let startIndex = rows.count
            var visible = 0
            for (j, line) in block.enumerated() {
                if line.text.isEmpty {
                    rows.append("")
                    infos.append(QLabRowInfo.blank(size: fontSize))
                    continue
                }
                sourceLines += 1
                let isChord = line.kind == .chords
                if plan.chordMode {
                    let size: Double = isChord ? layout.chordsSize : fontSize
                    let family: String = isChord ? layout.chordsFamily : layout.lyricsFamily
                    let width = QLabTextWrapper.cachedWidth(of: line.text, fontSize: size,
                                                            font: isChord ? chordsMeasure : lyricsMeasure, family: family)
                    if width > geometry.wrapWidth { overflow += 1 }
                    widest = max(widest, width)
                    rows.append(line.text)
                    infos.append(QLabRowInfo(kind: line.kind, size: size, height: isChord ? chordUnits : 1, isSpacer: false))
                    visible += 1
                } else {
                    let result = QLabTextWrapper.wrap([line.text], maxWidth: geometry.wrapWidth, fontSize: fontSize,
                                                      family: layout.lyricsFamily)
                    overflow += result.overflow
                    for row in result.rows {
                        rows.append(row)
                        infos.append(QLabRowInfo.blank(size: fontSize))
                        visible += 1
                    }
                }
                // Interlinea: dopo una riga di testo, o dopo una riga di accordi che non è seguita dal suo testo.
                if spacing > 0.001, j + 1 < block.count {
                    let next = block[j + 1]
                    if !next.text.isEmpty, line.kind == .lyrics || next.kind != .lyrics {
                        rows.append("")
                        infos.append(QLabRowInfo(kind: .lyrics, size: spacerSize, height: spacerUnits, isSpacer: true))
                    }
                }
            }
            blockRowCounts.append(rows.count - startIndex)
            visibleCounts.append(visible)
        }
        plan.sourceLineCount = sourceLines
        plan.maxRowWidth = widest
        plan.chordBoxWidth = plan.chordMode ? (widest * 1.02 + 16).rounded(.up) : 0
        // 4.31: altezze reali. Si impagina l'intero testo come lo impagina un Text Cue (font e corpo di ogni riga, stessa larghezza
        // del box) e si prende l'altezza vera di ogni riga; dove la misura manca restano quelle calcolate dal font.
        let measureWidth: Double = plan.chordMode ? plan.chordBoxWidth : geometry.qlabFixedWidth
        if let measured = QLabTextMeasure.rowHeights(rows: rows, infos: infos, lyricsFamily: layout.lyricsFamily,
                                                     chordsFamily: layout.chordsFamily, width: measureWidth) {
            for i in 0..<min(measured.count, infos.count) where measured[i] > 0.5 {
                infos[i].height = measured[i] / unitPx
            }
        }
        plan.rows = rows
        plan.rowInfos = infos
        var tops: [Double] = []
        tops.reserveCapacity(infos.count + 1)
        var accumulated = 0.0
        for info in infos {
            tops.append(accumulated)
            accumulated += info.height
        }
        tops.append(accumulated)
        plan.rowTops = tops
        plan.totalUnits = accumulated

        let pairCount = min(sung.count, blocks.count)
        var segments: [Segment] = []
        for i in 0..<pairCount {
            let region = sung[i]
            let first = firstRows[i]
            let count = blockRowCounts[i]
            let from = tops[first]
            let to: Double = (i + 1 < blocks.count) ? tops[firstRows[i + 1]] : tops[min(first + count, tops.count - 1)]
            let begin = max(0, region.start - lead)
            let finish = max(begin + 0.2, region.end - lead)
            // Frasi scritte del blocco (solo righe di testo, non gli accordi): servono ai marker di testo.
            let sourceBlockLines: [String] = blocks[i]
                .filter { !$0.text.isEmpty && $0.kind == .lyrics }
                .map { $0.text.trimmingCharacters(in: .whitespaces) }
            // Velocità della regione: lo spostamento base del blocco viene moltiplicato per il suo moltiplicatore.
            let speed = QLabRegion.clampSpeed(region.speed)
            let endRow = from + speed * (to - from)
            segments.append(Segment(regionID: region.id,
                                    label: region.label.isEmpty ? "Regione" : region.label,
                                    start: region.start, end: region.end,
                                    firstRow: first, rowCount: visibleCounts[i], lines: sourceBlockLines,
                                    fromRow: from, toRow: to,
                                    speed: speed, endRow: endRow, catchUp: nil,
                                    begin: begin, finish: finish))
        }
        // Mai due scorrimenti sovrapposti.
        if segments.count > 1 {
            for i in 0..<(segments.count - 1) {
                let nextBegin = segments[i + 1].begin
                if segments[i].finish > nextBegin, nextBegin > segments[i].begin + 0.05 {
                    segments[i].finish = nextBegin
                }
            }
        }
        // Riallineamento: se una regione non finisce esattamente sulla prima riga del blocco successivo (velocità ≠ 1,0×),
        // subito dopo la sua fine il testo va a quella riga, entro lo spazio libero fino alla regione seguente.
        if segments.count > 1 {
            for i in 0..<(segments.count - 1) {
                let current = segments[i]
                let next = segments[i + 1]
                if abs(current.endRow - next.fromRow) > 0.01 {
                    let gap = max(0, next.begin - current.finish)
                    let length = min(gap, QLabTeleGeometry.catchUpMax)
                    segments[i].catchUp = CatchUp(begin: current.finish, finish: current.finish + length, toRow: next.fromRow)
                }
            }
        }
        plan.segments = segments

        // Annotazioni Pre-Testo: righe a schermo, centrate. Compaiono nell'intervallo della regione Annotazioni
        // (anticipo compreso) e il testo parte subito dopo.
        let annotationSource: [String] = QLabTeleprompterText.annotationLines(annotationText)
        plan.annotationLineCount = annotationSource.filter { !$0.isEmpty }.count
        var annotationRows: [String] = []
        if !annotationSource.isEmpty {
            let result = QLabTextWrapper.wrap(annotationSource, maxWidth: geometry.wrapWidth, fontSize: fontSize,
                                              family: layout.lyricsFamily)
            annotationRows = result.rows
            overflow += result.overflow
        }
        plan.overflowRows = overflow
        plan.resolveAnnotation(regions: annotationRegions, rows: annotationRows, lead: lead, fontSize: fontSize)

        if let first = segments.first {
            let below = QLabTeleGeometry.entryFraction * geometry.height / unitPx
            plan.entryRows = below
            let available = first.begin - plan.mainStart
            if available > 0.5 {
                let dur = min(available, QLabTeleGeometry.entryMaxDuration)
                plan.entry = Entry(begin: first.begin - dur, finish: first.begin)
                plan.startRow = first.fromRow - below
            } else {
                plan.startRow = first.fromRow
            }
            let lastEnd = segments.last?.end ?? 0
            let lastFinish = segments.last?.finish ?? 0
            plan.endTime = max(lastEnd + QLabTeleGeometry.tailAfterEnd, lastFinish + 0.5)
        }
        plan.metrics = TeleprompterLayoutMetrics(plan: plan)
        return plan
    }

    /// Costruisce il piano dagli ingressi raccolti in una `QLabPlanKey` (usato dal calcolo in background e da quello sincrono).
    static func build(key: QLabPlanKey) -> QLabTelePlan {
        build(regions: key.regions, text: key.text, annotationText: key.annotation, lead: key.lead,
              fontSize: key.font, geometry: key.geometry, layout: key.layout)
    }

    /// Decide se le annotazioni compaiono e quando; riempie `annotation`, `mainStart` e la nota per l'interfaccia.
    private mutating func resolveAnnotation(regions annotationRegions: [QLabRegion], rows annotationRows: [String],
                                            lead: Double, fontSize: Double) {
        let hasText = !annotationRows.isEmpty
        var note: String?
        var warn = false

        if let region = annotationRegions.first {
            if !hasText {
                note = "regione Annotazioni presente ma senza testo: non verrà mostrato nulla"
            } else if let first = segments.first {
                let begin = max(0, region.start - lead)
                if begin >= first.begin - 0.05 {
                    note = "la regione Annotazioni deve iniziare prima del primo scorrimento del testo (\(QLabTime.format(first.begin))): per ora viene ignorata"
                    warn = true
                } else {
                    let rawFinish = max(begin + QLabTeleGeometry.minAnnotationDuration, region.end - lead)
                    let finish = min(rawFinish, first.begin)
                    annotation = Annotation(regionID: region.id, rows: annotationRows,
                                            start: region.start, end: region.end, begin: begin, finish: finish)
                    mainStart = finish
                    let leadText = lead > 0 ? " (anticipo compreso)" : ""
                    note = "a schermo da \(QLabTime.format(begin)) a \(QLabTime.format(finish))\(leadText) · \(annotationRows.count) righe, poi parte il testo"
                    let capacity = geometry.screenRows(fontSize: fontSize)
                    if annotationRows.count > capacity {
                        note = "⚠︎ \(annotationRows.count) righe a schermo: ne stanno circa \(capacity) con questo font e questo formato"
                        warn = true
                    }
                }
            } else {
                note = "servono una regione cantata e il testo della canzone perché lo script venga generato"
            }
            if annotationRegions.count > 1 {
                let extra = "più regioni Annotazioni: vale solo la prima"
                note = (note.map { $0 + " · " } ?? "") + extra
                warn = true
            }
        } else if hasText {
            note = "testo scritto ma nessuna regione Annotazioni sulla forma d'onda: crea la regione per mostrarlo"
            warn = true
        }
        annotationNote = note
        annotationWarn = warn
    }

    // MARK: Posizione

    /// Cosa si vede all'istante `t` (secondi dall'inizio del brano).
    func phase(at t: Double) -> QLabTelePhase {
        guard isPlayable else { return .waiting }
        if let a = annotation, t >= a.begin - 0.0005, t < a.finish { return .annotation }
        if t < mainStart { return .waiting }
        if t >= endTime { return .finished }
        return .text
    }

    /// Riga sulla riga di lettura all'istante `t` (secondi dall'inizio del brano). Lineare dentro ogni regione.
    func row(at t: Double) -> Double {
        guard let first = segments.first else { return 0 }
        var keys: [Key] = [Key(t: 0, row: startRow)]
        if let e = entry {
            keys.append(Key(t: e.begin, row: startRow))
            keys.append(Key(t: e.finish, row: first.fromRow))
        }
        for s in segments {
            keys.append(Key(t: s.begin, row: s.fromRow))
            keys.append(Key(t: s.finish, row: s.endRow))
            if let cu = s.catchUp { keys.append(Key(t: cu.finish, row: cu.toRow)) }
        }
        if t <= keys[0].t { return keys[0].row }
        for i in 1..<keys.count {
            let a = keys[i - 1]
            let b = keys[i]
            if t < b.t {
                let span = b.t - a.t
                if span > 0.0001 { return a.row + (b.row - a.row) * (t - a.t) / span }
                return b.row
            }
        }
        return keys[keys.count - 1].row
    }

    /// Regione cantata attiva all'istante `t` (tempo nominale, senza anticipo).
    func segment(at t: Double) -> Segment? {
        segments.first { t >= $0.start - 0.0005 && t < $0.end }
    }

    /// Velocità di scorrimento all'istante `t`, in righe al secondo (0 = testo fermo).
    func speed(at t: Double) -> Double {
        guard let first = segments.first else { return 0 }
        if let e = entry, t >= e.begin, t < e.finish, e.duration > 0.0001 {
            return (first.fromRow - startRow) / e.duration
        }
        for s in segments {
            if t >= s.begin && t < s.finish { return s.rowsPerSecond }
            if let cu = s.catchUp, cu.duration > 0.0001, t >= cu.begin, t < cu.finish {
                return (cu.toRow - s.endRow) / cu.duration
            }
        }
        return 0
    }
}

// MARK: - Ingressi del piano

/// Ingressi del piano. L'a-capo misura il testo con il font reale, quindi il piano si ricalcola solo se cambia uno di
/// questi valori. Dalla 4.20 lo store del Teleprompter (`QLabTeleprompterStore`) lo costruisce in background e ricorda la
/// chiave del piano pubblicato: se gli ingressi non sono cambiati non fa nulla.
struct QLabPlanKey: Equatable {
    var regions: [QLabRegion]
    var text: String
    var annotation: String
    var lead: Double
    var font: Double
    var geometry: QLabTeleGeometry
    /// Tipo di ogni riga, font, corpo degli accordi e interlinea (4.25).
    var layout: QLabPlanLayout
}

// MARK: - Modello: accesso al Teleprompter (4.20)

/// Dalla 4.20 lo stato del Teleprompter sta in `QLabTeleprompterStore` (`model.teleprompter`). Queste proprietà inoltrano allo
/// store con i nomi di sempre, così cronologia (`QLabHistory`), progetto (`projectData`, `load`) e script continuano a leggerle
/// e scriverle come prima. **Non sono osservabili**: le viste che devono ridisegnarsi osservano lo store.
extension QLabSyncModel {

    var teleprompterStage: String {
        get { teleprompter.stage }
        set { teleprompter.stage = newValue }
    }

    var teleprompterFontSize: Double {
        get { teleprompter.fontSize }
        set { teleprompter.fontSize = newValue }
    }

    var teleprompterLead: Double {
        get { teleprompter.lead }
        set { teleprompter.lead = newValue }
    }

    var teleprompterText: String {
        get { teleprompter.text }
        set { teleprompter.text = newValue }
    }

    var teleprompterColor: QLabRGB {
        get { teleprompter.color }
        set { teleprompter.color = newValue }
    }

    /// Sfondo del testo (4.26).
    var teleprompterBackground: QLabTextBackground {
        get { teleprompter.textBackground }
        set { teleprompter.textBackground = newValue }
    }

    /// Testo + Accordi (4.25): caselle sorgente e stili. Il testo mostrato (`teleprompterText`) è il risultato.
    var teleprompterLyrics: String {
        get { teleprompter.lyricsText }
        set { teleprompter.lyricsText = newValue }
    }

    var teleprompterChords: String {
        get { teleprompter.chordsText }
        set { teleprompter.chordsText = newValue }
    }

    var teleprompterScreen: QLabScreenFormat {
        get { teleprompter.screen }
        set { teleprompter.screen = newValue }
    }

    var teleprompterStageMode: QLabStageMode {
        get { teleprompter.stageMode }
        set { teleprompter.stageMode = newValue }
    }

    var teleprompterAnnotations: String {
        get { teleprompter.annotations }
        set { teleprompter.annotations = newValue }
    }

    /// Geometria dello stage corrente (formato schermo + Fill / Fit).
    var teleprompterGeometry: QLabTeleGeometry { teleprompter.geometry }

    /// Corpo del font effettivo (12…300, intero).
    var teleprompterEffectiveFont: Double { teleprompter.effectiveFont }

    /// Piano di scorrimento corrente: l'ultimo calcolato in background (non lo costruisce mai, quindi si può leggere dal
    /// disegno dell'interfaccia). Per lo script e il salvataggio si chiama prima `teleprompter.ensurePlanUpToDate()`.
    var teleprompterPlan: QLabTelePlan { teleprompter.plan }

    /// Righe di testo scritte (non vuote) del blocco assegnato a una regione, senza a-capo automatico (per collegare i
    /// marker di testo alle frasi).
    func teleprompterBlockLines(for region: QLabRegion) -> [String] {
        guard let seg = teleprompter.plan.segments.first(where: { $0.regionID == region.id }) else { return [] }
        return seg.lines
    }
}
