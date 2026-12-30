import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Editor delle funzioni "ottiche" di un profilo fixture (v1.2):
// modalità colore, strobo in Hz, gobo con maschere personalizzate e prisma radiale.
// 4.18: intervalli del Dimmer, oscillazione del gobo e alternanza gobo automatica.

/// Binding di un valore DMX: limitato a 0...255.
func dmxClamped(_ b: Binding<Int>) -> Binding<Int> {
    Binding(
        get: { b.wrappedValue },
        set: { b.wrappedValue = min(max($0, 0), 255) }
    )
}

// MARK: - Colore del fascio

struct ColorModeBox: View {
    @Binding var profile: FixtureProfile

    private var wheelIndex: Int? { profile.channels.firstIndex { $0.role == .colorWheel } }

    private var wheelSlotsBinding: Binding<[ColorWheelSlot]> {
        Binding(
            get: { wheelIndex.map { profile.channels[$0].wheelSlots } ?? [] },
            set: { newValue in
                if let i = wheelIndex { profile.channels[i].wheelSlots = newValue }
            }
        )
    }

    /// Color Scroll della ruota (4.17). Mai configurato = configurazione di partenza, disattivata.
    private var colorScrollBinding: Binding<ColorScrollConfig> {
        Binding(
            get: { wheelIndex.flatMap { profile.channels[$0].colorScroll } ?? ColorScrollConfig() },
            set: { newValue in
                if let i = wheelIndex { profile.channels[i].colorScroll = newValue }
            }
        )
    }

    private var availableModes: [ColorMode] {
        profile.type.isWash ? [.rgb, .rgbw] : ColorMode.allCases
    }

    var body: some View {
        GroupBox(label: Label("Colore del fascio", systemImage: "paintpalette")) {
            VStack(alignment: .leading, spacing: 8) {
                // PAR LED e Wall Wash: solo miscelazione RGB oppure RGBW (la ruota colori è dei proiettori a testa mobile).
                Picker("Modalità", selection: $profile.colorMode) {
                    ForEach(availableModes) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onAppear {
                    if profile.type.isWash && profile.colorMode == .wheel { profile.colorMode = .rgbw }
                }

                switch profile.colorMode {
                case .wheel: wheelBody
                case .rgb: directBody(withWhite: false)
                case .rgbw: directBody(withWhite: true)
                }
            }
            .padding(6)
        }
    }

    // Ruota colori

    @ViewBuilder
    private var wheelBody: some View {
        if wheelIndex != nil {
            ColorWheelEditor(slots: wheelSlotsBinding)
            ColorScrollEditor(config: colorScrollBinding, slots: wheelSlotsBinding.wrappedValue)
                .equatable()
        } else {
            Text("Nessun canale ha il ruolo «Color Wheel»: il fascio resta bianco.")
                .font(.caption)
                .foregroundStyle(.orange)
            Button("Assegna Color Wheel al primo canale libero") { assignWheelChannel() }
                .controlSize(.small)
        }
    }

    private func assignWheelChannel() {
        var index = profile.channels.firstIndex { $0.role == .custom }
        if index == nil {
            profile.setChannelCount(profile.channels.count + 1)
            index = profile.channels.count - 1
        }
        guard let i = index, i < profile.channels.count else { return }
        profile.channels[i].role = .colorWheel
        profile.channels[i].name = "Color Wheel"
        if profile.channels[i].wheelSlots.isEmpty {
            profile.channels[i].wheelSlots = FixturePresets.standardWheel()
        }
    }

    // RGB / RGBW

    @ViewBuilder
    private func directBody(withWhite: Bool) -> some View {
        Text("Il colore cambia subito, in modo diretto, seguendo i valori dei canali.")
            .font(.caption)
            .foregroundStyle(.secondary)
        let roles: [(ChannelRole, String)] = withWhite
            ? [(.red, "Rosso"), (.green, "Verde"), (.blue, "Blu"), (.white, "Bianco")]
            : [(.red, "Rosso"), (.green, "Verde"), (.blue, "Blu")]
        HStack(spacing: 12) {
            ForEach(roles, id: \.0) { role, name in
                if let i = profile.channels.firstIndex(where: { $0.role == role }) {
                    Text("\(name): CH \(i + 1)")
                } else {
                    Text("\(name): non assegnato").foregroundStyle(.orange)
                }
            }
        }
        .font(.caption)
        if !profile.channels.contains(where: { $0.role == .red || $0.role == .green || $0.role == .blue }) {
            Text("Nessun canale Rosso/Verde/Blu: il fascio resta bianco. Assegna i ruoli nella mappatura canali.")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

// MARK: - Intensità (Dimmer, 4.18)

/// Intervalli DMX del canale Intensità: «Spenta» (blackout, 0 %) e «Aumenta» (da 0 % a 100 % in modo lineare). Disattivati, il
/// canale resta 0–255 lineare come nei file ≤ 4.17.
struct DimmerBox: View {
    @Binding var profile: FixtureProfile
    @State private var testPosition = 0.5

    private var customBinding: Binding<Bool> {
        Binding(
            get: { profile.dimmerRanges != nil },
            set: { on in profile.dimmerRanges = on ? DimmerRanges() : nil }
        )
    }

    private func field(_ keyPath: WritableKeyPath<DimmerRanges, Int>) -> Binding<Int> {
        Binding(
            get: { profile.dimmerRanges?[keyPath: keyPath] ?? 0 },
            set: { value in
                guard var ranges = profile.dimmerRanges else { return }
                ranges[keyPath: keyPath] = min(max(value, 0), 255)
                profile.dimmerRanges = ranges
            }
        )
    }

    private var testDMX: Int { Int((testPosition * 255).rounded()) }

    private var testReadout: String {
        let level = profile.dimmerLevel(for: testDMX)
        return "DMX \(testDMX) → \(Int((level * 100).rounded())) %"
    }

    private var invalid: Bool {
        guard let r = profile.dimmerRanges else { return false }
        return r.offFrom > r.offTo || r.rampFrom > r.rampTo
    }

    var body: some View {
        GroupBox(label: Label("Intensità (Dimmer)", systemImage: "sun.max")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Intervalli DMX personalizzati", isOn: customBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Text(profile.dimmerRanges == nil
                     ? "Intervalli non attivi: il canale Intensità è lineare su tutto 0–255 (0 = spento, 255 = massima luce), come nei progetti precedenti."
                     : "Spenta: il fascio resta completamente spento (0 %). Aumenta: la luminosità sale in modo lineare da 0 % (inizio) a 100 % (fine). Sopra la fine dell'intervallo «Aumenta» il fascio resta al 100 %.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if profile.dimmerRanges != nil {
                    rangeRow("Intensità Spenta (Blackout)", from: field(\.offFrom), to: field(\.offTo))
                    rangeRow("Intensità che Aumenta (0 % → 100 %)", from: field(\.rampFrom), to: field(\.rampTo))
                    DimmerCurveView(ranges: profile.dimmerRanges ?? DimmerRanges(), testDMX: testDMX)
                    HStack(spacing: 8) {
                        Text("Prova").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $testPosition, in: 0...1)
                        Text(testReadout)
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 110, alignment: .trailing)
                    }
                    HStack {
                        Button("Esempio 0–7 / 8–134") { profile.dimmerRanges = DimmerRanges() }
                            .help("Spenta 0–7, Aumenta 8–134")
                        Spacer()
                    }
                    .controlSize(.small)
                    if invalid {
                        warning("«Da» maggiore di «A» in uno degli intervalli: i valori fuori ordine non sono validi.")
                    } else if profile.dimmerRanges?.overlaps == true {
                        warning("Gli intervalli si sovrappongono: dove succede vale «Spenta».")
                    }
                }
            }
            .padding(6)
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func rangeRow(_ title: String, from: Binding<Int>, to: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(title).frame(width: 190, alignment: .leading)
            Text("Da")
            IntTextField(value: from)
                .frame(width: 52)
            Text("A")
            IntTextField(value: to)
                .frame(width: 52)
            Spacer(minLength: 0)
        }
    }
}

/// Andamento della luminosità lungo il canale Dimmer (X = valore DMX 0–255, Y = 0–100 %), con la guida del valore di prova.
struct DimmerCurveView: View {
    let ranges: DimmerRanges
    var testDMX: Int? = nil

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 30
            let right: CGFloat = 8
            let top: CGFloat = 6
            let bottom: CGFloat = 16
            let plot = CGRect(x: left, y: top, width: max(size.width - left - right, 10), height: max(size.height - top - bottom, 10))
            func px(_ dmx: Double) -> CGFloat { plot.minX + CGFloat(dmx / 255) * plot.width }
            func py(_ level: Double) -> CGFloat { plot.maxY - CGFloat(level) * plot.height }
            func label(_ text: String) -> Text {
                Text(text).font(.system(size: 9, design: .rounded)).foregroundColor(Color.white.opacity(0.6))
            }

            for pct in [0, 50, 100] {
                let y = py(Double(pct) / 100)
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y))
                line.addLine(to: CGPoint(x: plot.maxX, y: y))
                context.stroke(line, with: .color(Color.white.opacity(pct == 0 ? 0.28 : 0.10)), lineWidth: 0.5)
                context.draw(label("\(pct) %"), at: CGPoint(x: plot.minX - 4, y: y), anchor: .trailing)
            }
            for dmx in [0.0, 127.5, 255.0] {
                context.draw(label("\(Int(dmx.rounded(.down)))"), at: CGPoint(x: px(dmx), y: plot.maxY + 8), anchor: .center)
            }

            var curve = Path()
            for v in 0...255 {
                let point = CGPoint(x: px(Double(v)), y: py(Double(ranges.level(for: v))))
                if v == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            var area = curve
            area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
            area.closeSubpath()
            context.fill(area, with: .color(Color.accentColor.opacity(0.14)))
            context.stroke(curve, with: .color(Color.accentColor), lineWidth: 1.8)

            if let t = testDMX {
                let x = px(Double(min(max(t, 0), 255)))
                var guide = Path()
                guide.move(to: CGPoint(x: x, y: plot.minY))
                guide.addLine(to: CGPoint(x: x, y: plot.maxY))
                context.stroke(guide, with: .color(Color.orange.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(height: 84)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .accessibilityLabel("Andamento della luminosità del Dimmer")
    }
}

// MARK: - Strobo

struct StrobeBox: View {
    @Binding var profile: FixtureProfile

    private var hzBinding: Binding<Double> {
        Binding(
            get: { profile.strobeMaxHz },
            set: { profile.strobeMaxHz = min(max($0, 0.5), 60) }
        )
    }

    private func dmx(_ kp: WritableKeyPath<FixtureProfile, Int>) -> Binding<Int> {
        Binding(
            get: { profile[keyPath: kp] },
            set: { profile[keyPath: kp] = min(max($0, 0), 255) }
        )
    }

    private var invalid: Bool {
        profile.strobeOffFrom > profile.strobeOffTo || profile.strobeActiveFrom > profile.strobeActiveTo
    }

    private var overlaps: Bool {
        max(profile.strobeOffFrom, profile.strobeActiveFrom) <= min(profile.strobeOffTo, profile.strobeActiveTo)
    }

    var body: some View {
        GroupBox(label: Label("Strobo", systemImage: "bolt.fill")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Intervalli DMX del canale Strobo (0–255)")
                    .font(.caption.bold())
                rangeRow("Strobo spento (Open)", from: dmx(\.strobeOffFrom), to: dmx(\.strobeOffTo))
                rangeRow("Strobo attivo (Active)", from: dmx(\.strobeActiveFrom), to: dmx(\.strobeActiveTo))

                HStack {
                    Text("Frequenza massima (fine intervallo attivo)")
                    DecimalTextField(title: "Hz", value: hzBinding, minimum: 0.5, maximum: 60, maxFractionDigits: 1, alignment: .trailing)
                        .frame(width: 64)
                    Text("Hz")
                    Stepper("", value: hzBinding, in: 0.5...60, step: 0.5)
                        .labelsHidden()
                }

                HStack {
                    Button("Valori standard") {
                        profile.strobeOffFrom = 0; profile.strobeOffTo = 9
                        profile.strobeActiveFrom = 10; profile.strobeActiveTo = 255
                    }
                    .controlSize(.small)
                    Spacer()
                }

                if invalid || overlaps {
                    Text("Gli intervalli si sovrappongono o hanno «Da» maggiore di «A»: se un valore cade in entrambi vale «Strobo spento»; i valori fuori da «Strobo attivo» lasciano il fascio fisso.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Spento: lo shutter resta aperto e il fascio è fisso. Attivo: la frequenza cresce in modo proporzionale al valore DMX, da 1 Hz all'inizio dell'intervallo fino alla frequenza massima alla fine (\(String(format: "%.1f", profile.strobeMaxHz)) Hz).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    private func rangeRow(_ title: String, from: Binding<Int>, to: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(title).frame(width: 150, alignment: .leading)
            Text("Da")
            IntTextField(value: from)
                .frame(width: 52)
            Text("A")
            IntTextField(value: to)
                .frame(width: 52)
        }
    }
}

// MARK: - Gobo

struct GoboBox: View {
    @Binding var profile: FixtureProfile
    @State private var message: String?

    private var hasOverlap: Bool {
        let s = profile.gobos.sorted { $0.from < $1.from }
        guard s.count > 1 else { return false }
        for i in 1..<s.count where s[i].from <= s[i - 1].to { return true }
        return false
    }

    var body: some View {
        GroupBox(label: Label("Gobo", systemImage: "circle.hexagongrid")) {
            LazyVStack(alignment: .leading, spacing: 8) {       // 4.23: righe gobo create solo quando servono
                Text("Associa a ogni intervallo DMX (0–255) una maschera quadrata in bianco e nero, JPG o PNG: le aree bianche lasciano passare la luce, quelle nere la bloccano. Se l'immagine non è quadrata viene ritagliata al centro. Un intervallo senza immagine è «aperto». Le maschere vengono incorporate nei file scena .artnetstage.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if profile.type == .ledBar {
                    Text("I gobo non sono applicati alle barre LED multi-pixel.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                ForEach($profile.gobos) { $slot in
                    GoboSlotRow(
                        slot: $slot,
                        onDelete: { id in profile.gobos.removeAll { $0.id == id } },
                        onError: { message = $0 }
                    )
                    .equatable()
                }

                HStack {
                    Button("Aggiungi gobo") {
                        let start = min((profile.gobos.map { $0.to }.max() ?? -1) + 1, 255)
                        profile.gobos.append(GoboSlot(from: start, to: min(start + 9, 255), name: "Gobo \(profile.gobos.count + 1)"))
                    }
                    Button("Svuota") { profile.gobos = [] }
                        .disabled(profile.gobos.isEmpty)
                }
                .controlSize(.small)

                if hasOverlap {
                    Text("Alcuni intervalli si sovrappongono: vale il primo che contiene il valore DMX.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }

                // 4.18: oscillazione ottica del disco gobo e alternanza automatica dei gobo.
                GoboShakeEditor(profile: $profile)
                GoboScrollEditor(profile: $profile)
            }
            .padding(6)
        }
    }
}

// MARK: - Oscillazione del gobo (Gobo Shake, 4.18)

/// Intervalli DMX in cui il disco del gobo oscilla. Anima solo l'immagine proiettata nel fascio (rotazione avanti e indietro
/// attorno all'asse ottico): la testa mobile (pan/tilt) non si muove mai.
///
/// 4.21: ogni intervallo può essere associato a uno o più gobo mappati nella fixture (chip con spunta: con un solo gobo l'intervallo
/// è «Gobo 1 shake 64–79», con più gobo è condiviso) e ha un tipo di curva per l'andamento della frequenza (lineare, esponenziale,
/// logaritmica, a S) oltre alla direzione e alle frequenze minima e massima.
struct GoboShakeEditor: View {
    @Binding var profile: FixtureProfile

    private var amplitudeBinding: Binding<Double> {
        Binding(
            get: { profile.goboShakeAmplitude },
            set: { profile.goboShakeAmplitude = min(max($0, 1), 60) }
        )
    }

    private var overlapping: Bool {
        let s = profile.goboShakes.sorted { $0.from < $1.from }
        guard s.count > 1 else { return false }
        for i in 1..<s.count where s[i].from <= s[i - 1].to { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.3)
            Label("Oscillazione Gobo (Gobo Shake)", systemImage: "waveform.path")
                .font(.caption.bold())
            Text("Intervalli DMX in cui il disco del gobo oscilla: l'immagine proiettata ruota avanti e indietro attorno all'asse del fascio, a una frequenza che cresce (da piano a veloce) o cala (da veloce a piano) lungo l'intervallo, secondo la curva scelta. Muove solo l'ottica: pan e tilt della testa non cambiano. Spunta i gobo coinvolti: con un solo gobo l'intervallo mostra quel gobo e lo fa oscillare (es. Gobo 1 shake 64–79, Gobo 2 shake 80–95); con più gobo l'intervallo è condiviso. Senza gobo spuntati l'immagine è quella dello slot che contiene lo stesso valore DMX.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let chips = goboChips
            ForEach($profile.goboShakes) { $range in
                GoboShakeRowView(
                    range: $range,
                    gobos: chips,
                    overlapNames: overlapNames(for: range),
                    onDelete: { id in profile.goboShakes.removeAll { $0.id == id } }
                )
                .equatable()          // 4.22: cliccare un gobo o cambiare un intervallo rivaluta solo quella riga
            }
            HStack(spacing: 8) {
                Button("Aggiungi intervallo di oscillazione") { addRange() }
                Button("Un intervallo per ogni gobo") { addRangePerGobo() }
                    .disabled(profile.gobos.isEmpty)
                    .help("Crea un intervallo di 16 valori, associato a ciascun gobo che non ne ha ancora uno, dopo l'ultimo intervallo")
                Button("Svuota") { profile.goboShakes = [] }
                    .disabled(profile.goboShakes.isEmpty)
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            HStack(spacing: 6) {
                Text("Ampiezza ±").font(.caption)
                DecimalTextField(value: amplitudeBinding, minimum: 1, maximum: 60, maxFractionDigits: 1, alignment: .trailing)
                    .frame(width: 58)
                Text("° (rotazione massima del gobo da fermo)").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if overlapping {
                Text("Alcuni intervalli di oscillazione si sovrappongono: vale il primo che contiene il valore DMX.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func addRange() {
        let usedEnd = profile.goboShakes.map { $0.to }.max() ?? profile.gobos.map { $0.to }.max() ?? 99
        let start = min(usedEnd + 1, 255)
        profile.goboShakes.append(GoboShakeRange(from: start, to: min(start + 31, 255)))
    }

    /// Un intervallo di 16 valori per ogni gobo che non è ancora associato a nessun intervallo (4.21), uno dopo l'altro.
    private func addRangePerGobo() {
        var start = min((profile.goboShakes.map { $0.to }.max() ?? profile.gobos.map { $0.to }.max() ?? 99) + 1, 255)
        let covered = Set(profile.goboShakes.flatMap { $0.goboIDs })
        for gobo in profile.gobos.sorted(by: { $0.from < $1.from }) where !covered.contains(gobo.id) {
            guard start <= 255 else { break }
            let end = min(start + 15, 255)
            profile.goboShakes.append(GoboShakeRange(from: start, to: end, goboIDs: [gobo.id]))
            start = end + 1
        }
    }

    /// Gobo mappati per DMX crescente, ridotti a identificativo, nome e slot (4.22): è ciò che le righe confrontano e disegnano.
    private var goboChips: [GoboChipInfo] {
        profile.gobos
            .sorted { $0.from < $1.from }
            .map { GoboChipInfo(id: $0.id, name: $0.name, from: $0.from, to: $0.to) }
    }

    /// Gobo mappati che si sovrappongono all'intervallo ma non sono tra quelli associati: nell'intervallo vale l'oscillazione.
    /// Restituisce l'elenco già scritto («Gobo 2 (80–95), …») o nil se non c'è nulla da segnalare.
    private func overlapNames(for range: GoboShakeRange) -> String? {
        guard !profile.shakeGobos(range).isEmpty else { return nil }
        let hit = profile.gobos.filter { slot in
            !range.goboIDs.contains(slot.id) && max(slot.from, range.from) <= min(slot.to, range.to)
        }
        guard !hit.isEmpty else { return nil }
        return hit.map { "\($0.name) (\($0.from)–\($0.to))" }.joined(separator: ", ")
    }
}

/// Gobo mappato come lo vede una riga di oscillazione (4.22).
struct GoboChipInfo: Hashable, Identifiable {
    let id: UUID
    let name: String
    let from: Int
    let to: Int
}

/// Riga di un intervallo di oscillazione (4.22): struct a sé, `Equatable` (con `.equatable()` nell'elenco).
///
/// Si confrontano solo l'intervallo, l'elenco dei gobo (nomi e slot) e l'avviso di sovrapposizione; il blocco `onDelete`
/// non entra nel confronto perché elimina per identificativo dal profilo attuale. Spuntare `Gobo-03` o cambiare un valore DMX
/// rivaluta quindi una sola riga, non tutti gli intervalli, i canali e le ottiche della fixture.
struct GoboShakeRowView: View, Equatable {
    @Binding var range: GoboShakeRange
    let gobos: [GoboChipInfo]
    let overlapNames: String?
    let onDelete: (UUID) -> Void

    static func == (lhs: GoboShakeRowView, rhs: GoboShakeRowView) -> Bool {
        lhs.range == rhs.range && lhs.gobos == rhs.gobos && lhs.overlapNames == rhs.overlapNames
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            dmxLine
            frequencyLine
            curveLine
            goboLine
        }
        .padding(.vertical, 2)
        .textFieldStyle(.glass)
    }

    private var dmxLine: some View {
        HStack(spacing: 6) {
            Text("DMX").font(.caption).foregroundStyle(.secondary)
            IntTextField(value: Binding<Int>(
                get: { range.from },
                set: {
                    range.from = min(max($0, 0), 255)
                    if range.to < range.from { range.to = range.from }
                }
            ))
                .frame(width: 46)
            Text("–")
            IntTextField(value: Binding<Int>(
                get: { range.to },
                set: { range.to = min(max($0, range.from), 255) }
            ))
                .frame(width: 46)
            Picker("", selection: $range.direction) {
                ForEach(GoboShakeDirection.allCases) { Text($0.shortName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            .help("Andamento della frequenza lungo l'intervallo DMX")
            Spacer(minLength: 0)
            Button(role: .destructive) {
                onDelete(range.id)
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless)
            .help("Elimina l'intervallo di oscillazione")
        }
    }

    private var frequencyLine: some View {
        HStack(spacing: 6) {
            Text("Frequenza").font(.caption).foregroundStyle(.secondary)
            Text("min").font(.caption)
            DecimalTextField(value: hzBinding(\.minHz), minimum: GoboShakeRange.hzRange.lowerBound,
                             maximum: GoboShakeRange.hzRange.upperBound, maxFractionDigits: 2, alignment: .trailing)
                .frame(width: 58)
            Text("max").font(.caption)
            DecimalTextField(value: hzBinding(\.maxHz), minimum: GoboShakeRange.hzRange.lowerBound,
                             maximum: GoboShakeRange.hzRange.upperBound, maxFractionDigits: 2, alignment: .trailing)
                .frame(width: 58)
            Text("Hz").font(.caption)
            Text(range.direction == .slowToFast ? "min all'inizio → max alla fine" : "max all'inizio → min alla fine")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    /// Tipo di curva dell'andamento della frequenza (4.21), con il disegno della forma scelta.
    private var curveLine: some View {
        HStack(spacing: 6) {
            Text("Curva").font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $range.curve) {
                ForEach(GoboShakeCurve.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 210)
            .help("Come cambia la frequenza lungo l'intervallo DMX: \(range.curve.detail)")
            GoboShakeCurveGlyph(curve: range.curve, direction: range.direction)
                .frame(width: 46, height: 22)
            Text(range.curve.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    /// Gobo coinvolti (4.21): «Qualsiasi» (nessuna associazione) oppure uno o più gobo mappati, con avviso sugli slot coperti.
    private var goboLine: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Gobo coinvolti").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            ChipFlowLayout(spacing: 6, rowSpacing: 6) {
                SelectableChip(
                    title: "Qualsiasi",
                    isOn: range.goboIDs.isEmpty,
                    help: "Nessuna associazione: oscilla il gobo dello slot che contiene lo stesso valore DMX",
                    action: { range.goboIDs = [] }
                )
                ForEach(gobos) { gobo in
                    SelectableChip(
                        title: gobo.name,
                        isOn: range.goboIDs.contains(gobo.id),
                        help: "\(gobo.name) · slot DMX \(gobo.from)–\(gobo.to). Spunta per far oscillare questo gobo nell'intervallo.",
                        action: {
                            let on = !range.goboIDs.contains(gobo.id)
                            range.setInvolved(id: gobo.id, on)
                        }
                    )
                }
            }
            if gobos.isEmpty {
                Text("Nessun gobo mappato: aggiungi gli slot gobo sopra per poterli associare.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let names = overlapNames {
                Text("L'intervallo si sovrappone a questi slot: \(names). Nei valori in comune vale l'oscillazione del gobo spuntato.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func hzBinding(_ keyPath: WritableKeyPath<GoboShakeRange, Double>) -> Binding<Double> {
        Binding<Double>(
            get: { range[keyPath: keyPath] },
            set: { value in
                var r = range
                r[keyPath: keyPath] = value
                r.sanitize()
                if r != range { range = r }
            }
        )
    }
}

/// Disegno della forma della curva di oscillazione (4.21): frequenza (verticale) lungo l'intervallo DMX (orizzontale).
struct GoboShakeCurveGlyph: View {
    let curve: GoboShakeCurve
    var direction: GoboShakeDirection = .slowToFast

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 3
            let w = size.width - 2 * inset
            let h = size.height - 2 * inset
            var path = Path()
            let steps = 28
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let k = curve.shape(t)
                let level = direction == .slowToFast ? k : 1 - k          // 1 = frequenza massima
                let point = CGPoint(x: inset + w * CGFloat(t), y: inset + h * CGFloat(1 - level))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(Path(CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 1)),
                           with: .color(Color.white.opacity(0.18)), lineWidth: 0.5)
            context.stroke(path, with: .color(Color.accentColor), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityLabel("Forma della curva")
        .accessibilityValue(curve.title)
    }
}

// MARK: - Alternanza gobo automatica (4.18)

/// Sotto-sezione «Alternanza Gobo Automatica»: nella zona DMX scelta il canale Gobo non seleziona più uno slot ma alterna da solo
/// tutti i gobo configurati, alla velocità data dalla curva a punti (editor comune `ScrollCurveEditor`).
struct GoboScrollEditor: View {
    @Binding var profile: FixtureProfile

    private var config: Binding<GoboScrollConfig> {
        Binding(
            get: { profile.goboScroll ?? GoboScrollConfig() },
            set: { profile.goboScroll = $0 }
        )
    }

    private var scroll: GoboScrollConfig { profile.goboScroll ?? GoboScrollConfig() }

    private var cycle: [GoboSlot] { profile.goboScrollCycle(scroll) }

    private var warnings: [String] {
        var out: [String] = []
        if profile.gobos.isEmpty {
            out.append("Nessun gobo configurato: l'alternanza non ha nulla da far girare.")
        }
        let partly = profile.gobos.filter { slot in
            max(slot.from, scroll.from) <= min(slot.to, scroll.to) && !(slot.from >= scroll.from && slot.to <= scroll.to)
        }
        if !partly.isEmpty {
            let names = partly.map { "\($0.name) (\($0.from)–\($0.to))" }.joined(separator: ", ")
            out.append("La zona \(scroll.from)–\(scroll.to) si sovrappone a questi slot: \(names). Nella zona vale l'alternanza.")
        }
        let inside = profile.gobos.filter { $0.from >= scroll.from && $0.to <= scroll.to }
        if !inside.isEmpty && inside.count < profile.gobos.count {
            let names = inside.map { $0.name }.joined(separator: ", ")
            out.append("Gli slot interamente dentro la zona (\(names)) non fanno parte del ciclo.")
        }
        return out
    }

    var body: some View {
        ScrollCurveEditor(
            config: config,
            title: "Alternanza Gobo Automatica",
            symbol: "arrow.left.arrow.right.circle",
            help: "Nella zona DMX scelta il canale Gobo non seleziona più un gobo: la fixture alterna da sola tutti i gobo configurati (nell'ordine dei valori DMX crescenti, poi ricomincia), a una velocità che dipende dal valore DMX secondo la curva sotto. Un cambio = un passo di gobo.",
            changeNoun: "cambi gobo",
            warnings: warnings
        ) {
            cycleRow
        }
    }

    /// Ordine in cui i gobo si alternano.
    private var cycleRow: some View {
        HStack(spacing: 4) {
            Text("Ciclo").font(.caption).foregroundStyle(.secondary)
            ForEach(cycle) { slot in
                cycleThumb(slot)
                    .help("\(slot.name) · DMX \(slot.from)–\(slot.to)")
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func cycleThumb(_ slot: GoboSlot) -> some View {
        if let img = GoboThumbnailCache.image(for: slot) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.medium)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary.opacity(0.5)))
        } else {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3]))
                .frame(width: 24, height: 24)
                .overlay(Image(systemName: "circle.dashed").font(.system(size: 10)).foregroundStyle(.secondary))
        }
    }
}

/// Riga di uno slot gobo. 4.22: `Equatable` (con `.equatable()` nell'elenco): si confrontano i campi che la riga mostra e la
/// `revision` dell'immagine (non i byte del PNG), e la miniatura viene dalla cache `GoboThumbnailCache` invece di
/// decodificare il PNG a ogni valutazione.
struct GoboSlotRow: View, Equatable {
    @Binding var slot: GoboSlot
    let onDelete: (UUID) -> Void
    let onError: (String?) -> Void

    static func == (lhs: GoboSlotRow, rhs: GoboSlotRow) -> Bool {
        let a = lhs.slot
        let b = rhs.slot
        return a.id == b.id && a.from == b.from && a.to == b.to && a.name == b.name
            && a.revision == b.revision && a.sourceName == b.sourceName && a.hasImage == b.hasImage
    }

    private var fromBinding: Binding<Int> {
        Binding(
            get: { slot.from },
            set: {
                slot.from = min(max($0, 0), 255)
                if slot.to < slot.from { slot.to = slot.from }
            }
        )
    }

    private var toBinding: Binding<Int> {
        Binding(
            get: { slot.to },
            set: { slot.to = min(max($0, slot.from), 255) }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            thumbnail
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    IntTextField(value: fromBinding)
                        .frame(width: 46)
                    Text("–")
                    IntTextField(value: toBinding)
                        .frame(width: 46)
                    FastBufferedTextField("Nome", text: $slot.name)
                }
                .textFieldStyle(.glass)
                HStack(spacing: 8) {
                    Button(slot.hasImage ? "Cambia immagine…" : "Scegli immagine…") { chooseImage() }
                    if slot.hasImage {
                        Button("Rimuovi (aperto)") {
                            slot.imageData = nil
                            slot.sourceName = nil
                            slot.revision = UUID()
                        }
                    }
                    if let n = slot.sourceName {
                        Text(n).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .controlSize(.small)
            }
            Button(role: .destructive) { onDelete(slot.id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let img = GoboThumbnailCache.image(for: slot) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.medium)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.5)))
        } else {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3]))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: "circle.dashed").foregroundStyle(.secondary))
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = "Scegli la maschera del gobo"
        panel.message = "Immagine quadrata in bianco e nero (JPG o PNG): bianco = luce, nero = bloccato."
        panel.prompt = "Scegli"
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let png = try GoboImageImporter.normalizedPNG(from: url)
            slot.imageData = png
            slot.revision = UUID()
            slot.sourceName = url.lastPathComponent
            GoboMaskCache.prewarm([slot])          // 4.22: la maschera si decodifica in background, non nel renderer
            let base = url.deletingPathExtension().lastPathComponent
            if slot.name.isEmpty || slot.name.hasPrefix("Gobo ") || slot.name == "Aperto" { slot.name = base }
            onError(nil)
        } catch {
            onError("«\(url.lastPathComponent)»: \(error.localizedDescription)")
        }
    }
}

// MARK: - Prisma radiale

/// Modalità del prisma di cui si modifica la geometria (i due intervalli DMX in cui il prisma è inserito).
private enum PrismEditorMode: String, CaseIterable, Identifiable {
    case fixed, rotating
    var id: String { rawValue }
}

struct PrismBox: View {
    @Binding var profile: FixtureProfile
    @State private var mode: PrismEditorMode = .fixed
    @State private var previewSpin = false

    private func dmx(_ kp: WritableKeyPath<FixtureProfile, Int>) -> Binding<Int> {
        Binding(
            get: { profile[keyPath: kp] },
            set: { profile[keyPath: kp] = min(max($0, 0), 255) }
        )
    }

    private var overlaps: Bool {
        let r = [
            (profile.prismOffFrom, profile.prismOffTo),
            (profile.prismStaticFrom, profile.prismStaticTo),
            (profile.prismRotFrom, profile.prismRotTo)
        ]
        for i in 0..<r.count {
            if r[i].0 > r[i].1 { return true }
            for j in (i + 1)..<r.count where max(r[i].0, r[j].0) <= min(r[i].1, r[j].1) { return true }
        }
        return false
    }

    // MARK: Geometria (4.17)

    /// Vero quando si guarda la scheda «Rotazione» e questa eredita la geometria del prisma fisso.
    private var inheritsFixed: Bool { mode == .rotating && profile.prismRotLinked }

    /// Geometria in modifica: quella del prisma fisso, oppure quella dedicata alla rotazione (se non è ereditata).
    private var layoutBinding: Binding<PrismLayout> {
        Binding(
            get: { profile.prismLayout(rotating: mode == .rotating) },
            set: { newValue in
                if mode == .rotating && !profile.prismRotLinked {
                    profile.prismRotLayout = newValue
                } else {
                    profile.prismStaticLayout = newValue
                }
            }
        )
    }

    private var linkBinding: Binding<Bool> {
        Binding(
            get: { profile.prismRotLinked },
            set: { linked in profile.prismRotLayout = linked ? nil : profile.prismFixedLayout }
        )
    }

    private var geometrySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Geometria dei sotto-fasci · cerchi concentrici")
                .font(.caption.bold())
            Picker("", selection: $mode) {
                Text("Fisso · \(profile.prismStaticFrom)–\(profile.prismStaticTo)").tag(PrismEditorMode.fixed)
                Text("Rotazione · \(profile.prismRotFrom)–\(profile.prismRotTo)").tag(PrismEditorMode.rotating)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if mode == .rotating {
                rotationOptions
            }
            PrismLayoutEditor(layout: layoutBinding, spinning: mode == .rotating && previewSpin, isEnabled: !inheritsFixed)
                .equatable()
        }
    }

    private var rotationOptions: some View {
        HStack(spacing: 14) {
            Toggle("Stessa geometria del prisma fisso", isOn: linkBinding)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("Spuntato: la rotazione usa il disegno del prisma fisso. Togli la spunta per darle livelli e copie diversi.")
            Toggle("Anteprima in rotazione", isOn: $previewSpin)
                .toggleStyle(.checkbox)
                .font(.caption)
            Spacer(minLength: 0)
        }
    }

    // MARK: Intervalli DMX

    private var intervalsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Intervalli DMX del canale Prisma (0–255)")
                .font(.caption.bold())
            rangeRow("Spento (Off)", from: dmx(\.prismOffFrom), to: dmx(\.prismOffTo))
            rangeRow("Attivo fisso (Static)", from: dmx(\.prismStaticFrom), to: dmx(\.prismStaticTo))
            rangeRow("Rotazione (Rotation)", from: dmx(\.prismRotFrom), to: dmx(\.prismRotTo))

            Stepper(value: $profile.prismMinRPM, in: 0.5...max(profile.prismMaxRPM, 0.5), step: 0.5) {
                Text("Velocità a inizio rotazione: \(String(format: "%.1f", profile.prismMinRPM)) giri/min").monospacedDigit()
            }
            Stepper(value: $profile.prismMaxRPM, in: 1...600, step: 5) {
                Text("Velocità a fine rotazione: \(Int(profile.prismMaxRPM)) giri/min").monospacedDigit()
            }

            HStack {
                Button("Valori standard") {
                    profile.prismOffFrom = 0; profile.prismOffTo = 9
                    profile.prismStaticFrom = 10; profile.prismStaticTo = 127
                    profile.prismRotFrom = 128; profile.prismRotTo = 255
                }
                .controlSize(.small)
                Spacer()
            }

            if overlaps {
                Text("Gli intervalli si sovrappongono o hanno «Da» maggiore di «A»: vale il primo in ordine Spento, Rotazione, Fisso; i valori fuori da ogni intervallo lasciano il prisma spento.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footnote: String {
        let fixedTotal = profile.prismFixedLayout.total
        let spinTotal = profile.prismSpinLayout.total
        return "Spento: fascio singolo. Fisso: il fascio si duplica nel disegno scelto (\(fixedTotal) sotto-fasci su cerchi concentrici attorno all'asse ottico), senza ruotare. Rotazione: il disegno (\(spinTotal) sotto-fasci) ruota in modo continuo e la velocità cresce dal valore iniziale (lenta) a quello finale (veloce) dell'intervallo. Con un canale «Prisma rotazione» dedicato, il disegno in rotazione si vede quando quel canale è sopra 0. Il punto centrale non ruota. La stessa geometria è usata dalla vista 3D e dal Pacchetto per l'IA di QLab."
    }

    var body: some View {
        GroupBox(label: Label("Prisma radiale", systemImage: "hexagon")) {
            VStack(alignment: .leading, spacing: 10) {
                if profile.type == .ledBar {
                    Text("Il prisma non è applicato alle barre LED multi-pixel.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                geometrySection
                Divider().opacity(0.3)
                intervalsSection
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    private func rangeRow(_ title: String, from: Binding<Int>, to: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(title).frame(width: 150, alignment: .leading)
            Text("Da")
            IntTextField(value: from)
                .frame(width: 52)
            Text("A")
            IntTextField(value: to)
                .frame(width: 52)
        }
    }
}
