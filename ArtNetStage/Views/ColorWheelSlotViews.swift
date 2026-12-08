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

// MARK: - Editor del Color Scroll (4.17, rotazione oraria / antioraria e colori coinvolti 4.21)

/// Sotto-sezione «Cambio Colori Automatico (Color Scroll)» della Ruota Colori nella scheda Luci.
///
/// 4.21: tre parti. (1) **Colori coinvolti**: chip con spunta per ogni slot mappato nella ruota (anche mezzi colori e multi-colore):
/// solo i colori spuntati partecipano al ciclo (nessuna selezione salvata = tutti, come nei file ≤ 4.20). (2) **Rotazione oraria
/// (CW)**: zona DMX, frequenza massima e curva di velocità propri; cicla i colori spuntati nell'ordine crescente. (3) **Rotazione
/// antioraria (CCW)**: seconda zona DMX, con frequenza e curva proprie; cicla gli stessi colori nell'ordine inverso. Ogni zona si
/// attiva da sé e usa l'editor comune `ScrollCurveEditor`.
///
/// 4.22: `Equatable` (con `.equatable()` al punto d'uso): si rivaluta solo se cambiano la configurazione o gli slot, non quando si
/// modifica un'altra sezione della fixture.
struct ColorScrollEditor: View, Equatable {
    /// Zona oraria, selezione dei colori e zona antioraria (`config.ccw`).
    @Binding var config: ColorScrollConfig
    /// Slot della ruota: sono i colori del ciclo e servono per avvisare delle sovrapposizioni.
    let slots: [ColorWheelSlot]

    static func == (lhs: ColorScrollEditor, rhs: ColorScrollEditor) -> Bool {
        lhs.config == rhs.config && lhs.slots == rhs.slots
    }

    private var orderedSlots: [ColorWheelSlot] { slots.sorted { $0.from < $1.from } }

    private var ccwBinding: Binding<ColorScrollCCWConfig> {
        Binding(
            get: { config.ccw ?? ColorScrollCCWConfig() },
            set: { config.ccw = $0 }
        )
    }

    private var ccw: ColorScrollCCWConfig { config.ccw ?? ColorScrollCCWConfig() }

    private var anyEnabled: Bool { config.enabled || ccw.enabled }

    private func overlappingSlots(from: Int, to: Int) -> [ColorWheelSlot] {
        slots.filter { max($0.from, from) <= min($0.to, to) }
    }

    /// Avvisi comuni alle due rotazioni: ruota vuota e selezione vuota.
    private var commonWarnings: [String] {
        var out: [String] = []
        if slots.isEmpty {
            out.append("La ruota non ha slot: il Color Scroll non ha colori da far scorrere.")
        } else if config.selectionIsEmpty(among: slots) {
            out.append("Nessun colore è spuntato: il ciclo usa comunque tutti gli slot.")
        }
        return out
    }

    private var clockwiseWarnings: [String] {
        var out = commonWarnings
        let hit = overlappingSlots(from: config.from, to: config.to)
        if !hit.isEmpty {
            let names = hit.map { "\($0.name) (\($0.from)–\($0.to))" }.joined(separator: ", ")
            out.append("La zona \(config.from)–\(config.to) si sovrappone a questi slot: \(names). Nella zona vale il Color Scroll.")
        }
        return out
    }

    private var counterWarnings: [String] {
        var out = commonWarnings
        let hit = overlappingSlots(from: ccw.from, to: ccw.to)
        if !hit.isEmpty {
            let names = hit.map { "\($0.name) (\($0.from)–\($0.to))" }.joined(separator: ", ")
            out.append("La zona \(ccw.from)–\(ccw.to) si sovrappone a questi slot: \(names). Nella zona vale il Color Scroll.")
        }
        if config.enabled && ccw.enabled && max(config.from, ccw.from) <= min(config.to, ccw.to) {
            out.append("La zona antioraria si sovrappone a quella oraria (\(config.from)–\(config.to)): nei valori in comune vale la rotazione oraria.")
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.3)
            Label("Cambio Colori Automatico (Color Scroll)", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.bold())
            Text("Nelle zone DMX scelte la ruota non seleziona più uno slot: scorre da sola attraverso i colori coinvolti, a una velocità che dipende dal valore DMX secondo la curva di ciascuna zona. Un cambio colore = un passo di slot (anche gli slot a mezzo colore o a spicchi). La rotazione oraria (CW) percorre i colori nell'ordine dei valori DMX crescenti, quella antioraria (CCW) nell'ordine inverso.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if anyEnabled && !slots.isEmpty { involvedSection }
            ScrollCurveEditor(
                config: $config,
                title: "Rotazione oraria (CW)",
                symbol: "arrow.clockwise",
                help: "Cicla i colori coinvolti nell'ordine dei valori DMX crescenti, poi ricomincia dal primo.",
                changeNoun: "cambi colore",
                warnings: clockwiseWarnings
            ) {
                cycleRow(clockwise: true)
            }
            ScrollCurveEditor(
                config: ccwBinding,
                title: "Rotazione antioraria (CCW)",
                symbol: "arrow.counterclockwise",
                help: "Cicla gli stessi colori nell'ordine inverso (valori DMX decrescenti), poi ricomincia dall'ultimo.",
                changeNoun: "cambi colore",
                warnings: counterWarnings
            ) {
                cycleRow(clockwise: false)
            }
        }
    }

    // MARK: Colori coinvolti

    private var involvedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Colori coinvolti").font(.caption.bold())
                Text("\(config.cycle(of: slots).count) di \(slots.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Tutti") { config.slotIDs = nil }
                    .controlSize(.small)
                    .disabled(config.slotIDs == nil)
                    .help("Include tutti gli slot della ruota nel ciclo")
            }
            ChipFlowLayout(spacing: 6, rowSpacing: 6) {
                ForEach(orderedSlots) { slot in
                    SelectableChip(
                        title: slot.name,
                        isOn: config.involves(slot),
                        help: "\(slot.name) · DMX \(slot.from)–\(slot.to) · \(slot.kindText). Spunta per includerlo nel ciclo automatico.",
                        action: { config.setInvolved(slot, !config.involves(slot), among: slots) }
                    ) {
                        ColorSlotSwatch(colors: slot.colors, diameter: 14)
                    }
                }
            }
        }
    }

    /// Ordine in cui la ruota scorre: i colori coinvolti per valore DMX crescente (orario) o decrescente (antiorario).
    private func cycleRow(clockwise: Bool) -> some View {
        let cycle = config.cycle(of: slots)
        let shown = clockwise ? cycle : Array(cycle.reversed())
        return HStack(spacing: 4) {
            Text("Ciclo").font(.caption).foregroundStyle(.secondary)
            Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(shown) { slot in
                ColorSlotSwatch(colors: slot.colors, diameter: 16)
                    .help("\(slot.name) · DMX \(slot.from)–\(slot.to) · \(slot.kindText)")
            }
            Spacer(minLength: 0)
        }
    }
}
