import SwiftUI
import AppKit

/// Anteprima compatta del Teleprompter (v4.16), sincronizzata con la testina audio.
///
/// Mostra lo schermo del Video Stage in scala, **con le proporzioni del «Formato Schermo» scelto** (16:9, 4:3, 21:9, 16:10,
/// 9:16 o pixel manuali): il testo unico scorre dal basso verso l'alto esattamente come lo calcola lo script QLab (stessa
/// `QLabTelePlan`: stesse righe a schermo dopo l'a-capo Fill / Fit, stessa riga di lettura, stessa velocità regione per
/// regione e moltiplicatore di velocità della regione, stesso anticipo). Durante la regione Annotazioni compaiono, in
/// ambra e centrate, le Annotazioni Pre-Testo; prima dell'inizio del Text Cue e dopo la sua fine lo schermo è nero.
///
/// **4.25.** Tolta la fascia che evidenziava la riga di lettura e la differenza di tono tra riga attiva, righe future e righe
/// passate (e con esse il selettore «Colore testo attivo»): ogni riga ha il suo font, corpo e colore (testo, accordi, tratti
/// colorati a mano), come in QLab, dove il Text Cue è un unico blocco. Le posizioni vengono da `plan.rowTops` (righe di
/// altezza diversa, righe-spaziatore dell'interlinea). Sopra lo schermo si possono sovrapporre tre griglie indipendenti
/// (terzi, diagonali, mediane): linee sottili semitrasparenti, senza gesti, che non coprono il testo né bloccano i clic.
///
/// Sopra lo schermo c'è la barra del font (− / + / cursore / campo numerico): cambia lo stesso valore che finisce nel
/// progetto e nello script, e l'anteprima si ridisegna subito.
///
/// 4.20: osserva solo `QLabTeleprompterStore` (non l'intero modello QLab): il piano arriva dal calcolo in background e la
/// testina dal `QLabClock`, quindi né il testo né il tempo ridisegnano il resto della finestra.
struct QLabTelePreview: View {
    @ObservedObject var teleprompter: QLabTeleprompterStore
    /// Orologio di riproduzione: lo osserva solo lo schermo dell'anteprima (vedi `QLabTelePreviewScreen`).
    let clock: QLabClock
    /// Griglie sovrapposte (4.25): si possono accendere insieme; la scelta si ricorda tra un avvio e l'altro.
    @AppStorage("qlabPreviewGridThirds") private var gridThirds = false
    @AppStorage("qlabPreviewGridDiagonals") private var gridDiagonals = false
    @AppStorage("qlabPreviewGridMedians") private var gridMedians = false

    private static let fontFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .none
        f.allowsFloats = false
        f.minimum = 12
        f.maximum = 300
        return f
    }()

    private var fontBinding: Binding<Double> {
        Binding<Double>(
            get: { teleprompter.effectiveFont },
            set: { teleprompter.setFontSize($0) }
        )
    }

    var body: some View {
        let plan = teleprompter.plan
        let geometry = plan.geometry
        let maxWidth = min(460, 340 * geometry.aspect)
        VStack(alignment: .leading, spacing: 6) {
            header(plan)
            fontBar(plan)
            gridBar
            QLabTelePreviewScreen(plan: plan,
                                  clock: clock,
                                  lyricsColor: teleprompter.color.color,
                                  chordsColor: teleprompter.chordsColor.color,
                                  background: teleprompter.textBackground,
                                  holdLast: teleprompter.holdLastText,
                                  fontSize: plan.fontSize,
                                  styledText: teleprompter.styledText,
                                  styledAnnotations: teleprompter.styledAnnotations,
                                  grids: QLabPreviewGrids(thirds: gridThirds, diagonals: gridDiagonals, medians: gridMedians))
                .aspectRatio(geometry.aspect, contentMode: .fit)
                .frame(maxWidth: maxWidth)
        }
    }

    private func header(_ plan: QLabTelePlan) -> some View {
        HStack(spacing: 6) {
            Label("Anteprima Teleprompter", systemImage: "play.rectangle")
                .font(.caption.bold())
            Text("\(teleprompter.screen.summary) · \(plan.geometry.mode.title) · segue la testina: premi Play o sposta il righello della forma d'onda")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
    }

    /// Griglie di guida sull'anteprima (4.25): tre interruttori indipendenti.
    private var gridBar: some View {
        HStack(spacing: 6) {
            Text("Griglie")
                .font(.caption)
            gridToggle("Terzi", symbol: "square.grid.3x3", tint: QLabPreviewGrids.thirdsTint, isOn: $gridThirds,
                       help: "Terzi: due linee verticali e due orizzontali che dividono lo schermo in nove parti uguali")
            gridToggle("Diagonali", symbol: "multiply.square", tint: QLabPreviewGrids.diagonalsTint, isOn: $gridDiagonals,
                       help: "Diagonali: le due linee da un angolo all'altro dello schermo")
            gridToggle("Mediane", symbol: "plus.square", tint: QLabPreviewGrids.mediansTint, isOn: $gridMedians,
                       help: "Mediane laterali: la linea verticale e la linea orizzontale centrali")
            Text("sovrapposte all'anteprima, semitrasparenti: non coprono il testo")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
    }

    private func gridToggle(_ title: String, symbol: String, tint: Color, isOn: Binding<Bool>, help: String) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Label(title, systemImage: symbol).font(.caption2)
            }
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .help(help)
    }

    /// Barra rapida del corpo del font: stesso valore del progetto e dello script (in pt = pixel dello stage).
    private func fontBar(_ plan: QLabTelePlan) -> some View {
        let screenRows = plan.geometry.screenRows(fontSize: plan.fontSize)
        return HStack(spacing: 6) {
            Text("Font")
                .font(.caption)
            Button { teleprompter.nudgeFont(by: -2) } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(GlassButtonStyle())
            .controlSize(.small)
            .help("Riduci il font di 2 pt")
            Slider(value: fontBinding, in: 12...300, step: 1)
                .frame(width: 170)
            Button { teleprompter.nudgeFont(by: 2) } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(GlassButtonStyle())
            .controlSize(.small)
            .help("Aumenta il font di 2 pt")
            TextField("pt", value: fontBinding, formatter: Self.fontFormatter)
                .textFieldStyle(.roundedBorder)
                .plainTextInput()                       // 4.23
                .multilineTextAlignment(.trailing)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 56)
                .help("Corpo del font in pt (1 pt = 1 px dello stage), da 12 a 300. Invio per confermare.")
            Text("pt · \(screenRows) righe per schermo · \(plan.rows.count) righe di testo")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// Lo schermo in scala. Osserva solo l'orologio (60 aggiornamenti al secondo): il piano arriva già calcolato.
private struct QLabTelePreviewScreen: View {
    let plan: QLabTelePlan
    @ObservedObject var clock: QLabClock
    /// Colore di base delle righe di testo e di accordi (4.25).
    let lyricsColor: Color
    let chordsColor: Color
    /// Sfondo del testo (4.26): un rettangolo dietro ogni riga, largo quanto la riga (spazi iniziali compresi), come lo
    /// disegna QLab con `rgbaBackgroundColor`; trasparente = nessun rettangolo.
    let background: QLabTextBackground
    /// 4.27: dopo l'ultima regione il testo resta fermo e visibile fino a fine canzone.
    let holdLast: Bool
    let fontSize: Double
    /// Righe con colori parziali e allineamento (4.24), già calcolate fuori dal ciclo a 60 Hz.
    let styledText: QLabStyledRows
    let styledAnnotations: QLabStyledRows
    let grids: QLabPreviewGrids

    var body: some View {
        let t = clock.time
        let rawPhase = plan.phase(at: t)
        let phase: QLabTelePhase = (holdLast && rawPhase == .finished) ? .text : rawPhase
        let row = plan.row(at: t)
        let label = infoLabel(time: t, phase: phase)
        let frameText = "\(Int(plan.geometry.width.rounded())) × \(Int(plan.geometry.height.rounded())) · \(plan.geometry.mode.title)"
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawGuides(&context, size: size)
                if phase == .annotation {
                    drawAnnotation(&context, size: size)
                } else if phase == .text {
                    drawRows(&context, size: size, position: row)
                }
            }
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.72))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
        }
        .background(Color.black)
        .overlay(alignment: .bottomTrailing) {
            Text(frameText)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.45))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
        }
        .overlay(QLabPreviewGridOverlay(grids: grids).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    /// `MM:SS.cc · Strofa 1 · ↑ 0.32 righe/s` oppure `· ferma`, con le fasi prima / dopo il Text Cue.
    private func infoLabel(time: Double, phase: QLabTelePhase) -> String {
        guard plan.isPlayable else { return "nessuna regione cantata con testo" }
        let stamp = QLabTime.format(time)
        switch phase {
        case .waiting:
            if let a = plan.annotation { return "\(stamp) · in attesa · annotazioni a \(QLabTime.format(a.begin))" }
            return "\(stamp) · in attesa"
        case .annotation:
            return "\(stamp) · annotazioni pre-testo · il testo parte a \(QLabTime.format(plan.mainStart))"
        case .finished:
            return "\(stamp) · fine del Text Cue"
        case .text:
            let current = plan.segment(at: time)
            if holdLast && time >= plan.endTime { return "\(stamp) · ultimo testo fermo fino a fine canzone" }
            let region: String = current?.label ?? "fuori dalle regioni cantate"
            let multiplier: String = current.map { String(format: " ×%.2f", $0.speed) } ?? ""
            let speed = plan.speed(at: time)
            var motion = "ferma"
            if speed > 0.0001 {
                motion = String(format: "↑ %.2f righe/s", speed)
            } else if speed < -0.0001 {
                motion = String(format: "↓ %.2f righe/s (riallineamento)", abs(speed))
            }
            return "\(stamp) · \(region)\(multiplier) · \(motion)"
        }
    }

    /// Margini della larghezza utile (Fill = ai bordi, Fit = più dentro): linee tratteggiate appena visibili.
    private func drawGuides(_ context: inout GraphicsContext, size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let fraction = plan.geometry.wrapWidth / max(plan.geometry.width, 1)
        let inset = size.width * CGFloat((1 - fraction) / 2)
        let xs: [CGFloat] = [inset, size.width - inset]
        for x in xs {
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(Color.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    /// Annotazioni Pre-Testo: righe centrate in ambra nel mezzo dello schermo.
    private func drawAnnotation(_ context: inout GraphicsContext, size: CGSize) {
        guard let a = plan.annotation, size.height > 1 else { return }
        let scale = size.height / CGFloat(plan.geometry.height)
        let rowH = CGFloat(plan.unitPx) * scale
        guard rowH > 0.5 else { return }
        let fontPt = max(CGFloat(fontSize) * scale, 5)
        let tone = QLabRGB.annotationAmber.color
        let top = size.height / 2 - CGFloat(a.rows.count) * rowH / 2
        let colored = styledAnnotations.hasColors && styledAnnotations.rows.count == a.rows.count
        let place = placement(for: styledAnnotations.alignment, size: size)
        for (i, line) in a.rows.enumerated() {
            if line.isEmpty { continue }
            let y = top + (CGFloat(i) + 0.5) * rowH
            let styled: Text
            if colored {
                styled = coloredLine(styledAnnotations.rows[i], colors: styledAnnotations.colors, fontPt: fontPt,
                                     family: plan.lyricsFamily, base: tone)
            } else {
                styled = Text(verbatim: line).font(.custom(plan.lyricsFamily, size: fontPt)).foregroundColor(tone)
            }
            fillBackground(&context, line: line, family: plan.lyricsFamily, points: Double(fontSize), scale: scale,
                           heightUnits: 1, centreY: y, place: place)
            context.draw(styled, at: CGPoint(x: place.x, y: y), anchor: place.anchor)
        }
    }

    /// Rettangolo di sfondo di una riga (4.26): stessa misura del piano (`QLabTextWrapper.cachedWidth`), stessa ancora del testo.
    private func fillBackground(_ context: inout GraphicsContext, line: String, family: String, points: Double,
                                scale: CGFloat, heightUnits: Double, centreY: CGFloat, place: (x: CGFloat, anchor: UnitPoint)) {
        guard background.isVisible else { return }
        let font = QLabTextWrapper.measuringFont(family: family, size: points)
        let width = CGFloat(QLabTextWrapper.cachedWidth(of: line, fontSize: points, font: font, family: family)) * scale
        let height = CGFloat(heightUnits * plan.unitPx) * scale
        guard width > 0.5, height > 0.5 else { return }
        var x = place.x
        if place.anchor == .center { x -= width / 2 } else if place.anchor == .trailing { x -= width }
        let rect = CGRect(x: x, y: centreY - height / 2, width: width, height: height)
        context.fill(Path(rect), with: .color(background.swiftUIColor))
    }

    /// Punto e ancora di una riga secondo l'allineamento del Text Cue (4.24): i margini sono quelli della larghezza utile.
    private func placement(for alignment: RichAlignment, size: CGSize, chordBlock: Bool = false) -> (x: CGFloat, anchor: UnitPoint) {
        if chordBlock {
            // 4.26: con gli accordi il Text Cue ha `fixed width` = `plan.chordBoxWidth` (riga più larga + margine), uguale a
            // quello dello script: il blocco sta al centro e le righe si allineano dentro di esso.
            let scale = size.width / CGFloat(max(plan.geometry.width, 1))
            let half = CGFloat(plan.chordBoxWidth) * scale / 2
            switch alignment {
            case .left: return (size.width / 2 - half, .leading)
            case .right: return (size.width / 2 + half, .trailing)
            case .center: return (size.width / 2, .center)
            }
        }
        let fraction = plan.geometry.wrapWidth / max(plan.geometry.width, 1)
        let inset = size.width * CGFloat((1 - fraction) / 2)
        switch alignment {
        case .left: return (inset + 2, .leading)
        case .right: return (size.width - inset - 2, .trailing)
        case .center: return (size.width / 2, .center)
        }
    }

    /// Riga con i colori scelti dall'utente. I tratti senza colore proprio usano `base`; quelli colorati il loro colore.
    private func coloredLine(_ runs: [RichTextRun], colors: [String: Color], fontPt: CGFloat, family: String,
                             base: Color) -> Text {
        var result = Text(verbatim: "")
        for run in runs {
            var tone = base
            if let hex = run.hex, let own = colors[hex] { tone = own }
            result = result + Text(verbatim: run.text).foregroundColor(tone)
        }
        return result.font(.custom(family, size: fontPt))
    }

    /// Righe del testo come QLab le mostra (4.25): ognuna con il suo font, corpo e colore, nessuna evidenziazione. `position`
    /// è la posizione del piano in unità (righe di testo): il punto del blocco a `position + 0,5` unità dall'alto sta sulla
    /// riga di lettura.
    private func drawRows(_ context: inout GraphicsContext, size: CGSize, position: Double) {
        guard size.height > 1, !plan.rows.isEmpty, plan.rowTops.count == plan.rows.count + 1,
              plan.rowInfos.count == plan.rows.count else { return }
        let scale = size.height / CGFloat(plan.geometry.height)
        let unit = CGFloat(plan.unitPx) * scale
        guard unit > 0.5 else { return }
        let readY = size.height / 2 - CGFloat(QLabTeleGeometry.readFraction) * size.height
        let pivot = position + 0.5
        let topUnit = pivot - Double(readY / unit)
        let bottomUnit = pivot + Double((size.height - readY) / unit)
        let lo = max(0, plan.rowIndex(atPosition: topUnit) - 1)
        let hi = min(plan.rows.count - 1, max(plan.rowIndex(atPosition: bottomUnit), 0) + 1)
        guard lo <= hi else { return }

        let colored = styledText.hasColors && styledText.rows.count == plan.rows.count
        let place = placement(for: styledText.alignment, size: size, chordBlock: plan.chordMode)
        for i in lo...hi {
            let line = plan.rows[i]
            if line.isEmpty { continue }
            let info = plan.rowInfos[i]
            let isChord = info.kind == .chords
            let centre = plan.rowTops[i] + info.height / 2
            let y = readY + CGFloat(centre - pivot) * unit
            let fontPt = max(CGFloat(info.size) * scale, 5)
            let family: String = isChord ? plan.chordsFamily : plan.lyricsFamily
            let base: Color = isChord ? chordsColor : lyricsColor
            let styled: Text
            if colored {
                styled = coloredLine(styledText.rows[i], colors: styledText.colors, fontPt: fontPt, family: family, base: base)
            } else {
                styled = Text(verbatim: line).font(.custom(family, size: fontPt)).foregroundColor(base)
            }
            fillBackground(&context, line: line, family: family, points: info.size, scale: scale,
                           heightUnits: info.height, centreY: y, place: place)
            context.draw(styled, at: CGPoint(x: place.x, y: y), anchor: place.anchor)
        }
    }
}

// MARK: - Griglie di guida (4.25)

/// Quali griglie sono accese.
struct QLabPreviewGrids: Equatable {
    var thirds = false
    var diagonals = false
    var medians = false

    static let thirdsTint = Color.white
    static let diagonalsTint = Color(.sRGB, red: 0.25, green: 0.85, blue: 1.0, opacity: 1)
    static let mediansTint = Color(.sRGB, red: 1.0, green: 0.62, blue: 0.2, opacity: 1)

    var any: Bool { thirds || diagonals || medians }
}

/// Linee di guida sovrapposte allo schermo dell'anteprima: sottili e semitrasparenti, senza gesti (la vista si usa con
/// `allowsHitTesting(false)`), disegnate sopra il testo ma tanto leggere da non coprirlo.
private struct QLabPreviewGridOverlay: View {
    let grids: QLabPreviewGrids

    var body: some View {
        Canvas { context, size in
            guard grids.any, size.width > 1, size.height > 1 else { return }
            let w = size.width
            let h = size.height
            if grids.thirds {
                var path = Path()
                for k in 1...2 {
                    let x = w * CGFloat(k) / 3
                    let y = h * CGFloat(k) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
                context.stroke(path, with: .color(QLabPreviewGrids.thirdsTint.opacity(0.34)), lineWidth: 1)
            }
            if grids.diagonals {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: w, y: h))
                path.move(to: CGPoint(x: w, y: 0))
                path.addLine(to: CGPoint(x: 0, y: h))
                context.stroke(path, with: .color(QLabPreviewGrids.diagonalsTint.opacity(0.38)), lineWidth: 1)
            }
            if grids.medians {
                var path = Path()
                path.move(to: CGPoint(x: w / 2, y: 0))
                path.addLine(to: CGPoint(x: w / 2, y: h))
                path.move(to: CGPoint(x: 0, y: h / 2))
                path.addLine(to: CGPoint(x: w, y: h / 2))
                context.stroke(path, with: .color(QLabPreviewGrids.mediansTint.opacity(0.42)), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
        }
    }
}
