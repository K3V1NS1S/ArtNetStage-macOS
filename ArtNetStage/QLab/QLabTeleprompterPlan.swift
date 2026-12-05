import SwiftUI
import AppKit

// MARK: - Colore del testo attivo (v4.14)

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

// MARK: - Geometria condivisa tra anteprima e script

/// Numeri usati sia dall'anteprima nell'app sia dallo script QLab: così la posizione e la velocità che vedi
/// nell'anteprima sono quelle che calcola lo script (a parità di Video Stage da 1080 pixel di altezza).
enum QLabTeleGeometry {
    /// Altezza in pixel del Video Stage (nello script è modificabile).
    static let stageHeight = 1080.0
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

    static func rowHeight(fontSize: Double) -> Double { fontSize * lineFactor }

    /// Quante righe sotto la riga di lettura parte il testo.
    static func entryRows(fontSize: Double) -> Double {
        entryFraction * stageHeight / max(rowHeight(fontSize: fontSize), 1)
    }
}

// MARK: - Testo unico → blocchi

/// Lettura del testo unico della canzone (v4.14).
///
/// Delimitatori dei blocchi: una riga vuota oppure una riga di separatore (`---`, `===`, `***`, `___`, `~~~`, `###`,
/// `///`: tre o più caratteri uguali). Se nel testo c'è almeno un separatore, delimitano i blocchi **solo** i separatori
/// e le righe vuote restano spazi dentro il blocco; altrimenti ogni riga vuota (anche più di una) inizia un nuovo blocco.
enum QLabTeleprompterText {

    struct Parsed {
        var blocks: [[String]]
        var usesSeparators: Bool
    }

    static func isSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count >= 3, let first = t.first else { return false }
        guard "-=*_~#/".contains(first) else { return false }
        return t.allSatisfy { $0 == first }
    }

    static func parse(_ text: String) -> Parsed {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines: [String] = unified.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let usesSeparators = lines.contains { isSeparator($0) }

        var blocks: [[String]] = []
        var current: [String] = []

        func flush() {
            while let first = current.first, first.isEmpty { current.removeFirst() }
            while let last = current.last, last.isEmpty { current.removeLast() }
            if !current.isEmpty { blocks.append(current) }
            current = []
        }

        for line in lines {
            if isSeparator(line) {
                flush()
            } else if line.isEmpty {
                if usesSeparators { current.append("") } else { flush() }
            } else {
                current.append(line)
            }
        }
        flush()
        return Parsed(blocks: blocks, usesSeparators: usesSeparators)
    }
}

// MARK: - Piano di scorrimento

/// Come scorre il testo unico: quale riga sta sulla «riga di lettura» in ogni istante.
///
/// Le righe sono numerate dall'alto (0 = prima). `row` è la riga che si trova sulla riga di lettura (un numero
/// frazionario durante lo scorrimento). Ogni regione cantata ha un blocco di testo: durante la regione `row` va da
/// `fromRow` (prima riga del suo blocco) a `toRow` (prima riga del blocco successivo), quindi la **velocità è
/// righe-del-blocco / durata-della-regione** e cambia da regione a regione. Nelle regioni strumentali, e fuori da ogni
/// regione, lo scorrimento resta fermo. L'anticipo sposta l'intera animazione indietro di `lead` secondi.
struct QLabTelePlan {

    struct Segment: Identifiable {
        var id: UUID { regionID }
        var regionID: UUID
        var label: String
        /// Inizio e fine della regione (secondi, tempo nominale).
        var start: Double
        var end: Double
        var firstRow: Int
        var rowCount: Int
        var fromRow: Double
        var toRow: Double
        /// Istanti dello scorrimento (già con l'anticipo): `begin = max(0, inizio − anticipo)`.
        var begin: Double
        var finish: Double

        var duration: Double { finish - begin }
        var rowsPerSecond: Double { duration > 0.0001 ? (toRow - fromRow) / duration : 0 }
    }

    struct Entry {
        var begin: Double
        var finish: Double
        var duration: Double { finish - begin }
    }

    private struct Key {
        var t: Double
        var row: Double
    }

    var rows: [String] = []
    var segments: [Segment] = []
    var entry: Entry?
    /// Riga sulla riga di lettura a t = 0 e quante righe sotto parte il testo se c'è l'ingresso.
    var startRow: Double = 0
    var entryRows: Double = 0
    var endTime: Double = 0
    var lead: Double = 0

    // Diagnostica per l'interfaccia.
    var blockCount = 0
    var sungRegionCount = 0
    var instrumentalCount = 0
    var surplusBlocks = 0
    var missingBlocks = 0
    var usesSeparators = false

    var isPlayable: Bool { !segments.isEmpty }
    var textRowCount: Int { rows.filter { !$0.isEmpty }.count }

    // MARK: Costruzione

    static func build(regions: [QLabRegion], text: String, lead rawLead: Double, fontSize: Double) -> QLabTelePlan {
        var plan = QLabTelePlan()
        let lead = min(max(rawLead, 0), 5)
        plan.lead = lead

        let parsed = QLabTeleprompterText.parse(text)
        plan.usesSeparators = parsed.usesSeparators
        plan.blockCount = parsed.blocks.count

        let ordered: [QLabRegion] = regions.sorted { $0.start < $1.start }
        let sung: [QLabRegion] = ordered.filter { !$0.instrumental }
        plan.sungRegionCount = sung.count
        plan.instrumentalCount = ordered.count - sung.count

        // I blocchi in più confluiscono nell'ultima regione cantata (nessun testo viene perso).
        var blocks: [[String]] = parsed.blocks
        if !sung.isEmpty, blocks.count > sung.count {
            plan.surplusBlocks = blocks.count - sung.count
            var merged: [String] = []
            for (j, b) in blocks[(sung.count - 1)...].enumerated() {
                if j > 0 { merged.append("") }
                merged.append(contentsOf: b)
            }
            blocks = Array(blocks[..<(sung.count - 1)]) + [merged]
        }
        if sung.count > blocks.count { plan.missingBlocks = sung.count - blocks.count }

        // Testo continuo: blocchi uno dopo l'altro, una riga vuota tra l'uno e l'altro.
        var rows: [String] = []
        var firstRows: [Int] = []
        for (i, b) in blocks.enumerated() {
            if i > 0 { rows.append("") }
            firstRows.append(rows.count)
            rows.append(contentsOf: b)
        }
        plan.rows = rows

        let pairCount = min(sung.count, blocks.count)
        var segments: [Segment] = []
        for i in 0..<pairCount {
            let region = sung[i]
            let first = firstRows[i]
            let count = blocks[i].count
            let to: Double = (i + 1 < blocks.count) ? Double(firstRows[i + 1]) : Double(first + count)
            let begin = max(0, region.start - lead)
            let finish = max(begin + 0.2, region.end - lead)
            segments.append(Segment(regionID: region.id,
                                    label: region.label.isEmpty ? "Regione" : region.label,
                                    start: region.start, end: region.end,
                                    firstRow: first, rowCount: count,
                                    fromRow: Double(first), toRow: to,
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
        plan.segments = segments

        if let first = segments.first {
            let below = QLabTeleGeometry.entryRows(fontSize: fontSize)
            plan.entryRows = below
            if first.begin > 0.5 {
                let dur = min(first.begin, QLabTeleGeometry.entryMaxDuration)
                plan.entry = Entry(begin: first.begin - dur, finish: first.begin)
                plan.startRow = first.fromRow - below
            } else {
                plan.startRow = first.fromRow
            }
            let lastEnd = segments.last?.end ?? 0
            let lastFinish = segments.last?.finish ?? 0
            plan.endTime = max(lastEnd + QLabTeleGeometry.tailAfterEnd, lastFinish + 0.5)
        }
        return plan
    }

    // MARK: Posizione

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
            keys.append(Key(t: s.finish, row: s.toRow))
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
        for s in segments where t >= s.begin && t < s.finish {
            return s.rowsPerSecond
        }
        return 0
    }
}

// MARK: - Modello: testo unico, colore, piano

extension QLabSyncModel {

    /// Piano di scorrimento corrente (testo unico, regioni cantate, anticipo, corpo del font).
    var teleprompterPlan: QLabTelePlan {
        let font = min(max(teleprompterFontSize, 12), 300).rounded()
        return QLabTelePlan.build(regions: regions, text: teleprompterText, lead: teleprompterLead, fontSize: font)
    }

    /// Righe non vuote del blocco di testo assegnato a una regione (per collegare i marker di testo alle frasi).
    func teleprompterBlockLines(for region: QLabRegion) -> [String] {
        let plan = teleprompterPlan
        guard let seg = plan.segments.first(where: { $0.regionID == region.id }) else { return [] }
        let end = min(seg.firstRow + seg.rowCount, plan.rows.count)
        guard seg.firstRow < end else { return [] }
        return plan.rows[seg.firstRow ..< end].filter { !$0.isEmpty }
    }

    /// Imposta il colore del testo attivo solo se cambia davvero (il ColorPicker emette molti valori quasi uguali).
    func setTeleprompterColor(_ value: QLabRGB) {
        if !teleprompterColor.isClose(to: value) { teleprompterColor = value }
    }

    func setTeleprompterText(_ text: String) {
        if teleprompterText != text { teleprompterText = text }
    }
}
