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

/// Tipo di curva con cui la frequenza di oscillazione cambia lungo l'intervallo DMX (4.21).
///
/// `shape(t)` dà la frazione (0…1) del passaggio tra le due frequenze raggiunta alla posizione `t` (0 = inizio dell'intervallo
/// DMX, 1 = fine). Con «da piano a veloce» la frequenza sale da `minHz` a `maxHz` seguendo la curva, con «da veloce a piano»
/// scende da `maxHz` a `minHz` con la stessa forma. Lineare = comportamento di tutte le versioni precedenti.
enum GoboShakeCurve: String, Codable, CaseIterable, Identifiable {
    /// Aumento uniforme.
    case linear
    /// Esponenziale / progressiva: parte molto dolce e accelera rapidamente verso fine corsa.
    case exponential
    /// Logaritmica / rapida all'inizio: cambia subito e si stabilizza verso la fine.
    case logarithmic
    /// Curva a S (smooth, ease-in-out): partenza e arrivo morbidi.
    case smooth

    var id: String { rawValue }

    /// Nome per i menu.
    var title: String {
        switch self {
        case .linear: return "Lineare"
        case .exponential: return "Esponenziale / progressiva"
        case .logarithmic: return "Logaritmica / rapida all'inizio"
        case .smooth: return "Curva a S (smooth)"
        }
    }

    /// Nome breve per i campi stretti e per l'IA.
    var shortName: String {
        switch self {
        case .linear: return "Lineare"
        case .exponential: return "Esponenziale"
        case .logarithmic: return "Logaritmica"
        case .smooth: return "Curva a S"
        }
    }

    /// Spiegazione in una riga.
    var detail: String {
        switch self {
        case .linear: return "aumento uniforme lungo tutto l'intervallo"
        case .exponential: return "parte molto dolce e accelera rapidamente verso fine corsa"
        case .logarithmic: return "cambia subito di velocità e si stabilizza verso la fine"
        case .smooth: return "partenza e arrivo morbidi (ease-in-out)"
        }
    }

    /// Frazione 0…1 del passaggio tra le due frequenze alla posizione `t` (0…1) dell'intervallo DMX.
    func shape(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        switch self {
        case .linear: return x
        case .exponential: return (pow(10, x) - 1) / 9           // 0 → 0, 0,5 → 0,24, 1 → 1
        case .logarithmic: return log10(1 + 9 * x)                // 0 → 0, 0,5 → 0,74, 1 → 1
        case .smooth: return x * x * (3 - 2 * x)                  // 0 → 0, 0,5 → 0,5, 1 → 1
        }
    }
}

/// Intervallo DMX del canale Gobo in cui il disco del gobo oscilla (Gobo Shake): l'immagine proiettata ruota avanti e indietro
/// attorno all'asse del fascio, a una frequenza che va da `minHz` a `maxHz` lungo l'intervallo (in un senso o nell'altro).
/// L'oscillazione è solo ottica: la testa mobile non si muove.
///
/// 4.21: l'intervallo può essere associato a uno o più gobo (`goboIDs`): con un solo gobo, quel gobo compare e oscilla in tutto
/// l'intervallo (es. Gobo 1 shake 64–79, Gobo 2 shake 80–95); con più gobo l'intervallo è condiviso e oscilla quello tra i
/// selezionati il cui slot contiene il valore DMX (altrimenti quello già in uso, altrimenti il primo). Senza gobo associati
/// (file ≤ 4.20) l'immagine è quella dello slot gobo che contiene lo stesso valore DMX, come sempre. L'andamento della frequenza
/// segue `curve`.
struct GoboShakeRange: Codable, Hashable, Identifiable {
    var id = UUID()
    var from: Int
    var to: Int
    var direction: GoboShakeDirection = .slowToFast
    /// Frequenza (Hz) all'estremo «piano» e all'estremo «veloce» dell'intervallo.
    var minHz: Double = 0.5
    var maxHz: Double = 6
    /// Gobo (slot) coinvolti (4.21). Vuoto = nessuna associazione: oscilla il gobo dello slot che contiene il valore DMX.
    var goboIDs: [UUID] = []
    /// Andamento della frequenza lungo l'intervallo DMX (4.21).
    var curve: GoboShakeCurve = .linear

    static let hzRange: ClosedRange<Double> = 0.05...30

    init(id: UUID = UUID(), from: Int, to: Int, direction: GoboShakeDirection = .slowToFast, minHz: Double = 0.5, maxHz: Double = 6,
         goboIDs: [UUID] = [], curve: GoboShakeCurve = .linear) {
        self.id = id
        self.from = from
        self.to = to
        self.direction = direction
        self.minHz = minHz
        self.maxHz = maxHz
        self.goboIDs = goboIDs
        self.curve = curve
        sanitize()
    }

    private enum CodingKeys: String, CodingKey { case id, from, to, direction, minHz, maxHz, goboIDs, curve }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        from = try c.decodeIfPresent(Int.self, forKey: .from) ?? 0
        to = try c.decodeIfPresent(Int.self, forKey: .to) ?? 0
        direction = try c.decodeIfPresent(GoboShakeDirection.self, forKey: .direction) ?? .slowToFast
        minHz = try c.decodeIfPresent(Double.self, forKey: .minHz) ?? 0.5
        maxHz = try c.decodeIfPresent(Double.self, forKey: .maxHz) ?? 6
        goboIDs = try c.decodeIfPresent([UUID].self, forKey: .goboIDs) ?? []
        // Un nome di curva sconosciuto (file di una versione futura) non deve far fallire l'apertura: curva lineare.
        curve = (try? c.decode(GoboShakeCurve.self, forKey: .curve)) ?? .linear
        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(direction, forKey: .direction)
        try c.encode(minHz, forKey: .minHz)
        try c.encode(maxHz, forKey: .maxHz)
        if !goboIDs.isEmpty { try c.encode(goboIDs, forKey: .goboIDs) }       // 4.21: assente = nessuna associazione
        if curve != .linear { try c.encode(curve, forKey: .curve) }           // 4.21: assente = lineare
    }

    mutating func sanitize() {
        from = min(max(from, 0), 255)
        to = min(max(to, from), 255)
        if !minHz.isFinite { minHz = 0.5 }
        if !maxHz.isFinite { maxHz = 6 }
        minHz = min(max(minHz, Self.hzRange.lowerBound), Self.hzRange.upperBound)
        maxHz = min(max(maxHz, minHz), Self.hzRange.upperBound)
        var seen = Set<UUID>()
        goboIDs = goboIDs.filter { seen.insert($0).inserted }
    }

    func contains(_ dmx: Int) -> Bool { dmx >= from && dmx <= to }

    /// Posizione 0…1 di `dmx` nell'intervallo.
    func position(at dmx: Int) -> Double {
        to > from ? min(max(Double(dmx - from) / Double(to - from), 0), 1) : 0
    }

    /// Frequenza di oscillazione (Hz) al valore DMX `dmx`, secondo la direzione e il tipo di curva.
    func hz(at dmx: Int) -> Double {
        let k = curve.shape(position(at: dmx))
        switch direction {
        case .slowToFast: return minHz + (maxHz - minHz) * k
        case .fastToSlow: return maxHz - (maxHz - minHz) * k
        }
    }

    /// Il gobo partecipa a questo intervallo (nessuna associazione = partecipano tutti).
    func involves(_ slot: GoboSlot) -> Bool {
        goboIDs.isEmpty || goboIDs.contains(slot.id)
    }

    /// Spunta o toglie la spunta a un gobo.
    mutating func setInvolved(_ slot: GoboSlot, _ on: Bool) {
        setInvolved(id: slot.id, on)
    }

    /// Come `setInvolved(_:_:)`, dall'identificativo dello slot (4.22: le righe dell'editor ricevono solo nome e identificativo).
    mutating func setInvolved(id: UUID, _ on: Bool) {
        if on {
            if !goboIDs.contains(id) { goboIDs.append(id) }
        } else {
            goboIDs.removeAll { $0 == id }
        }
    }

    /// Descrizione per l'IA e per i suggerimenti: «64–79: da piano a veloce, 0.5 → 6 Hz, curva esponenziale».
    var summary: String {
        let a = String(format: "%g", minHz)
        let b = String(format: "%g", maxHz)
        let trend = direction == .slowToFast ? "da piano a veloce, \(a) → \(b) Hz" : "da veloce a piano, \(b) → \(a) Hz"
        let curveText = curve == .linear ? "" : ", curva \(curve.shortName.lowercased())"
        return "\(from)–\(to): \(trend)\(curveText)"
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
        guard let scroll, scroll.enabled else { return slot.freeRange(excludingZones: []) }
        return slot.freeRange(excludingZones: [min(scroll.from, scroll.to)...max(scroll.from, scroll.to)])
    }

    /// Intervallo di oscillazione che contiene il valore DMX del canale Gobo (il primo, se si sovrappongono).
    func goboShake(at value: Int) -> GoboShakeRange? {
        goboShakes.first { $0.contains(value) }
    }

    /// Gobo (slot esistenti, per valore DMX crescente) associati a un intervallo di oscillazione (4.21). Vuoto se l'intervallo non
    /// ha associazioni o se i gobo associati non esistono più: in quel caso vale il comportamento classico (gobo dello slot).
    func shakeGobos(_ range: GoboShakeRange) -> [GoboSlot] {
        guard !range.goboIDs.isEmpty else { return [] }
        return gobos.filter { range.goboIDs.contains($0.id) }.sorted { $0.from < $1.from }
    }

    /// Zone DMX del canale Gobo in cui il gobo non è quello dello slot selezionato dal valore: l'alternanza automatica e gli
    /// intervalli di oscillazione con gobo associati (4.21). Per scegliere uno slot a fascio fermo si evitano queste zone.
    var goboOverrideZones: [ClosedRange<Int>] {
        var zones: [ClosedRange<Int>] = []
        if let scroll = activeGoboScroll { zones.append(min(scroll.from, scroll.to)...max(scroll.from, scroll.to)) }
        for range in goboShakes where !shakeGobos(range).isEmpty {
            zones.append(min(range.from, range.to)...max(range.from, range.to))
        }
        return zones
    }
}

extension GoboSlot {
    /// Parte più larga dell'intervallo DMX dello slot non coperta dalle `zones` (alternanza automatica, oscillazioni con gobo
    /// associati). Nil se lo slot è interamente coperto.
    func freeRange(excludingZones zones: [ClosedRange<Int>]) -> ClosedRange<Int>? {
        guard from <= to else { return nil }
        return (from...to).widestPart(excluding: zones)
    }
}
