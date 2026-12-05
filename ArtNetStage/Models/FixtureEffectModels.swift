import Foundation

// MARK: - Intervalli DMX del canale Intensità / Dimmer (4.18)

/// Intervalli DMX configurabili del canale Dimmer: uno «Spenta» (blackout, fascio a 0 %) e uno in cui la luminosità «Aumenta»
/// linearmente dallo 0 % al 100 %. Sopra la fine dell'intervallo che aumenta il fascio resta al 100 %; i valori che non cadono
/// in nessun intervallo sotto di esso (fra «Spenta» e «Aumenta») valgono 0 %.
///
/// Nei profili senza questi intervalli (`FixtureProfile.dimmerRanges == nil`, file ≤ 4.17) il canale funziona come sempre:
/// 0–255 lineare da 0 % a 100 %.
struct DimmerRanges: Codable, Hashable {
    /// Intensità spenta (blackout): valori inclusivi.
    var offFrom = 0
    var offTo = 7
    /// Intensità che aumenta da 0 % (inizio) a 100 % (fine): valori inclusivi.
    var rampFrom = 8
    var rampTo = 134

    init() {}

    private enum CodingKeys: String, CodingKey { case offFrom, offTo, rampFrom, rampTo }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offFrom = try c.decodeIfPresent(Int.self, forKey: .offFrom) ?? 0
        offTo = try c.decodeIfPresent(Int.self, forKey: .offTo) ?? 7
        rampFrom = try c.decodeIfPresent(Int.self, forKey: .rampFrom) ?? 8
        rampTo = try c.decodeIfPresent(Int.self, forKey: .rampTo) ?? 134
        sanitize()
    }

    /// Riporta i valori in 0…255 con «Da» ≤ «A» per entrambi gli intervalli.
    mutating func sanitize() {
        func clamp(_ v: Int) -> Int { min(max(v, 0), 255) }
        offFrom = clamp(offFrom)
        offTo = max(clamp(offTo), offFrom)
        rampFrom = clamp(rampFrom)
        rampTo = max(clamp(rampTo), rampFrom)
    }

    /// Luminosità 0…1 al valore DMX `value`.
    func level(for value: Int) -> Float {
        if value >= offFrom && value <= offTo { return 0 }                 // Spenta ha la precedenza
        if value > rampTo { return 1 }
        if value < rampFrom { return 0 }
        guard rampTo > rampFrom else { return 1 }
        return Float(value - rampFrom) / Float(rampTo - rampFrom)
    }

    /// Valore DMX più vicino alla luminosità `fraction` (0…1) nell'intervallo che aumenta.
    func value(forLevel fraction: Double) -> Int {
        let f = min(max(fraction, 0), 1)
        if f <= 0 { return offFrom }
        return rampFrom + Int((Double(rampTo - rampFrom) * f).rounded())
    }

    /// Gli intervalli si sovrappongono: dove succede vale «Spenta».
    var overlaps: Bool { max(offFrom, rampFrom) <= min(offTo, rampTo) }
}

extension FixtureProfile {
    /// Luminosità 0…1 del fascio al valore `value` del canale Dimmer (lineare 0–255 se non ci sono intervalli personalizzati).
    func dimmerLevel(for value: Int) -> Float {
        if let ranges = dimmerRanges { return ranges.level(for: value) }
        return Float(min(max(value, 0), 255)) / 255
    }

    /// Valore DMX del canale Dimmer a piena luminosità.
    var dimmerFullValue: Int { dimmerRanges?.rampTo ?? 255 }

    /// Valore DMX del canale Dimmer a fascio spento.
    var dimmerOffValue: Int { dimmerRanges?.offFrom ?? 0 }
}

// MARK: - Oscillazione del gobo (Gobo Shake, 4.18)

/// Andamento della frequenza di oscillazione lungo l'intervallo DMX.
enum GoboShakeDirection: String, Codable, CaseIterable, Identifiable {
    case slowToFast = "Da piano a veloce"
    case fastToSlow = "Da veloce a piano"

    var id: String { rawValue }

    /// Testo breve per i menu compatti.
    var shortName: String {
        switch self {
        case .slowToFast: return "Piano → veloce"
        case .fastToSlow: return "Veloce → piano"
        }
    }
}

/// Intervallo DMX del canale Gobo in cui il disco del gobo oscilla (Gobo Shake): l'immagine proiettata ruota avanti e indietro
/// attorno all'asse del fascio, a una frequenza che va da `minHz` a `maxHz` lungo l'intervallo (in un senso o nell'altro).
/// L'oscillazione è solo ottica: la testa mobile non si muove. L'immagine è quella dello slot gobo che contiene lo stesso valore DMX.
struct GoboShakeRange: Codable, Hashable, Identifiable {
    var id = UUID()
    var from: Int
    var to: Int
    var direction: GoboShakeDirection = .slowToFast
    /// Frequenza (Hz) all'estremo «piano» e all'estremo «veloce» dell'intervallo.
    var minHz: Double = 0.5
    var maxHz: Double = 6

    static let hzRange: ClosedRange<Double> = 0.05...30

    init(id: UUID = UUID(), from: Int, to: Int, direction: GoboShakeDirection = .slowToFast, minHz: Double = 0.5, maxHz: Double = 6) {
        self.id = id
        self.from = from
        self.to = to
        self.direction = direction
        self.minHz = minHz
        self.maxHz = maxHz
        sanitize()
    }

    private enum CodingKeys: String, CodingKey { case id, from, to, direction, minHz, maxHz }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        from = try c.decodeIfPresent(Int.self, forKey: .from) ?? 0
        to = try c.decodeIfPresent(Int.self, forKey: .to) ?? 0
        direction = try c.decodeIfPresent(GoboShakeDirection.self, forKey: .direction) ?? .slowToFast
        minHz = try c.decodeIfPresent(Double.self, forKey: .minHz) ?? 0.5
        maxHz = try c.decodeIfPresent(Double.self, forKey: .maxHz) ?? 6
        sanitize()
    }

    mutating func sanitize() {
        from = min(max(from, 0), 255)
        to = min(max(to, from), 255)
        if !minHz.isFinite { minHz = 0.5 }
        if !maxHz.isFinite { maxHz = 6 }
        minHz = min(max(minHz, Self.hzRange.lowerBound), Self.hzRange.upperBound)
        maxHz = min(max(maxHz, minHz), Self.hzRange.upperBound)
    }

    func contains(_ dmx: Int) -> Bool { dmx >= from && dmx <= to }

    /// Frequenza di oscillazione (Hz) al valore DMX `dmx`.
    func hz(at dmx: Int) -> Double {
        let t = to > from ? min(max(Double(dmx - from) / Double(to - from), 0), 1) : 0
        switch direction {
        case .slowToFast: return minHz + (maxHz - minHz) * t
        case .fastToSlow: return maxHz - (maxHz - minHz) * t
        }
    }

    /// Descrizione per l'IA e per i suggerimenti: «DMX 100–139: da piano a veloce, 0.5 → 6 Hz».
    var summary: String {
        let a = String(format: "%g", minHz)
        let b = String(format: "%g", maxHz)
        let trend = direction == .slowToFast ? "da piano a veloce, \(a) → \(b) Hz" : "da veloce a piano, \(b) → \(a) Hz"
        return "\(from)–\(to): \(trend)"
    }
}

// MARK: - Alternanza gobo automatica (Gobo Scroll, 4.18)

/// Alternanza gobo automatica: nella zona DMX il canale Gobo non seleziona più uno slot ma fa alternare da solo tutti i gobo
/// configurati (nell'ordine dei valori DMX crescenti, poi si ricomincia), a una velocità data da una curva a punti DMX → %
/// (vedi `ScrollCurve`). Un cambio = un passo di gobo. Gli slot interamente dentro la zona non fanno parte del ciclo.
struct GoboScrollConfig: ScrollCurve {
    static let defaultFrom = 160
    static let defaultTo = 255
    static let defaultMaxHz = 4.0

    var enabled = false
    var from = GoboScrollConfig.defaultFrom
    var to = GoboScrollConfig.defaultTo
    var maxHz = GoboScrollConfig.defaultMaxHz
    var smooth = true
    var points: [ScrollCurvePoint] = GoboScrollConfig.defaultPoints(from: GoboScrollConfig.defaultFrom, to: GoboScrollConfig.defaultTo)

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, from, to, maxHz, smooth, points }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        from = try c.decodeIfPresent(Int.self, forKey: .from) ?? Self.defaultFrom
        to = try c.decodeIfPresent(Int.self, forKey: .to) ?? Self.defaultTo
        maxHz = try c.decodeIfPresent(Double.self, forKey: .maxHz) ?? Self.defaultMaxHz
        smooth = try c.decodeIfPresent(Bool.self, forKey: .smooth) ?? true
        points = try c.decodeIfPresent([ScrollCurvePoint].self, forKey: .points) ?? []
        sanitize()
    }
}

extension FixtureProfile {
    /// Alternanza gobo, se la fixture ha il canale Gobo e l'ha attivata.
    var activeGoboScroll: GoboScrollConfig? {
        guard hasChannel(.gobo), let scroll = goboScroll, scroll.enabled else { return nil }
        return scroll
    }

    /// Slot gobo che fanno parte del ciclo dell'alternanza, per valore DMX crescente: tutti tranne quelli interamente dentro la
    /// zona dell'alternanza (se così non ne resta nessuno, tutti).
    func goboScrollCycle(_ scroll: GoboScrollConfig) -> [GoboSlot] {
        let sorted = gobos.sorted { $0.from < $1.from }
        let outside = sorted.filter { !($0.from >= scroll.from && $0.to <= scroll.to) }
        return outside.isEmpty ? sorted : outside
    }

    /// Parte più larga dell'intervallo DMX dello slot gobo non coperta dall'alternanza automatica.
    func freeRange(of slot: GoboSlot, excluding scroll: GoboScrollConfig?) -> ClosedRange<Int>? {
        guard slot.from <= slot.to else { return nil }
        guard let scroll, scroll.enabled else { return slot.from...slot.to }
        var parts: [ClosedRange<Int>] = []
        if slot.from < scroll.from { parts.append(slot.from...min(slot.to, scroll.from - 1)) }
        if slot.to > scroll.to { parts.append(max(slot.from, scroll.to + 1)...slot.to) }
        return parts.max { $0.count < $1.count }
    }

    /// Intervallo di oscillazione che contiene il valore DMX del canale Gobo (il primo, se si sovrappongono).
    func goboShake(at value: Int) -> GoboShakeRange? {
        goboShakes.first { $0.contains(value) }
    }
}
