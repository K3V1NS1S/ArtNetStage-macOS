import Foundation
import SwiftUI
import AppKit

// MARK: - Scelte per luce (v4.3)

/// Passaggio da un colore al successivo.
enum QLabTransitionStyle: String, Codable, CaseIterable, Identifiable {
    case hard = "Netto"
    case soft = "Morbido"
    var id: String { rawValue }
}

/// Suddivisione musicale dello strobo. Il moltiplicatore è riferito al battito (1/4 = un lampo per battito, in 4/4):
/// Hz = BPM / 60 × moltiplicatore.
enum QLabStrobeDivision: String, Codable, CaseIterable, Identifiable {
    case d1 = "1/1", d2 = "1/2", d4 = "1/4", d8 = "1/8", d16 = "1/16", d32 = "1/32", random = "Random"
    var id: String { rawValue }

    /// Nil per «Random» (nessuna frequenza fissa).
    var multiplier: Double? {
        switch self {
        case .d1: return 0.25
        case .d2: return 0.5
        case .d4: return 1
        case .d8: return 2
        case .d16: return 4
        case .d32: return 8
        case .random: return nil
        }
    }
}

/// Stato di un singolo LED di una barra multi-pixel.
enum QLabPixelState: String, Codable, CaseIterable, Identifiable {
    case on = "Sempre Acceso"
    case alternate = "Alternato (Acceso/Spento)"
    case off = "Spento"
    var id: String { rawValue }

    var next: QLabPixelState {
        switch self {
        case .on: return .alternate
        case .alternate: return .off
        case .off: return .on
        }
    }
}

/// Un colore della sequenza: esadecimale (RGB/RGBW) oppure uno slot della ruota colori; opzionalmente legato a un marker.
struct QLabColorStep: Codable, Identifiable, Hashable {
    var id = UUID()
    var hex: String = "#FF0000"
    var slotID: UUID? = nil
    var markerID: UUID? = nil
}

struct QLabGoboStep: Codable, Identifiable, Hashable {
    var id = UUID()
    var slotID: UUID
    var markerID: UUID? = nil
}

struct QLabPrismStep: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Falso = prisma inserito fisso; vero = in rotazione con `speed`.
    var rotating: Bool = true
    /// 0…1 all'interno dell'intervallo di rotazione.
    var speed: Double = 0.5
    var markerID: UUID? = nil
}

/// Tutte le scelte dell'utente per una luce. Ogni campo ha un valore di default: i file ≤ 4.2 si aprono senza problemi.
struct QLabLightConfig: Codable, Equatable {
    var colors: [QLabColorStep] = []
    var transition: QLabTransitionStyle = .soft
    var strobePresent = false
    var strobeDivision: QLabStrobeDivision = .d8
    /// 4.41: strobo per sezione, con l'UUID del marker come chiave. `strobePresent` / `strobeDivision` restano solo per
    /// leggere i file ≤ 4.40.
    var strobeSections: [String: QLabSectionStrobe] = [:]
    var goboPresent = false
    var goboSteps: [QLabGoboStep] = []
    var prismPresent = false
    var prismSteps: [QLabPrismStep] = []
    /// Stato per pixel (indice = pixel − 1); i pixel mancanti valgono «Sempre Acceso».
    var pixelStates: [QLabPixelState] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case colors, transition, strobePresent, strobeDivision, strobeSections, goboPresent, goboSteps, prismPresent, prismSteps, pixelStates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colors = try c.decodeIfPresent([QLabColorStep].self, forKey: .colors) ?? []
        transition = try c.decodeIfPresent(QLabTransitionStyle.self, forKey: .transition) ?? .soft
        strobePresent = try c.decodeIfPresent(Bool.self, forKey: .strobePresent) ?? false
        strobeDivision = try c.decodeIfPresent(QLabStrobeDivision.self, forKey: .strobeDivision) ?? .d8
        strobeSections = (try? c.decodeIfPresent([String: QLabSectionStrobe].self, forKey: .strobeSections)) ?? [:]
        goboPresent = try c.decodeIfPresent(Bool.self, forKey: .goboPresent) ?? false
        goboSteps = try c.decodeIfPresent([QLabGoboStep].self, forKey: .goboSteps) ?? []
        prismPresent = try c.decodeIfPresent(Bool.self, forKey: .prismPresent) ?? false
        prismSteps = try c.decodeIfPresent([QLabPrismStep].self, forKey: .prismSteps) ?? []
        pixelStates = try c.decodeIfPresent([QLabPixelState].self, forKey: .pixelStates) ?? []
    }

    func pixelState(_ index: Int) -> QLabPixelState {
        index < pixelStates.count ? pixelStates[index] : .on
    }

    mutating func setPixelState(_ index: Int, _ state: QLabPixelState, count: Int) {
        while pixelStates.count < count { pixelStates.append(.on) }
        if index < pixelStates.count { pixelStates[index] = state }
    }
}

// MARK: - Calcoli DMX

/// Risultato del calcolo dello strobo per una divisione musicale.
struct QLabStrobeResult {
    var hz: Double
    var dmx: Int
    /// Vero se la frequenza richiesta supera il massimo della fixture (valore limitato a fine intervallo).
    var clamped: Bool
    var normalized: Double { Double(dmx) / 255 }
}

enum QLabDMX {
    /// Valore sicuro «Strobo spento (Open)»: il centro dell'intervallo configurato nella scheda Luci.
    static func strobeOpen(_ p: FixtureProfile) -> Int { (p.strobeOffFrom + p.strobeOffTo) / 2 }

    /// DMX = strobeActiveFrom + Hz / Hz_max × (strobeActiveTo − strobeActiveFrom), limitato all'intervallo attivo:
    /// l'intervallo iniziale «Strobo spento (Open)» è saltato per costruzione.
    static func strobe(_ p: FixtureProfile, bpm: Double, multiplier: Double) -> QLabStrobeResult {
        let hz = bpm / 60 * multiplier
        let lo = Double(p.strobeActiveFrom), hi = Double(p.strobeActiveTo)
        let raw = lo + hz / max(p.strobeMaxHz, 0.1) * (hi - lo)
        let dmx = Int(min(max(raw.rounded(), lo), hi))
        return QLabStrobeResult(hz: hz, dmx: dmx, clamped: hz > p.strobeMaxHz)
    }

    static func mid(_ from: Int, _ to: Int) -> Int { (from + to) / 2 }

    /// Valore DMX che seleziona lo slot gobo: il centro dell'intervallo, escludendo l'eventuale zona dell'alternanza gobo
    /// automatica (4.18) e gli intervalli di oscillazione con gobo associati (4.21). Nil se lo slot è interamente coperto da
    /// questi effetti e quindi non è raggiungibile.
    static func goboValue(_ slot: GoboSlot, in p: FixtureProfile) -> Int? {
        slot.freeRange(excludingZones: p.goboOverrideZones).map { mid($0.lowerBound, $0.upperBound) }
    }

    /// Valore DMX che seleziona lo slot della ruota: il centro dell'intervallo, escludendo le zone del Color Scroll orario e
    /// antiorario (4.17, 4.21). Nil se lo slot è interamente coperto dal Color Scroll e quindi non è raggiungibile.
    static func wheelValue(_ slot: ColorWheelSlot, in p: FixtureProfile) -> Int? {
        slot.freeRange(excludingZones: p.colorScrollZones).map { mid($0.lowerBound, $0.upperBound) }
    }

    /// Prisma: DMX del canale Prisma, DMX del canale rotazione dedicato (se esiste) e giri/min.
    static func prism(_ p: FixtureProfile, _ step: QLabPrismStep) -> (prismDMX: Int, rotationDMX: Int?, rpm: Double?) {
        let s = min(max(step.speed, 0), 1)
        let dedicated = p.hasChannel(.prismRotation)
        if !step.rotating {
            return (mid(p.prismStaticFrom, p.prismStaticTo), dedicated ? 0 : nil, nil)
        }
        let rpm = p.prismMinRPM + s * (p.prismMaxRPM - p.prismMinRPM)
        if dedicated {
            // Canale dedicato: prisma inserito fisso + velocità 1…255 sul canale di rotazione.
            return (mid(p.prismStaticFrom, p.prismStaticTo), 1 + Int((s * 254).rounded()), rpm)
        }
        let dmx = p.prismRotFrom + Int((s * Double(p.prismRotTo - p.prismRotFrom)).rounded())
        return (dmx, nil, rpm)
    }
}

// MARK: - Colori

enum QLabColor {
    static func parseHex(_ text: String) -> (r: Int, g: Int, b: Int)? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, let v = Int(t, radix: 16) else { return nil }
        return ((v >> 16) & 255, (v >> 8) & 255, v & 255)
    }

    /// «R, G, B» con virgole, punti e virgola o spazi.
    static func parseRGB(_ text: String) -> (r: Int, g: Int, b: Int)? {
        let parts = text.split(whereSeparator: { ",; \t".contains($0) }).compactMap { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    static func hex(r: Int, g: Int, b: Int) -> String { String(format: "#%02X%02X%02X", r, g, b) }

    static func rgb(hex: String) -> (r: Int, g: Int, b: Int) { parseHex(hex) ?? (255, 255, 255) }

    static func color(hex: String) -> Color {
        let c = rgb(hex: hex)
        return Color(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, opacity: 1)
    }

    static func hex(from color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        func v(_ x: CGFloat) -> Int { min(max(Int((x * 255).rounded()), 0), 255) }
        return hex(r: v(c.redComponent), g: v(c.greenComponent), b: v(c.blueComponent))
    }

    static func rgbText(_ hex: String) -> String {
        let c = rgb(hex: hex)
        return "\(c.r), \(c.g), \(c.b)"
    }
}

// MARK: - Capacità della fixture (quali controlli mostrare)

extension FixtureProfile {
    /// Il colore si sceglie sulla ruota colori (altrimenti con miscelazione RGB/RGBW).
    var qlabUsesColorWheel: Bool {
        guard hasChannel(.colorWheel) else { return false }
        let mixes = hasChannel(.red) || hasChannel(.green) || hasChannel(.blue) || pixelLayout.count > 1
        return colorMode == .wheel || !mixes
    }

    var qlabHasColor: Bool {
        qlabUsesColorWheel || hasChannel(.red) || hasChannel(.green) || hasChannel(.blue) || !pixelLayout.isEmpty
    }
}
