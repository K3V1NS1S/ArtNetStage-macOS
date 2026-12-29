import SceneKit
import AppKit
import simd

// MARK: - Utilità

fileprivate func colorKey(_ c: SIMD3<Float>) -> UInt32 {
    func q(_ v: Float) -> UInt32 { UInt32(max(0, min(255, v * 255))) }
    return (q(c.x) << 16) | (q(c.y) << 8) | q(c.z)
}

fileprivate func nsColor(_ c: SIMD3<Float>, scale: Float = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(min(max(c.x * scale, 0), 1)),
        green: CGFloat(min(max(c.y * scale, 0), 1)),
        blue: CGFloat(min(max(c.z * scale, 0), 1)),
        alpha: 1
    )
}

// MARK: - Mappa canali

/// Indici (0-based) dei canali per ruolo, calcolati una sola volta per profilo.
struct ChannelMap {
    var dimmer: Int?
    var red: Int?
    var green: Int?
    var blue: Int?
    var white: Int?
    var wheel: Int?
    var pan: Int?
    var panFine: Int?
    var tilt: Int?
    var tiltFine: Int?
    var speed: Int?
    var strobe: Int?
    var gobo: Int?
    var prism: Int?
    var prismRotation: Int?
    var smoke: Int?
    /// LED di una barra, nell'ordine in cui compaiono i canali (v3.1): il pixel i-esimo usa l'i-esimo canale di ogni ruolo.
    var pixels: [FixtureProfile.PixelChannels] = []
    var colorMode: ColorMode = .rgb
    /// Slot della ruota ordinati per valore DMX crescente = ordine fisico lungo la ruota.
    /// `rgb` è il colore medio dello slot, `colors` quelli dei suoi spicchi (uno solo = colore pieno).
    var wheelSlots: [(from: Int, to: Int, rgb: SIMD3<Float>, colors: [SIMD3<Float>])] = []
    /// Cambio colori automatico (Color Scroll) della ruota in rotazione oraria, se attivo (4.17).
    var colorScroll: ColorScrollConfig?
    /// Color Scroll in rotazione antioraria, se attivo (4.21), e gli indici (in `wheelSlots`) degli slot coinvolti per DMX crescente:
    /// l'oraria li percorre in avanti, l'antioraria al contrario.
    var colorScrollCCW: ColorScrollCCWConfig?
    var colorScrollCycle: [Int] = []
    var goboSlots: [(from: Int, to: Int, mask: GoboMask?)] = []
    /// Alternanza gobo automatica, se attiva (4.18), con gli indici (in `goboSlots`) dei gobo del ciclo per DMX crescente.
    var goboScroll: GoboScrollConfig?
    var goboScrollCycle: [Int] = []
    /// Intervalli di oscillazione del gobo e ampiezza in radianti (4.18).
    var goboShakes: [GoboShakeRange] = []
    var goboShakeAmplitude: Float = 0
    /// Per ogni intervallo di oscillazione, gli indici (in `goboSlots`) dei gobo associati, per DMX crescente (4.21).
    /// Vuoto = nessuna associazione: oscilla il gobo dello slot che contiene il valore DMX.
    var goboShakeTargets: [[Int]] = []

    var hasRGB: Bool { red != nil || green != nil || blue != nil }
    var hasRGBW: Bool { hasRGB || white != nil }

    init(profile: FixtureProfile) {
        func first(_ role: ChannelRole) -> Int? {
            profile.channels.firstIndex(where: { $0.role == role })
        }
        dimmer = first(.dimmer)
        red = first(.red)
        green = first(.green)
        blue = first(.blue)
        white = first(.white)
        wheel = first(.colorWheel)
        pan = first(.pan)
        panFine = first(.panFine)
        tilt = first(.tilt)
        tiltFine = first(.tiltFine)
        speed = first(.panTiltSpeed)
        strobe = first(.strobe)
        gobo = first(.gobo)
        prism = first(.prism)
        prismRotation = first(.prismRotation)
        smoke = first(.smoke)
        pixels = profile.pixelLayout
        colorMode = profile.colorMode
        if let w = wheel {
            wheelSlots = profile.channels[w].wheelSlots
                .sorted { $0.from < $1.from }
                .map { (from: $0.from, to: $0.to, rgb: $0.meanRGB, colors: $0.colors.map { parseHex($0) }) }
            colorScroll = profile.activeColorScroll
            colorScrollCCW = profile.activeColorScrollCCW
            if colorScroll != nil || colorScrollCCW != nil {
                let ids = profile.channels[w].wheelSlots.sorted { $0.from < $1.from }.map { $0.id }
                colorScrollCycle = profile.colorScrollCycle.compactMap { ids.firstIndex(of: $0.id) }
                if colorScrollCycle.isEmpty {
                    colorScroll = nil
                    colorScrollCCW = nil
                }
            }
        }
        if gobo != nil {
            goboSlots = profile.gobos.map {
                (from: $0.from, to: $0.to, mask: GoboMaskCache.mask(for: $0))
            }
            goboShakes = profile.goboShakes
            goboShakeAmplitude = Float(profile.goboShakeAmplitude * Double.pi / 180)
            let slotIDs = profile.gobos.map { $0.id }
            goboShakeTargets = profile.goboShakes.map { range in
                profile.shakeGobos(range).compactMap { slotIDs.firstIndex(of: $0.id) }
            }
            if let scroll = profile.activeGoboScroll {
                let cycle = profile.goboScrollCycle(scroll).map { $0.id }
                let ids = profile.gobos.map { $0.id }
                goboScrollCycle = cycle.compactMap { ids.firstIndex(of: $0) }
                if !goboScrollCycle.isEmpty { goboScroll = scroll }
            }
        }
    }

    /// Indice (nell'ordine della ruota) dello slot che contiene il valore DMX; nil se il valore cade fuori da ogni slot.
    func wheelSlotIndex(for value: Int) -> Int? {
        wheelSlots.firstIndex { value >= $0.from && value <= $0.to }
    }

    /// Oscillazione del gobo al valore DMX del canale Gobo (4.18); nil = il gobo sta fermo.
    func goboShake(for value: Int) -> GoboShakeRange? {
        goboShakes.first { value >= $0.from && value <= $0.to }
    }

    /// Posizione (in `goboShakes`) dell'intervallo di oscillazione che contiene il valore DMX (4.21).
    func goboShakeIndex(for value: Int) -> Int? {
        goboShakes.firstIndex { value >= $0.from && value <= $0.to }
    }

    /// Zona del Color Scroll che contiene il valore DMX (4.21): verso (true = orario) e cambi colore al secondo secondo la curva
    /// di quella zona. Se le due zone si sovrappongono vale quella oraria.
    func colorScrollZone(for value: Int) -> (clockwise: Bool, changesPerSecond: Double)? {
        if let cw = colorScroll, cw.contains(value) { return (true, cw.changesPerSecond(at: value)) }
        if let ccw = colorScrollCCW, ccw.contains(value) { return (false, ccw.changesPerSecond(at: value)) }
        return nil
    }

    /// Maschera attiva al valore DMX del canale Gobo; nil = gobo aperto (nessuna sagomatura).
    func goboMask(for value: Int) -> GoboMask? {
        for s in goboSlots where value >= s.from && value <= s.to { return s.mask }
        return nil
    }
}

// MARK: - Sotto-fasci del prisma (4.17)

/// Posa che determina la direzione dei sotto-fasci: se non cambia, anche i raggi restano gli stessi.
fileprivate struct SubBeamPose: Equatable {
    var origin: SIMD3<Float>
    var head: SIMD4<Float>
    var angle: Float
    var half: Float
    /// 0 = geometria del prisma fisso, 1 = geometria del prisma in rotazione.
    var mode: Int
    var count: Int
}

/// Orientamento, direzione e impatto di un sotto-fascio.
fileprivate struct SubBeamState {
    var q: simd_quatf
    var dir: SIMD3<Float>
    var right: SIMD3<Float>
    var hit: BeamHit?
    var length: Double
}

/// Stato del prisma letto dal canale DMX: spento, inserito fisso o inserito in rotazione.
fileprivate enum PrismState {
    case off, fixed, rotating
}

// MARK: - Cono di luce volumetrico

/// Cono additivo con dissolvenza lungo l'asse (colori per vertice). Asse +Y, apice in origine.
///
/// 4.17: con uno slot della ruota a più colori il cono (con il suo nucleo e, se c'è un gobo, i suoi raggi) si divide in spicchi,
/// uno per colore. Gli spicchi si misurano nel piano X–Z del cono (X = destra dell'immagine, Z = alto) da +X verso +Z, come
/// `ColorSectors`: così coincidono con quelli della macchia a terra e con l'anteprima dell'editor.
final class BeamVisual {
    let node = SCNNode()
    private let outer: SCNNode
    private let inner: SCNNode?
    private let outerMat: SCNMaterial
    private let innerMat: SCNMaterial?
    private let hasCore: Bool
    private var lastKey: UInt32 = .max
    private var lastAngle = -1.0
    private var lastLength = -1.0

    // Modalità gobo: al posto del cono pieno, un fascio di raggi sagomato dalla maschera.
    private var rayNode: SCNNode?
    private var rayMat: SCNMaterial?
    private var shaped = false
    private var goboMask: GoboMask?
    private var rayGrid = 28
    /// Oscillazione del gobo (4.18): angolo dei raggi attorno all'asse del fascio.
    private var shakeAngle: Float = 0

    // Spicchi di colore (4.17): un insieme di nodi per ogni numero di colori usato, creato solo quando serve e poi riusato.
    private var sectorSets: [Int: SectorSet] = [:]
    private var activeSet: SectorSet?

    private static let baseCone: SCNGeometry = makeCone()
    private static let wedgeLock = NSLock()
    private static var wedgeCache: [Int: SCNGeometry] = [:]

    init(core: Bool) {
        let om = BeamVisual.makeMaterial()
        let og = (BeamVisual.baseCone.copy() as? SCNGeometry) ?? BeamVisual.makeCone()
        og.materials = [om]
        let on = SCNNode(geometry: og)
        on.renderingOrder = 100
        outerMat = om
        outer = on
        hasCore = core

        if core {
            let im = BeamVisual.makeMaterial()
            let ig = (BeamVisual.baseCone.copy() as? SCNGeometry) ?? BeamVisual.makeCone()
            ig.materials = [im]
            let inn = SCNNode(geometry: ig)
            inn.renderingOrder = 101
            innerMat = im
            inner = inn
        } else {
            innerMat = nil
            inner = nil
        }

        node.name = SceneHelpers.ignoreName
        node.addChildNode(on)
        if let inner { node.addChildNode(inner) }
        node.isHidden = true
    }

    /// Spicchi di un cono diviso in `count` parti: cono esterno, nucleo (se la fixture lo ha) e, con un gobo, i raggi.
    private final class SectorSet {
        let count: Int
        var outer: [SCNNode] = []
        var outerMats: [SCNMaterial] = []
        var inner: [SCNNode] = []
        var innerMats: [SCNMaterial] = []
        var rays: [SCNNode?] = []
        var rayMats: [SCNMaterial?] = []
        /// Maschera da cui sono stati creati i raggi (nil = raggi non ancora creati).
        var raysFor: GoboMask?

        init(count: Int, core: Bool, parent: SCNNode) {
            self.count = count
            for k in 0..<count {
                let m = BeamVisual.makeMaterial()
                let wedge = BeamVisual.wedge(index: k, count: count)
                let g = (wedge.copy() as? SCNGeometry) ?? wedge
                g.materials = [m]
                let n = SCNNode(geometry: g)
                n.renderingOrder = 100
                n.isHidden = true
                parent.addChildNode(n)
                outer.append(n)
                outerMats.append(m)

                if core {
                    let im = BeamVisual.makeMaterial()
                    let ig = (wedge.copy() as? SCNGeometry) ?? wedge
                    ig.materials = [im]
                    let inn = SCNNode(geometry: ig)
                    inn.renderingOrder = 101
                    inn.isHidden = true
                    parent.addChildNode(inn)
                    inner.append(inn)
                    innerMats.append(im)
                }
            }
        }

        func setVisible(_ visible: Bool, shaped: Bool) {
            for n in outer { n.isHidden = !visible || shaped }
            for n in inner { n.isHidden = !visible || shaped }
            for n in rays { n?.isHidden = !visible || !shaped }
        }

        func removeRays() {
            for n in rays { n?.removeFromParentNode() }
            rays = []
            rayMats = []
            raysFor = nil
        }

        func buildRays(mask: GoboMask, grid: Int, parent: SCNNode) {
            removeRays()
            for k in 0..<count {
                if let source = mask.rays(grid: grid, sector: (index: k, count: count)),
                   let copy = source.copy() as? SCNGeometry {
                    let m = BeamVisual.makeMaterial()
                    copy.materials = [m]
                    let n = SCNNode(geometry: copy)
                    n.renderingOrder = 102
                    n.castsShadow = false
                    n.isHidden = true
                    parent.addChildNode(n)
                    rays.append(n)
                    rayMats.append(m)
                } else {
                    rays.append(nil)
                    rayMats.append(nil)
                }
            }
            raysFor = mask
        }
    }

    private func sectorSet(for count: Int) -> SectorSet {
        if let set = sectorSets[count] { return set }
        let set = SectorSet(count: count, core: hasCore, parent: node)
        sectorSets[count] = set
        return set
    }

    /// Attiva o disattiva la sagomatura gobo.
    /// - `mask == nil`: cono pieno normale.
    /// - `mask` con raggi: il cono pieno sparisce e compare il fascio di raggi della maschera.
    /// - `mask` completamente nera: il fascio non si vede.
    func setGobo(_ mask: GoboMask?, grid: Int) {
        rayNode?.removeFromParentNode()
        rayNode = nil
        rayMat = nil
        for set in sectorSets.values { set.removeRays() }
        goboMask = mask
        rayGrid = grid
        shaped = mask != nil

        if let mask, let source = mask.rays(grid: grid), let copy = source.copy() as? SCNGeometry {
            let m = BeamVisual.makeMaterial()
            copy.materials = [m]
            let n = SCNNode(geometry: copy)
            n.renderingOrder = 102
            n.castsShadow = false
            node.addChildNode(n)
            rayNode = n
            rayMat = m
        }
        applyShake()
        // Forza il riapplicare di scala e colore al prossimo update.
        lastKey = .max
        lastAngle = -1
        lastLength = -1
    }

    /// Oscillazione del gobo (4.18): ruota i raggi della maschera attorno all'asse del fascio. Il cono pieno (nessun gobo) e la
    /// posizione della testa non cambiano mai.
    func setShake(_ angle: Float) {
        guard abs(angle - shakeAngle) > 0.0001 else { return }
        shakeAngle = angle
        applyShake()
    }

    private func applyShake() {
        let q = simd_quatf(angle: shakeAngle, axis: SIMD3<Float>(0, 1, 0))
        rayNode?.simdOrientation = q
        for set in sectorSets.values {
            for n in set.rays { n?.simdOrientation = q }
        }
    }

    /// - Parameters:
    ///   - color: colore medio del fascio (decide anche se il fascio si vede).
    ///   - sectors: colori degli spicchi di uno slot a più colori (almeno 2); nil = fascio di un solo colore, `color`.
    func update(color: SIMD3<Float>, intensity: Float, halfAngleDeg: Double, length: Double, sectors: [SIMD3<Float>]? = nil) {
        let c = color * intensity
        if max(c.x, max(c.y, c.z)) < 0.004 {
            node.isHidden = true
            return
        }
        node.isHidden = false

        // Spicchi di colore: cambiando il numero di colori si passa a un altro insieme di nodi.
        var set: SectorSet?
        if let sectors, sectors.count >= 2 { set = sectorSet(for: sectors.count) }
        if set !== activeSet {
            activeSet?.setVisible(false, shaped: shaped)
            activeSet = set
            lastKey = .max
            lastAngle = -1
            lastLength = -1
        }
        if let set, shaped, let mask = goboMask, set.raysFor !== mask {
            set.buildRays(mask: mask, grid: rayGrid, parent: node)
            applyShake()
            lastKey = .max
            lastAngle = -1
            lastLength = -1
        }
        let split = set != nil
        outer.isHidden = shaped || split
        inner?.isHidden = shaped || split
        rayNode?.isHidden = !shaped || split
        set?.setVisible(true, shaped: shaped)

        if abs(halfAngleDeg - lastAngle) > 0.01 || abs(length - lastLength) > 0.01 {
            lastAngle = halfAngleDeg
            lastLength = length
            let r = Float(length * tan(halfAngleDeg * Double.pi / 180))
            let outerScale = SIMD3<Float>(r, Float(length), r)
            let innerScale = SIMD3<Float>(r * 0.4, Float(length), r * 0.4)
            outer.simdScale = outerScale
            inner?.simdScale = innerScale
            rayNode?.simdScale = outerScale
            if let set {
                for n in set.outer { n.simdScale = outerScale }
                for n in set.inner { n.simdScale = innerScale }
                for n in set.rays { n?.simdScale = outerScale }
            }
        }

        if let set, let sectors {
            var key: UInt32 = 2_166_136_261
            for s in sectors { key = (key ^ colorKey(s * intensity)) &* 16_777_619 }
            if key != lastKey {
                lastKey = key
                for k in 0..<min(set.count, sectors.count) {
                    let tint = sectors[k] * intensity
                    set.outerMats[k].multiply.contents = nsColor(tint, scale: 0.32)
                    if k < set.innerMats.count { set.innerMats[k].multiply.contents = nsColor(tint, scale: 0.6) }
                    if k < set.rayMats.count, let m = set.rayMats[k] { m.multiply.contents = nsColor(tint, scale: 0.85) }
                }
            }
        } else {
            let key = colorKey(c)
            if key != lastKey {
                lastKey = key
                outerMat.multiply.contents = nsColor(c, scale: 0.32)
                innerMat?.multiply.contents = nsColor(c, scale: 0.6)
                rayMat?.multiply.contents = nsColor(c, scale: 0.85)
            }
        }
    }

    func hide() { node.isHidden = true }

    private static func makeMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.white      // modulato dai colori per vertice
        m.multiply.contents = NSColor.black     // tinta + intensità, aggiornata solo se cambia
        m.blendMode = .add                      // blending additivo
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        return m
    }

    /// Assembla una geometria con vertici, colori per vertice e triangoli.
    private static func assemble(vertices: [SCNVector3], colors: [SIMD4<Float>], indices: [Int32]) -> SCNGeometry {
        let vSrc = SCNGeometrySource(vertices: vertices)
        let cData = Data(bytes: colors, count: colors.count * MemoryLayout<SIMD4<Float>>.stride)
        let cSrc = SCNGeometrySource(
            data: cData,
            semantic: .color,
            vectorCount: colors.count,
            usesFloatComponents: true,
            componentsPerVector: 4,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD4<Float>>.stride
        )
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSrc, cSrc], elements: [element])
    }

    /// Cono unitario: anello 0 (y=0, raggio piccolo, luminoso) → anello 5 (y=1, raggio 1, nero).
    private static func makeCone() -> SCNGeometry {
        let segments = 32
        let rings = 6
        var vertices: [SCNVector3] = []
        var colors: [SIMD4<Float>] = []

        for r in 0..<rings {
            let t = Float(r) / Float(rings - 1)
            let radius = 0.03 + 0.97 * t
            let b = powf(1 - t, 1.4)
            for s in 0..<segments {
                let a = Float(s) / Float(segments) * 2 * Float.pi
                vertices.append(SCNVector3(CGFloat(cosf(a) * radius), CGFloat(t), CGFloat(sinf(a) * radius)))
                colors.append(SIMD4<Float>(b, b, b, 1))
            }
        }

        var indices: [Int32] = []
        for r in 0..<(rings - 1) {
            for s in 0..<segments {
                let s2 = (s + 1) % segments
                let a = Int32(r * segments + s)
                let b = Int32(r * segments + s2)
                let c = Int32((r + 1) * segments + s)
                let d = Int32((r + 1) * segments + s2)
                indices += [a, b, c, b, d, c]
            }
        }
        return assemble(vertices: vertices, colors: colors, indices: indices)
    }

    /// Spicchio `index` di `count` dello stesso cono unitario (angoli di `ColorSectors`). Le geometrie si creano una volta sola.
    private static func wedge(index: Int, count: Int) -> SCNGeometry {
        wedgeLock.lock()
        defer { wedgeLock.unlock() }
        let key = count * 16 + index
        if let g = wedgeCache[key] { return g }
        let g = makeWedge(index: index, count: count)
        wedgeCache[key] = g
        return g
    }

    private static func makeWedge(index: Int, count: Int) -> SCNGeometry {
        let segments = max(4, 32 / max(count, 1))
        let rings = 6
        let range = ColorSectors.range(index: index, of: count)
        var vertices: [SCNVector3] = []
        var colors: [SIMD4<Float>] = []

        for r in 0..<rings {
            let t = Float(r) / Float(rings - 1)
            let radius = 0.03 + 0.97 * t
            let b = powf(1 - t, 1.4)
            for s in 0...segments {
                let a = Float(range.start + (range.end - range.start) * Double(s) / Double(segments))
                vertices.append(SCNVector3(CGFloat(cosf(a) * radius), CGFloat(t), CGFloat(sinf(a) * radius)))
                colors.append(SIMD4<Float>(b, b, b, 1))
            }
        }

        let stride = segments + 1
        var indices: [Int32] = []
        for r in 0..<(rings - 1) {
            for s in 0..<segments {
                let a = Int32(r * stride + s)
                let b = Int32(r * stride + s + 1)
                let c = Int32((r + 1) * stride + s)
                let d = Int32((r + 1) * stride + s + 1)
                indices += [a, b, c, b, d, c]
            }
        }
        return assemble(vertices: vertices, colors: colors, indices: indices)
    }
}

// MARK: - Macchia di luce sul pavimento

final class SpotVisual {
    let node = SCNNode()
    private let mat: SCNMaterial
    private let planeNode: SCNNode
    private var lastKey: UInt32 = .max
    private var lastRoll: Float = .nan
    private var maskImage: NSImage?
    // 4.17: macchia divisa in spicchi di colore (slot della ruota con più colori)
    private var goboMask: GoboMask?
    private var sectorActive = false
    private var sectorKey = ""

    private static let radialImage: NSImage = {
        let w = 128
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let colors = [
            CGColor(gray: 1.0, alpha: 1),
            CGColor(gray: 0.55, alpha: 1),
            CGColor(gray: 0.15, alpha: 1),
            CGColor(gray: 0.0, alpha: 1)
        ] as CFArray
        let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.3, 0.7, 1])!
        let center = CGPoint(x: CGFloat(w) / 2, y: CGFloat(w) / 2)
        ctx.drawRadialGradient(
            gradient, startCenter: center, startRadius: 0,
            endCenter: center, endRadius: CGFloat(w) / 2,
            options: [.drawsAfterEndLocation]
        )
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: w, height: w))
    }()

    init() {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = SpotVisual.radialImage
        material.multiply.contents = NSColor.black
        material.blendMode = .add
        material.isDoubleSided = true
        material.writesToDepthBuffer = false

        let plane = SCNPlane(width: 1, height: 1)
        plane.materials = [material]
        let pn = SCNNode(geometry: plane)
        pn.simdEulerAngles = SIMD3<Float>(-Float.pi / 2, 0, 0)   // sdraiato sul pavimento
        pn.renderingOrder = 90
        pn.castsShadow = false
        mat = material
        planeNode = pn
        node.name = SceneHelpers.ignoreName
        node.addChildNode(pn)
        node.isHidden = true
    }

    /// Sagoma la macchia con una maschera gobo (nil = alone radiale normale).
    func setMask(_ mask: GoboMask?) {
        goboMask = mask
        maskImage = mask?.spotImage
        lastRoll = .nan
        if sectorActive {
            sectorKey = ""                          // gli spicchi si ricostruiscono sulla nuova maschera al prossimo update
        } else {
            mat.diffuse.contents = maskImage ?? SpotVisual.radialImage
            if maskImage == nil { planeNode.simdOrientation = simd_quatf(angle: -Float.pi / 2, axis: [1, 0, 0]) }
        }
    }

    /// Immagine della macchia: alone/gobo di un solo colore (tinta data dal materiale) oppure, con uno slot a più colori,
    /// immagine già divisa in spicchi colorati (la tinta del materiale diventa solo intensità).
    private func applySectors(_ sectors: [SIMD3<Float>]?) {
        if let sectors, sectors.count >= 2 {
            let key = SectorImages.key(sectors)
            if sectorActive && key == sectorKey { return }
            sectorActive = true
            sectorKey = key
            lastRoll = .nan
            let image = goboMask?.sectorSpotImage(sectors) ?? SectorImages.radial(sectors)
            mat.diffuse.contents = image ?? maskImage ?? SpotVisual.radialImage
        } else if sectorActive {
            sectorActive = false
            sectorKey = ""
            lastRoll = .nan
            mat.diffuse.contents = maskImage ?? SpotVisual.radialImage
            if maskImage == nil { planeNode.simdOrientation = simd_quatf(angle: -Float.pi / 2, axis: [1, 0, 0]) }
        }
    }

    /// `roll` ruota l'immagine attorno alla normale della macchia (rotazione del gobo rispetto al fascio).
    /// `color` è la tinta: con `sectors` i colori sono già nell'immagine e `color` porta solo l'intensità.
    func update(position: SIMD3<Float>, yaw: Float, diameter: Float, stretch: Float, color: SIMD3<Float>, roll: Float = 0,
                sectors: [SIMD3<Float>]? = nil) {
        if max(color.x, max(color.y, color.z)) < 0.004 {
            node.isHidden = true
            return
        }
        applySectors(sectors)
        node.isHidden = false
        node.simdPosition = position
        node.simdEulerAngles = SIMD3<Float>(0, yaw, 0)
        node.simdScale = SIMD3<Float>(diameter, 1, diameter * stretch)
        if (maskImage != nil || sectorActive), !(abs(roll - lastRoll) < 0.002) {
            lastRoll = roll
            // Prima ruota l'immagine attorno alla propria normale, poi la sdraia sul pavimento.
            planeNode.simdOrientation = simd_quatf(angle: -Float.pi / 2, axis: [1, 0, 0])
                * simd_quatf(angle: roll, axis: [0, 0, 1])
        }
        let key = colorKey(color)
        if key != lastKey {
            lastKey = key
            mat.multiply.contents = nsColor(color, scale: 0.8)
        }
    }

    /// Macchia su una superficie qualsiasi (oggetto, stativo, manichino): il disco si orienta secondo la normale
    /// e si allunga lungo la proiezione del fascio sulla superficie.
    func updateSurface(point: SIMD3<Float>, normal: SIMD3<Float>, dir: SIMD3<Float>,
                       diameter: Float, stretch: Float, color: SIMD3<Float>, sectors: [SIMD3<Float>]? = nil) {
        if max(color.x, max(color.y, color.z)) < 0.004 {
            node.isHidden = true
            return
        }
        applySectors(sectors)
        var n = simd_normalize(normal)
        if simd_dot(n, dir) > 0 { n = -n }
        node.isHidden = false
        node.simdPosition = point + n * 0.012

        var q = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: n)
        let proj = dir - n * simd_dot(dir, n)
        if simd_length(proj) > 1e-4 {
            let p = simd_normalize(proj)
            let z = q.act(SIMD3<Float>(0, 0, 1))
            let angle = atan2f(simd_dot(simd_cross(z, p), n), simd_dot(z, p))
            q = simd_quatf(angle: angle, axis: n) * q
        }
        node.simdOrientation = q
        node.simdScale = SIMD3<Float>(diameter, 1, diameter * stretch)

        if maskImage != nil || sectorActive, !lastRoll.isNaN {
            lastRoll = .nan
            planeNode.simdOrientation = simd_quatf(angle: -Float.pi / 2, axis: [1, 0, 0])
        }
        let key = colorKey(color)
        if key != lastKey {
            lastKey = key
            mat.multiply.contents = nsColor(color, scale: 0.8)
        }
    }

    func hide() { node.isHidden = true }
}

// MARK: - Fixture

/// Punto in cui un fascio incontra il palco o un oggetto.
struct BeamHit {
    var t: Float
    var point: SIMD3<Float>
    var normal: SIMD3<Float>
    var onFloor: Bool
    var floorY: Float
}

/// Raycast verso gli oggetti di scena (manichini, parallelepipedi, stativi): distanza dall'origine del segmento
/// e normale della superficie colpita, oppure nil se il segmento non incontra nulla.
/// Parametri di una fixture durante il «Test Luci» (v2.5).
struct LightTestParams {
    /// Tonalità 0…1: le fixture ricevono tonalità ben distribuite (rapporto aureo) con un offset casuale a ogni attivazione.
    var hue: Double
    var phase: Double
    /// Moltiplicatore di velocità del movimento (circa 0,6…1,4).
    var speed: Double
    /// Ampiezze massime del movimento in gradi (limitate a una frazione della corsa del motore).
    var panDegrees: Double
    var tiltDegrees: Double

    static func random(hue: Double) -> LightTestParams {
        LightTestParams(
            hue: hue - hue.rounded(.down),
            phase: Double.random(in: 0..<(2 * Double.pi)),
            speed: Double.random(in: 0.6...1.4),
            panDegrees: Double.random(in: 30...55),
            tiltDegrees: Double.random(in: 20...35)
        )
    }

    func panAmplitude(range: Double) -> Double { min(panDegrees, range * 0.35) }
    func tiltAmplitude(range: Double) -> Double { min(tiltDegrees, range * 0.30) }

    /// Spostamento normalizzato -1…1 di pan e tilt: tre sinusoidi incommensurabili, quindi fluido e senza ripetizioni evidenti.
    func motion(time: Double) -> (pan: Double, tilt: Double) {
        let t = time * speed
        let pan = 0.50 * sin(t * 0.37 + phase) + 0.32 * sin(t * 0.83 + 1.7 * phase) + 0.18 * sin(t * 1.51 + 0.6 * phase)
        let tilt = 0.50 * sin(t * 0.43 + 2.1 * phase) + 0.30 * sin(t * 0.97 + 0.9 * phase) + 0.20 * sin(t * 1.69 + 1.3 * phase)
        return (pan, tilt)
    }

    /// Colore vivace e saturo (HSB con S = 1, B = 1).
    static func color(hue: Double) -> SIMD3<Float> {
        let h = (hue - hue.rounded(.down)) * 6
        let f = Float(h - h.rounded(.down))
        let q = 1 - f
        switch Int(h) % 6 {
        case 0: return SIMD3<Float>(1, f, 0)
        case 1: return SIMD3<Float>(q, 1, 0)
        case 2: return SIMD3<Float>(0, 1, f)
        case 3: return SIMD3<Float>(0, q, 1)
        case 4: return SIMD3<Float>(f, 0, 1)
        default: return SIMD3<Float>(1, 0, q)
        }
    }
}

typealias BeamOccluder = (_ from: SIMD3<Float>, _ to: SIMD3<Float>) -> (t: Float, normal: SIMD3<Float>)?

final class FixtureRenderer {
    private(set) var fixture: PatchedFixture
    private var stage: StageConfig
    let signature: Int

    /// Nodo con posizione/yaw della luce nel mondo. Il nome è l'UUID della fixture (usato dal hitTest).
    let node = SCNNode()
    /// La macchia sul pavimento vive in coordinate mondo, quindi in un nodo separato.
    let spotNode = SCNNode()
    var nodes: [SCNNode] { [node, spotNode] }

    /// Fornito dal controller: serve a troncare i coni sugli oggetti di scena.
    var occluder: BeamOccluder?

    private let mountNode = SCNNode()
    private let panNode = SCNNode()
    private let tiltNode = SCNNode()
    /// Mappa canali → comportamento. 4.22: `var`, perché cambiando solo intervalli DMX, curve, selezioni di colori o di gobo del
    /// profilo (dati che non toccano nodi né geometria) basta ricalcolarla, senza ricostruire il modello 3D (vedi `updateFixture`).
    private var map: ChannelMap

    private var beams: [BeamVisual] = []
    private var pixelMats: [SCNMaterial] = []
    private var pixelKeys: [UInt32] = []
    private var pixelOffsets: [Float] = []
    private var lensMat: SCNMaterial?
    private var lastLensKey: UInt32 = .max
    private var spot: SpotVisual?
    private var selectionBox: SCNNode?
    private var smoke: SmokeVisual?
    /// Ugello orientabile (4.7): ruota con Pan / Tilt del getto; l'emettitore del fumo ne segue l'asse.
    private var smokeJet: SCNNode?
    private var smokeJetPivot = SIMD3<Float>(0, 0, 0)
    private var smokeScale = SIMD3<Float>(1, 1, 1)

    /// Quota (rispetto alla base della fixture, con segno se appesa) del centro del corpo: posizione del Gumball.
    private(set) var gizmoOffset: Float = 0.2

    // Luce reale (SCNLight spot): illumina oggetti e manichini.
    private var lightNode: SCNNode?
    private var lastLightKey: UInt32 = .max
    private var lastLightIntensity: Float = -1
    private var lightGain: Float = 1400

    /// Se la zona illuminata non coincide con il cono visibile, regola questo fattore.
    private static let lightConeScale = 1.0

    private var curPan = 0.0
    private var curTilt = 0.0
    private var primed = false

    // Ruota colori: posizione continua in "unità di slot" (0 = primo slot) e slot di destinazione.
    private var wheelPos = 0.0
    private var wheelTarget = 0
    private var wheelPrimed = false
    // 4.17: spicchi dello slot in cui la ruota è ferma (nil = un solo colore o ruota in transito) e Color Scroll
    private var curSectors: [SIMD3<Float>]?
    private var scrollPhase = 0.0
    private var scrollActive = false
    /// Verso del Color Scroll in corso (4.21): true = orario (slot per DMX crescente), false = antiorario.
    private var scrollClockwise = true
    /// Velocità della ruota in slot al secondo, e durata massima del transito completo.
    private static let wheelSlotsPerSecond = 14.0
    private static let wheelMaxTransit = 0.7

    // Strobo: fase in periodi (0..<1), apertura per il 30% del periodo.
    private var strobePhase = 0.0
    private static let strobeDuty = 0.3

    // 4.18: alternanza gobo automatica, oscillazione del gobo (solo ottica) e anteprima di un canale
    private var goboScrollPhase = 0.0
    private var goboScrollActive = false
    private var goboScrollStep = 0
    private var shakePhase = 0.0
    private var curShake: Float = 0
    /// Anteprima live di un canale della scheda Luci (4.18): imposta lo stato di tutti gli altri canali a riposo.
    var channelPreview: ChannelPreview?

    // Gobo e prisma
    private var curMask: GoboMask?
    private var lightMask: GoboMask?
    private var prismAngle = 0.0                 // gradi
    private var prismNode: SCNNode?
    private var subBeams: [BeamVisual] = []
    private var subSpots: [SpotVisual] = []
    // 4.17 — prisma a cerchi concentrici: punti dei sotto-fasci per il prisma fisso e per quello in rotazione
    private var prismPointsFixed: [PrismPoint] = []
    private var prismPointsSpin: [PrismPoint] = []
    /// 4.21: dimensione relativa massima delle copie del prisma fisso e di quello in rotazione (allarga la luce spot).
    private var prismMaxScaleFixed = 1.0
    private var prismMaxScaleSpin = 1.0
    /// Cache dei raggi dei sotto-fasci (solo con più di `legacyPrismBeams` copie): posa, istante dell'ultimo calcolo, colore.
    private var subPose: SubBeamPose?
    private var subTraceTime = -1.0
    private var subKey: UInt32 = .max
    private var subShake: Float = 0
    private var subMask: GoboMask?
    private var subCache: [SubBeamState] = []
    /// Fino a questo numero di sotto-fasci (massimo dei file ≤ 4.16) tutto resta come prima: raggi ricalcolati a ogni frame
    /// e luminosità piena per ogni copia.
    private static let legacyPrismBeams = 24
    /// Oltre `legacyPrismBeams` i raggi di una posa invariata si ricalcolano al massimo ogni 0,1 s (oggetti di scena mossi).
    private static let subTraceInterval = 0.1
    private var baseLightOuter: CGFloat = 25
    private var lastLightOuter: CGFloat = -1
    private var lightGainScale: Float = 1
    private static let mainRayGrid = 28
    private static let subRayGrid = 12

    private var pivotHeight: Float = 0.3
    private var lensDistance: Float = 0.27
    private var maxBeamLength = 14.0

    /// Cambia se cambiano profilo, tipo di montaggio o dimensioni (richiede ricostruzione della geometria).
    static func signature(for f: PatchedFixture) -> Int {
        var h = Hasher()
        h.combine(f.profile)
        h.combine(f.mount)
        h.combine(f.dims)
        return h.finalize()
    }

    init(fixture: PatchedFixture, stage: StageConfig) {
        self.fixture = fixture
        self.stage = stage
        self.signature = FixtureRenderer.signature(for: fixture)
        self.map = ChannelMap(profile: fixture.profile)
        build()
    }

    /// Vero se profilo, montaggio e dimensioni sono quelli con cui è stato costruito il modello 3D: in tal caso basta
    /// aggiornare la posizione. Il confronto per uguaglianza è molto più leggero dell'hash dell'intero profilo,
    /// quindi il trascinamento di una luce non appesantisce il thread di rendering.
    ///
    /// 4.19: i nomi (modello, canali, slot di ruota e gobo, parametri QLab) non influiscono sul disegno, quindi cambiarli, ad
    /// esempio digitando nella scheda Luci, non ricostruisce più tutta la geometria del faro: basta aggiornare i dati.
    ///
    /// 4.22: il confronto usa `structuralIdentity`, che oltre ai nomi ignora anche i dati che agiscono solo sul comportamento a
    /// runtime (intervalli DMX di dimmer, strobo, prisma, oscillazione e alternanza del gobo, Color Scroll, escursioni di pan e
    /// tilt): cambiarli non ricostruisce più nodi, materiali e raggi di ogni luce che usa quel profilo.
    func hasSameStructure(as f: PatchedFixture) -> Bool {
        guard fixture.mount == f.mount, fixture.dims == f.dims else { return false }
        if fixture.profile == f.profile { return true }
        return fixture.profile.structuralIdentity == f.profile.structuralIdentity
    }

    func updateFixture(_ f: PatchedFixture) {
        let profileChanged = f.profile != fixture.profile
        fixture = f
        // Stessa struttura ma profilo diverso (intervalli, curve, selezioni): le letture a runtime usano già `fixture.profile`;
        // si rifà solo la mappa canali (le maschere gobo vengono dalla cache per `revision`, nessuna ridecodifica).
        if profileChanged { map = ChannelMap(profile: f.profile) }
        applyPlacement()
        if f.profile.type == .smokeMachine { applySmokeAim() }
    }

    /// Direzione del getto (4.7): Pan (`staticPan`) attorno alla verticale, Tilt (`staticTilt`) sommato all'inclinazione di
    /// serie di 36°. Orienta l'ugello e porta l'emettitore sulla sua punta, con l'asse +Y locale lungo il getto.
    private func applySmokeAim() {
        guard let jet = smokeJet, let emitter = smoke?.node else { return }
        let deg = Float.pi / 180
        let pan = simd_quatf(angle: Float(fixture.staticPan) * deg, axis: SIMD3<Float>(0, 1, 0))
        let tilt = simd_quatf(angle: Float.pi / 5 + Float(fixture.staticTilt) * deg, axis: SIMD3<Float>(1, 0, 0))
        let q = pan * tilt
        jet.simdOrientation = q
        let dir = q.act(SIMD3<Float>(0, 1, 0))
        let sc = smokeScale
        let base = SIMD3<Float>(smokeJetPivot.x * sc.x, smokeJetPivot.y * sc.y, smokeJetPivot.z * sc.z)
        let tip = SIMD3<Float>(dir.x * sc.x, dir.y * sc.y, dir.z * sc.z) * 0.09
        emitter.simdPosition = base + tip
        emitter.simdOrientation = q
    }

    func setStage(_ s: StageConfig) {
        stage = s
        applyPlacement()
        lightNode?.light?.castsShadow = s.beamShadows
    }

    func setSelected(_ selected: Bool) {
        selectionBox?.isHidden = !selected
    }

    /// Centro del corpo nel mondo (dove compare il Gumball).
    var worldCenter: SIMD3<Float> {
        worldBase + SIMD3<Float>(0, gizmoOffset, 0)
    }

    // MARK: Costruzione

    private func build() {
        let body = Self.flatMaterial(white: 0.09)
        let trim = Self.flatMaterial(white: 0.22)

        let profile = fixture.profile
        let dims = fixture.dims
        let def = profile.defaultDims
        let sx = Float(dims.w / def.w)
        let sy = Float(dims.h / def.h)
        let sz = Float(dims.d / def.d)
        let scale = SIMD3<Float>(sx, sy, sz)
        let sr = CGFloat((sx + sz) / 2)

        node.name = fixture.id.uuidString
        node.addChildNode(mountNode)
        mountNode.addChildNode(panNode)
        panNode.addChildNode(tiltNode)

        /// Gruppo con la scala delle dimensioni: la geometria di riferimento resta alle misure predefinite.
        func group(in parent: SCNNode) -> SCNNode {
            let g = SCNNode()
            g.simdScale = scale
            parent.addChildNode(g)
            return g
        }

        var selSize = SIMD3<Float>(Float(dims.w), Float(dims.h), Float(dims.d))
        var selCenter = SIMD3<Float>(0, Float(dims.h) * 0.5, 0)

        switch profile.type {
        case .movingHeadBeam, .movingHeadSpot:
            pivotHeight = 0.30 * sy
            lensDistance = 0.27 * sy
            maxBeamLength = 18
            group(in: mountNode).addChildNode(shape(SCNCylinder(radius: 0.14, height: 0.10), body, at: [0, 0.05, 0]))
            let yoke = group(in: panNode)
            for side: Float in [-1, 1] {
                yoke.addChildNode(shape(
                    SCNBox(width: 0.04, height: 0.30, length: 0.09, chamferRadius: 0.01), trim, at: [side * 0.14, 0.25, 0]))
            }
            tiltNode.simdPosition = [0, pivotHeight, 0]
            group(in: tiltNode).addChildNode(shape(SCNCylinder(radius: 0.11, height: 0.30), body, at: [0, 0.10, 0]))
            addLens(round: 0.085 * sr, at: lensDistance)
            addBeam(core: true, at: [0, lensDistance + 0.005, 0])
            addLight(outerAngle: profile.beamAngle, at: [0, lensDistance + 0.02, 0], range: maxBeamLength)
            let s = SpotVisual()
            spot = s
            spotNode.addChildNode(s.node)
            if map.prism != nil { buildPrism() }
            selCenter = [0, Float(dims.h) * 0.48, 0]

        case .parLED, .wallWash:
            let wash = profile.type == .wallWash
            let rect = profile.bodyShape == .rect
            pivotHeight = 0.12 * sy
            lensDistance = 0.175 * sy
            maxBeamLength = 12

            // Misure di riferimento del corpo (m) alle dimensioni predefinite.
            let yokeHalf: CGFloat = wash ? (rect ? 0.20 : 0.15) : (rect ? 0.115 : 0.11)
            let headR: CGFloat = wash ? 0.11 : 0.085
            let headW: CGFloat = wash ? 0.34 : 0.17
            let headD: CGFloat = 0.17

            group(in: mountNode).addChildNode(shape(
                SCNBox(width: yokeHalf * 2, height: 0.02, length: 0.14, chamferRadius: 0), trim, at: [0, 0.01, 0]))
            let yoke = group(in: panNode)
            for side: Float in [-1, 1] {
                yoke.addChildNode(shape(
                    SCNBox(width: 0.02, height: 0.20, length: 0.06, chamferRadius: 0), trim, at: [side * Float(yokeHalf), 0.11, 0]))
            }
            tiltNode.simdPosition = [0, pivotHeight, 0]
            let head = group(in: tiltNode)
            if rect {
                head.addChildNode(shape(SCNBox(width: headW, height: 0.20, length: headD, chamferRadius: 0.008), body, at: [0, 0.07, 0]))
                addLens(
                    rectWidth: (headW - 0.03) * CGFloat(sx),
                    rectDepth: (headD - 0.03) * CGFloat(sz), at: lensDistance)
            } else {
                head.addChildNode(shape(SCNCylinder(radius: headR, height: 0.20), body, at: [0, 0.07, 0]))
                addLens(round: (headR - 0.015) * sr, at: lensDistance)
            }
            addBeam(core: true, at: [0, lensDistance + 0.005, 0])
            addLight(outerAngle: profile.beamAngle, at: [0, lensDistance + 0.02, 0], range: maxBeamLength)
            let s = SpotVisual()
            spot = s
            spotNode.addChildNode(s.node)
            if map.prism != nil || map.prismRotation != nil { buildPrism() }
            selCenter = [0, Float(dims.h) * 0.39, 0]

        case .ledBar:
            let n = max(1, map.pixels.count)
            let length = Float(dims.w)
            let height = Float(dims.h)
            let thick = Float(dims.d)
            let pitch = max((length - 0.04) / Float(n), 0.005)
            let motor = profile.barMotorized
            pivotHeight = motor ? 0.06 + hypotf(height, thick) / 2 : height / 2 + 0.02
            lensDistance = height / 2 + 0.005
            maxBeamLength = 5
            tiltNode.simdPosition = [0, pivotHeight, 0]
            tiltNode.addChildNode(shape(
                SCNBox(width: CGFloat(length), height: CGFloat(height), length: CGFloat(thick), chamferRadius: 0.005),
                body, at: [0, 0, 0]))
            for i in 0..<n {
                let x = (Float(i) - Float(n - 1) / 2) * pitch
                let g = SCNBox(width: CGFloat(pitch) * 0.8, height: 0.006, length: CGFloat(thick) * 0.625, chamferRadius: 0)
                let m = SCNMaterial()
                m.lightingModel = .constant
                m.diffuse.contents = NSColor(white: 0.1, alpha: 1)
                g.materials = [m]
                let ln = SCNNode(geometry: g)
                ln.simdPosition = [x, height / 2 + 0.001, 0]
                tiltNode.addChildNode(ln)
                pixelMats.append(m)
                pixelOffsets.append(x)
                addBeam(core: false, at: [x, lensDistance, 0])
            }
            pixelKeys = Array(repeating: UInt32.max, count: n)
            if motor {
                // Base e staffe laterali: la barra ruota attorno al proprio asse longitudinale (Tilt).
                mountNode.addChildNode(shape(
                    SCNBox(width: CGFloat(length) + 0.12, height: 0.03, length: CGFloat(max(thick * 1.6, 0.12)), chamferRadius: 0.004),
                    trim, at: [0, 0.015, 0]))
                let armH = pivotHeight + 0.02
                for side: Float in [-1, 1] {
                    panNode.addChildNode(shape(
                        SCNBox(width: 0.025, height: CGFloat(armH), length: 0.06, chamferRadius: 0),
                        trim, at: [side * (length / 2 + 0.03), armH / 2, 0]))
                }
            }
            // Una sola luce per tutta la barra, con il colore medio dei pixel.
            addLight(outerAngle: profile.beamAngle + 20, at: [0, height / 2 + 0.04, 0], range: maxBeamLength)
            if motor {
                let h = pivotHeight + hypotf(height, thick) / 2 + 0.05
                selSize = [length + 0.16, h, max(thick * 1.6, 0.12) + 0.04]
                selCenter = [0, h / 2, 0]
            } else {
                selSize = [length + 0.08, max(0.16, height + 0.1), thick + 0.06]
                selCenter = [0, pivotHeight, 0]
            }

        case .smokeMachine:
            pivotHeight = 0.1
            lensDistance = 0.2
            let g = group(in: mountNode)
            g.addChildNode(shape(SCNBox(width: 0.45, height: 0.22, length: 0.28, chamferRadius: 0.02), body, at: [0, 0.11, 0]))
            // Ugello su un perno alla sua base: Pan / Tilt del getto (4.7) ruotano il perno, quindi modello e fumo insieme.
            let jet = SCNNode()
            let pivot = SIMD3<Float>(0, 0.22 - 0.045 * cosf(Float.pi / 5), 0.12 - 0.045 * sinf(Float.pi / 5))
            jet.simdPosition = pivot
            g.addChildNode(jet)
            jet.addChildNode(shape(SCNCylinder(radius: 0.035, height: 0.09), trim, at: [0, 0.045, 0]))
            smokeJet = jet
            smokeJetPivot = pivot
            smokeScale = scale
            let led = SCNBox(width: 0.03, height: 0.012, length: 0.01, chamferRadius: 0)
            let lm = SCNMaterial()
            lm.lightingModel = .constant
            lm.diffuse.contents = NSColor(srgbRed: 0.1, green: 0.8, blue: 0.3, alpha: 1)
            led.materials = [lm]
            let ledNode = SCNNode(geometry: led)
            ledNode.simdPosition = [-0.15, 0.17, 0.141]
            g.addChildNode(ledNode)

            // Emettitore sulla punta dell'ugello (cilindro inclinato di 36° verso l'avanti), orientato lungo il suo asse.
            let s = SmokeVisual()
            mountNode.addChildNode(s.node)
            smoke = s
            applySmokeAim()
        }

        gizmoOffset = selCenter.y * (fixture.mount == .truss ? -1 : (fixture.mount == .vertical ? 0 : 1))

        // I corpi delle fixture NON proiettano ombra: la luce nasce dentro di loro e si auto-oscurerebbe.
        node.enumerateHierarchy { n, _ in n.castsShadow = false }

        let box = SceneHelpers.wireBox(size: selSize, center: selCenter)
        mountNode.addChildNode(box)
        selectionBox = box

        applyPlacement()
    }

    private func shape(_ g: SCNGeometry, _ m: SCNMaterial, at p: SIMD3<Float>) -> SCNNode {
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        return n
    }

    private static func lensMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor(white: 0.1, alpha: 1)
        return m
    }

    private func addLens(round radius: CGFloat, at y: Float) {
        let cyl = SCNCylinder(radius: radius, height: 0.01)
        let m = Self.lensMaterial()
        cyl.materials = [m]
        let n = SCNNode(geometry: cyl)
        n.simdPosition = [0, y, 0]
        tiltNode.addChildNode(n)
        lensMat = m
    }

    /// Lente rettangolare (PAR / Wall Wash a corpo rettangolare), già scalata sulle dimensioni.
    private func addLens(rectWidth: CGFloat, rectDepth: CGFloat, at y: Float) {
        let box = SCNBox(width: rectWidth, height: 0.01, length: rectDepth, chamferRadius: 0)
        let m = Self.lensMaterial()
        box.materials = [m]
        let n = SCNNode(geometry: box)
        n.simdPosition = [0, y, 0]
        tiltNode.addChildNode(n)
        lensMat = m
    }

    private func addBeam(core: Bool, at p: SIMD3<Float>) {
        let b = BeamVisual(core: core)
        b.node.simdPosition = p
        tiltNode.addChildNode(b.node)
        beams.append(b)
    }

    /// Prisma a cerchi concentrici: un gruppo di sotto-fasci (cono + macchia a terra) attorno all'asse ottico, tanti quanti
    /// ne servono alla geometria più numerosa tra prisma fisso e prisma in rotazione (si mostrano solo quelli della
    /// modalità attiva). Restano nascosti finché il canale Prisma non è attivo.
    private func buildPrism() {
        let profile = fixture.profile
        prismPointsFixed = profile.prismFixedLayout.points()
        prismPointsSpin = profile.prismSpinLayout.points()
        prismMaxScaleFixed = max(prismPointsFixed.map { $0.scale }.max() ?? 1, 1)
        prismMaxScaleSpin = max(prismPointsSpin.map { $0.scale }.max() ?? 1, 1)
        let n = max(prismPointsFixed.count, prismPointsSpin.count, 1)
        let group = SCNNode()
        group.name = SceneHelpers.ignoreName
        group.simdPosition = [0, lensDistance + 0.005, 0]
        tiltNode.addChildNode(group)
        prismNode = group

        for _ in 0..<n {
            let b = BeamVisual(core: false)
            group.addChildNode(b.node)
            subBeams.append(b)

            let s = SpotVisual()
            spotNode.addChildNode(s.node)
            subSpots.append(s)
        }
    }

    /// SCNLight di tipo spot lungo l'asse del fascio (+Y locale). La luce spot punta verso -Z,
    /// quindi il nodo viene ruotato di +90° attorno a X.
    private func addLight(outerAngle: Double, at position: SIMD3<Float>, range: Double) {
        let light = SCNLight()
        light.type = .spot
        light.color = NSColor.white
        light.intensity = 0
        let outer = CGFloat(min(max(outerAngle * Self.lightConeScale, 4), 120))
        baseLightOuter = outer
        lastLightOuter = outer
        light.spotOuterAngle = outer
        light.spotInnerAngle = outer * 0.6
        light.attenuationStartDistance = 1
        light.attenuationEndDistance = CGFloat(range * 1.3)
        light.attenuationFalloffExponent = 1
        // Ombre reali (v3.0): lo spot proietta ombre su palco, pareti e oggetti. Intensità, colore, dimmer e strobo della luce
        // sono già legati ai valori effettivi della fixture (`updateLight`), compresa la modalità «Test Luci».
        light.zNear = 0.3                                       // oltre l'ottica: niente ombre dal corpo della fixture
        light.zFar = CGFloat(range * 1.3)
        light.castsShadow = stage.beamShadows
        light.shadowMode = .forward
        light.shadowRadius = 4                                  // bordi morbidi
        light.shadowSampleCount = 8
        light.shadowBias = 1.5                                  // evita il «shadow acne» su palco e pareti
        light.shadowColor = NSColor(white: 0, alpha: 0.65)
        light.shadowMapSize = CGSize(width: 1024, height: 1024)

        let n = SCNNode()
        n.light = light
        n.simdPosition = position
        n.simdEulerAngles = SIMD3<Float>(Float.pi / 2, 0, 0)
        tiltNode.addChildNode(n)
        lightNode = n

        // I fasci stretti concentrano più luce: guadagno maggiore con angoli piccoli.
        lightGain = 1400 * Float(min(4, max(1, 28 / max(fixture.profile.beamAngle, 1))))
    }

    private static func flatMaterial(white: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = NSColor(white: white, alpha: 1)
        m.specular.contents = NSColor(white: 0.35, alpha: 1)
        return m
    }

    // MARK: Posizionamento

    private static func rad(_ deg: Double) -> Float { Float(deg * Double.pi / 180) }

    private static func mountQuat(_ m: MountOrientation) -> simd_quatf {
        switch m {
        case .floor: return simd_quatf(angle: 0, axis: [1, 0, 0])
        case .truss: return simd_quatf(angle: Float.pi, axis: [1, 0, 0])          // appesa: +Y locale → verso il basso
        case .vertical: return simd_quatf(angle: Float.pi / 2, axis: [1, 0, 0])   // laterale: +Y locale → verso il pubblico (+Z)
        }
    }

    /// `y` della fixture è l'altezza sopra il piano del palco: l'altezza della base si somma qui.
    private var worldBase: SIMD3<Float> {
        SIMD3<Float>(Float(fixture.x), Float(stage.baseHeight + fixture.y), Float(fixture.z))
    }

    private func applyPlacement() {
        node.simdPosition = worldBase
        node.simdEulerAngles = SIMD3<Float>(0, Self.rad(fixture.yaw), 0)
        mountNode.simdOrientation = Self.mountQuat(fixture.mount)
    }

    // MARK: Aggiornamento per frame

    private func slew(_ cur: Double, _ target: Double, speed: Double, dt: Double) -> Double {
        let delta = target - cur
        let eased = delta * min(1, 14 * dt)        // smorzamento esponenziale
        let maxStep = speed * dt                   // limite di velocità dei motori
        return cur + max(-maxStep, min(maxStep, eased))
    }

    /// Punto in cui il fascio incontra il piano del palco (se dentro la pedana) oppure il suolo.
    private func floorHit(origin: SIMD3<Float>, dir: SIMD3<Float>) -> (t: Float, y: Float)? {
        guard dir.y < -0.01 else { return nil }
        let deckY = Float(stage.baseHeight)
        let hw = Float(stage.width) / 2
        let hd = Float(stage.depth) / 2
        if origin.y > deckY {
            let t = (origin.y - deckY) / -dir.y
            let p = origin + dir * t
            if abs(p.x) <= hw && abs(p.z) <= hd { return (t, deckY) }
        }
        if origin.y > 0.001 {
            return (origin.y / -dir.y, 0)
        }
        return nil
    }

    /// Pareti (fondo, sinistra, destra) e soffitto dell'ambiente chiuso (v2.4): intersezione esatta raggio/piano, limitata ai
    /// bordi reali della sala. Il lato frontale (+Z, pubblico) è aperto. Vale solo per i raggi che partono dentro la sala,
    /// così un fascio non può mai uscirne attraversando una superficie.
    private func roomHit(origin: SIMD3<Float>, dir: SIMD3<Float>) -> (t: Float, normal: SIMD3<Float>)? {
        guard stage.environment == .closed else { return nil }
        let hw = Float(stage.roomWidth) / 2
        let hd = Float(stage.roomDepth) / 2
        let top = Float(stage.baseHeight + stage.ceilingHeight)
        let eps: Float = 0.05
        guard abs(origin.x) <= hw + eps, origin.z >= -hd - eps, origin.z <= hd + eps, origin.y <= top + eps else { return nil }

        var best: (t: Float, normal: SIMD3<Float>)? = nil
        func consider(_ t: Float, _ n: SIMD3<Float>, _ inside: (SIMD3<Float>) -> Bool) {
            guard t >= 0 else { return }
            if let b = best, b.t <= t { return }
            if inside(origin + dir * t) { best = (t, n) }
        }
        let tol: Float = 0.001
        // Parete di fondo (z = -hd), normale verso l'interno (+Z).
        if dir.z < -1e-6 {
            consider((-hd - origin.z) / dir.z, SIMD3<Float>(0, 0, 1)) { abs($0.x) <= hw + tol && $0.y <= top + tol }
        }
        // Parete sinistra (x = -hw) e destra (x = +hw).
        if dir.x < -1e-6 {
            consider((-hw - origin.x) / dir.x, SIMD3<Float>(1, 0, 0)) { abs($0.z) <= hd + tol && $0.y <= top + tol }
        }
        if dir.x > 1e-6 {
            consider((hw - origin.x) / dir.x, SIMD3<Float>(-1, 0, 0)) { abs($0.z) <= hd + tol && $0.y <= top + tol }
        }
        // Soffitto (y = top), normale verso il basso.
        if dir.y > 1e-6 {
            consider((top - origin.y) / dir.y, SIMD3<Float>(0, -1, 0)) { abs($0.x) <= hw + tol && abs($0.z) <= hd + tol }
        }
        return best
    }

    /// Raggio lungo l'asse del fascio: restituisce il primo impatto con il palco/suolo o con un oggetto di scena.
    /// Il cono viene poi troncato alla distanza dell'impatto, quindi la luce non attraversa le superfici.
    private func trace(origin: SIMD3<Float>, dir: SIMD3<Float>) -> BeamHit? {
        let maxT = Float(maxBeamLength)
        var best: BeamHit? = nil
        if let h = floorHit(origin: origin, dir: dir), h.t > 0.05, h.t < maxT {
            best = BeamHit(t: h.t, point: origin + dir * h.t, normal: SIMD3<Float>(0, 1, 0), onFloor: true, floorY: h.y)
        }
        // Pareti e soffitto della sala: stesso raycast dei fasci, quindi il cono si ferma al contatto.
        if let r = roomHit(origin: origin, dir: dir), r.t > 0.02, r.t < (best?.t ?? maxT) {
            best = BeamHit(t: r.t, point: origin + dir * r.t, normal: r.normal, onFloor: false, floorY: 0)
        }
        if let occ = occluder {
            let limit = best?.t ?? maxT
            if let o = occ(origin, origin + dir * limit), o.t > 0.05, o.t < limit {
                best = BeamHit(t: o.t, point: origin + dir * o.t, normal: o.normal, onFloor: false, floorY: 0)
            }
        }
        return best
    }

    /// `master` = «Luminosità Generale Luci»: moltiplicatore su luce reale (SCNLight), coni e macchie.
    /// Parametri del «Test Luci» (v2.5): colore, fase e velocità del movimento di questa fixture. Nil = funzionamento normale.
    var lightTest: LightTestParams?

    /// Fine del test: pan/tilt e ruota colori tornano subito ai valori reali del DMX (nessun transito).
    func endLightTest() {
        lightTest = nil
        primed = false
        wheelPrimed = false
        scrollActive = false
        goboScrollActive = false
        strobePhase = 0
    }

    /// Fine dell'anteprima di un canale (4.18): la luce torna subito ai valori reali del DMX, senza transiti.
    func endChannelPreview() {
        channelPreview = nil
        primed = false
        wheelPrimed = false
        scrollActive = false
        goboScrollActive = false
        strobePhase = 0
        shakePhase = 0
        curShake = 0
    }

    /// Buffer DMX sintetico dell'anteprima: solo i canali di questa fixture, il resto resta a 0 (vedi `previewValues`).
    private func previewData(_ preview: ChannelPreview) -> [UInt8] {
        let start = max(fixture.startAddress - 1, 0)
        let values = fixture.profile.previewValues(channelID: preview.channelID, value: preview.value)
        var d = [UInt8](repeating: 0, count: start + values.count)
        for (i, x) in values.enumerated() { d[start + i] = UInt8(min(max(x, 0), 255)) }
        return d
    }

    func update(data: [UInt8]?, dt: Double, time: Double, master: Float) {
        // Test Luci: i canali DMX ricevuti vengono ignorati e sostituiti da valori sintetici (mai scritti nel buffer DMX
        // né nel modello, quindi nessun effetto su Annulla/Ripristina e sullo stato «Modificato»).
        var d = data ?? []
        if let preview = channelPreview {
            d = previewData(preview)                    // 4.18: anteprima di un canale (scheda Luci), ha la precedenza su «Test»
        } else if let test = lightTest, fixture.profile.type != .smokeMachine {
            d = testData(test, time: time)
        }
        let start = fixture.startAddress - 1
        let count = fixture.profile.channelCount

        func ch(_ i: Int?) -> Int? {
            guard let i else { return nil }
            guard i >= 0, i < count else { return 0 }
            let a = start + i
            return (a >= 0 && a < d.count) ? Int(d[a]) : 0
        }

        // Macchina del fumo: nessun fascio, solo emissione di particelle.
        if fixture.profile.type == .smokeMachine {
            // 4.6: «Test» attivo = emissione piena SOLO da questa macchina; altrimenti decide il canale DMX «Fumo»
            // (0 = birthRate 0, nessun fumo).
            let dmxLevel = Float(ch(map.smoke) ?? 0) / 255
            let power = Float(min(max(fixture.smokePower ?? 1, 0), 1))
            smoke?.update(level: lightTest != nil ? 1 : dmxLevel, power: power)
            return
        }

        // Intensità master (lineare) + strobo (valori 0-9 = shutter aperto)
        var intensity: Float = 1
        if let v = ch(map.dimmer) { intensity = fixture.profile.dimmerLevel(for: v) }      // 4.18: intervalli Spenta / Aumenta
        intensity *= strobeLevel(ch(map.strobe), dt: dt)

        // Colore: ruota (con transito fisico) oppure RGB / RGBW (cambio diretto)
        let color = beamColor(ch: ch, dt: dt)

        // Pan / Tilt (8 o 16 bit) con velocità motori. Le barre motorizzate usano solo il tilt.
        if fixture.profile.hasTilt {
            var targetPan = 0.0
            var targetTilt = 0.0
            if let c = ch(map.pan) {
                let norm: Double
                if let f = ch(map.panFine) { norm = Double(c * 256 + f) / 65535 } else { norm = Double(c) / 255 }
                targetPan = (norm - 0.5) * fixture.profile.panRange
            }
            if let c = ch(map.tilt) {
                let norm: Double
                if let f = ch(map.tiltFine) { norm = Double(c * 256 + f) / 65535 } else { norm = Double(c) / 255 }
                targetTilt = (norm - 0.5) * fixture.profile.tiltRange
            }
            if fixture.invertPan { targetPan = -targetPan }
            if fixture.invertTilt { targetTilt = -targetTilt }

            var speed = 300.0
            if let s = ch(map.speed) {
                let n = Double(s) / 255
                speed = 6 + 394 * (1 - n) * (1 - n)     // 0 = veloce, 255 = lentissimo
            }
            if !primed {
                curPan = targetPan
                curTilt = targetTilt
                primed = true
            } else {
                curPan = slew(curPan, targetPan, speed: speed, dt: dt)
                curTilt = slew(curTilt, targetTilt, speed: speed, dt: dt)
            }
        }

        let panDeg = fixture.staticPan + curPan
        let tiltDeg = fixture.staticTilt + curTilt
        panNode.simdEulerAngles = SIMD3<Float>(0, Self.rad(panDeg), 0)
        tiltNode.simdEulerAngles = SIMD3<Float>(Self.rad(tiltDeg), 0, 0)

        // Geometria del fascio nel mondo (per lunghezza del cono e macchia sul pavimento)
        let yawQ = simd_quatf(angle: Self.rad(fixture.yaw), axis: [0, 1, 0])
        let placeQ = yawQ * Self.mountQuat(fixture.mount)
        let headQ = placeQ
            * simd_quatf(angle: Self.rad(panDeg), axis: [0, 1, 0])
            * simd_quatf(angle: Self.rad(tiltDeg), axis: [1, 0, 0])
        let dir = headQ.act(SIMD3<Float>(0, 1, 0))
        let origin = worldBase + placeQ.act(SIMD3<Float>(0, pivotHeight, 0)) + dir * lensDistance

        let half = fixture.profile.beamAngle / 2

        if fixture.profile.type == .ledBar {
            updatePixels(ch: ch, intensity: intensity, half: half, headQ: headQ, placeQ: placeQ, master: master)
            return
        }

        // Occlusione: il cono finisce sul primo palco/oggetto incontrato lungo l'asse del fascio.
        var length = maxBeamLength
        let hit = trace(origin: origin, dir: dir)
        if let h = hit { length = Double(h.t) }

        // Gobo e prisma
        // 4.18: il gobo viene dallo slot scelto dal DMX oppure, nella zona dell'alternanza automatica, cicla da solo; in più
        // può oscillare (solo il disco del gobo: la testa mobile non si muove).
        let goboValue = ch(map.gobo)
        let mask = currentGoboMask(goboValue, dt: dt)
        let shake = goboShakeAngle(goboValue, dt: dt, hasMask: mask != nil)
        let prismState = updatePrism(value: ch(map.prism), rotation: ch(map.prismRotation), dt: dt)
        let prismOn = prismState != .off
        applyMask(mask)
        refreshLight(prismOn: prismOn, half: half,
                     copyScale: prismState == .rotating ? prismMaxScaleSpin : prismMaxScaleFixed)

        let shown = intensity * master
        // 4.17: slot a più colori fermo davanti alla lente → fascio e macchia divisi in spicchi (colori già nelle immagini:
        // la tinta della macchia porta solo l'intensità). La luce reale (illumina oggetti e manichini) usa il colore medio.
        let sectors = curSectors

        if prismOn {
            beams.first?.hide()
            spot?.hide()
            // 4.17: la geometria (livelli concentrici) dipende dalla modalità: prisma fisso oppure in rotazione.
            let spinning = prismState == .rotating
            updateSubBeams(
                points: spinning ? prismPointsSpin : prismPointsFixed,
                mode: spinning ? 1 : 0,
                color: color, sectors: sectors, intensity: shown, half: half,
                headQ: headQ, origin: origin, time: time, shake: shake
            )
            updateLight(color: color, level: shown)
        } else {
            for b in subBeams { b.hide() }
            for s in subSpots { s.hide() }
            subPose = nil                       // alla prossima accensione i raggi dei sotto-fasci si ricalcolano

            beams.first?.setShake(shake)
            beams.first?.update(color: color, intensity: shown, halfAngleDeg: half, length: length, sectors: sectors)
            updateLight(color: color, level: shown)

            if let spot {
                if let h = hit {
                    updateSpot(
                        spot, hit: h, dir: dir, half: half,
                        color: Self.spotTint(color, level: shown, sectors: sectors),
                        right: headQ.act(SIMD3<Float>(1, 0, 0)), sectors: sectors, shake: shake
                    )
                } else {
                    spot.hide()
                }
            }
        }

        if let lm = lensMat {
            let lv = SIMD3<Float>(repeating: 0.1) + color * intensity * 0.9
            let key = colorKey(lv)
            if key != lastLensKey {
                lastLensKey = key
                lm.diffuse.contents = nsColor(lv)
            }
        }
    }

    // MARK: Test Luci

    /// Buffer DMX sintetico per questa fixture: dimmer e shutter aperti, colore vivace, gobo/prisma spenti e, per le teste
    /// mobili, pan/tilt che oscillano in modo fluido (somma di tre sinusoidi con fasi e velocità diverse).
    private func testData(_ t: LightTestParams, time: Double) -> [UInt8] {
        let p = fixture.profile
        let start = max(fixture.startAddress - 1, 0)
        let count = p.channelCount
        var d = [UInt8](repeating: 0, count: start + count)

        func put(_ i: Int?, _ v: Int) {
            guard let i, i >= 0, i < count else { return }
            d[start + i] = UInt8(min(max(v, 0), 255))
        }
        func put16(_ coarse: Int?, _ fine: Int?, norm: Double) {
            let v = Int((min(max(norm, 0), 1) * 65535).rounded())
            if fine != nil {
                put(coarse, v >> 8)
                put(fine, v & 0xFF)
            } else {
                put(coarse, Int((min(max(norm, 0), 1) * 255).rounded()))
            }
        }
        func rgb(_ hue: Double) -> (Int, Int, Int) {
            let c = LightTestParams.color(hue: hue)
            return (Int(c.x * 255), Int(c.y * 255), Int(c.z * 255))
        }

        put(map.dimmer, p.dimmerFullValue)
        put(map.strobe, p.strobeOffFrom)                                  // shutter aperto
        put(map.prism, p.prismOffFrom)                                    // prisma spento
        put(map.gobo, p.openGoboValue)                                    // gobo aperto (fuori dall'alternanza automatica)
        put(map.speed, 0)                                                 // motori alla massima velocità: il movimento è già dolce

        let (r, g, b) = rgb(t.hue)
        put(map.red, r)
        put(map.green, g)
        put(map.blue, b)
        put(map.white, 0)
        if !map.wheelSlots.isEmpty {
            // Il test sceglie uno slot per volta: fuori dalla zona del Color Scroll, se ce n'è almeno uno.
            let cw = map.colorScroll
            let ccw = map.colorScrollCCW
            let steady = map.wheelSlots.filter { !(cw?.contains($0.from) ?? false) && !(ccw?.contains($0.from) ?? false) }
            let pool = steady.isEmpty ? map.wheelSlots : steady
            let k = min(Int(t.hue * Double(pool.count)), pool.count - 1)
            put(map.wheel, pool[k].from)
        }

        // Barre LED multi-pixel: un colore diverso per ogni pixel.
        let layout = map.pixels
        for (i, px) in layout.enumerated() {
            let (pr, pg, pb) = rgb(t.hue + 0.55 * Double(i) / Double(max(layout.count, 1)))
            put(px.r, pr)
            put(px.g, pg)
            put(px.b, pb)
            put(px.w, 0)
        }

        // Movimento fluido attorno alla posizione di puntamento (centro corsa + angoli statici della fixture).
        if p.hasTilt {
            let s = t.motion(time: time)
            if p.panRange > 0 {
                put16(map.pan, map.panFine, norm: 0.5 + s.pan * t.panAmplitude(range: p.panRange) / p.panRange)
            }
            if p.tiltRange > 0 {
                put16(map.tilt, map.tiltFine, norm: 0.5 + s.tilt * t.tiltAmplitude(range: p.tiltRange) / p.tiltRange)
            }
        }
        return d
    }

    // MARK: Colore, strobo

    /// Colore del fascio secondo la modalità del profilo.
    /// - RGB / RGBW: valori dei canali applicati direttamente, senza transizioni.
    /// - Ruota Colori: la ruota si muove fisicamente verso lo slot richiesto e, se non è adiacente,
    ///   attraversa gli slot intermedi mostrandone brevemente i colori.
    private func beamColor(ch: (Int?) -> Int?, dt: Double) -> SIMD3<Float> {
        let white = SIMD3<Float>(1, 1, 1)
        curSectors = nil                       // solo la ruota colori ferma su uno slot a più colori li imposta
        switch map.colorMode {
        case .rgb:
            guard map.hasRGB else { return white }
            return SIMD3<Float>(
                Float(ch(map.red) ?? 0) / 255,
                Float(ch(map.green) ?? 0) / 255,
                Float(ch(map.blue) ?? 0) / 255
            )
        case .rgbw:
            guard map.hasRGBW else { return white }
            let r = Float(ch(map.red) ?? 0) / 255
            let g = Float(ch(map.green) ?? 0) / 255
            let b = Float(ch(map.blue) ?? 0) / 255
            let w = Float(ch(map.white) ?? 0) / 255
            return simd_min(SIMD3<Float>(r + w, g + w, b + w), SIMD3<Float>(repeating: 1))
        case .wheel:
            return wheelColor(value: ch(map.wheel), dt: dt)
        }
    }

    private func wheelColor(value: Int?, dt: Double) -> SIMD3<Float> {
        let slots = map.wheelSlots
        guard !slots.isEmpty else { return SIMD3<Float>(1, 1, 1) }

        // Color Scroll (4.17): nella zona DMX configurata la ruota scorre da sola, alla velocità data dalla curva.
        // 4.21: due zone, oraria (slot coinvolti per DMX crescente) e antioraria (stessi slot, ordine inverso).
        if let v = value, !map.colorScrollCycle.isEmpty, let zone = map.colorScrollZone(for: v) {
            return scrollColor(clockwise: zone.clockwise, changesPerSecond: zone.changesPerSecond, dt: dt)
        }
        if scrollActive {
            // Uscendo dalla zona la ruota riparte dallo slot raggiunto e va verso quello richiesto come una ruota fisica.
            scrollActive = false
            wheelPos = Double(min(max(wheelTarget, 0), slots.count - 1))
            wheelPrimed = true
        }

        // Un valore fuori da ogni slot non sposta la ruota: resta dov'è.
        if let v = value, let idx = map.wheelSlotIndex(for: v) { wheelTarget = idx }
        wheelTarget = min(max(wheelTarget, 0), slots.count - 1)
        let target = Double(wheelTarget)

        if !wheelPrimed {
            wheelPos = target                // all'avvio la ruota è già in posizione, senza transito
            wheelPrimed = true
        } else if wheelPos != target {
            let distance = abs(target - wheelPos)
            // Velocità costante, ma il transito più lungo dura al massimo `wheelMaxTransit` secondi.
            let speed = max(Self.wheelSlotsPerSecond, distance / Self.wheelMaxTransit)
            let step = speed * dt
            if distance <= step {
                wheelPos = target
            } else {
                wheelPos += target > wheelPos ? step : -step
            }
        }

        // Ruota ferma su uno slot: colore medio e, se lo slot ha più colori, spicchi.
        if wheelPos == target { return settledColor(wheelTarget) }

        // Tra due slot la finestra della ruota li mostra entrambi: miscela proporzionale alla posizione
        // (in transito il fascio non è diviso in spicchi).
        let lo = min(max(Int(wheelPos.rounded(.down)), 0), slots.count - 1)
        let hi = min(lo + 1, slots.count - 1)
        let f = Float(wheelPos - Double(lo))
        let a = slots[lo].rgb
        let b = slots[hi].rgb
        return a + (b - a) * f
    }

    /// Colore (medio) dello slot `index` con la ruota ferma; imposta gli spicchi se lo slot ha più colori.
    private func settledColor(_ index: Int) -> SIMD3<Float> {
        let slot = map.wheelSlots[min(max(index, 0), map.wheelSlots.count - 1)]
        curSectors = slot.colors.count >= 2 ? slot.colors : nil
        return slot.rgb
    }

    /// Color Scroll: gli slot coinvolti si susseguono a `cambi al secondo` = frequenza massima × percentuale della curva al valore
    /// DMX attuale, poi si ricomincia. Un cambio colore = un passo di slot, istantaneo. Orario: valori DMX crescenti; antiorario
    /// (4.21): gli stessi slot nell'ordine inverso. Gli slot esclusi dalla selezione non vengono mai mostrati.
    private func scrollColor(clockwise: Bool, changesPerSecond: Double, dt: Double) -> SIMD3<Float> {
        let cycle = map.colorScrollCycle
        let count = cycle.count
        if !scrollActive || scrollClockwise != clockwise {
            // Parte dallo slot in cui si trova la ruota (se non fa parte del ciclo, dal più vicino che ne fa parte). Passando da una
            // zona all'altra la ruota resta sul colore che sta mostrando e riparte nel nuovo verso.
            let current = wheelPrimed ? Int(wheelPos.rounded()) : wheelTarget
            var ascending = 0
            var bestDistance = Int.max
            for (k, slot) in cycle.enumerated() where abs(slot - current) < bestDistance {
                bestDistance = abs(slot - current)
                ascending = k
            }
            scrollPhase = Double(clockwise ? ascending : count - 1 - ascending)
            scrollActive = true
            scrollClockwise = clockwise
        }
        let size = Double(count)
        scrollPhase += changesPerSecond * max(dt, 0)
        scrollPhase = scrollPhase.truncatingRemainder(dividingBy: size)
        if scrollPhase < 0 { scrollPhase += size }
        let step = min(max(Int(scrollPhase), 0), count - 1)
        let index = cycle[clockwise ? step : count - 1 - step]
        wheelTarget = index
        wheelPos = Double(index)
        wheelPrimed = true
        return settledColor(index)
    }

    /// Fattore 0...1 di apertura dello shutter per il frame corrente.
    /// Due intervalli DMX configurabili: «Spento» (shutter aperto, fascio continuo) e «Attivo», dove la frequenza
    /// cresce in modo lineare da 1 Hz (inizio intervallo) a `strobeMaxHz` (fine intervallo). Il lampeggio è integrato sull'intervallo del
    /// frame, così a frequenze alte il visualizzatore mostra l'ampiezza reale invece di perdere i flash per aliasing.
    private func strobeLevel(_ value: Int?, dt: Double) -> Float {
        let p = fixture.profile
        guard let s = value,
              !(s >= p.strobeOffFrom && s <= p.strobeOffTo),          // Spento ha la precedenza
              s >= p.strobeActiveFrom && s <= p.strobeActiveTo else {
            strobePhase = 0
            return 1
        }
        let maxHz = max(p.strobeMaxHz, 0.5)
        let minHz = min(FixtureProfile.strobeMinHz, maxHz)
        let span = Double(max(p.strobeActiveTo - p.strobeActiveFrom, 1))
        let freq = minHz + Double(s - p.strobeActiveFrom) / span * (maxHz - minHz)

        func openTime(_ u: Double) -> Double {      // tempo di apertura cumulato, in periodi
            let whole = u.rounded(.down)
            return whole * Self.strobeDuty + min(u - whole, Self.strobeDuty)
        }
        let u0 = strobePhase
        let u1 = u0 + freq * max(dt, 1e-6)
        let open = (openTime(u1) - openTime(u0)) / (u1 - u0)
        strobePhase = u1 - u1.rounded(.down)
        return Float(min(max(open, 0), 1))
    }

    // MARK: Gobo, prisma

    /// Maschera del gobo (4.18): lo slot scelto dal valore DMX oppure, se il valore cade nella zona dell'alternanza automatica,
    /// i gobo configurati a turno (per DMX crescente, un passo per ogni «cambio» della curva di velocità).
    private func currentGoboMask(_ value: Int?, dt: Double) -> GoboMask? {
        guard let v = value else { goboScrollActive = false; return nil }
        if let scroll = map.goboScroll, scroll.contains(v), !map.goboScrollCycle.isEmpty {
            let count = map.goboScrollCycle.count
            if !goboScrollActive {
                goboScrollActive = true
                // Parte dal gobo che sta già davanti alla lente, se fa parte del ciclo.
                let shown = map.goboScrollCycle.firstIndex { map.goboSlots[$0].mask === curMask } ?? 0
                goboScrollPhase = Double(shown)
            }
            let size = Double(count)
            goboScrollPhase += scroll.changesPerSecond(at: v) * max(dt, 0)
            goboScrollPhase = goboScrollPhase.truncatingRemainder(dividingBy: size)
            if goboScrollPhase < 0 { goboScrollPhase += size }
            goboScrollStep = min(max(Int(goboScrollPhase), 0), count - 1)
            return map.goboSlots[map.goboScrollCycle[goboScrollStep]].mask
        }
        goboScrollActive = false
        // 4.21: un intervallo di oscillazione con gobo associati sceglie lui il gobo (Gobo 1 shake 64–79, Gobo 2 shake 80–95…);
        // senza associazioni il gobo è quello dello slot che contiene il valore, come sempre.
        if let index = map.goboShakeIndex(for: v), index < map.goboShakeTargets.count {
            let targets = map.goboShakeTargets[index]
            if !targets.isEmpty { return shakeMask(targets: targets, value: v) }
        }
        return map.goboMask(for: v)
    }

    /// Gobo mostrato in un intervallo di oscillazione con gobo associati (4.21): se ce n'è uno solo, quello; se l'intervallo è
    /// condiviso, quello tra i selezionati il cui slot contiene il valore DMX, altrimenti quello già davanti alla lente (se fa
    /// parte della selezione), altrimenti il primo per valore DMX.
    private func shakeMask(targets: [Int], value: Int) -> GoboMask? {
        if targets.count == 1 { return map.goboSlots[targets[0]].mask }
        for t in targets {
            let slot = map.goboSlots[t]
            if value >= slot.from && value <= slot.to { return slot.mask }
        }
        if let shown = curMask {
            for t in targets where map.goboSlots[t].mask === shown { return shown }
        }
        return map.goboSlots[targets[0]].mask
    }

    /// Oscillazione del gobo (4.18): angolo (radianti) con cui il disco del gobo ruota avanti e indietro attorno all'asse del
    /// fascio. Riguarda solo l'immagine proiettata, mai la testa mobile (pan/tilt restano quelli del DMX). Senza gobo
    /// sagomato non c'è nulla da far oscillare.
    private func goboShakeAngle(_ value: Int?, dt: Double, hasMask: Bool) -> Float {
        guard hasMask, map.goboShakeAmplitude > 0, let v = value, let range = map.goboShake(for: v) else {
            shakePhase = 0
            curShake = 0
            return 0
        }
        shakePhase = (shakePhase + range.hz(at: v) * max(dt, 0)).truncatingRemainder(dividingBy: 1)
        curShake = Float(sin(2 * Double.pi * shakePhase)) * map.goboShakeAmplitude
        return curShake
    }

    /// Applica (o toglie) la maschera gobo al cono visibile, alla macchia a terra e ai sotto-fasci del prisma.
    private func applyMask(_ mask: GoboMask?) {
        guard curMask !== mask else { return }
        curMask = mask
        beams.first?.setGobo(mask, grid: Self.mainRayGrid)
        spot?.setMask(mask)
        for b in subBeams { b.setGobo(mask, grid: Self.subRayGrid) }
        for s in subSpots { s.setMask(mask) }
    }

    /// Aggiorna la rotazione del prisma e dice in che stato è: spento, inserito fisso o inserito in rotazione
    /// (la geometria dei sotto-fasci dipende dallo stato, vedi `PrismLayout`).
    /// Tre intervalli DMX: Spento (fascio singolo), Fisso (sotto-fasci fermi) e Rotazione, dove la velocità
    /// cresce linearmente da `prismMinRPM` (inizio intervallo) a `prismMaxRPM` (fine intervallo).
    /// Se gli intervalli si sovrappongono vale il primo: Spento, poi Rotazione, poi Fisso.
    /// Con un canale «Prisma rotazione» dedicato, il prisma inserito fisso passa alla geometria «Rotazione» quando quel canale è sopra 0.
    private func updatePrism(value: Int?, rotation: Int?, dt: Double) -> PrismState {
        guard !subBeams.isEmpty else { return .off }
        let p = fixture.profile
        // Canale dedicato alla rotazione (v3.1): 0 = ferma, 1…255 = da velocità minima a massima. Vero se sta girando.
        func spin(_ r: Int?) -> Bool {
            guard let r, r > 0 else { return false }
            let rpm = p.prismMinRPM + (p.prismMaxRPM - p.prismMinRPM) * Double(r - 1) / 254
            prismAngle = (prismAngle + rpm * 6.0 * dt).truncatingRemainder(dividingBy: 360)
            return true
        }
        guard let v = value else {
            // Nessun canale Prisma: con la sola rotazione il prisma è sempre inserito.
            guard rotation != nil else { return .off }
            return spin(rotation) ? .rotating : .fixed
        }
        if v >= p.prismOffFrom && v <= p.prismOffTo { return .off }
        if v >= p.prismRotFrom && v <= p.prismRotTo {
            let span = Double(max(p.prismRotTo - p.prismRotFrom, 1))
            let n = Double(v - p.prismRotFrom) / span
            let rpm = p.prismMinRPM + (p.prismMaxRPM - p.prismMinRPM) * n
            prismAngle += rpm * 6.0 * dt                      // 1 giro/min = 6 gradi/s
            prismAngle = prismAngle.truncatingRemainder(dividingBy: 360)
            return .rotating
        }
        let on = v >= p.prismStaticFrom && v <= p.prismStaticTo
        guard on else { return .off }
        return spin(rotation) ? .rotating : .fixed
    }

    /// Scostamento angolare (gradi) dell'asse dei sotto-fasci del livello più esterno rispetto all'asse ottico; i livelli interni
    /// ne usano la frazione `(i + 1) / n`, il punto centrale zero.
    private func prismRadius(half: Double) -> Double {
        min(30, max(2.5, half * 1.6))
    }

    /// Un SCNLight solo: con il prisma si allarga per coprire la corona di sotto-fasci
    /// (il gobo resta sui coni e sulle macchie, non sulla luce, perché verrebbe stirato).
    private func refreshLight(prismOn: Bool, half: Double, copyScale: Double = 1) {
        guard let light = lightNode?.light else { return }

        let wanted: GoboMask? = prismOn ? nil : curMask
        if lightMask !== wanted {
            lightMask = wanted
            light.gobo?.contents = wanted?.image
        }

        var outer = baseLightOuter
        lightGainScale = 1
        if prismOn {
            // 4.21: le copie più grandi del normale allargano la luce (la semi-apertura di ogni copia è `half × dimensione`).
            outer = CGFloat(min(120, 2 * (prismRadius(half: half) + min(half * copyScale, 80))))
            outer = max(outer, baseLightOuter)
            lightGainScale = Float(min(3, outer / max(baseLightOuter, 1)))
        }
        if abs(outer - lastLightOuter) > 0.01 {
            lastLightOuter = outer
            light.spotOuterAngle = outer
            light.spotInnerAngle = outer * 0.6
        }
    }

    /// Aggiorna i sotto-fasci del prisma: uno per ogni punto della geometria (livelli concentrici + punto centrale).
    /// Il livello `i` di `n` si scosta dall'asse ottico di `i + 1` volte `1/n` dell'apertura massima del prisma; l'intero
    /// disegno ruota con `prismAngle` (il punto centrale resta sull'asse). I sotto-fasci in più della geometria attiva restano nascosti.
    private func updateSubBeams(
        points: [PrismPoint], mode: Int,
        color: SIMD3<Float>, sectors: [SIMD3<Float>]?, intensity: Float, half: Double,
        headQ: simd_quatf, origin: SIMD3<Float>, time: Double, shake: Float = 0
    ) {
        let n = min(points.count, subBeams.count)
        let legacy = Self.legacyPrismBeams
        // Oltre 24 copie sommate in additivo il fascio brucerebbe: la luminosità di ciascuna scende con la radice del rapporto.
        let gain: Float = n > legacy ? Float((Double(legacy) / Double(n)).squareRoot()) : 1
        let shown = intensity * gain
        let base = Float(prismAngle * Double.pi / 180)

        // Fino a 24 sotto-fasci i raggi si ricalcolano a ogni frame (come sempre). Con disegni più grandi, se testa e prisma
        // non si muovono, si riusano per 0,1 s e, se anche colore e gobo sono uguali, non si tocca nulla.
        let pose = SubBeamPose(origin: origin, head: headQ.vector, angle: base, half: Float(half), mode: mode, count: n)
        var key = colorKey(color * shown)
        if let sectors { for s in sectors { key = (key ^ colorKey(s)) &* 16_777_619 } }
        let fresh = abs(time - subTraceTime) < Self.subTraceInterval
        let cached = n > legacy && subPose == pose && subCache.count == n && fresh
        if cached && key == subKey && subMask === curMask && abs(shake - subShake) < 0.0001 { return }

        if !cached {
            let maxDelta = Self.rad(prismRadius(half: half))
            subCache.removeAll(keepingCapacity: true)
            for k in 0..<n {
                let pt = points[k]
                let delta = maxDelta * Float(pt.radius)
                let phi: Float = pt.isCenter ? 0 : base + Float(pt.angle)
                // Prima inclina il sotto-fascio di `delta` verso +Z, poi lo fa ruotare attorno all'asse ottico.
                let subQ = simd_quatf(angle: phi, axis: [0, 1, 0]) * simd_quatf(angle: delta, axis: [1, 0, 0])
                subBeams[k].node.simdOrientation = subQ

                let dir = headQ.act(subQ.act(SIMD3<Float>(0, 1, 0)))
                let right = headQ.act(subQ.act(SIMD3<Float>(1, 0, 0)))
                var length = maxBeamLength
                let hit = trace(origin: origin, dir: dir)
                if let h = hit { length = Double(h.t) }
                subCache.append(SubBeamState(q: subQ, dir: dir, right: right, hit: hit, length: length))
            }
            subPose = pose
            subTraceTime = time
        }
        subKey = key
        subMask = curMask
        subShake = shake

        for k in 0..<n {
            let st = subCache[k]
            // 4.21: ogni copia ha la propria dimensione relativa (livello o punto centrale): semi-apertura del cono e diametro
            // della macchia a terra crescono o calano in proporzione (limite a 80° per tenere finita la tangente).
            let copyHalf = min(half * points[k].scale, 80)
            subBeams[k].setShake(shake)
            subBeams[k].update(color: color, intensity: shown, halfAngleDeg: copyHalf, length: st.length, sectors: sectors)
            if let h = st.hit {
                updateSpot(
                    subSpots[k], hit: h, dir: st.dir, half: copyHalf,
                    color: Self.spotTint(color, level: shown, sectors: sectors), right: st.right, sectors: sectors, shake: shake
                )
            } else {
                subSpots[k].hide()
            }
        }
        if n < subBeams.count {
            for k in n..<subBeams.count {
                subBeams[k].hide()
                subSpots[k].hide()
            }
        }
    }

    /// Tinta della macchia: il colore del fascio per intensità oppure, con gli spicchi (colori già nell'immagine), solo l'intensità.
    private static func spotTint(_ color: SIMD3<Float>, level: Float, sectors: [SIMD3<Float>]?) -> SIMD3<Float> {
        sectors == nil ? color * level : SIMD3<Float>(repeating: level)
    }

    /// Macchia di un fascio sul pavimento o su un oggetto. `right` è l'asse destro dell'immagine del gobo nel mondo.
    private func updateSpot(
        _ spot: SpotVisual, hit h: BeamHit, dir: SIMD3<Float>,
        half: Double, color: SIMD3<Float>, right: SIMD3<Float>, sectors: [SIMD3<Float>]? = nil, shake: Float = 0
    ) {
        let diameter = Float(2 * Double(h.t) * tan(half * Double.pi / 180)) + 0.12
        let falloff = 1 / (1 + 0.05 * h.t)
        if h.onFloor {
            let p = h.point
            let stretch = min(1 / max(abs(dir.y), 0.12), 8)
            let yaw = atan2f(dir.x, dir.z)
            spot.update(
                position: SIMD3<Float>(p.x, h.floorY + 0.012, p.z),
                yaw: yaw,
                diameter: diameter,
                stretch: stretch,
                color: color * falloff,
                roll: (curMask == nil && sectors == nil) ? 0 : goboRoll(dir: dir, right: right, yaw: yaw) + (curMask == nil ? 0 : shake),
                sectors: sectors
            )
        } else {
            let stretch = min(1 / max(abs(simd_dot(dir, h.normal)), 0.12), 8)
            spot.updateSurface(
                point: h.point, normal: h.normal, dir: dir,
                diameter: diameter, stretch: stretch, color: color * falloff, sectors: sectors
            )
        }
    }

    /// Angolo di rotazione dell'immagine del gobo nella macchia a terra, nel riferimento della macchia
    /// (asse X = orizzontale perpendicolare al fascio, asse Y = verso la fixture lungo la proiezione).
    private func goboRoll(dir: SIMD3<Float>, right: SIMD3<Float>, yaw: Float) -> Float {
        let planeX = SIMD3<Float>(cosf(yaw), 0, -sinf(yaw))
        var along = simd_cross(dir, planeX)
        let len = simd_length(along)
        guard len > 1e-4 else { return 0 }
        along /= len
        let a = simd_dot(right, planeX)
        let b = simd_dot(right, along)
        return atan2f(-b, a)
    }

    private func updateLight(color: SIMD3<Float>, level: Float) {
        guard let light = lightNode?.light else { return }
        let target = level * lightGain * lightGainScale
        let key = colorKey(color)
        if key != lastLightKey {
            lastLightKey = key
            light.color = nsColor(color)
        }
        if abs(target - lastLightIntensity) > 2 || ((target == 0) != (lastLightIntensity == 0)) {
            lastLightIntensity = target
            light.intensity = CGFloat(target)
        }
    }

    /// Barra multi-pixel: ogni LED ha i propri canali (R, G, B, eventualmente W) e il proprio cono, troncato
    /// sull'eventuale oggetto che incontra. Con la barra motorizzata il tilt inclina tutti i fasci insieme.
    private func updatePixels(
        ch: (Int?) -> Int?, intensity: Float, half: Double,
        headQ: simd_quatf, placeQ: simd_quatf, master: Float
    ) {
        let layout = map.pixels
        let dir = headQ.act(SIMD3<Float>(0, 1, 0))
        let base = worldBase + placeQ.act(SIMD3<Float>(0, pivotHeight, 0))
        var acc = SIMD3<Float>(repeating: 0)
        for i in 0..<beams.count {
            var r: Float = 0, g: Float = 0, b: Float = 0, w: Float = 0
            if i < layout.count {
                let px = layout[i]
                r = Float(ch(px.r) ?? 0) / 255
                g = Float(ch(px.g) ?? 0) / 255
                b = Float(ch(px.b) ?? 0) / 255
                w = Float(ch(px.w) ?? 0) / 255
            } else {
                r = Float(ch(map.red) ?? 0) / 255
                g = Float(ch(map.green) ?? 0) / 255
                b = Float(ch(map.blue) ?? 0) / 255
                w = Float(ch(map.white) ?? 0) / 255
            }
            let c = simd_min(SIMD3<Float>(r + w, g + w, b + w), SIMD3<Float>(repeating: 1)) * intensity
            acc += c

            let shown = c * master
            var length = maxBeamLength
            if max(shown.x, max(shown.y, shown.z)) > 0.004 {
                let off = i < pixelOffsets.count ? pixelOffsets[i] : 0
                let o = base + headQ.act(SIMD3<Float>(off, lensDistance, 0))
                if let h = trace(origin: o, dir: dir) { length = Double(h.t) }
            }
            beams[i].update(color: shown, intensity: 1, halfAngleDeg: half, length: length)

            if i < pixelMats.count {
                let lv = SIMD3<Float>(repeating: 0.1) + c * 0.9
                let key = colorKey(lv)
                if key != pixelKeys[i] {
                    pixelKeys[i] = key
                    pixelMats[i].diffuse.contents = nsColor(lv)
                }
            }
        }

        let avg = acc / Float(max(beams.count, 1))
        let level = max(avg.x, max(avg.y, avg.z))
        let lightColor = level > 0.001 ? avg / level : SIMD3<Float>(1, 1, 1)
        updateLight(color: lightColor, level: level * master)
    }
}

extension FixtureProfile {
    /// Il profilo privato anche dei dati di solo comportamento (4.22): due profili con la stessa `structuralIdentity` producono lo
    /// stesso modello 3D (nodi, geometria, materiali, raggi, sotto-fasci del prisma) e differiscono al più per come reagiscono ai
    /// valori DMX. Si azzerano soltanto campi che il renderer legge a runtime da `fixture.profile` o dalla `ChannelMap`, mai in
    /// `build()`: escursioni di pan e tilt, intervalli e frequenza dello strobo, intervalli e giri/min del prisma, intervalli del
    /// dimmer, oscillazione e alternanza del gobo, Color Scroll.
    var structuralIdentity: FixtureProfile {
        var p = renderingIdentity
        p.panRange = 0
        p.tiltRange = 0
        p.strobeMaxHz = 0
        p.strobeOffFrom = 0
        p.strobeOffTo = 0
        p.strobeActiveFrom = 0
        p.strobeActiveTo = 0
        p.prismOffFrom = 0
        p.prismOffTo = 0
        p.prismStaticFrom = 0
        p.prismStaticTo = 0
        p.prismRotFrom = 0
        p.prismRotTo = 0
        p.prismMinRPM = 0
        p.prismMaxRPM = 0
        p.dimmerRanges = nil
        p.goboShakes = []
        p.goboShakeAmplitude = 0
        p.goboScroll = nil
        p.qlabPrefix = nil
        p.channels = p.channels.map { (channel: ChannelDefinition) -> ChannelDefinition in
            var c = channel
            c.colorScroll = nil
            return c
        }
        return p
    }

    /// Il profilo privato dei soli testi (4.19): nome del modello, nomi dei canali, degli slot colore e dei gobo, parametri QLab
    /// e nome del file d'origine del gobo. Due profili con la stessa `renderingIdentity` producono lo stesso modello 3D.
    var renderingIdentity: FixtureProfile {
        var p = self
        p.modelName = ""
        p.channels = channels.map { (channel: ChannelDefinition) -> ChannelDefinition in
            var c = channel
            c.name = ""
            c.qlabParam = nil
            c.wheelSlots = channel.wheelSlots.map { (slot: ColorWheelSlot) -> ColorWheelSlot in
                var t = slot
                t.name = ""
                return t
            }
            return c
        }
        p.gobos = gobos.map { (slot: GoboSlot) -> GoboSlot in
            var g = slot
            g.name = ""
            g.sourceName = nil
            return g
        }
        return p
    }
}
