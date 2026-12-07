import SwiftUI
import AppKit

/// Anteprima compatta del Teleprompter (v4.16), sincronizzata con la testina audio.
///
/// Mostra lo schermo del Video Stage in scala, **con le proporzioni del «Formato Schermo» scelto** (16:9, 4:3, 21:9, 16:10,
/// 9:16 o pixel manuali): il testo unico scorre dal basso verso l'alto esattamente come lo calcola lo script QLab (stessa
/// `QLabTelePlan`: stesse righe a schermo dopo l'a-capo Fill / Fit, stessa riga di lettura, stessa velocità regione per
/// regione e moltiplicatore di velocità della regione, stesso anticipo). La riga più vicina alla riga di lettura è nel colore scelto; le righe non ancora raggiunte
/// restano in bianco tenue e quelle già passate in grigio semitrasparente. Durante la regione Annotazioni compaiono, in
/// ambra e centrate, le Annotazioni Pre-Testo; prima dell'inizio del Text Cue e dopo la sua fine lo schermo è nero.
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
            QLabTelePreviewScreen(plan: plan,
                                  clock: clock,
                                  activeColor: teleprompter.color.color,
                                  fontSize: plan.fontSize,
                                  styledText: teleprompter.styledText,
                                  styledAnnotations: teleprompter.styledAnnotations)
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
    let activeColor: Color
    let fontSize: Double
    /// Righe con colori parziali e allineamento (4.24), già calcolate fuori dal ciclo a 60 Hz.
    let styledText: QLabStyledRows
    let styledAnnotations: QLabStyledRows

    var body: some View {
        let t = clock.time
        let phase = plan.phase(at: t)
        let row = plan.row(at: t)
        let label = infoLabel(time: t, phase: phase)
        let frameText = "\(Int(plan.geometry.width.rounded())) × \(Int(plan.geometry.height.rounded())) · \(plan.geometry.mode.title)"
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawGuides(&context, size: size)
                if phase == .annotation {
                    drawAnnotation(&context, size: size)
                } else if phase == .text {
                    drawRows(&context, size: size, row: row)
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
        let rowH = CGFloat(plan.geometry.rowHeight(fontSize: fontSize)) * scale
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
                                     base: tone, ownOpacity: 1)
            } else {
                styled = Text(verbatim: line).font(.custom("Helvetica Neue", size: fontPt)).foregroundColor(tone)
            }
            context.draw(styled, at: CGPoint(x: place.x, y: y), anchor: place.anchor)
        }
    }

    /// Punto e ancora di una riga secondo l'allineamento del Text Cue (4.24): i margini sono quelli della larghezza utile.
    private func placement(for alignment: RichAlignment, size: CGSize) -> (x: CGFloat, anchor: UnitPoint) {
        let fraction = plan.geometry.wrapWidth / max(plan.geometry.width, 1)
        let inset = size.width * CGFloat((1 - fraction) / 2)
        switch alignment {
        case .left: return (inset + 2, .leading)
        case .right: return (size.width - inset - 2, .trailing)
        case .center: return (size.width / 2, .center)
        }
    }

    /// Riga con i colori scelti dall'utente. I tratti senza colore proprio usano `base`; quelli colorati il loro colore, con
    /// l'opacità `ownOpacity` (1 = riga attiva, meno per le righe non ancora raggiunte o già passate).
    private func coloredLine(_ runs: [RichTextRun], colors: [String: Color], fontPt: CGFloat, base: Color,
                             ownOpacity: Double) -> Text {
        var result = Text(verbatim: "")
        for run in runs {
            var tone = base
            if let hex = run.hex, let own = colors[hex] { tone = ownOpacity >= 1 ? own : own.opacity(ownOpacity) }
            result = result + Text(verbatim: run.text).foregroundColor(tone)
        }
        return result.font(.custom("Helvetica Neue", size: fontPt))
    }

    private func drawRows(_ context: inout GraphicsContext, size: CGSize, row: Double) {
        guard size.height > 1, !plan.rows.isEmpty else { return }
        let scale = size.height / CGFloat(plan.geometry.height)
        let rowH = CGFloat(plan.geometry.rowHeight(fontSize: fontSize)) * scale
        guard rowH > 0.5 else { return }
        let readY = size.height / 2 - CGFloat(QLabTeleGeometry.readFraction) * size.height
        let fontPt = max(CGFloat(fontSize) * scale, 5)
        let rowD = CGFloat(row)

        // Fascia della riga di lettura.
        let band = CGRect(x: 0, y: readY - rowH / 2, width: size.width, height: rowH)
        context.fill(Path(band), with: .color(Color.white.opacity(0.07)))

        let firstIndex = Int(floor(rowD - readY / rowH)) - 1
        let lastIndex = Int(ceil(rowD + (size.height - readY) / rowH)) + 1
        let lo = max(0, firstIndex)
        let hi = min(plan.rows.count - 1, lastIndex)
        guard lo <= hi else { return }

        let upcoming = Color.white.opacity(0.62)
        let passed = Color.gray.opacity(0.45)
        let colored = styledText.hasColors && styledText.rows.count == plan.rows.count
        let place = placement(for: styledText.alignment, size: size)
        for i in lo...hi {
            let line = plan.rows[i]
            if line.isEmpty { continue }
            let y = readY + (CGFloat(i) - rowD) * rowH
            let distance = abs(Double(i) - row)
            var tone = upcoming
            var ownOpacity = 0.62
            if distance < 0.5 {
                tone = activeColor
                ownOpacity = 1
            } else if Double(i) < row {
                tone = passed
                ownOpacity = 0.4
            }
            let styled: Text
            if colored {
                styled = coloredLine(styledText.rows[i], colors: styledText.colors, fontPt: fontPt, base: tone,
                                     ownOpacity: ownOpacity)
            } else {
                styled = Text(verbatim: line).font(.custom("Helvetica Neue", size: fontPt)).foregroundColor(tone)
            }
            context.draw(styled, at: CGPoint(x: place.x, y: y), anchor: place.anchor)
        }
    }
}
