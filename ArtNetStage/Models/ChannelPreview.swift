import Foundation
import Combine

// MARK: - Anteprima live di un singolo canale (4.18)
/// Sub-store dell'anteprima live di un canale (4.19).
///
/// Lo slider «Anteprima» cambia il valore a ogni movimento del mouse: se questo stato fosse un `@Published` di
/// `AppViewModel`, ogni passo ridisegnerebbe tutte le viste che osservano il ViewModel (schede, footer, liste canali).
/// Qui vive in un oggetto a parte: lo osservano solo i controlli «Anteprima», mentre la viewport 3D lo riceve dalla callback
/// `onChange` senza passare da SwiftUI.
final class ChannelPreviewStore: ObservableObject {
    @Published var current: ChannelPreview? {
        didSet { if current != oldValue { onChange?(current) } }
    }

    /// Inoltra l'anteprima alla scena 3D (impostata da `AppViewModel`).
    var onChange: ((ChannelPreview?) -> Void)?
}

/// Anteprima di un canale di un profilo fixture nella vista 3D: il faro (o i fari) che usano quel profilo si comportano come se
/// quel canale ricevesse `value`, con tutti gli altri a riposo. Non passa dal DMX, non entra nella cronologia annulla/ripristina,
/// non rende il file «Modificato» e non richiede il pulsante globale «Test».
struct ChannelPreview: Equatable {
    var profileID: UUID
    var channelID: UUID
    var value: Int
}

extension FixtureProfile {
    /// Valori (uno per canale, 0–255) di un'anteprima: fascio bianco, aperto e centrato, con il solo canale `channelID` a `value`.
    ///
    /// - Riposo: dimmer a piena luce, shutter aperto, prisma spento, gobo aperto, motori alla massima velocità, pan/tilt al
    ///   centro, colore bianco (RGB/RGBW a 255, oppure lo slot più bianco della ruota), macchina del fumo spenta.
    /// - Canali colore (Rosso/Verde/Blu/Bianco e relativi pixel): gli altri colori sono a 0, così si vede solo quel colore.
    /// - Prisma rotazione: il prisma viene inserito fisso, altrimenti la rotazione non avrebbe effetto.
    func previewValues(channelID: UUID, value: Int) -> [Int] {
        var v = [Int](repeating: 0, count: channels.count)
        guard let target = channels.firstIndex(where: { $0.id == channelID }) else { return v }
        let tested = min(max(value, 0), 255)
        let role = channels[target].role

        func indices(_ r: ChannelRole) -> [Int] { channels.indices.filter { channels[$0].role == r } }
        func set(_ r: ChannelRole, _ x: Int) { for i in indices(r) { v[i] = x } }

        set(.dimmer, dimmerFullValue)
        set(.strobe, strobeOffFrom)
        set(.prism, prismOffFrom)
        set(.gobo, openGoboValue)
        set(.panTiltSpeed, 0)
        set(.pan, 128)
        set(.tilt, 128)
        set(.smoke, 0)

        // Colore bianco di riferimento.
        switch colorMode {
        case .wheel:
            set(.colorWheel, whiteWheelValue)
        case .rgb, .rgbw:
            set(.red, 255)
            set(.green, 255)
            set(.blue, 255)
        }
        for r in [ChannelRole.pixelRed, .pixelGreen, .pixelBlue] { set(r, 255) }

        // Il canale in anteprima.
        switch role {
        case .red, .green, .blue, .white:
            for r in [ChannelRole.red, .green, .blue, .white] { set(r, 0) }
            v[target] = tested
        case .pixelRed, .pixelGreen, .pixelBlue, .pixelWhite:
            for r in [ChannelRole.pixelRed, .pixelGreen, .pixelBlue, .pixelWhite] { set(r, 0) }
            v[target] = tested
        case .prismRotation:
            set(.prism, (prismStaticFrom + prismStaticTo) / 2)
            v[target] = tested
        default:
            v[target] = tested
        }
        return v
    }

    /// Valore DMX del canale Gobo che lascia il fascio aperto: il primo slot senza immagine fuori dall'alternanza automatica e
    /// dagli intervalli di oscillazione con gobo associati.
    var openGoboValue: Int {
        let zones = goboOverrideZones
        for slot in gobos.sorted(by: { $0.from < $1.from }) where !slot.hasImage {
            if let free = slot.freeRange(excludingZones: zones) { return (free.lowerBound + free.upperBound) / 2 }
        }
        return 0
    }

    /// Valore DMX della ruota colori sullo slot più vicino al bianco (fuori dal Color Scroll orario e antiorario).
    private var whiteWheelValue: Int {
        guard let wheel = wheelChannel, !wheel.wheelSlots.isEmpty else { return 0 }
        let zones = colorScrollZones                     // 4.21: zone oraria e antioraria del Color Scroll
        var best: (score: Float, value: Int)?
        for slot in wheel.wheelSlots.sorted(by: { $0.from < $1.from }) {
            guard let free = slot.freeRange(excludingZones: zones) else { continue }
            let rgb = slot.meanRGB
            let score = min(rgb.x, min(rgb.y, rgb.z))
            if best == nil || score > best!.score { best = (score, (free.lowerBound + free.upperBound) / 2) }
        }
        return best?.value ?? 0
    }
}
