import SwiftUI
import AppKit

// MARK: - Mini-waveform flottante (4.25)

/// Nome dello spazio di coordinate dello `ScrollView` della finestra QLab: le viste al suo interno riportano la loro posizione
/// rispetto all'area visibile, che cambia mentre si scorre.
let qlabScrollSpaceName = "qlabScrollSpace"

/// Posizione della forma d'onda principale nell'area visibile dello `ScrollView` (spazio `qlabScrollSpaceName`).
struct QLabWaveformFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// Altezza dell'area visibile dello `ScrollView`.
struct QLabViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Ultime misure note, in un oggetto a parte **non osservabile**: durante lo scorrimento arrivano decine di valori al secondo e
/// nessuno deve ridisegnare la vista; solo il passaggio visibile ↔ nascosta della forma d'onda cambia uno `@State`.
final class QLabScrollTracker {
    var waveformFrame: CGRect = .zero
    var viewportHeight: CGFloat = 0

    /// Parte della forma d'onda ancora visibile sotto cui compare la mini-barra, in punti (il righello è alto 28).
    static let hiddenBelow: CGFloat = 24

    /// Vero quando la forma d'onda principale è uscita (o quasi) dall'area visibile.
    var isWaveformOutOfView: Bool {
        guard waveformFrame != .zero, viewportHeight > 1 else { return false }
        let top = max(waveformFrame.minY, 0)
        let bottom = min(waveformFrame.maxY, viewportHeight)
        return bottom - top < Self.hiddenBelow
    }
}

extension View {
    /// Riporta (senza ridisegnare nulla) la posizione di questa vista nello spazio di coordinate dello `ScrollView` QLab.
    func reportsWaveformFrame() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: QLabWaveformFrameKey.self, value: proxy.frame(in: .named(qlabScrollSpaceName)))
            }
        )
    }
}

/// Barra traslucida ancorata in basso nella finestra QLab, che compare quando la forma d'onda principale esce dall'area
/// visibile mentre si scorre la pagina: forma d'onda compatta con testina, Play / Pausa e tempo. Un click o un trascinamento
/// sulla forma d'onda sposta la testina come sul righello della forma d'onda principale (`scrub` durante il gesto, `seek` al
/// rilascio e alla pressione), quindi principale, mini e audio restano allineati.
///
/// Non osserva il modello (lo ridisegnerebbe a ogni modifica del testo): riceve i valori già letti e due azioni. La testina e
/// il tempo osservano solo l'orologio, in viste a parte, e la forma d'onda è rasterizzata e ridisegnata solo quando cambia
/// la traccia.
struct QLabMiniWaveform: View {
    let analysis: AudioAnalysis?
    let duration: Double
    let isPlaying: Bool
    let canPlay: Bool
    let clock: QLabClock
    let accent: Color
    var onToggle: () -> Void
    var onScrub: (Double) -> Void
    var onSeek: (Double) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(accent.opacity(canPlay ? 0.9 : 0.3)))
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .help(isPlaying ? "Pausa" : "Riproduci")

            QLabMiniTimeLabel(clock: clock, duration: duration)

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    QLabMiniWaveformCanvas(analysis: analysis, duration: duration, accent: accent)
                        .equatable()
                    QLabMiniPlayhead(clock: clock, duration: duration, width: width)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            resignTextFocus()
                            let t = time(atX: value.location.x, width: width)
                            // Alla pressione la testina e l'audio saltano subito; poi il trascinamento sposta la testina.
                            if abs(value.translation.width) < 1 { onSeek(t) } else { onScrub(t) }
                        }
                        .onEnded { value in
                            guard duration > 0 else { return }
                            onSeek(time(atX: value.location.x, width: width))
                        }
                )
                .onHover { inside in
                    if inside, duration > 0 { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
                }
                .help("Click o trascina per spostare la riproduzione (come sul righello della forma d'onda)")
            }
            .frame(height: 38)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .opacity(0.94)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 4)
    }

    private func time(atX x: CGFloat, width: CGFloat) -> Double {
        min(max(Double(x / width) * duration, 0), duration)
    }
}

/// Tempo corrente e durata. Osserva solo l'orologio.
private struct QLabMiniTimeLabel: View {
    @ObservedObject var clock: QLabClock
    let duration: Double

    var body: some View {
        Text("\(Self.stamp(clock.time)) / \(Self.stamp(duration))")
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundColor(Color.white.opacity(0.82))
            .frame(width: 92, alignment: .leading)
            .lineLimit(1)
    }

    private static func stamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Testina della mini-waveform. Osserva solo l'orologio.
private struct QLabMiniPlayhead: View {
    @ObservedObject var clock: QLabClock
    let duration: Double
    let width: CGFloat

    var body: some View {
        let fraction: CGFloat = duration > 0 ? CGFloat(min(max(clock.time / duration, 0), 1)) : 0
        let x = fraction * width
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: max(x, 0))
            Rectangle()
                .fill(Color.white)
                .frame(width: 2)
                .offset(x: max(min(x - 1, width - 2), 0))
        }
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

/// Inviluppo dell'intera traccia in piccolo. Ridisegnato solo se cambiano traccia, durata o colore (non a ogni fotogramma).
private struct QLabMiniWaveformCanvas: View, Equatable {
    let analysis: AudioAnalysis?
    let duration: Double
    let accent: Color

    static func == (lhs: QLabMiniWaveformCanvas, rhs: QLabMiniWaveformCanvas) -> Bool {
        lhs.duration == rhs.duration && lhs.accent == rhs.accent
            && lhs.analysis?.envelope.count == rhs.analysis?.envelope.count
            && lhs.analysis?.hop == rhs.analysis?.hop
    }

    var body: some View {
        Canvas { ctx, size in
            guard size.width >= 2, size.height >= 2 else { return }
            let w = size.width
            let h = size.height
            let mid = h / 2
            // Filo di base: c'è sempre, anche senza analisi.
            ctx.fill(Path(CGRect(x: 0, y: mid - 0.5, width: w, height: 1)), with: .color(Color.white.opacity(0.18)))
            guard duration > 0, duration.isFinite, let a = analysis, a.hop > 0, !a.envelope.isEmpty else { return }
            let env = a.envelope
            let columns = max(Int(w / 2), 1)
            let step = w / CGFloat(columns)
            let amp = h / 2 - 2
            var path = Path()
            for c in 0..<columns {
                let t0 = Double(c) / Double(columns) * duration
                let t1 = Double(c + 1) / Double(columns) * duration
                let lo = max(Int(t0 / a.hop), 0)
                if lo >= env.count { break }
                let hi = min(max(Int(t1 / a.hop), lo + 1), env.count)
                var m: Float = 0
                var i = lo
                while i < hi { m = max(m, env[i]); i += 1 }
                let half = max(CGFloat(min(m, 1)) * amp, 0.5)
                let x = (CGFloat(c) + 0.5) * step
                path.move(to: CGPoint(x: x, y: mid - half))
                path.addLine(to: CGPoint(x: x, y: mid + half))
            }
            ctx.stroke(path, with: .color(accent), lineWidth: max(step - 0.6, 1))
        }
        .drawingGroup(opaque: false)
    }
}
