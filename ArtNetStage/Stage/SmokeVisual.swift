import SceneKit
import QuartzCore
import AppKit

/// Fumo della «Macchina del Fumo»: un solo `SCNParticleSystem` a basso numero di particelle (sprite billboard sfumati),
/// senza alcun calcolo volumetrico. Dalla 4.6 esiste solo come figlio del nodo di una fixture «Macchina del Fumo»,
/// posizionato sull'ugello e orientato lungo la sua direzione di puntamento (asse +Y locale del nodo emettitore):
/// cono iniziale stretto che si allarga con la crescita degli sprite. Nessun emettitore globale o ambientale.
///
/// 4.5.1 — avvio sicuro: alla creazione esiste SOLO il nodo (vuoto). Il `SCNParticleSystem`, lo sprite e le animazioni
/// vengono costruiti la prima volta che il fumo viene davvero acceso (pulsante «Test»), configurati per intero PRIMA
/// di essere aggiunti al nodo, e rimossi del tutto allo spegnimento. Così all'avvio e finché «Test» è spento nella scena
/// non c'è nessuna particella né alcuna chiamata SceneKit sui sistemi di particelle (stato «spento» = nessuna emissione).
/// Nessun force-unwrap: se lo sprite non si può creare, il sistema parte comunque con le particelle di default.
final class SmokeVisual {
    let node = SCNNode()

    /// Esiste solo mentre il fumo è acceso.
    private var system: SCNParticleSystem?
    private var active = false
    private var lastLevel: Float = 0
    private var lastPower: Float = 1

    /// Particelle emesse al secondo a pieno livello. Con vita media ~5 s restano meno di ~100 sprite vivi.
    private static let maxBirthRate: CGFloat = 22

    init() {
        node.name = SceneHelpers.ignoreName
    }

    /// Sprite sfumato: bianco al centro, trasparente ai bordi. Restituisce nil se il contesto grafico non è disponibile.
    private static func makePuff() -> NSImage? {
        let w = 64
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let colors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.85),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.35),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.5, 1]) else { return nil }
        let c = CGPoint(x: CGFloat(w) / 2, y: CGFloat(w) / 2)
        ctx.drawRadialGradient(
            gradient, startCenter: c, startRadius: 0,
            endCenter: c, endRadius: CGFloat(w) / 2,
            options: []
        )
        guard let image = ctx.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: w, height: w))
    }

    private static let puff: NSImage? = makePuff()

    /// Costruisce un sistema completamente configurato, con `birthRate = 0` (spento) già impostato.
    private static func makeSystem() -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.loops = true
        if let puff { system.particleImage = puff }
        system.particleLifeSpan = 4.5
        system.particleLifeSpanVariation = 1.2
        system.particleVelocity = 1.4
        system.particleVelocityVariation = 0.3
        system.emittingDirection = SCNVector3(0, 1, 0)   // asse locale del nodo emettitore = direzione dell'ugello
        system.spreadingAngle = 7                         // cono iniziale stretto…
        system.acceleration = SCNVector3(0, 0.10, 0)
        system.particleSize = 0.22
        system.particleSizeVariation = 0.06
        system.particleColor = NSColor(white: 0.88, alpha: 0.30)
        system.particleAngularVelocity = 0.4
        system.particleAngularVelocityVariation = 0.8
        system.blendMode = .alpha
        system.isLightingEnabled = false
        system.isAffectedByGravity = false
        system.isAffectedByPhysicsFields = false
        system.sortingMode = .none
        system.isLocal = false                       // le particelle restano nel mondo dopo l'emissione
        system.writesToDepthBuffer = false

        // Dissolvenza in entrata/uscita e crescita del puff durante la vita della particella.
        let fade = CAKeyframeAnimation()
        fade.values = [0.0, 1.0, 0.7, 0.0]
        fade.keyTimes = [0.0, 0.12, 0.6, 1.0]
        fade.duration = 1.0
        let grow = CAKeyframeAnimation()
        grow.values = [0.35, 1.6, 3.4]                    // …che si espande gradualmente con l'età della particella
        grow.keyTimes = [0.0, 0.5, 1.0]
        grow.duration = 1.0
        system.propertyControllers = [
            .opacity: SCNParticlePropertyController(animation: fade),
            .size: SCNParticlePropertyController(animation: grow)
        ]
        system.birthRate = 0                         // spento fino alla prima accensione
        return system
    }

    /// `level` 0...1: 1 con «Test» attivo, altrimenti il valore del canale DMX «Fumo» della macchina (0 = nessuna emissione).
    /// `power` 0...1 (v4.7): potenza del getto impostata sulla macchina; modula frequenza di emissione, velocità iniziale
    /// (quindi gittata) e dispersione del cono.
    /// Si chiama dal thread di rendering a ogni frame: se non cambia nulla non fa niente.
    func update(level rawLevel: Float, power rawPower: Float = 1) {
        let power = min(max(rawPower, 0), 1)
        let level = rawLevel * power
        let on = level > 0.02

        if !on {
            guard active else { return }             // già spento (o mai acceso): nessuna chiamata a SceneKit
            active = false
            lastLevel = 0
            // Spegnimento immediato: birthRate = 0 e sistema rimosso, così le particelle già emesse spariscono subito.
            system?.birthRate = 0
            node.removeAllParticleSystems()
            system = nil
            return
        }

        if active, abs(level - lastLevel) < 0.01, abs(power - lastPower) < 0.01 { return }
        let s: SCNParticleSystem
        if let existing = system {
            s = existing
        } else {
            s = SmokeVisual.makeSystem()             // configurato per intero prima di entrare nella scena
            node.addParticleSystem(s)
            system = s
        }
        active = true
        lastLevel = level
        lastPower = power
        s.birthRate = SmokeVisual.maxBirthRate * CGFloat(level)
        s.particleVelocity = 0.5 + 1.7 * CGFloat(power)            // gittata: con più potenza il getto arriva più lontano
        s.spreadingAngle = 5 + 4 * CGFloat(power)                  // e si disperde un po' di più
    }
}
