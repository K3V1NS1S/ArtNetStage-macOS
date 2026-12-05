import SwiftUI
import AppKit

/// Anteprima compatta del Teleprompter (v4.14), sincronizzata con la testina audio.
///
/// Mostra lo schermo del Video Stage (16:9) in scala: il testo unico scorre dal basso verso l'alto esattamente come lo
/// calcola lo script QLab (stessa `QLabTelePlan`: stessa riga di lettura, stessa velocità regione per regione, stesso
/// anticipo). La riga più vicina alla riga di lettura è nel colore scelto; le righe non ancora raggiunte restano in
/// bianco tenue e quelle già passate in grigio semitrasparente.
struct QLabTelePreview: View {
    @ObservedObject var model: QLabSyncModel

    var body: some View {
        let plan = model.teleprompterPlan
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label("Anteprima Teleprompter", systemImage: "play.rectangle")
                    .font(.caption.bold())
                Text("segue la testina: premi Play o sposta il righello della forma d'onda")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            QLabTelePreviewScreen(plan: plan,
                                  clock: model.clock,
                                  activeColor: model.teleprompterColor.color,
                                  fontSize: model.teleprompterFontSize)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: 460)
        }
    }
}

/// Lo schermo in scala. Osserva solo l'orologio (60 aggiornamenti al secondo): il piano arriva già calcolato.
private struct QLabTelePreviewScreen: View {
    let plan: QLabTelePlan
    @ObservedObject var clock: QLabClock
    let activeColor: Color
    let fontSize: Double

    var body: some View {
        let t = clock.time
        let row = plan.row(at: t)
        let label = infoLabel(time: t, row: row)
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawRows(&context, size: size, row: row)
            }
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.72))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    /// `MM:SS.cc · Strofa 1 · ↑ 0.32 righe/s` oppure `· ferma`.
    private func infoLabel(time: Double, row: Double) -> String {
        guard plan.isPlayable else { return "nessuna regione cantata con testo" }
        let region: String = plan.segment(at: time)?.label ?? "fuori dalle regioni cantate"
        let speed = plan.speed(at: time)
        let motion: String = speed > 0.0001 ? String(format: "↑ %.2f righe/s", speed) : "ferma"
        return "\(QLabTime.format(time)) · \(region) · \(motion)"
    }

    private func drawRows(_ context: inout GraphicsContext, size: CGSize, row: Double) {
        guard size.height > 1, !plan.rows.isEmpty else { return }
        let scale = size.height / CGFloat(QLabTeleGeometry.stageHeight)
        let rowH = CGFloat(QLabTeleGeometry.rowHeight(fontSize: fontSize)) * scale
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
        for i in lo...hi {
            let line = plan.rows[i]
            if line.isEmpty { continue }
            let y = readY + (CGFloat(i) - rowD) * rowH
            let distance = abs(Double(i) - row)
            var tone = upcoming
            if distance < 0.5 {
                tone = activeColor
            } else if Double(i) < row {
                tone = passed
            }
            let styled = Text(verbatim: line).font(.system(size: fontPt, weight: .semibold)).foregroundColor(tone)
            context.draw(styled, at: CGPoint(x: size.width / 2, y: y), anchor: .center)
        }
    }
}
