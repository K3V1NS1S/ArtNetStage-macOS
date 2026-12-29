import SwiftUI

// MARK: - Grafico della curva di velocità (4.17, generico dalla 4.18)

/// Anteprima della curva di un effetto automatico (Color Scroll, Alternanza Gobo): asse X = valore DMX dall'inizio alla fine
/// della zona, asse Y = velocità 0 %–100 %. I punti della curva sono i cerchi bianchi; `testDMX` disegna una guida verticale
/// con il valore letto sulla curva.
struct ScrollCurveView<Config: ScrollCurve>: View {
    let config: Config
    var testDMX: Int? = nil
    var height: CGFloat = 124

    var body: some View {
        Canvas { context, size in
            Self.render(config: config, testDMX: testDMX, context: &context, size: size)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .accessibilityLabel("Curva di velocità")
        .accessibilityValue(config.curveText)
    }

    private static func label(_ text: String, size: CGFloat = 9) -> Text {
        Text(text).font(.system(size: size, design: .rounded)).foregroundColor(Color.white.opacity(0.6))
    }

    static func render(config: Config, testDMX: Int?, context: inout GraphicsContext, size: CGSize) {
        let left: CGFloat = 34
        let right: CGFloat = 12
        let top: CGFloat = 10
        let bottom: CGFloat = 20
        let plot = CGRect(x: left, y: top, width: max(size.width - left - right, 10), height: max(size.height - top - bottom, 10))
        let span = Double(max(config.to - config.from, 1))

        func px(_ dmx: Double) -> CGFloat { plot.minX + CGFloat((dmx - Double(config.from)) / span) * plot.width }
        func py(_ percent: Double) -> CGFloat { plot.maxY - CGFloat(percent / 100) * plot.height }

        // Griglia orizzontale (0, 25, 50, 75, 100 %) con le etichette dell'asse Y.
        for step in 0...4 {
            let pct = Double(step) * 25
            let y = py(pct)
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(Color.white.opacity(step == 0 ? 0.28 : 0.10)), lineWidth: 0.5)
            context.draw(label("\(Int(pct)) %"), at: CGPoint(x: plot.minX - 4, y: y), anchor: .trailing)
        }
        // Asse X: DMX iniziale, metà e finale.
        let midDMX = Double(config.from) + span / 2
        for dmx in [Double(config.from), midDMX, Double(config.to)] {
            var tick = Path()
            tick.move(to: CGPoint(x: px(dmx), y: plot.minY))
            tick.addLine(to: CGPoint(x: px(dmx), y: plot.maxY))
            context.stroke(tick, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)
            context.draw(label("\(Int(dmx.rounded()))"), at: CGPoint(x: px(dmx), y: plot.maxY + 9), anchor: .center)
        }

        // Curva: 96 campioni lungo la zona, interpolati come fa la vista 3D.
        let samples = 96
        var curve = Path()
        for i in 0...samples {
            let dmx = Double(config.from) + span * Double(i) / Double(samples)
            let point = CGPoint(x: px(dmx), y: py(config.percent(at: dmx)))
            if i == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
        }
        var area = curve
        area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
        area.closeSubpath()
        context.fill(area, with: .color(Color.accentColor.opacity(0.14)))
        context.stroke(curve, with: .color(Color.accentColor), lineWidth: 1.8)

        // Punti della curva.
        for p in config.points {
            let center = CGPoint(x: px(Double(p.dmx)), y: py(p.percent))
            let dot = CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: dot), with: .color(Color.white))
            context.stroke(Path(ellipseIn: dot), with: .color(Color.accentColor), lineWidth: 1.2)
        }

        // Guida del valore di prova.
        if let t = testDMX {
            let clamped = min(max(Double(t), Double(config.from)), Double(config.to))
            let x = px(clamped)
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: plot.minY))
            guide.addLine(to: CGPoint(x: x, y: plot.maxY))
            context.stroke(guide, with: .color(Color.orange.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            let y = py(config.percent(at: clamped))
            let dot = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: dot), with: .color(Color.orange))
        }
    }
}

// MARK: - Editor generico di un effetto automatico a curva (4.18)

/// Sotto-sezione di un effetto automatico: interruttore, zona DMX, frequenza massima, curva di velocità a punti (aggiungi /
/// modifica / elimina), interpolazione morbida o lineare, anteprima grafica e cursore di prova.
/// La usano «Cambio Colori Automatico (Color Scroll)» della ruota colori e «Alternanza Gobo Automatica».
struct ScrollCurveEditor<Config: ScrollCurve, Extra: View>: View {
    @Binding var config: Config
    let title: String
    let symbol: String
    let help: String
    /// Nome dell'unità di cambio, al plurale: «cambi colore», «cambi gobo».
    let changeNoun: String
    /// Avvisi arancioni (sovrapposizioni, elementi mancanti) mostrati in fondo.
    var warnings: [String] = []
    /// Contenuto specifico dell'effetto, mostrato sotto la zona DMX (per esempio i colori o i gobo del ciclo).
    @ViewBuilder var extra: () -> Extra

    @State private var testPosition = 0.5

    private var testDMX: Int {
        config.from + Int((Double(config.to - config.from) * testPosition).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.3)
            header
            if config.enabled {
                zoneRows
                extra()
                curveSection
                pointsSection
                warningLines
            }
        }
    }

    // MARK: Intestazione

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Label(title, systemImage: symbol)
                    .font(.caption.bold())
                Spacer(minLength: 0)
                Toggle("Attivo", isOn: enabledBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { config.enabled },
            set: { on in
                config.enabled = on
                if on { config.sanitize() }
            }
        )
    }

    // MARK: Zona e frequenza

    private var zoneRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Intervallo DMX").frame(width: 112, alignment: .leading)
                Text("Da")
                IntTextField(value: fromBinding)
                    .frame(width: 52)
                Text("A")
                IntTextField(value: toBinding)
                    .frame(width: 52)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text("Velocità massima").frame(width: 112, alignment: .leading)
                DecimalTextField(value: maxHzBinding, minimum: Config.maxHzRange.lowerBound,
                                 maximum: Config.maxHzRange.upperBound, maxFractionDigits: 2, alignment: .trailing)
                    .frame(width: 64)
                Text("Hz (\(changeNoun) al secondo, al 100 %)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Curva

    private var curveSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Curva di velocità").font(.caption.bold())
                Picker("", selection: $config.smooth) {
                    Text("Morbida").tag(true)
                    Text("Lineare").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .help("Interpolazione tra un punto e il successivo")
                Spacer(minLength: 0)
            }
            ScrollCurveView(config: config, testDMX: testDMX)
            HStack(spacing: 8) {
                Text("Prova").font(.caption).foregroundStyle(.secondary)
                Slider(value: $testPosition, in: 0...1)
                Text(testReadout)
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 190, alignment: .trailing)
            }
        }
    }

    private var testReadout: String {
        let percent = config.percent(at: Double(testDMX))
        let cps = config.changesPerSecond(at: testDMX)
        return "DMX \(testDMX) · \(Config.percentText(percent)) % · \(String(format: "%.2f", cps)) \(changeNoun)/s"
    }

    // MARK: Punti

    private var pointsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Punti della curva (valore DMX → velocità %)").font(.caption.bold())
            ForEach(config.points) { point in
                ScrollCurvePointRow(
                    point: point,
                    canDelete: config.points.count > 1,
                    dmx: pointDMX(point.id),
                    percent: pointPercent(point.id),
                    onDelete: { removePoint(point.id) }
                )
                .equatable()          // 4.22: cambiare un punto rivaluta solo la sua riga
            }
            HStack(spacing: 8) {
                Button("Aggiungi punto") { config.addPointInWidestGap() }
                    .help("Aggiunge un punto a metà del tratto più largo, sulla curva attuale")
                Button("Curva standard") {
                    config.points = Config.defaultPoints(from: config.from, to: config.to)
                }
                .help("Veloce all'inizio, lentissima a metà, veloce alla fine")
                Button("Tutto al 100 %") {
                    config.points = [
                        ScrollCurvePoint(dmx: config.from, percent: 100),
                        ScrollCurvePoint(dmx: config.to, percent: 100)
                    ]
                }
                .help("Velocità costante su tutta la zona")
                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
        .textFieldStyle(.glass)
    }

    /// Toglie un punto della curva (ne resta sempre almeno uno).
    private func removePoint(_ id: UUID) {
        guard config.points.count > 1 else { return }
        config.points.removeAll { $0.id == id }
    }

    // MARK: Avvisi

    @ViewBuilder
    private var warningLines: some View {
        ForEach(warnings, id: \.self) { text in
            Text(text)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Binding

    private var fromBinding: Binding<Int> {
        Binding(
            get: { config.from },
            set: { value in
                config.from = min(max(value, 0), 255)
                if config.to < config.from { config.to = config.from }
                config.sanitize()
            }
        )
    }

    private var toBinding: Binding<Int> {
        Binding(
            get: { config.to },
            set: { value in
                config.to = min(max(value, config.from), 255)
                config.sanitize()
            }
        )
    }

    private var maxHzBinding: Binding<Double> {
        Binding(
            get: { config.maxHz },
            set: { value in
                config.maxHz = min(max(value, Config.maxHzRange.lowerBound), Config.maxHzRange.upperBound)
            }
        )
    }

    private func pointDMX(_ id: UUID) -> Binding<Int> {
        Binding(
            get: { config.points.first { $0.id == id }?.dmx ?? config.from },
            set: { value in
                guard let i = config.points.firstIndex(where: { $0.id == id }) else { return }
                config.points[i].dmx = min(max(value, config.from), config.to)
                config.points.sort { $0.dmx < $1.dmx }
            }
        )
    }

    private func pointPercent(_ id: UUID) -> Binding<Double> {
        Binding(
            get: { config.points.first { $0.id == id }?.percent ?? 100 },
            set: { value in
                guard let i = config.points.firstIndex(where: { $0.id == id }) else { return }
                config.points[i].percent = min(max(value, 0), 100)
            }
        )
    }
}

// MARK: - Riga di un punto della curva (4.22)

/// Riga `DMX → %` di un punto della curva. Struct a sé, `Equatable` (con `.equatable()` nell'elenco): si confronta il punto e
/// la possibilità di eliminarlo; i binding e il blocco `onDelete` lavorano per identificativo sulla configurazione attuale.
struct ScrollCurvePointRow: View, Equatable {
    let point: ScrollCurvePoint
    let canDelete: Bool
    let dmx: Binding<Int>
    let percent: Binding<Double>
    let onDelete: () -> Void

    static func == (lhs: ScrollCurvePointRow, rhs: ScrollCurvePointRow) -> Bool {
        lhs.point == rhs.point && lhs.canDelete == rhs.canDelete
    }

    var body: some View {
        HStack(spacing: 6) {
            Text("DMX").font(.caption).foregroundStyle(.secondary)
            IntTextField(value: dmx)
                .frame(width: 52)
            Text("→").foregroundStyle(.secondary)
            DecimalTextField(value: percent, minimum: 0, maximum: 100, maxFractionDigits: 1, alignment: .trailing)
                .frame(width: 58)
            Text("%").font(.caption).foregroundStyle(.secondary)
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(!canDelete)
            .help("Rimuove il punto (ne resta sempre almeno uno)")
            Spacer(minLength: 0)
        }
        .textFieldStyle(.glass)
    }
}
