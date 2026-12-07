import Foundation

// MARK: - Curva di velocità a punti (4.18)

/// Un punto della curva di velocità: a questo valore DMX l'effetto automatico gira alla percentuale indicata del massimo.
/// Usato dal Color Scroll della ruota colori (4.17) e dall'Alternanza Gobo automatica (4.18).
struct ScrollCurvePoint: Codable, Hashable, Identifiable {
    var id = UUID()
    var dmx: Int
    /// Velocità in percentuale della frequenza massima (0…100).
    var percent: Double

    init(id: UUID = UUID(), dmx: Int, percent: Double) {
        self.id = id
        self.dmx = dmx
        self.percent = percent
    }

    private enum CodingKeys: String, CodingKey { case id, dmx, percent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        dmx = try c.decodeIfPresent(Int.self, forKey: .dmx) ?? 0
        percent = try c.decodeIfPresent(Double.self, forKey: .percent) ?? 100
    }
}

/// Nome usato dalla 4.17 per lo stesso tipo.
typealias ColorScrollPoint = ScrollCurvePoint

/// Effetto automatico a zona DMX con velocità data da una curva a punti: una zona (`from`…`to`), una frequenza massima in Hz
/// (cambi al secondo, al 100 %) e una curva DMX → % con interpolazione lineare oppure morbida (curva a S).
///
/// Lo adottano `ColorScrollConfig` (cambio colori della ruota) e `GoboScrollConfig` (alternanza dei gobo): la matematica della
/// curva, la pulizia dei valori e i testi per l'IA sono comuni; ogni tipo aggiunge solo i propri valori di partenza.
protocol ScrollCurve: Codable, Hashable {
    /// L'effetto è attivo. Disattivato, la configurazione (curva compresa) resta salvata.
    var enabled: Bool { get set }
    /// Valore DMX iniziale e finale della zona (inclusi).
    var from: Int { get set }
    var to: Int { get set }
    /// Cambi al secondo (Hz) alla velocità 100 %.
    var maxHz: Double { get set }
    /// Interpolazione morbida (curva a S) invece che lineare tra un punto e il successivo.
    var smooth: Bool { get set }
    /// Punti della curva, ordinati per valore DMX.
    var points: [ScrollCurvePoint] { get set }

    init()
    static var defaultFrom: Int { get }
    static var defaultTo: Int { get }
    static var defaultMaxHz: Double { get }
}

extension ScrollCurve {
    static var maxHzRange: ClosedRange<Double> { 0.1...30 }

    /// Curva di partenza: veloce all'inizio, lentissima a metà, veloce alla fine (100 % → 5 % → 100 %).
    /// Con la zona 140–255 i punti sono 140 / 198 / 255, con la zona 160–255 sono 160 / 208 / 255.
    static func defaultPoints(from: Int, to: Int) -> [ScrollCurvePoint] {
        let mid = from + Int((Double(to - from) * 0.5).rounded())
        return [
            ScrollCurvePoint(dmx: from, percent: 100),
            ScrollCurvePoint(dmx: mid, percent: 5),
            ScrollCurvePoint(dmx: to, percent: 100)
        ]
    }

    /// Riporta tutto in intervalli sensati: zona 0…255, frequenza, punti dentro la zona e in ordine.
    mutating func sanitize() {
        from = min(max(from, 0), 255)
        to = min(max(to, from), 255)
        if !maxHz.isFinite { maxHz = Self.defaultMaxHz }
        maxHz = min(max(maxHz, Self.maxHzRange.lowerBound), Self.maxHzRange.upperBound)
        for i in points.indices {
            points[i].dmx = min(max(points[i].dmx, from), to)
            if !points[i].percent.isFinite { points[i].percent = 100 }
            points[i].percent = min(max(points[i].percent, 0), 100)
        }
        if points.isEmpty { points = Self.defaultPoints(from: from, to: to) }
        points.sort { $0.dmx < $1.dmx }
    }

    /// Il valore DMX cade nella zona (e l'effetto è attivo).
    func contains(_ dmx: Int) -> Bool {
        enabled && dmx >= from && dmx <= to
    }

    /// Velocità (0…100 %) al valore DMX `dmx`: fuori dai punti vale quella del punto più vicino, in mezzo si interpola.
    func percent(at dmx: Double) -> Double {
        let pts = points.sorted { $0.dmx < $1.dmx }
        guard let first = pts.first, let last = pts.last else { return 100 }
        if dmx <= Double(first.dmx) { return first.percent }
        if dmx >= Double(last.dmx) { return last.percent }
        for i in 1..<pts.count {
            let a = pts[i - 1]
            let b = pts[i]
            if dmx <= Double(b.dmx) {
                let span = Double(b.dmx - a.dmx)
                guard span > 0 else { return b.percent }
                var t = (dmx - Double(a.dmx)) / span
                if smooth { t = t * t * (3 - 2 * t) }
                return a.percent + (b.percent - a.percent) * t
            }
        }
        return last.percent
    }

    /// Cambi al secondo al valore DMX `dmx`.
    func changesPerSecond(at dmx: Int) -> Double {
        maxHz * percent(at: Double(dmx)) / 100
    }

    /// Un punto in più a metà del tratto più largo, sulla curva attuale (così la forma non cambia).
    mutating func addPointInWidestGap() {
        sanitize()
        var bestIndex = 0
        var bestSpan = -1
        if points.count > 1 {
            for i in 1..<points.count {
                let span = points[i].dmx - points[i - 1].dmx
                if span > bestSpan { bestSpan = span; bestIndex = i }
            }
        }
        let dmx: Int
        if points.count > 1 && bestSpan > 1 {
            dmx = points[bestIndex - 1].dmx + bestSpan / 2
        } else if let last = points.last, last.dmx < to {
            dmx = min(last.dmx + max((to - last.dmx) / 2, 1), to)
        } else {
            dmx = (from + to) / 2
        }
        points.append(ScrollCurvePoint(dmx: dmx, percent: (percent(at: Double(dmx)) * 10).rounded() / 10))
        points.sort { $0.dmx < $1.dmx }
    }

    // MARK: Testo

    /// Curva in una riga: `DMX 140 = 100 % → DMX 198 = 5 % → DMX 255 = 100 %`.
    var curveText: String {
        points.sorted { $0.dmx < $1.dmx }
            .map { "DMX \($0.dmx) = \(Self.percentText($0.percent)) %" }
            .joined(separator: " → ")
    }

    /// Valori DMX da elencare nella tabella per l'IA: i punti della curva più otto valori equidistanti nella zona.
    func sampleValues() -> [Int] {
        var set = Set<Int>(points.map { $0.dmx })
        set.insert(from)
        set.insert(to)
        for k in 0...8 {
            set.insert(from + Int((Double(to - from) * Double(k) / 8).rounded()))
        }
        return set.filter { $0 >= from && $0 <= to }.sorted()
    }

    static func percentText(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }
}

// MARK: - Zone DMX (4.21)

extension ClosedRange where Bound == Int {
    /// Parte più larga di questo intervallo non coperta da nessuna delle `zones` (a parità, la prima da sinistra).
    /// Nil se le zone coprono tutto l'intervallo. Serve a scegliere un valore DMX che selezioni uno slot fuori dagli effetti
    /// automatici (Color Scroll orario / antiorario, alternanza gobo, oscillazione con gobo associati).
    func widestPart(excluding zones: [ClosedRange<Int>]) -> ClosedRange<Int>? {
        var parts: [ClosedRange<Int>] = []
        var cursor = lowerBound
        for zone in zones.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if zone.upperBound < cursor { continue }
            if zone.lowerBound > upperBound { break }
            if zone.lowerBound > cursor { parts.append(cursor...(zone.lowerBound - 1)) }
            cursor = Swift.max(cursor, zone.upperBound + 1)
            if cursor > upperBound { break }
        }
        if cursor <= upperBound { parts.append(cursor...upperBound) }
        var best: ClosedRange<Int>?
        for part in parts where best == nil || part.count > best!.count { best = part }
        return best
    }
}
