import Foundation
import AVFoundation
import Accelerate

struct AudioPeak: Hashable {
    var time: Double
    /// Energia normalizzata (1 = livello tipico dei passaggi più forti).
    var energy: Double
}

struct AudioSection: Hashable {
    var start: Double
    var label: String
    /// Energia media normalizzata della sezione (0…1.2).
    var level: Double
}

struct AudioAnalysis {
    var duration: Double
    var sampleRate: Double
    /// Intervallo fra due valori dell'inviluppo (secondi).
    var hop: Double
    /// Ampiezza di picco per intervallo, normalizzata 0…1: è la forma d'onda mostrata.
    var envelope: [Float]
    var bpm: Double?
    var beats: [Double]
    var peaks: [AudioPeak]
    var sections: [AudioSection]
}

enum AudioAnalyzerError: LocalizedError {
    case unreadable
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Impossibile leggere la traccia audio."
        case .empty: return "La traccia audio è vuota o troppo breve."
        }
    }
}

/// Analisi locale della traccia: inviluppo con `vDSP`, BPM per autocorrelazione dell'onset, picchi energetici e
/// cambi di sezione. Tutto in locale, nessun dato lascia il Mac. I risultati sono euristiche: i marker manuali
/// servono a correggerli.
enum AudioAnalyzer {

    static func analyze(url: URL) throws -> AudioAnalysis {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sr = format.sampleRate
        let channels = Int(format.channelCount)
        guard sr > 0, channels > 0, file.length > 0 else { throw AudioAnalyzerError.empty }

        let hop = max(Int((sr / 200).rounded()), 1)           // 200 valori al secondo
        let chunkFrames = AVAudioFrameCount(hop * 400)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else { throw AudioAnalyzerError.unreadable }

        var rms: [Float] = []
        var peak: [Float] = []
        rms.reserveCapacity(Int(file.length) / hop + 1)
        peak.reserveCapacity(Int(file.length) / hop + 1)
        var mono = [Float](repeating: 0, count: Int(chunkFrames))

        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunkFrames)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { throw AudioAnalyzerError.unreadable }
            mono.withUnsafeMutableBufferPointer { m in
                guard let base = m.baseAddress else { return }
                vDSP_vclr(base, 1, vDSP_Length(n))
                for c in 0..<channels {
                    vDSP_vadd(base, 1, data[c], 1, base, 1, vDSP_Length(n))
                }
                var inv = 1 / Float(channels)
                vDSP_vsmul(base, 1, &inv, base, 1, vDSP_Length(n))
                var i = 0
                while i + hop <= n {
                    var r: Float = 0
                    var p: Float = 0
                    vDSP_rmsqv(base + i, 1, &r, vDSP_Length(hop))
                    vDSP_maxmgv(base + i, 1, &p, vDSP_Length(hop))
                    rms.append(r)
                    peak.append(p)
                    i += hop
                }
            }
        }
        guard rms.count > 200 else { throw AudioAnalyzerError.empty }

        let hopSec = Double(hop) / sr
        let duration = Double(file.length) / sr

        // Inviluppo normalizzato per la forma d'onda.
        var maxPeak: Float = 0
        vDSP_maxv(peak, 1, &maxPeak, vDSP_Length(peak.count))
        var envelope = peak
        if maxPeak > 0 {
            var scale = 1 / maxPeak
            vDSP_vsmul(peak, 1, &scale, &envelope, 1, vDSP_Length(peak.count))
        }

        let rate = 1 / hopSec
        let tempo = estimateTempo(rms: rms, rate: rate)
        let peaks = findPeaks(rms: rms, rate: rate)
        let sections = findSections(rms: rms, rate: rate, beats: tempo.beats)

        return AudioAnalysis(
            duration: duration, sampleRate: sr, hop: hopSec, envelope: envelope,
            bpm: tempo.bpm, beats: tempo.beats, peaks: peaks, sections: sections
        )
    }

    // MARK: Tempo

    private static func estimateTempo(rms: [Float], rate: Double) -> (bpm: Double?, beats: [Double]) {
        // Forza dell'onset: aumento positivo dell'energia in scala logaritmica.
        var onset = [Float](repeating: 0, count: rms.count)
        var previous: Float = 0
        for i in 0..<rms.count {
            let v = log10(1 + 100 * rms[i])
            onset[i] = max(v - previous, 0)
            previous = v
        }
        let minLag = max(Int(rate * 60 / 200), 2)
        let maxLag = Int(rate * 60 / 60)
        guard onset.count > maxLag * 4, maxLag > minLag + 2 else { return (nil, []) }

        var scores = [Float](repeating: 0, count: maxLag + 2)
        onset.withUnsafeBufferPointer { p in
            guard let base = p.baseAddress else { return }
            for lag in minLag...maxLag {
                var d: Float = 0
                let len = vDSP_Length(onset.count - lag)
                vDSP_dotpr(base, 1, base + lag, 1, &d, len)
                scores[lag] = d / Float(onset.count - lag)
            }
        }
        // Lieve preferenza per tempi vicini a 120 BPM (evita metà e doppio tempo).
        var bestLag = minLag
        var bestScore: Float = -1
        for lag in minLag...maxLag {
            let bpm = 60 * rate / Double(lag)
            let weight = Float(exp(-0.5 * pow(log2(bpm / 120), 2)))
            let s = scores[lag] * weight
            if s > bestScore { bestScore = s; bestLag = lag }
        }
        guard bestScore > 0 else { return (nil, []) }

        var lagF = Double(bestLag)
        if bestLag > minLag, bestLag < maxLag {
            let a = Double(scores[bestLag - 1]), b = Double(scores[bestLag]), c = Double(scores[bestLag + 1])
            let denom = a - 2 * b + c
            if abs(denom) > 1e-12 { lagF += 0.5 * (a - c) / denom }
        }
        var bpm = 60 * rate / lagF
        while bpm < 70 { bpm *= 2 }
        while bpm > 180 { bpm /= 2 }

        // Fase della griglia: l'offset che raccoglie più energia d'onset.
        let period = rate * 60 / bpm
        let phases = max(Int(period), 1)
        var bestPhase = 0
        var bestSum: Float = -1
        for phase in 0..<phases {
            var sum: Float = 0
            var k = 0.0
            while true {
                let idx = Int((Double(phase) + k * period).rounded())
                if idx >= onset.count { break }
                sum += onset[idx]
                k += 1
            }
            if sum > bestSum { bestSum = sum; bestPhase = phase }
        }
        var beats: [Double] = []
        var k = 0.0
        while true {
            let idx = Double(bestPhase) + k * period
            if Int(idx) >= onset.count { break }
            beats.append(idx / rate)
            k += 1
        }
        return (bpm, beats)
    }

    // MARK: Energia

    private static func movingAverage(_ x: [Float], window: Int) -> [Float] {
        guard window > 1, x.count > window else { return x }
        var cumulative = [Double](repeating: 0, count: x.count + 1)
        for i in 0..<x.count { cumulative[i + 1] = cumulative[i] + Double(x[i]) }
        let half = window / 2
        return (0..<x.count).map { i in
            let a = max(i - half, 0)
            let b = min(i + half + 1, x.count)
            return Float((cumulative[b] - cumulative[a]) / Double(b - a))
        }
    }

    private static func reference(_ x: [Float]) -> Float {
        let sorted = x.sorted()
        let ref = sorted[min(Int(Double(sorted.count) * 0.95), sorted.count - 1)]
        return max(ref, 1e-6)
    }

    private static func findPeaks(rms: [Float], rate: Double) -> [AudioPeak] {
        let smooth = movingAverage(rms, window: max(Int(rate * 0.1), 3))
        let ref = reference(smooth)
        let threshold = ref * 0.7
        let radius = Int(rate)                                   // un picco per secondo al massimo
        var found: [AudioPeak] = []
        var i = 0
        while i < smooth.count {
            let v = smooth[i]
            if v >= threshold {
                let a = max(i - radius, 0)
                let b = min(i + radius, smooth.count - 1)
                var isMax = true
                var j = a
                while j <= b {
                    if smooth[j] > v || (smooth[j] == v && j < i) { isMax = false; break }
                    j += 1
                }
                if isMax { found.append(AudioPeak(time: Double(i) / rate, energy: Double(v / ref))) }
            }
            i += max(radius / 8, 1)
        }
        // Valori vicini candidati più volte: si tiene il più forte entro 1 s.
        var unique: [AudioPeak] = []
        for p in found.sorted(by: { $0.energy > $1.energy }) where !unique.contains(where: { abs($0.time - p.time) < 1.0 }) {
            unique.append(p)
        }
        return Array(unique.prefix(60)).sorted { $0.time < $1.time }
    }

    private static func findSections(rms: [Float], rate: Double, beats: [Double]) -> [AudioSection] {
        let binFrames = max(Int(rate * 0.5), 1)
        var bins: [Float] = []
        var i = 0
        while i < rms.count {
            let end = min(i + binFrames, rms.count)
            var mean: Float = 0
            rms.withUnsafeBufferPointer { p in
                vDSP_meanv(p.baseAddress! + i, 1, &mean, vDSP_Length(end - i))
            }
            bins.append(mean)
            i = end
        }
        guard bins.count >= 8 else { return [] }
        let smooth = movingAverage(bins, window: 5)
        let ref = reference(smooth)
        let norm = smooth.map { min($0 / ref, 1.2) }

        func level(_ v: Float) -> Int { v < 0.4 ? 0 : (v < 0.7 ? 1 : 2) }

        // Tratti con livello costante; quelli più corti di 4 s si fondono con il tratto precedente.
        struct Run { var start: Int; var end: Int; var level: Int }
        var runs: [Run] = []
        for (j, v) in norm.enumerated() {
            let l = level(v)
            if let last = runs.last, last.level == l { runs[runs.count - 1].end = j + 1 }
            else { runs.append(Run(start: j, end: j + 1, level: l)) }
        }
        var merged: [Run] = []
        for r in runs {
            if r.end - r.start < 8, !merged.isEmpty { merged[merged.count - 1].end = r.end }
            else if let last = merged.last, last.level == r.level { merged[merged.count - 1].end = r.end }
            else { merged.append(r) }
        }
        if merged.count >= 2, merged[0].end - merged[0].start < 8 {
            merged[1].start = merged[0].start
            merged.removeFirst()
        }

        var strofa = 0, ritornello = 0, brk = 0
        var sections: [AudioSection] = []
        for (n, r) in merged.enumerated() {
            let mean = norm[r.start..<r.end].reduce(0, +) / Float(max(r.end - r.start, 1))
            let prevMean: Float = n > 0 ? norm[merged[n - 1].start..<merged[n - 1].end].reduce(0, +) / Float(max(merged[n - 1].end - merged[n - 1].start, 1)) : 0
            var label: String
            if n == 0 {
                label = "Intro"
            } else {
                switch r.level {
                case 2:
                    ritornello += 1
                    label = mean - prevMean >= 0.4 ? "Ritornello \(ritornello) (drop)" : "Ritornello \(ritornello)"
                case 1:
                    strofa += 1
                    label = "Strofa \(strofa)"
                default:
                    brk += 1
                    label = n == merged.count - 1 ? "Outro" : (brk == 1 ? "Break" : "Break \(brk)")
                }
            }
            var start = Double(r.start * binFrames) / rate
            if let nearest = beats.min(by: { abs($0 - start) < abs($1 - start) }), abs(nearest - start) < 0.3 { start = nearest }
            sections.append(AudioSection(start: n == 0 ? 0 : start, label: label, level: Double(mean)))
        }
        return sections
    }
}
