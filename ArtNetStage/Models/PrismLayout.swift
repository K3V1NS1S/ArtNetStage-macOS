import Foundation

// MARK: - Prisma a cerchi concentrici (4.17)
//
// Il prisma di una fixture non è più una sola «corona» di facce: la sua geometria è fatta di uno o più livelli (anelli)
// concentrici attorno all'asse ottico, più un eventuale punto centrale. Ogni livello ha un numero di copie (1…24) e uno
// sfalsamento angolare; i raggi dei livelli sono equidistanti (il livello più esterno raggiunge la massima apertura del
// prisma). Una stessa descrizione alimenta l'editor della scheda Luci, la mini-anteprima, il rendering 3D (SceneKit) e il
// pacchetto per l'IA di QLab 5, così le quattro cose non possono divergere.
//
// 4.21: ogni livello (e il punto centrale) ha anche una dimensione relativa delle copie, da 0,2× a 2,5× (1,0× = come prima):
// è il diametro di ciascuna copia rispetto a quello normale del fascio. Vale per il disegno dell'editor, per la mini-anteprima,
// per i sotto-fasci della scena 3D e per i dati passati all'IA.

/// Un livello (anello) del prisma: `count` copie del fascio / gobo equidistanti su un cerchio centrato sull'asse ottico.
struct PrismRing: Codable, Hashable {
    static let minCount = 1
    static let maxCount = 24
    /// Dimensione relativa delle copie (4.21): da 0,2× a 2,5×, 1,0× = dimensione normale.
    static let scaleRange: ClosedRange<Double> = 0.2...2.5

    /// Numero di copie sull'anello (1…24).
    var count: Int = 6
    /// Sfalsamento angolare dell'anello in gradi (−180…180), misurato dall'alto in senso orario.
    var offsetDeg: Double = 0
    /// Diametro relativo di ciascuna copia di questo livello (0,2…2,5; 1,0 = normale). File ≤ 4.20: sempre 1,0.
    var scale: Double = 1

    init(count: Int = 6, offsetDeg: Double = 0, scale: Double = 1) {
        self.count = count
        self.offsetDeg = offsetDeg
        self.scale = scale
        sanitize()
    }

    private enum CodingKeys: String, CodingKey { case count, offsetDeg, scale }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 6
        offsetDeg = try c.decodeIfPresent(Double.self, forKey: .offsetDeg) ?? 0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(count, forKey: .count)
        try c.encode(offsetDeg, forKey: .offsetDeg)
        if scale != 1 { try c.encode(scale, forKey: .scale) }        // 4.21: assente = 1,0 (file più piccoli e leggibili dalle versioni precedenti)
    }

    /// Riporta i valori in intervalli sensati (file modificati a mano, valori fuori scala).
    mutating func sanitize() {
        count = min(max(count, Self.minCount), Self.maxCount)
        if !offsetDeg.isFinite { offsetDeg = 0 }
        offsetDeg = min(max(offsetDeg, -180), 180)
        if !scale.isFinite { scale = 1 }
        scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }
}

/// Posizione di un sotto-fascio nel disegno del prisma.
struct PrismPoint: Equatable {
    /// Livello di appartenenza (0 = il più interno); −1 = punto centrale.
    var level: Int
    /// Distanza dall'asse ottico: 0 = sull'asse, 1 = livello più esterno.
    var radius: Double
    /// Angolo in radianti, dall'alto in senso orario.
    var angle: Double
    /// Diametro relativo della copia (4.21): 1,0 = normale. Moltiplica la semi-apertura del sotto-fascio e il diametro della macchia.
    var scale: Double = 1

    var isCenter: Bool { level < 0 }
}

/// Geometria del prisma: punto centrale facoltativo + da 1 a 4 livelli concentrici.
struct PrismLayout: Codable, Hashable {
    static let maxLevels = 4
    /// Massimo numero di sotto-fasci: 4 livelli da 24 copie più il punto centrale.
    static let maxTotal = maxLevels * PrismRing.maxCount + 1

    /// Un sotto-fascio in più sull'asse ottico.
    var center: Bool = false
    /// Diametro relativo della copia centrale (4.21): 0,2…2,5, 1,0 = normale.
    var centerScale: Double = 1
    /// Livelli dal più interno al più esterno (1…4).
    var rings: [PrismRing] = [PrismRing()]

    init(center: Bool = false, rings: [PrismRing] = [PrismRing()], centerScale: Double = 1) {
        self.center = center
        self.centerScale = centerScale
        self.rings = rings
        sanitize()
    }

    private enum CodingKeys: String, CodingKey { case center, rings, centerScale }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        center = try c.decodeIfPresent(Bool.self, forKey: .center) ?? false
        centerScale = try c.decodeIfPresent(Double.self, forKey: .centerScale) ?? 1
        rings = try c.decodeIfPresent([PrismRing].self, forKey: .rings) ?? [PrismRing()]
        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(center, forKey: .center)
        if centerScale != 1 { try c.encode(centerScale, forKey: .centerScale) }
        try c.encode(rings, forKey: .rings)
    }

    mutating func sanitize() {
        if rings.count > Self.maxLevels { rings = Array(rings.prefix(Self.maxLevels)) }
        if rings.isEmpty { rings = [PrismRing()] }
        for i in rings.indices { rings[i].sanitize() }
        if !centerScale.isFinite { centerScale = 1 }
        centerScale = min(max(centerScale, PrismRing.scaleRange.lowerBound), PrismRing.scaleRange.upperBound)
    }

    /// Geometria dei file ≤ 4.16: un solo livello di `facets` sotto-fasci, senza punto centrale.
    static func legacy(facets: Int) -> PrismLayout {
        PrismLayout(center: false, rings: [PrismRing(count: facets, offsetDeg: 0)])
    }

    // MARK: Numeri

    var levels: Int { rings.count }

    /// Numero totale di sotto-fasci (copie di tutti i livelli + punto centrale).
    var total: Int { rings.reduce(center ? 1 : 0) { $0 + $1.count } }

    /// Posizione di ogni sotto-fascio: prima il punto centrale (se c'è), poi i livelli dall'interno all'esterno.
    /// Il livello `i` di `n` sta a `(i + 1) / n` del raggio massimo.
    func points() -> [PrismPoint] {
        var out: [PrismPoint] = []
        out.reserveCapacity(total)
        if center { out.append(PrismPoint(level: -1, radius: 0, angle: 0, scale: centerScale)) }
        let n = rings.count
        for (i, ring) in rings.enumerated() {
            let radius = Self.radiusFraction(level: i, of: n)
            let offset = ring.offsetDeg * Double.pi / 180
            let step = 2 * Double.pi / Double(max(ring.count, 1))
            for k in 0..<ring.count {
                out.append(PrismPoint(level: i, radius: radius, angle: offset + Double(k) * step, scale: ring.scale))
            }
        }
        return out
    }

    /// Raggio relativo (0…1) del livello `level` su `n` livelli.
    static func radiusFraction(level: Int, of n: Int) -> Double {
        Double(level + 1) / Double(max(n, 1))
    }

    // MARK: Modifiche

    /// Porta il numero di livelli a `n` (1…4): i livelli nuovi ricevono un numero di copie crescente (6, 12, 18, 24),
    /// sfalsato di mezzo passo sui livelli pari per distinguerli da quello sottostante.
    mutating func setLevels(_ n: Int) {
        let target = min(max(n, 1), Self.maxLevels)
        while rings.count > target { rings.removeLast() }
        while rings.count < target { rings.append(Self.suggestedRing(level: rings.count)) }
    }

    static func suggestedRing(level: Int) -> PrismRing {
        let count = min(PrismRing.maxCount, 6 * (level + 1))
        let offset = level % 2 == 1 ? 180.0 / Double(count) : 0
        return PrismRing(count: count, offsetDeg: offset)
    }

    /// Almeno una copia ha una dimensione diversa da quella normale (1,0×).
    var hasCustomScale: Bool {
        (center && centerScale != 1) || rings.contains { $0.scale != 1 }
    }

    /// Riporta a 1,0× la dimensione delle copie di tutti i livelli e del punto centrale.
    mutating func resetScales() {
        centerScale = 1
        for i in rings.indices { rings[i].scale = 1 }
    }

    /// Dimensione relativa in testo: «1×», «0.5×», «2.25×».
    static func scaleText(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return String(format: "%g", rounded) + "×"
    }

    /// Tutti i livelli partono dall'alto (sfalsamento 0°).
    mutating func alignRings() {
        for i in rings.indices { rings[i].offsetDeg = 0 }
    }

    /// I livelli pari (2°, 4°) sono ruotati di mezzo passo rispetto a quello sottostante: le copie cadono tra quelle vicine.
    mutating func staggerRings() {
        for i in rings.indices {
            rings[i].offsetDeg = i % 2 == 1 ? 180.0 / Double(max(rings[i].count, 1)) : 0
        }
    }

    /// Disegni pronti all'uso, mostrati nel menu «Modelli».
    static var presets: [(name: String, layout: PrismLayout)] {
        var out: [(name: String, layout: PrismLayout)] = []
        out.append((name: "Un livello da 6", layout: PrismLayout(center: false, rings: [PrismRing(count: 6)])))
        out.append((name: "Un livello da 8", layout: PrismLayout(center: false, rings: [PrismRing(count: 8)])))
        out.append((name: "Centro + 6", layout: PrismLayout(center: true, rings: [PrismRing(count: 6)])))
        let twoRings: [PrismRing] = [PrismRing(count: 6), PrismRing(count: 12, offsetDeg: 15)]
        out.append((name: "Centro + 6 + 12 sfalsato", layout: PrismLayout(center: true, rings: twoRings)))
        let threeRings: [PrismRing] = [PrismRing(count: 6), PrismRing(count: 12, offsetDeg: 15), PrismRing(count: 18)]
        out.append((name: "3 livelli: 6 · 12 · 18", layout: PrismLayout(center: false, rings: threeRings)))
        let fourRings: [PrismRing] = [
            PrismRing(count: 6), PrismRing(count: 12, offsetDeg: 15),
            PrismRing(count: 18), PrismRing(count: 24, offsetDeg: 7.5)
        ]
        out.append((name: "4 livelli: 6 · 12 · 18 · 24", layout: PrismLayout(center: true, rings: fourRings)))
        return out
    }

    // MARK: Testo

    /// Nome del livello: «Livello 1», …
    static func levelName(_ level: Int) -> String { "Livello \(level + 1)" }

    /// Posizione del livello: «interno», «intermedio» o «esterno» (vuoto se c'è un solo livello).
    static func levelRole(_ level: Int, of n: Int) -> String {
        guard n > 1 else { return "" }
        if level == 0 { return "interno" }
        if level == n - 1 { return "esterno" }
        return "intermedio"
    }

    private static func angleText(_ deg: Double) -> String {
        deg == deg.rounded() ? String(format: "%.0f", deg) : String(format: "%.1f", deg)
    }

    /// Riga breve: «centro + 6 + 12 = 19 sotto-fasci».
    var summary: String {
        var parts: [String] = []
        if center { parts.append("centro") }
        parts += rings.map { String($0.count) }
        let t = total
        let noun = t == 1 ? "sotto-fascio" : "sotto-fasci"
        let joined = parts.joined(separator: " + ")
        return "\(joined) = \(t) \(noun)"
    }

    /// «1 livello», «2 livelli», …
    var levelsText: String {
        let noun = levels == 1 ? "livello" : "livelli"
        return "\(levels) \(noun)"
    }

    /// Elenco puntato (una riga per elemento) per il pacchetto IA di QLab: ogni livello con copie, raggio e sfalsamento.
    func descriptionLines(indent: String) -> [String] {
        var out: [String] = []
        if center {
            out.append("\(indent)- Punto centrale: 1 copia sull'asse ottico (raggio 0 %), dimensione \(Self.scaleText(centerScale)) rispetto a quella normale.")
        }
        let n = rings.count
        for (i, ring) in rings.enumerated() {
            let role = Self.levelRole(i, of: n)
            let label = role.isEmpty ? Self.levelName(i) : "\(Self.levelName(i)) (\(role))"
            let radius = Int((Self.radiusFraction(level: i, of: n) * 100).rounded())
            let noun = ring.count == 1 ? "copia" : "copie"
            let offset = Self.angleText(ring.offsetDeg)
            out.append("\(indent)- \(label): \(ring.count) \(noun) del gobo equidistanti su un cerchio, raggio \(radius) % del massimo, sfalsamento angolare \(offset)°, dimensione di ogni copia \(Self.scaleText(ring.scale)) rispetto a quella normale.")
        }
        return out
    }

    /// Stessa descrizione in forma di dati:
    /// `{"center":true,"centerScale":1,"levels":[{"level":1,"copies":6,"offsetDeg":0,"scale":1},…],"total":19}`.
    /// `scale` / `centerScale` = diametro relativo di ogni copia (1 = normale, 0.2…2.5).
    var jsonText: String {
        var items: [String] = []
        for (i, ring) in rings.enumerated() {
            let scale = String(format: "%g", (ring.scale * 100).rounded() / 100)
            items.append("{\"level\":\(i + 1),\"copies\":\(ring.count),\"offsetDeg\":\(Self.angleText(ring.offsetDeg)),\"scale\":\(scale)}")
        }
        let centerScaleText = String(format: "%g", (centerScale * 100).rounded() / 100)
        return "{\"center\":\(center),\"centerScale\":\(centerScaleText),\"levels\":[\(items.joined(separator: ","))],\"total\":\(total)}"
    }
}

// MARK: - Geometria del prisma di un profilo

extension FixtureProfile {
    /// Geometria del prisma «Attivo fisso»: quella salvata, oppure (file ≤ 4.16) un solo livello di `prismFacets` copie.
    var prismFixedLayout: PrismLayout {
        prismStaticLayout ?? PrismLayout.legacy(facets: prismFacets)
    }

    /// Geometria del prisma «Rotazione»: quella dedicata, oppure la stessa del prisma fisso.
    var prismSpinLayout: PrismLayout {
        prismRotLayout ?? prismFixedLayout
    }

    /// La rotazione usa la stessa geometria del prisma fisso.
    var prismRotLinked: Bool { prismRotLayout == nil }

    /// Geometria attiva nella modalità richiesta (fisso o rotazione).
    func prismLayout(rotating: Bool) -> PrismLayout {
        rotating ? prismSpinLayout : prismFixedLayout
    }

    /// Quanti sotto-fasci servono al massimo (il renderer ne costruisce tanti e ne mostra quelli della modalità attiva).
    var prismMaxSubBeams: Int {
        max(prismFixedLayout.total, prismSpinLayout.total)
    }
}
