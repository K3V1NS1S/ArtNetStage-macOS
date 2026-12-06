import SwiftUI

/// Selettore del punto della canzone a cui associare una scelta: «Tutto il brano» oppure un marker.
struct QLabMarkerPicker: View {
    @ObservedObject var model: QLabSyncModel
    @Binding var markerID: UUID?

    var body: some View {
        Picker("", selection: $markerID) {
            Text("Tutto il brano").tag(UUID?.none)
            ForEach(model.markers.sorted { $0.time < $1.time }) { m in
                Text("\(QLabTime.format(m.time)) · \(m.label.isEmpty ? "—" : m.label)").tag(UUID?.some(m.id))
            }
        }
        .labelsHidden()
        .frame(maxWidth: 240)
        .help("Punto della canzone in cui usare questa scelta (opzionale)")
    }
}

/// Pannello compatto di opzioni di una luce spuntata nella sezione B (v4.3): colori, strobo, gobo, prisma, pixel
/// ed eventuali note, in base a ciò che la fixture sa fare (canali mappati nella scheda Luci).
struct QLabLightOptionsView: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture
    @Environment(\.sectionTheme) private var theme

    private var p: FixtureProfile { fixture.profile }
    private var wheel: ChannelDefinition? { p.channels.first { $0.role == .colorWheel } }
    private var pixelCount: Int { p.pixelLayout.count > 1 ? p.pixelLayout.count : 0 }

    private var cfg: Binding<QLabLightConfig> {
        Binding(get: { model.config(for: fixture.id) }, set: { model.setConfig($0, for: fixture.id) })
    }

    private func mutate(_ change: (inout QLabLightConfig) -> Void) {
        var c = model.config(for: fixture.id)
        change(&c)
        model.setConfig(c, for: fixture.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if p.qlabHasColor { colorsBox }
            if p.hasChannel(.strobe) { strobeBox }
            if p.hasChannel(.gobo) { goboBox }
            if p.hasChannel(.prism) { prismBox }
            if pixelCount > 0 { pixelBox }
            notesBox
        }
    }

    // MARK: Contenitore e componenti comuni

    private func box<Content: View>(_ title: String, _ icon: String, trailing: AnyView? = nil,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(title, systemImage: icon)
                    .font(.caption.bold())
                    .foregroundColor(theme.accent)
                Spacer(minLength: 4)
                if let trailing { trailing }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.2)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func presence(_ value: Binding<Bool>) -> AnyView {
        AnyView(
            Picker("", selection: value) {
                Text("Assente").tag(false)
                Text("Presente").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
        )
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").foregroundColor(Color.red.opacity(0.75)) }
            .buttonStyle(.plain)
            .help("Rimuovi")
    }

    private func markerRow(_ marker: Binding<UUID?>) -> some View {
        HStack(spacing: 6) {
            Text("Punto del brano").font(.caption2).foregroundColor(.secondary)
            QLabMarkerPicker(model: model, markerID: marker)
            Spacer(minLength: 0)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Colori

    private static let presets: [(String, String)] = [
        ("Rosso", "#FF0000"), ("Arancio", "#FF7A00"), ("Giallo", "#FFE000"), ("Verde", "#00FF40"),
        ("Ciano", "#00E5FF"), ("Blu", "#0030FF"), ("Magenta", "#FF00AA"), ("Bianco", "#FFFFFF")
    ]

    private var colorsBox: some View {
        box(p.qlabUsesColorWheel ? "Colori · ruota colori" : (p.hasChannel(.white) ? "Colori · RGBW" : "Colori · RGB"), "paintpalette") {
            if cfg.wrappedValue.colors.isEmpty {
                caption("Nessun colore scelto: l'IA propone la palette in base al genere. Aggiungi uno o più colori per fissarla.")
            }
            ForEach(cfg.colors) { $step in
                VStack(alignment: .leading, spacing: 4) {
                    if p.qlabUsesColorWheel { wheelStepRow($step) } else { rgbStepRow($step) }
                    markerRow($step.markerID)
                }
                .padding(.vertical, 3)
                Divider().opacity(0.3)
            }
            if p.qlabUsesColorWheel { wheelChips } else { rgbAdders }
            if cfg.wrappedValue.colors.count > 1 {
                HStack(spacing: 8) {
                    Text("Passaggio tra i colori").font(.caption2).foregroundColor(.secondary)
                    Picker("", selection: cfg.transition) {
                        ForEach(QLabTransitionStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func rgbStepRow(_ step: Binding<QLabColorStep>) -> some View {
        HStack(spacing: 8) {
            ColorPicker("", selection: Binding(
                get: { QLabColor.color(hex: step.wrappedValue.hex) },
                set: { step.wrappedValue.hex = QLabColor.hex(from: $0) }
            ), supportsOpacity: false)
            .labelsHidden()
            .help("Ruota colori del sistema")
            FastBufferedTextField("#RRGGBB", text: Binding(
                get: { step.wrappedValue.hex.uppercased() },
                set: { if let c = QLabColor.parseHex($0) { step.wrappedValue.hex = QLabColor.hex(r: c.r, g: c.g, b: c.b) } }
            ))
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 88)
            .help("Codice HEX, es. #FF00AA")
            FastBufferedTextField("R, G, B", text: Binding(
                get: { QLabColor.rgbText(step.wrappedValue.hex) },
                set: { if let c = QLabColor.parseRGB($0) { step.wrappedValue.hex = QLabColor.hex(r: c.r, g: c.g, b: c.b) } }
            ))
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 104)
            .help("Valori RGB 0–255, es. 255, 0, 170")
            Spacer(minLength: 0)
            removeButton { let id = step.wrappedValue.id; mutate { $0.colors.removeAll { $0.id == id } } }
        }
    }

    private func wheelStepRow(_ step: Binding<QLabColorStep>) -> some View {
        let slot = wheel?.wheelSlots.first { $0.id == step.wrappedValue.slotID }
        return HStack(spacing: 8) {
            ColorSlotSwatch(colors: slot?.colors ?? ["#808080"], diameter: 18)
            Text(slot?.name ?? "Slot non più presente").font(.callout.weight(.semibold))
            if let slot {
                Text("DMX \(slot.from)–\(slot.to)").font(.system(.caption2, design: .monospaced)).foregroundColor(.secondary)
                if slot.isMultiColor {
                    Text(slot.kindText).font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 0)
            removeButton { let id = step.wrappedValue.id; mutate { $0.colors.removeAll { $0.id == id } } }
        }
    }

    private var rgbAdders: some View {
        HStack(spacing: 6) {
            Button { mutate { $0.colors.append(QLabColorStep(hex: "#FF0000")) } } label: {
                Label("Aggiungi colore", systemImage: "plus")
            }
            .controlSize(.small)
            ForEach(Self.presets, id: \.1) { preset in
                Button { mutate { $0.colors.append(QLabColorStep(hex: preset.1)) } } label: {
                    Circle()
                        .fill(QLabColor.color(hex: preset.1))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("Aggiungi \(preset.0) (\(preset.1))")
            }
            Spacer(minLength: 0)
        }
    }

    /// Chip dei colori realmente mappati nei canali della ruota di questa fixture.
    private var wheelChips: some View {
        let slots = (wheel?.wheelSlots ?? []).sorted { $0.from < $1.from }
        return VStack(alignment: .leading, spacing: 4) {
            if slots.isEmpty {
                caption("Nessun colore configurato sulla ruota: aggiungili nella scheda Luci.")
            } else {
                caption("Tocca un colore per aggiungerlo alla sequenza:")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(slots) { slot in
                        Button { mutate { $0.colors.append(QLabColorStep(slotID: slot.id)) } } label: {
                            HStack(spacing: 5) {
                                ColorSlotSwatch(colors: slot.colors, diameter: 15)
                                Text(slot.name).font(.caption).lineLimit(1)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("DMX \(slot.from)–\(slot.to) · \(slot.kindText)")
                    }
                }
            }
        }
    }

    // MARK: Strobo

    private var strobeBox: some View {
        box("Strobo", "bolt.fill", trailing: presence(cfg.strobePresent)) {
            let open = QLabDMX.strobeOpen(p)
            if !cfg.wrappedValue.strobePresent {
                caption("Assente: l'IA riceve il valore DMX \(open) per «Strobo spento (Open)» (intervallo \(p.strobeOffFrom)–\(p.strobeOffTo) della scheda Luci) e lo mantiene in tutte le cue.")
            } else {
                Picker("", selection: cfg.strobeDivision) {
                    ForEach(QLabStrobeDivision.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                strobeResult
                caption("Hz = BPM / 60 × moltiplicatore (1/4 = un lampo per battito). Il DMX è mappato solo nell'intervallo attivo \(p.strobeActiveFrom)–\(p.strobeActiveTo), saltando l'Open (\(p.strobeOffFrom)–\(p.strobeOffTo)); massimo \(String(format: "%g", p.strobeMaxHz)) Hz.")
            }
        }
    }

    @ViewBuilder
    private var strobeResult: some View {
        let division = cfg.wrappedValue.strobeDivision
        if let bpm = model.bpm, bpm > 0 {
            if let mult = division.multiplier {
                let r = QLabDMX.strobe(p, bpm: bpm, multiplier: mult)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(String(format: "%.1f", bpm)) BPM · \(division.rawValue) → \(String(format: "%.2f", r.hz)) Hz → DMX \(r.dmx) (\(String(format: "%.0f", r.normalized * 100)) %, \(String(format: "%.3f", r.normalized)))")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                    if r.clamped {
                        Text("Oltre il massimo della fixture: limitato a fine intervallo.").font(.caption2).foregroundColor(.orange)
                    }
                }
            } else {
                let lo = QLabDMX.strobe(p, bpm: bpm, multiplier: 2), hi = QLabDMX.strobe(p, bpm: bpm, multiplier: 8)
                Text("Random: valori a caso tra DMX \(lo.dmx) (1/8 = \(String(format: "%.2f", lo.hz)) Hz) e \(hi.dmx) (1/32 = \(String(format: "%.2f", hi.hz)) Hz)")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
            }
        } else {
            Text("Importa e analizza una traccia per conoscere il BPM e calcolare Hz e DMX.")
                .font(.caption2).foregroundColor(.orange)
        }
    }

    // MARK: Gobo

    private var goboBox: some View {
        box("Gobo", "circle.hexagongrid.fill", trailing: presence(cfg.goboPresent)) {
            if !cfg.wrappedValue.goboPresent {
                caption("Assente: gobo aperto (valore 0) in tutte le cue.")
            } else if p.gobos.isEmpty {
                caption("Nessun gobo mappato nella scheda Luci per questa fixture.")
            } else {
                ForEach(cfg.goboSteps) { $step in
                    let g = p.gobos.first { $0.id == step.slotID }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "circle.hexagongrid").foregroundColor(theme.accent)
                            Text(g?.name ?? "Gobo non più presente").font(.callout.weight(.semibold))
                            if let g {
                                Text("DMX \(g.from)–\(g.to)").font(.system(.caption2, design: .monospaced)).foregroundColor(.secondary)
                            }
                            Spacer(minLength: 0)
                            removeButton { let id = step.id; mutate { $0.goboSteps.removeAll { $0.id == id } } }
                        }
                        markerRow($step.markerID)
                    }
                    .padding(.vertical, 3)
                    Divider().opacity(0.3)
                }
                Menu {
                    ForEach(p.gobos.sorted { $0.from < $1.from }) { g in
                        Button("\(g.name) (\(g.from)–\(g.to))") { mutate { $0.goboSteps.append(QLabGoboStep(slotID: g.id)) } }
                    }
                } label: {
                    Label("Aggiungi gobo", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                if cfg.wrappedValue.goboSteps.isEmpty { caption("Nessun gobo scelto: l'IA sceglie tra quelli mappati.") }
            }
        }
    }

    // MARK: Prisma

    private var prismBox: some View {
        box("Prisma", "rhombus.fill", trailing: presence(cfg.prismPresent)) {
            if !cfg.wrappedValue.prismPresent {
                caption("Assente: prisma spento (valore \(p.prismOffFrom)) in tutte le cue.")
            } else {
                ForEach(cfg.prismSteps) { $step in
                    let r = QLabDMX.prism(p, step)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Picker("", selection: $step.rotating) {
                                Text("Fisso").tag(false)
                                Text("In rotazione").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 190)
                            Spacer(minLength: 0)
                            removeButton { let id = step.id; mutate { $0.prismSteps.removeAll { $0.id == id } } }
                        }
                        if step.rotating {
                            HStack(spacing: 8) {
                                Text("Velocità").font(.caption2).foregroundColor(.secondary)
                                Slider(value: $step.speed, in: 0...1)
                                Text("\(String(format: "%.0f", step.speed * 100)) %")
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                        prismGeometryRow(r, rotating: step.rotating)
                        markerRow($step.markerID)
                    }
                    .padding(.vertical, 3)
                    Divider().opacity(0.3)
                }
                Button { mutate { $0.prismSteps.append(QLabPrismStep()) } } label: {
                    Label("Aggiungi impostazione", systemImage: "plus")
                }
                .controlSize(.small)
                caption("Fisso = intervallo \(p.prismStaticFrom)–\(p.prismStaticTo); rotazione = \(p.prismRotFrom)–\(p.prismRotTo), da \(String(format: "%g", p.prismMinRPM)) a \(String(format: "%g", p.prismMaxRPM)) giri/min, mappata in modo proporzionale. La geometria dei livelli concentrici si imposta nella scheda Luci (Prisma radiale) e viene inclusa nel pacchetto per l'IA.")
            }
        }
    }

    /// Valori DMX dell'impostazione e, accanto, mini-anteprima della geometria a cerchi concentrici che il prisma proietta
    /// (si configura nella scheda Luci → «Prisma radiale»; qui è solo in lettura).
    private func prismGeometryRow(_ r: (prismDMX: Int, rotationDMX: Int?, rpm: Double?), rotating: Bool) -> some View {
        let geometry = p.prismLayout(rotating: rotating)
        let dmxText = prismSummary(r, rotating: rotating)
        let geometryText = "Geometria: \(geometry.summary)"
        return HStack(alignment: .center, spacing: 8) {
            PrismLayoutPreview(layout: geometry, diameter: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(dmxText)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                Text(geometryText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func prismSummary(_ r: (prismDMX: Int, rotationDMX: Int?, rpm: Double?), rotating: Bool) -> String {
        var t = "DMX prisma \(r.prismDMX)"
        if let rot = r.rotationDMX { t += " · rotazione \(rot)" }
        if rotating, let rpm = r.rpm { t += " · ≈ \(String(format: "%.0f", rpm)) giri/min" }
        return t
    }

    // MARK: Pixel

    private var pixelBox: some View {
        box("Pixel LED · \(pixelCount) LED", "rectangle.split.3x1.fill") {
            caption("Vista dal pubblico: il pixel 1 è a sinistra. Tocca un LED per passare da Sempre acceso ad Alternato e a Spento.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30, maximum: 48), spacing: 4)], spacing: 4) {
                ForEach(0..<pixelCount, id: \.self) { i in pixelCell(i) }
            }
            HStack(spacing: 10) {
                legend(.on); legend(.alternate); legend(.off)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                ForEach(QLabPixelState.allCases) { st in
                    Button("Tutti: \(shortName(st))") { setAll(st) }
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func shortName(_ s: QLabPixelState) -> String {
        switch s { case .on: return "accesi"; case .alternate: return "alternati"; case .off: return "spenti" }
    }

    private func setAll(_ st: QLabPixelState) {
        mutate { c in c.pixelStates = Array(repeating: st, count: pixelCount) }
    }

    private func pixelFill(_ s: QLabPixelState) -> AnyShapeStyle {
        switch s {
        case .on: return AnyShapeStyle(theme.accent)
        case .alternate:
            return AnyShapeStyle(LinearGradient(stops: [.init(color: theme.accent, location: 0.5),
                                                        .init(color: Color.black.opacity(0.5), location: 0.5)],
                                                startPoint: .leading, endPoint: .trailing))
        case .off: return AnyShapeStyle(Color.black.opacity(0.4))
        }
    }

    private func pixelCell(_ i: Int) -> some View {
        let state = model.config(for: fixture.id).pixelState(i)
        return Button {
            mutate { $0.setPixelState(i, state.next, count: pixelCount) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pixelFill(state))
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(state == .off ? 0.22 : 0.5), lineWidth: 1)
                Text("\(i + 1)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(state == .off ? Color.white.opacity(0.5) : Color.white)
                    .shadow(color: .black.opacity(0.6), radius: 1)
            }
            .frame(height: 32)
        }
        .buttonStyle(.plain)
        .help("Pixel \(i + 1): \(state.rawValue)")
    }

    private func legend(_ s: QLabPixelState) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(pixelFill(s))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.white.opacity(0.4), lineWidth: 0.5))
                .frame(width: 12, height: 12)
            Text(s.rawValue).font(.caption2).foregroundColor(.secondary)
        }
    }

    // MARK: Note

    private var notesBox: some View {
        box("Indicazioni extra", "text.bubble") {
            FastBufferedTextEditor(text: Binding(
                get: { model.hints[fixture.id.uuidString] ?? "" },
                set: { model.hints[fixture.id.uuidString] = $0 }
            ))
            .font(.callout)
            .frame(minHeight: 56, maxHeight: 130)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.25)))
            .help("Note libere per questa luce, es. «Strobo veloce sul ritornello, fascio fisso sul soggetto durante l'assolo»")
            caption("Facoltativo: cosa deve fare questa luce nel pezzo.")
        }
    }
}
