import AppKit
import simd

// MARK: - Immagini a spicchi per la macchia a terra (4.17)

/// Immagini della macchia di luce divisa in spicchi di colore (slot della ruota con più colori).
///
/// L'immagine ha le stesse convenzioni dei gobo: riga 0 = bordo superiore, asse X = destra, «alto» dell'immagine = verso +Z del
/// cono. Gli spicchi seguono `ColorSectors` (angolo da +X verso l'alto), quindi coincidono con quelli del cono 3D e con
/// l'anteprima circolare dell'editor. Ogni pixel vale `luminosità di base × colore dello spicchio`.
enum SectorImages {
    /// Aloni radiali già creati (4.22: `NSCache` thread-safe, nessun lucchetto e nessuno svuotamento a mano).
    private static let radialItems: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        return cache
    }()
    /// Lato dell'immagine dell'alone radiale (come `SpotVisual.radialImage`).
    private static let radialSize = 128

    /// Chiave di cache: i colori quantizzati a 8 bit.
    static func key(_ colors: [SIMD3<Float>]) -> String {
        var out = ""
        for c in colors {
            let q = (UInt32(max(0, min(255, c.x * 255))) << 16)
                | (UInt32(max(0, min(255, c.y * 255))) << 8)
                | UInt32(max(0, min(255, c.z * 255)))
            out += String(q, radix: 16) + "."
        }
        return out
    }

    /// Alone radiale (nessun gobo) diviso negli spicchi indicati. Le immagini già create vengono riusate.
    static func radial(_ colors: [SIMD3<Float>]) -> NSImage? {
        let k = key(colors) as NSString
        if let hit = radialItems.object(forKey: k) { return hit }

        guard let image = make(colors: colors, size: radialSize, base: { x, y, size in
            let c = Float(size - 1) / 2
            let dx = (Float(x) - c) / c
            let dy = (Float(y) - c) / c
            return GoboMask.falloff(sqrtf(dx * dx + dy * dy))
        }) else { return nil }

        radialItems.setObject(image, forKey: k)
        return image
    }

    /// Costruisce l'immagine: `base(x, y, lato)` dà la luminosità 0…1 del pixel, i colori la dividono in spicchi.
    static func make(colors: [SIMD3<Float>], size s: Int, base: (Int, Int, Int) -> Float) -> NSImage? {
        guard colors.count >= 2, s > 1,
              let ctx = CGContext(
                data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let raw = ctx.data
        else { return nil }

        let rowBytes = ctx.bytesPerRow
        let p = raw.assumingMemoryBound(to: UInt8.self)
        let c = Float(s - 1) / 2
        let n = colors.count

        func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v * 255 + 0.5))) }

        for y in 0..<s {
            for x in 0..<s {
                let right = (Float(x) - c) / c
                let up = (c - Float(y)) / c
                let k = ColorSectors.index(containing: Double(atan2f(up, right)), of: n)
                let v = base(x, y, s)
                let col = colors[k]
                let i = y * rowBytes + x * 4
                p[i] = byte(col.x * v)
                p[i + 1] = byte(col.y * v)
                p[i + 2] = byte(col.z * v)
                p[i + 3] = 255
            }
        }
        guard let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: s, height: s))
    }
}
