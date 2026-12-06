import SwiftUI

// MARK: - Anteprima circolare di uno slot (4.17)

/// Disco con i colori di uno slot della ruota: pieno con 1 colore, diviso a metà con 2, a spicchi con 3 o più. Gli spicchi
/// seguono `ColorSectors`, cioè lo stesso ordine e la stessa orientazione che usa la vista 3D per dividere il fascio.
struct ColorSlotSwatch: View {
    let colors: [ColorHex]
    var diameter: CGFloat = 22

    var body: some View {
        Canvas { context, size in
            let list = colors.isEmpty ? ["#FFFFFF"] : colors
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 0.75
            let n = list.count
            if n == 1 {
                let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: rect), with: .color(Color(hex: list[0])))
            } else {
                let steps = max(8, 64 / n)
                for k in 0..<n {
                    let range = ColorSectors.range(index: k, of: n)
                    var wedge = Path()
                    wedge.move(to: c)
                    for s in 0...steps {
                        let a = range.start + (range.end - range.start) * Double(s) / Double(steps)
                        wedge.addLine(to: CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y - r * CGFloat(sin(a))))
                    }
                    wedge.closeSubpath()
                    context.fill(wedge, with: .color(Color(hex: list[k])))
                }
            }
            let ring = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            context.stroke(Path(ellipseIn: ring), with: .color(Color.white.opacity(0.45)), lineWidth: 1)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityLabel("Anteprima dello slot")
        .accessibilityValue(colors.joined(separator: ", "))
    }
}

// MARK: - Editor del Color Scroll (4.17)

/// Sotto-sezione «Cambio Colori Automatico (Color Scroll)» della Ruota Colori nella scheda Luci: zona DMX, frequenza massima e
/// curva di velocità a punti (editor comune `ScrollCurveEditor`), più l'ordine dei colori del ciclo e gli avvisi sugli slot.
struct ColorScrollEditor: View {
    @Binding var config: ColorScrollConfig
    /// Slot della ruota: sono i colori del ciclo e servono per avvisare delle sovrapposizioni.
    let slots: [ColorWheelSlot]

    private var orderedSlots: [ColorWheelSlot] { slots.sorted { $0.from < $1.from } }

    private var overlappingSlots: [ColorWheelSlot] {
        slots.filter { max($0.from, config.from) <= min($0.to, config.to) }
    }

    private var warnings: [String] {
        var out: [String] = []
        if slots.isEmpty {
            out.append("La ruota non ha slot: il Color Scroll non ha colori da far scorrere.")
        }
        if !overlappingSlots.isEmpty {
            let names = overlappingSlots.map { "\($0.name) (\($0.from)–\($0.to))" }.joined(separator: ", ")
            out.append("La zona \(config.from)–\(config.to) si sovrappone a questi slot: \(names). Nella zona vale il Color Scroll.")
        }
        return out
    }

    var body: some View {
        ScrollCurveEditor(
            config: $config,
            title: "Cambio Colori Automatico (Color Scroll)",
            symbol: "arrow.triangle.2.circlepath",
            help: "Nella zona DMX scelta la ruota non seleziona più uno slot: scorre da sola attraverso tutti gli slot, nell'ordine dei valori DMX crescenti, a una velocità che dipende dal valore DMX secondo la curva sotto. Un cambio colore = un passo di slot (anche gli slot a mezzo colore o a spicchi).",
            changeNoun: "cambi colore",
            warnings: warnings
        ) {
            cycleRow
        }
    }

    /// Ordine in cui la ruota scorre: gli slot per valore DMX crescente.
    private var cycleRow: some View {
        HStack(spacing: 4) {
            Text("Ciclo").font(.caption).foregroundStyle(.secondary)
            ForEach(orderedSlots) { slot in
                ColorSlotSwatch(colors: slot.colors, diameter: 16)
                    .help("\(slot.name) · DMX \(slot.from)–\(slot.to) · \(slot.kindText)")
            }
            Spacer(minLength: 0)
        }
    }
}
