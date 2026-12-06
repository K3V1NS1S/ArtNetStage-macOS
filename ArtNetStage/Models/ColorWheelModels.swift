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

    /// Color Scroll della ruota, se la fixture usa la ruota colori e lo ha abilitato.
    var activeColorScroll: ColorScrollConfig? {
        guard colorMode == .wheel, let scroll = wheelChannel?.colorScroll, scroll.enabled else { return nil }
        return scroll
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
        guard from <= to else { return nil }
        guard let scroll, scroll.enabled else { return from...to }
        var parts: [ClosedRange<Int>] = []
        if from < scroll.from { parts.append(from...min(to, scroll.from - 1)) }
        if to > scroll.to { parts.append(max(from, scroll.to + 1)...to) }
        return parts.max { $0.count < $1.count }
    }
}
