import SwiftUI

// MARK: - Mini-anteprima del prisma a cerchi concentrici (4.17)

/// Colori dei livelli: gli stessi nella mini-anteprima, nelle righe dell'editor e nel pacchetto per l'IA, così ogni anello
/// si riconosce a colpo d'occhio. Il punto centrale è bianco caldo.
enum PrismPalette {
    static let center = Color(red: 1.0, green: 0.97, blue: 0.82)
    static let levels: [Color] = [
        Color(red: 1.00, green: 0.82, blue: 0.36),      // livello 1: ambra
        Color(red: 0.42, green: 0.84, blue: 1.00),      // livello 2: azzurro
        Color(red: 0.74, green: 0.62, blue: 1.00),      // livello 3: viola
        Color(red: 0.48, green: 0.96, blue: 0.66)       // livello 4: verde
    ]

    /// Colore del livello (−1 = punto centrale).
    static func color(level: Int) -> Color {
        if level < 0 { return center }
        return levels[min(level, levels.count - 1)]
    }
}

/// Piccola anteprima circolare (sfondo nero, sagome luminose) della geometria del prisma: mostra esattamente i punti che il
/// rendering 3D disegna, con gli stessi livelli, le stesse copie e gli stessi sfalsamenti. Si aggiorna a ogni modifica del
/// disegno. Con `spinning` l'insieme dei livelli ruota lentamente (il punto centrale resta fermo), come con il prisma in rotazione.
/// 4.21: il diametro di ogni punto segue la dimensione relativa del suo livello (0,2×…2,5×, 1,0× = dimensione normale): a ogni
/// modifica dello slider i cerchi si ingrandiscono o si rimpiccioliscono subito.
struct PrismLayoutPreview: View {
    let layout: PrismLayout
    var diameter: CGFloat = 148
    var spinning: Bool = false
    /// Velocità dimostrativa dell'anteprima (gradi al secondo), non legata ai giri/min del profilo.
    var spinDegreesPerSecond: Double = 36

    var body: some View {
        ZStack {
            if spinning {
                TimelineView(.animation) { timeline in
                    PrismPreviewCanvas(
                        layout: layout,
                        rotationDeg: timeline.date.timeIntervalSinceReferenceDate * spinDegreesPerSecond
                    )
                }
            } else {
                PrismPreviewCanvas(layout: layout, rotationDeg: 0)
            }
        }
        .frame(width: diameter, height: diameter)
        .background(Color.black)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .accessibilityLabel("Anteprima del prisma")
        .accessibilityValue(layout.summary)
    }
}

/// Disegno vero e proprio (un `Canvas`): guide dei livelli, poi un punto luminoso con alone per ogni sotto-fascio.
private struct PrismPreviewCanvas: View {
    let layout: PrismLayout
    let rotationDeg: Double

    var body: some View {
        Canvas { context, size in
            Self.render(layout: layout, rotationDeg: rotationDeg, context: &context, size: size)
        }
    }

    /// Raggio dei punti alla dimensione normale (1,0×): abbastanza piccolo da non toccarsi (spazio minimo tra due copie vicine
    /// o tra due livelli), ma sempre ben visibile (almeno 2,2 pt).
    static func dotRadius(layout: PrismLayout, outerRadius: CGFloat) -> CGFloat {
        let n = layout.rings.count
        var gap = Double(outerRadius) / Double(max(n, 1))             // distanza tra due livelli (o dal centro)
        for (i, ring) in layout.rings.enumerated() where ring.count >= 2 {
            let r = Double(outerRadius) * PrismLayout.radiusFraction(level: i, of: n)
            gap = min(gap, 2 * r * sin(Double.pi / Double(ring.count)))
        }
        let wanted = CGFloat(gap) * 0.36
        return max(2.2, min(wanted, outerRadius * 0.14))
    }

    /// Raggio di un punto con la sua dimensione relativa (4.21): proporzionale al raggio normale, con un minimo di 0,9 pt
    /// (così anche 0,2× resta visibile) e un massimo che tiene il punto dentro il disco dell'anteprima.
    static func scaledRadius(base: CGFloat, scale: Double, outerRadius: CGFloat) -> CGFloat {
        let wanted = base * CGFloat(scale)
        return max(0.9, min(wanted, outerRadius * 0.42))
    }

    static func render(layout: PrismLayout, rotationDeg: Double, context: inout GraphicsContext, size: CGSize) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let half = min(size.width, size.height) / 2
        let outer = half * 0.78
        let n = layout.rings.count

        // Guide: croce sottile e un cerchio per ogni livello, nel colore del livello.
        var cross = Path()
        cross.move(to: CGPoint(x: c.x - half, y: c.y))
        cross.addLine(to: CGPoint(x: c.x + half, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - half))
        cross.addLine(to: CGPoint(x: c.x, y: c.y + half))
        context.stroke(cross, with: .color(Color.white.opacity(0.07)), lineWidth: 0.5)
        for i in 0..<n {
            let r = outer * CGFloat(PrismLayout.radiusFraction(level: i, of: n))
            let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            context.stroke(Path(ellipseIn: rect), with: .color(PrismPalette.color(level: i).opacity(0.25)), lineWidth: 0.75)
        }

        // Sotto-fasci: alone colorato, nucleo bianco, bordo nel colore del livello. Il diametro segue la dimensione del livello.
        let baseDot = dotRadius(layout: layout, outerRadius: outer)
        let rotation = rotationDeg * Double.pi / 180
        for p in layout.points() {
            let dot = scaledRadius(base: baseDot, scale: p.scale, outerRadius: outer)
            let glow = dot * 2.6
            let angle = p.angle + (p.isCenter ? 0 : rotation)
            let rr = outer * CGFloat(p.radius)
            let x = c.x + rr * CGFloat(sin(angle))
            let y = c.y - rr * CGFloat(cos(angle))
            let tint = PrismPalette.color(level: p.level)
            let spot = CGPoint(x: x, y: y)

            let glowRect = CGRect(x: x - glow, y: y - glow, width: 2 * glow, height: 2 * glow)
            let gradient = Gradient(colors: [tint.opacity(0.7), tint.opacity(0)])
            context.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(gradient, center: spot, startRadius: 0, endRadius: glow)
            )
            let dotRect = CGRect(x: x - dot, y: y - dot, width: 2 * dot, height: 2 * dot)
            context.fill(Path(ellipseIn: dotRect), with: .color(Color.white))
            context.stroke(Path(ellipseIn: dotRect), with: .color(tint), lineWidth: 1)
        }
    }
}
