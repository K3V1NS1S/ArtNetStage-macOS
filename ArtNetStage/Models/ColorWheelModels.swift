import Foundation

// MARK: - Spicchi di colore (4.17)

/// Geometria degli spicchi di uno slot multi-colore, condivisa da anteprima circolare, cono del fascio, macchia a terra e
/// raggi del gobo: così tutte le viste dividono il fascio nello stesso modo.
///
/// Gli angoli sono in radianti, misurati nel piano dell'immagine (asse X = destra, asse Z = alto, come per i gobo), in senso
/// antiorario a partire dalla destra. Il primo spicchio parte dall'alto: con due colori il primo sta a sinistra e il secondo
/// a destra, con più colori si procede in senso antiorario.
enum ColorSectors {
    /// Angolo da cui parte il primo spicchio (in alto).
    static let startAngle = Double.pi / 2

    /// Angolo iniziale e finale dello spicchio `index` di `count`.
    static func range(index: Int, of count: Int) -> (start: Double, end: Double) {
        let step = 2 * Double.pi / Double(max(count, 1))
        let a0 = startAngle + Double(index) * step
        return (a0, a0 + step)
    }

    /// Spicchio (0…count−1) che contiene la direzione `angle` (radianti, anche negativi).
    static func index(containing angle: Double, of count: Int) -> Int {
        let n = max(count, 1)
        let full = 2 * Double.pi
        var a = (angle - startAngle).truncatingRemainder(dividingBy: full)
        if a < 0 { a += full }
        return min(Int(a / (full / Double(n))), n - 1)
    }
}

// MARK: - Cambio colori automatico (Color Scroll, 4.17)

/// Configurazione del Color Scroll di una ruota colori: oltre al valore DMX iniziale della zona, il canale non seleziona più
/// uno slot ma fa scorrere da solo gli slot della ruota (nell'ordine dei valori DMX crescenti), a una velocità che dipende dal
/// valore DMX secondo una curva a punti (vedi `ScrollCurve`).
///
/// Velocità = `maxHz` × percentuale della curva: la ruota avanza di uno slot per ogni «cambio colore».
///
/// 4.21: questa configurazione è la **rotazione oraria (CW)**: cicla gli slot coinvolti nell'ordine crescente. In più ha la
/// scelta dei colori coinvolti (`slotIDs`: nil = tutti, come nei file ≤ 4.20) e una seconda zona DMX, la **rotazione antioraria
/// (CCW, `ccw`)**, con frequenza e curva proprie, che cicla gli stessi slot nell'ordine inverso. Ogni direzione si attiva da sé.
struct ColorScrollConfig: ScrollCurve {
    static let defaultFrom = 140
    static let defaultTo = 255
    static let defaultMaxHz = 4.0

    var enabled = false
    var from = ColorScrollConfig.defaultFrom
    var to = ColorScrollConfig.defaultTo
    var maxHz = ColorScrollConfig.defaultMaxHz
    var smooth = true
    var points: [ScrollCurvePoint] = ColorScrollConfig.defaultPoints(from: ColorScrollConfig.defaultFrom, to: ColorScrollConfig.defaultTo)
    /// Slot della ruota che partecipano al ciclo (4.21). Nil = tutti (file ≤ 4.20, e finché non si toglie una spunta).
    var slotIDs: [UUID]? = nil
    /// Rotazione antioraria (4.21): zona DMX, frequenza e curva propri. Nil = mai configurata.
    var ccw: ColorScrollCCWConfig? = nil

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, from, to, maxHz, smooth, points, slotIDs, ccw }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        from = try c.decodeIfPresent(Int.self, forKey: .from) ?? Self.defaultFrom
        to = try c.decodeIfPresent(Int.self, forKey: .to) ?? Self.defaultTo
        maxHz = try c.decodeIfPresent(Double.self, forKey: .maxHz) ?? Self.defaultMaxHz
        smooth = try c.decodeIfPresent(Bool.self, forKey: .smooth) ?? true
        points = try c.decodeIfPresent([ScrollCurvePoint].self, forKey: .points) ?? []
        slotIDs = try c.decodeIfPresent([UUID].self, forKey: .slotIDs)
        ccw = try c.decodeIfPresent(ColorScrollCCWConfig.self, forKey: .ccw)
        sanitizeAll()
    }

    /// Pulizia completa: la zona oraria (`sanitize()`), la selezione dei colori e la zona antioraria.
    mutating func sanitizeAll() {
        sanitize()
        if let ids = slotIDs {
            var seen = Set<UUID>()
            slotIDs = ids.filter { seen.insert($0).inserted }
        }
        ccw?.sanitize()
    }

    // MARK: Colori coinvolti (4.21)

    /// Lo slot partecipa al ciclo (nessuna selezione salvata = partecipano tutti).
    func involves(_ slot: ColorWheelSlot) -> Bool {
        guard let ids = slotIDs else { return true }
        return ids.contains(slot.id)
    }

    /// Slot del ciclo per valore DMX crescente (= rotazione oraria). Se la selezione non ne contiene nessuno tra quelli esistenti,
    /// il ciclo usa tutti gli slot (non si può far scorrere una ruota senza colori).
    func cycle(of slots: [ColorWheelSlot]) -> [ColorWheelSlot] {
        let sorted = slots.sorted { $0.from < $1.from }
        let chosen = sorted.filter { involves($0) }
        return chosen.isEmpty ? sorted : chosen
    }

    /// Spunta o toglie la spunta a uno slot. Con tutti gli slot spuntati la selezione torna «tutti» (nil): così un colore
    /// aggiunto in seguito alla ruota entra da solo nel ciclo.
    mutating func setInvolved(_ slot: ColorWheelSlot, _ on: Bool, among slots: [ColorWheelSlot]) {
        var ids = slotIDs ?? slots.map { $0.id }
        if on {
            if !ids.contains(slot.id) { ids.append(slot.id) }
        } else {
            ids.removeAll { $0 == slot.id }
        }
        let everyone = Set(slots.map { $0.id })
        slotIDs = everyone.isSubset(of: Set(ids)) ? nil : ids
    }

    /// Nessuno degli slot esistenti è spuntato (il ciclo usa comunque tutti gli slot).
    func selectionIsEmpty(among slots: [ColorWheelSlot]) -> Bool {
        guard let ids = slotIDs else { return false }
        return !slots.contains { ids.contains($0.id) }
    }
}

// MARK: - Cambio colori automatico, rotazione antioraria (4.21)

/// Zona DMX della **rotazione antioraria (CCW)** del Color Scroll: gli stessi colori coinvolti della rotazione oraria, ma ciclati
/// nell'ordine inverso (valori DMX decrescenti). Ha frequenza massima e curva di velocità proprie, come la zona oraria.
struct ColorScrollCCWConfig: ScrollCurve {
    static let defaultFrom = 70
    static let defaultTo = 139
    static let defaultMaxHz = 4.0

    var enabled = false
    var from = ColorScrollCCWConfig.defaultFrom
    var to = ColorScrollCCWConfig.defaultTo
    var maxHz = ColorScrollCCWConfig.defaultMaxHz
    var smooth = true
    var points: [ScrollCurvePoint] = ColorScrollCCWConfig.defaultPoints(from: ColorScrollCCWConfig.defaultFrom, to: ColorScrollCCWConfig.defaultTo)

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

// MARK: - Accesso dal profilo

extension FixtureProfile {
    /// Canale con ruolo «Color Wheel» (il primo).
    var wheelChannel: ChannelDefinition? {
        channels.first { $0.role == .colorWheel }
    }

    /// Color Scroll della ruota in rotazione **oraria (CW)**, se la fixture usa la ruota colori e l'ha abilitato.
    var activeColorScroll: ColorScrollConfig? {
        guard colorMode == .wheel, let scroll = wheelChannel?.colorScroll, scroll.enabled else { return nil }
        return scroll
    }

    /// Color Scroll in rotazione **antioraria (CCW)** (4.21), se abilitato.
    var activeColorScrollCCW: ColorScrollCCWConfig? {
        guard colorMode == .wheel, let ccw = wheelChannel?.colorScroll?.ccw, ccw.enabled else { return nil }
        return ccw
    }

    /// Almeno una delle due rotazioni del Color Scroll è attiva.
    var hasColorScroll: Bool { activeColorScroll != nil || activeColorScrollCCW != nil }

    /// Zone DMX occupate dal Color Scroll (orario e antiorario attivi): in queste zone il canale non seleziona più uno slot.
    var colorScrollZones: [ClosedRange<Int>] {
        var zones: [ClosedRange<Int>] = []
        if let cw = activeColorScroll { zones.append(min(cw.from, cw.to)...max(cw.from, cw.to)) }
        if let ccw = activeColorScrollCCW { zones.append(min(ccw.from, ccw.to)...max(ccw.from, ccw.to)) }
        return zones
    }

    /// Slot coinvolti nel Color Scroll, per valore DMX crescente (l'ordine della rotazione oraria; l'antioraria lo percorre al
    /// contrario). Senza selezione salvata sono tutti gli slot della ruota.
    var colorScrollCycle: [ColorWheelSlot] {
        guard let wheel = wheelChannel else { return [] }
        let config = wheel.colorScroll ?? ColorScrollConfig()
        return config.cycle(of: wheel.wheelSlots)
    }
}

// MARK: - Slot: testo per l'IA e intervallo libero

extension ColorWheelSlot {
    /// Descrizione per il prompt dell'IA: colore pieno, mezzo colore o spicchi, con i codici esadecimali.
    /// Gli spicchi seguono `ColorSectors`: con due colori il primo è a sinistra e il secondo a destra, con più colori si parte
    /// dall'alto e si procede in senso antiorario.
    var aiDescription: String {
        let list = colors.map { "`\($0.uppercased())`" }
        switch list.count {
        case 0: return "colore pieno `#FFFFFF`"
        case 1: return "colore pieno \(list[0])"
        case 2: return "mezzo colore (split): il fascio è diviso a metà, a sinistra \(list[0]) e a destra \(list[1])"
        default: return "\(list.count) spicchi uguali (dall'alto, in senso antiorario): \(list.joined(separator: ", "))"
        }
    }

    /// Parte più larga dell'intervallo DMX dello slot non coperta dal Color Scroll (nella zona del Color Scroll il canale
    /// non seleziona più lo slot). Nil se lo slot è interamente coperto.
    func freeRange(excluding scroll: ColorScrollConfig?) -> ClosedRange<Int>? {
        guard let scroll, scroll.enabled else { return freeRange(excludingZones: []) }
        return freeRange(excludingZones: [min(scroll.from, scroll.to)...max(scroll.from, scroll.to)])
    }

    /// Come `freeRange(excluding:)` ma con un numero qualsiasi di zone (4.21: rotazione oraria e antioraria del Color Scroll,
    /// vedi `FixtureProfile.colorScrollZones`).
    func freeRange(excludingZones zones: [ClosedRange<Int>]) -> ClosedRange<Int>? {
        guard from <= to else { return nil }
        return (from...to).widestPart(excluding: zones)
    }
}
