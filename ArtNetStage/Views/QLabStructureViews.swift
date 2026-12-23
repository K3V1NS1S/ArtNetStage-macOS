import SwiftUI
import AppKit

// MARK: - Colori (v4.12)

/// Tavolozza delle regioni (semitrasparenti sulla forma d'onda) e colore dei marker di testo (magenta, diverso dai
/// marker luci ciano e ambra).
enum QLabRegionPalette {
    static let colors: [Color] = [
        Color(red: 0.25, green: 0.60, blue: 1.00),     // blu
        Color(red: 0.30, green: 0.85, blue: 0.45),     // verde
        Color(red: 1.00, green: 0.55, blue: 0.20),     // arancio
        Color(red: 0.75, green: 0.40, blue: 1.00),     // viola
        Color(red: 1.00, green: 0.35, blue: 0.45),     // rosso
        Color(red: 0.20, green: 0.85, blue: 0.85)      // turchese
    ]
    static let names = ["Blu", "Verde", "Arancio", "Viola", "Rosso", "Turchese"]
    static let textMarker = Color(red: 1.0, green: 0.30, blue: 0.80)
    /// Regione Annotazioni (v4.15): ambra, distinta dalle sei tinte delle regioni e dai marker luci.
    static let annotation = QLabRGB.annotationAmber.color

    static func color(_ index: Int) -> Color {
        let n = colors.count
        return colors[((index % n) + n) % n]
    }

    /// Colore di una regione: ambra se è la regione Annotazioni, altrimenti la tinta scelta.
    static func color(for region: QLabRegion) -> Color {
        region.annotation ? annotation : color(region.colorIndex)
    }
}

// MARK: - Strato sulla forma d'onda: regioni e marker di testo

/// Disegna sopra il corpo della forma d'onda le regioni (bande colorate semitrasparenti con etichetta e due maniglie)
/// e i marker di testo. Solo nella scheda Testo. Le bande non intercettano i click: restano cliccabili
/// soltanto l'etichetta (seleziona, trascina per spostare, doppio click per modificare), le maniglie dei bordi
/// (ridimensionano) e i marker di testo, così il corpo sottostante continua a ricevere click e trascinamenti.
/// Durante ogni gesto cambia solo uno stato locale; il modello si aggiorna una volta, al rilascio.
struct WaveformStructureLayer: View {
    @ObservedObject var model: QLabSyncModel
    let duration: Double
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat

    private struct RegionDrag {
        var id: UUID
        var edit: QLabSyncModel.RegionEdit
        var origStart: Double
        var origEnd: Double
        var start: Double
        var end: Double
    }

    private struct MarkerDrag {
        var id: UUID
        var origin: Double
        var time: Double
    }

    @State private var regionDrag: RegionDrag?
    @State private var markerDrag: MarkerDrag?
    @State private var editingRegionID: UUID?
    @State private var editingMarkerID: UUID?

    private func x(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * width }

    private var visibleRegions: [QLabRegion] {
        model.regions.filter { r in
            if regionDrag?.id == r.id { return true }
            return x(r.end) > -20 && x(r.start) < width + 20
        }
    }

    private var visibleTextMarkers: [(index: Int, marker: QLabTextMarker)] {
        var out: [(index: Int, marker: QLabTextMarker)] = []
        for (i, m) in model.textMarkers.enumerated() {
            if markerDrag?.id == m.id {
                out.append((i, m))
                continue
            }
            let px = x(m.time)
            if px > -80 && px < width + 80 { out.append((i, m)) }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(visibleRegions) { r in
                regionView(r)
            }
            ForEach(visibleTextMarkers, id: \.marker.id) { item in
                textMarkerView(item.marker, index: item.index)
            }
            dragBadge
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    // MARK: Regioni

    private func displayRange(_ r: QLabRegion) -> (start: Double, end: Double) {
        if let d = regionDrag, d.id == r.id { return (d.start, d.end) }
        return (r.start, r.end)
    }

    private func regionView(_ r: QLabRegion) -> some View {
        let range = displayRange(r)
        let color = QLabRegionPalette.color(for: r)
        let selected = model.selectedRegionID == r.id
        let x0 = x(range.start)
        let x1 = x(range.end)
        let left = max(x0, 0)
        let right = min(x1, width)
        let visibleWidth = max(right - left, 1)
        let chipMax = max(visibleWidth - 14, 14)
        return ZStack(alignment: .topLeading) {
            // Banda semitrasparente: non riceve click.
            Rectangle()
                .fill(color.opacity(selected ? 0.36 : 0.24))
                .frame(width: visibleWidth, height: height)
                .offset(x: left)
                .allowsHitTesting(false)
            Rectangle()
                .fill(color.opacity(selected ? 0.95 : 0.6))
                .frame(width: visibleWidth, height: 2)
                .offset(x: left)
                .allowsHitTesting(false)
            if x0 >= -6 {
                edgeHandle(r, edit: .start, color: color, selected: selected).offset(x: x0 - 6)
            }
            if x1 <= width + 6 {
                edgeHandle(r, edit: .end, color: color, selected: selected).offset(x: x1 - 6)
            }
            regionChip(r, color: color, selected: selected, maxWidth: chipMax)
                .offset(x: left + 7, y: 6)
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func edgeHandle(_ r: QLabRegion, edit: QLabSyncModel.RegionEdit, color: Color, selected: Bool) -> some View {
        Rectangle()
            .fill(color.opacity(selected ? 1 : 0.8))
            .frame(width: selected ? 3 : 2, height: height)
            .frame(width: 12, height: height)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
            }
            .gesture(regionGesture(r, edit: edit))
            .help(edit == .start ? "Trascina per spostare l'inizio della regione" : "Trascina per spostare la fine della regione")
    }

    private func chipTitle(_ r: QLabRegion) -> String {
        let base: String = r.label.isEmpty ? "—" : r.label
        return r.annotation ? "✎ " + base : base
    }

    private func regionChip(_ r: QLabRegion, color: Color, selected: Bool, maxWidth: CGFloat) -> some View {
        Text(chipTitle(r))
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.black)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .background(Capsule().fill(color.opacity(selected ? 1 : 0.92)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.95 : 0), lineWidth: 1))
            .contentShape(Capsule())
            .onTapGesture(count: 2) {
                resignTextFocus()
                model.selectRegion(r.id)
                editingRegionID = r.id
            }
            .onTapGesture {
                resignTextFocus()
                model.selectRegion(r.id)
            }
            .gesture(regionGesture(r, edit: .move))
            .popover(isPresented: Binding(
                get: { editingRegionID == r.id },
                set: { if !$0 { editingRegionID = nil } }
            ), arrowEdge: .bottom) {
                QLabRegionEditor(model: model, regionID: r.id, autoFocus: true) { editingRegionID = nil }
            }
            .onChange(of: model.regionEditRequest) { req in
                if req == r.id {
                    editingRegionID = r.id
                    model.regionEditRequest = nil
                }
            }
            .help("\(r.label.isEmpty ? "Regione" : r.label): trascina per spostarla, doppio click per modificare, ⌫ per eliminarla")
    }

    private func regionGesture(_ r: QLabRegion, edit: QLabSyncModel.RegionEdit) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
            .onChanged { v in
                if regionDrag?.id != r.id || regionDrag?.edit != edit {
                    resignTextFocus()
                    regionDrag = RegionDrag(id: r.id, edit: edit, origStart: r.start, origEnd: r.end, start: r.start, end: r.end)
                    model.selectRegion(r.id)
                }
                guard let d = regionDrag, d.id == r.id, width > 0 else { return }
                let delta = Double(v.translation.width / width) * span
                if let p = model.previewRegion(r.id, edit: edit, origStart: d.origStart, origEnd: d.origEnd, delta: delta) {
                    regionDrag?.start = p.start
                    regionDrag?.end = p.end
                }
            }
            .onEnded { _ in
                if let d = regionDrag, d.id == r.id { model.setRegionRange(r.id, start: d.start, end: d.end) }
                regionDrag = nil
            }
    }

    // MARK: Marker di testo

    /// Testo dell'etichetta sul marker: la frase del blocco di testo (troncata a 24 caratteri) oppure «♪ N».
    private func chipText(for m: QLabTextMarker, index: Int) -> String {
        guard let p = model.phrase(for: m) else { return "♪ \(index + 1)" }
        return p.count > 24 ? String(p.prefix(24)) + "…" : p
    }

    private func textMarkerView(_ m: QLabTextMarker, index: Int) -> some View {
        let isSelected = model.selectedTextMarkerID == m.id
        let t = (markerDrag?.id == m.id) ? (markerDrag?.time ?? m.time) : m.time
        let color = QLabRegionPalette.textMarker
        let lane = index % 3
        return ZStack {
            Rectangle()
                .fill(color.opacity(isSelected ? 1 : 0.9))
                .frame(width: isSelected ? 3 : 1.5, height: height)
                .shadow(color: color.opacity(isSelected ? 0.9 : 0), radius: 4)
        }
        .frame(width: 14, height: height)
        .contentShape(Rectangle())
        .overlay(alignment: .bottomLeading) {
            // 4.20: la frase dipende dal piano del Teleprompter (calcolato in background): solo questa etichetta osserva lo store.
            QLabPhraseLabel(teleprompter: model.teleprompter) {
                Text(chipText(for: m, index: index))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.black)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(color.opacity(isSelected ? 1 : 0.9)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0), lineWidth: 1))
                    .offset(x: 9, y: -(6 + CGFloat(lane) * 15))
            }
        }
        .offset(x: x(t) - 7, y: 0)
        .onTapGesture(count: 2) {
            resignTextFocus()
            model.selectTextMarker(m.id)
            editingMarkerID = m.id
        }
        .onTapGesture {
            resignTextFocus()
            model.selectTextMarker(m.id)
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
                .onChanged { v in
                    if markerDrag?.id != m.id {
                        resignTextFocus()
                        markerDrag = MarkerDrag(id: m.id, origin: m.time, time: m.time)
                        model.selectTextMarker(m.id)
                    }
                    guard let origin = markerDrag?.origin, width > 0 else { return }
                    let dt = Double(v.translation.width / width) * span
                    markerDrag?.time = min(max(origin + dt, 0), duration)
                }
                .onEnded { _ in
                    if let d = markerDrag, d.id == m.id { model.setTextMarkerTime(m.id, d.time) }
                    markerDrag = nil
                }
        )
        .popover(isPresented: Binding(
            get: { editingMarkerID == m.id },
            set: { if !$0 { editingMarkerID = nil } }
        ), arrowEdge: .bottom) {
            QLabTextMarkerEditor(model: model, markerID: m.id) { editingMarkerID = nil }
        }
        .help("Marker di testo (inizio frase): trascina per spostarlo, doppio click per modificare, ⌫ per eliminarlo")
    }

    // MARK: Tempo in tempo reale durante i trascinamenti

    @ViewBuilder
    private var dragBadge: some View {
        if let d = markerDrag {
            badge("\(QLabTime.format(d.time))  ·  \(QLabTime.seconds(d.time)) s", centerX: x(d.time))
        } else if let d = regionDrag {
            badge("\(QLabTime.format(d.start)) → \(QLabTime.format(d.end))  ·  \(QLabTime.seconds(d.end - d.start)) s",
                  centerX: (x(d.start) + x(d.end)) / 2)
        }
    }

    private func badge(_ text: String, centerX: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundColor(.black)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.95)))
            .fixedSize()
            .offset(x: min(max(centerX, 100), max(width - 100, 100)) - 90, y: height - 28)
            .allowsHitTesting(false)
    }
}

// MARK: - Velocità di scorrimento della regione (v4.16)

/// Controllo della velocità di scorrimento di una regione cantata: moltiplicatore 0,25×…3,0× (predefinito 1,00×) con
/// cursore, campo numerico e azzeramento. Lo spostamento verticale base del blocco di testo della regione viene
/// moltiplicato per questo valore, sia nell'anteprima sia nei Fade Cue dello script QLab. Disattivato per le regioni
/// strumentali e per la regione Annotazioni, che non scorrono.
struct QLabSpeedControl: View {
    @ObservedObject var model: QLabSyncModel
    let regionID: UUID
    var sliderWidth: CGFloat = 90

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.minimum = NSNumber(value: QLabRegion.speedRange.lowerBound)
        f.maximum = NSNumber(value: QLabRegion.speedRange.upperBound)
        return f
    }()

    private var speedBinding: Binding<Double> {
        Binding<Double>(
            get: { model.region(regionID)?.speed ?? 1.0 },
            set: { model.setRegionSpeed(regionID, $0) }
        )
    }

    var body: some View {
        if let r = model.region(regionID) {
            let active = !r.annotation && !r.instrumental
            let isDefault = abs(r.speed - 1.0) < 0.0001
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Slider(value: speedBinding, in: QLabRegion.speedRange, step: QLabRegion.speedStep)
                    .frame(width: sliderWidth)
                TextField("1.00", value: speedBinding, formatter: Self.formatter)
                    .textFieldStyle(.roundedBorder)
                    .plainTextInput()                   // 4.23
                    .multilineTextAlignment(.trailing)
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 52)
                Text("×")
                    .font(.caption)
                Button { model.setRegionSpeed(regionID, 1.0) } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)
                .disabled(isDefault)
                .help("Riporta la velocità a 1,00×")
            }
            .disabled(!active)
            .opacity(active ? 1 : 0.4)
            .help(active
                  ? "Velocità di scorrimento della regione (0,25×–3,0×): lo spostamento del suo blocco di testo viene moltiplicato per questo valore. Con valori diversi da 1,00× alla fine della regione il testo si riallinea al blocco successivo."
                  : "Solo le regioni cantate hanno una velocità di scorrimento.")
        }
    }
}

// MARK: - Editor in popover

/// Campo MM:SS.cc di un estremo di regione.
private struct RegionTimeField: View {
    @ObservedObject var model: QLabSyncModel
    let regionID: UUID
    let isStart: Bool

    var body: some View {
        FastBufferedTextField("MM:SS.cc", text: Binding(
            get: {
                guard let r = model.region(regionID) else { return "" }
                return QLabTime.format(isStart ? r.start : r.end)
            },
            set: {
                guard let t = QLabTime.parse($0) else { return }
                if isStart { model.setRegionStart(regionID, t) } else { model.setRegionEnd(regionID, t) }
            }
        ), debounce: nil)
        .font(.system(.caption, design: .monospaced))
    }
}

/// Modifica di una regione dalla waveform (doppio click sull'etichetta).
struct QLabRegionEditor: View {
    @ObservedObject var model: QLabSyncModel
    let regionID: UUID
    var autoFocus: Bool = false
    var onClose: () -> Void

    var body: some View {
        if let r = model.region(regionID) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(QLabRegionPalette.color(for: r)).frame(width: 9, height: 9)
                    Text(r.annotation ? "Regione Annotazioni" : "Regione").font(.caption.bold())
                    Spacer()
                    presetsMenu
                }
                FastBufferedTextField("Etichetta (es. Strofa 1, Ritornello)", text: Binding(
                    get: { model.region(regionID)?.label ?? "" },
                    set: { model.setRegionLabel(regionID, $0) }
                ), autoFocus: autoFocus)
                .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    Text("Inizio").font(.caption)
                    RegionTimeField(model: model, regionID: regionID, isStart: true)
                        .textFieldStyle(.roundedBorder)
                    Text("Fine").font(.caption)
                    RegionTimeField(model: model, regionID: regionID, isStart: false)
                        .textFieldStyle(.roundedBorder)
                }
                Toggle(isOn: Binding<Bool>(
                    get: { model.region(regionID)?.annotation ?? false },
                    set: { model.setRegionAnnotation(regionID, $0) }
                )) {
                    Label("Annotazioni (note mostrate prima del testo)", systemImage: "note.text")
                        .font(.caption)
                }
                .toggleStyle(.checkbox)
                if !r.annotation {
                    Toggle(isOn: Binding<Bool>(
                        get: { model.region(regionID)?.instrumental ?? false },
                        set: { model.setRegionInstrumental(regionID, $0) }
                    )) {
                        Label("Strumentale (nessun testo, scorrimento fermo)", systemImage: "music.note")
                            .font(.caption)
                    }
                    .toggleStyle(.checkbox)
                    HStack(spacing: 6) {
                        Text("Colore").font(.caption)
                        ForEach(0..<QLabRegion.paletteCount, id: \.self) { i in
                            Button { model.setRegionColor(regionID, i) } label: {
                                Circle()
                                    .fill(QLabRegionPalette.color(i))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(r.colorIndex == i ? 0.95 : 0), lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .help(QLabRegionPalette.names[i])
                        }
                        Spacer(minLength: 0)
                    }
                    if !r.instrumental {
                        HStack(spacing: 6) {
                            Text("Velocità").font(.caption)
                            QLabSpeedControl(model: model, regionID: regionID, sliderWidth: 100)
                            Spacer(minLength: 0)
                        }
                    }
                }
                HStack {
                    Button("Elimina", role: .destructive) { onClose(); model.removeRegion(regionID) }
                    Spacer()
                    Button("Fine") { onClose() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
            .frame(width: 320)
        }
    }

    private var presetsMenu: some View {
        Menu {
            ForEach(QLabSyncModel.regionLabelPresets, id: \.self) { name in
                Button(name) { model.setRegionLabel(regionID, name) }
            }
            Divider()
            Button("Annotazioni (note pre-testo)") {
                model.setRegionAnnotation(regionID, true)
                if model.region(regionID)?.annotation == true { model.setRegionLabel(regionID, "Annotazioni") }
            }
        } label: {
            Label("Etichette", systemImage: "text.badge.plus").font(.caption)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Modifica di un marker di testo dalla waveform (doppio click).
struct QLabTextMarkerEditor: View {
    @ObservedObject var model: QLabSyncModel
    let markerID: UUID
    var onClose: () -> Void

    var body: some View {
        if let m = model.textMarkers.first(where: { $0.id == markerID }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(QLabRegionPalette.textMarker).frame(width: 9, height: 9)
                    Text("Marker di testo (inizio frase)").font(.caption.bold())
                }
                FastBufferedTextField("MM:SS.cc", text: Binding(
                    get: { QLabTime.format(model.textMarkers.first(where: { $0.id == markerID })?.time ?? m.time) },
                    set: { if let t = QLabTime.parse($0) { model.setTextMarkerTime(markerID, t) } }
                ), debounce: nil)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                QLabPhraseLabel(teleprompter: model.teleprompter) {
                    if let phrase = model.phrase(for: m) {
                        Text("Riga: \(phrase)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
                HStack {
                    Button("Elimina", role: .destructive) { onClose(); model.removeTextMarker(markerID) }
                    Spacer()
                    Button("Fine") { onClose() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
            .frame(width: 280)
        }
    }
}

// MARK: - Elenchi sotto la forma d'onda

/// Elenco di regioni e marker di testo (al posto dell'elenco dei marker luci, nella scheda Testo).
struct QLabStructureList: View {
    @ObservedObject var model: QLabSyncModel
    var onSeek: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Regioni (\(model.regions.count))").font(.caption.bold())
                    Spacer(minLength: 0)
                    Button { model.addRegionAtPlayhead() } label: {
                        Label("Nuova regione qui", systemImage: "plus.rectangle.on.rectangle")
                    }
                    .controlSize(.small)
                    .disabled(!model.canPlay)
                    .help("Crea una regione dalla testina (4 s o fino alla regione successiva)")
                }
                if model.regions.isEmpty {
                    Text("Nessuna regione. Trascina sulla forma d'onda per crearne una (Strofa, Ritornello, Bridge, Assolo…), poi trascina i bordi per ridimensionarla.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(model.regions) { r in
                                QLabRegionRow(model: model, region: r, onSeek: onSeek)
                            }
                        }
                        .padding(.trailing, 6)
                    }
                    .frame(maxHeight: 240)
                    .boundedFocus()                          // 4.23: elenco = sezione di focus a sé
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Marker di testo (\(model.textMarkers.count))").font(.caption.bold())
                    HStack(spacing: 4) {
                        Circle().fill(QLabRegionPalette.textMarker).frame(width: 8, height: 8)
                        Text("inizio frase").font(.caption2).foregroundColor(.secondary)
                    }
                }
                if model.textMarkers.isEmpty {
                    Text("Nessun marker di testo. Attiva «Click sulla forma d'onda = nuovo marker di testo», oppure usa «Marker testo qui» durante l'ascolto: uno all'inizio di ogni frase cantata.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(model.textMarkers) { m in
                                QLabTextMarkerRow(model: model, marker: m, onSeek: onSeek)
                            }
                        }
                        .padding(.trailing, 6)
                    }
                    .frame(maxHeight: 240)
                    .boundedFocus()                          // 4.23: elenco = sezione di focus a sé
                }
            }
        }
    }
}

/// Riga di una regione: vai a, colore, inizio, fine, etichetta (con etichette suggerite), durata, cestino.
struct QLabRegionRow: View {
    @ObservedObject var model: QLabSyncModel
    let region: QLabRegion
    var onSeek: (Double) -> Void

    private var color: Color { QLabRegionPalette.color(for: region) }
    private var selected: Bool { model.selectedRegionID == region.id }

    var body: some View {
        HStack(spacing: 6) {
            Button { model.selectRegion(region.id); onSeek(region.start) } label: {
                Image(systemName: "arrow.right.to.line")
            }
            .buttonStyle(.plain)
            .help("Vai all'inizio della regione (la seleziona)")
            instrumentalButton
            colorMenu
            RegionTimeField(model: model, regionID: region.id, isStart: true)
                .textFieldStyle(.glass)
                .frame(width: 92)
            Image(systemName: "arrow.right").font(.caption2).foregroundColor(.secondary)
            RegionTimeField(model: model, regionID: region.id, isStart: false)
                .textFieldStyle(.glass)
                .frame(width: 92)
            FastBufferedTextField("Etichetta (es. Strofa 1, Ritornello)", text: Binding(
                get: { model.region(region.id)?.label ?? region.label },
                set: { model.setRegionLabel(region.id, $0) }
            ))
            .textFieldStyle(.glass)
            Group {
                presetsMenu
                Text("\(QLabTime.seconds(region.length)) s")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 62, alignment: .trailing)
            }
            QLabSpeedControl(model: model, regionID: region.id, sliderWidth: 70)
            Button { model.removeRegion(region.id) } label: {
                Image(systemName: "trash").foregroundColor(Color.red.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Elimina regione")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? color.opacity(0.18) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? color.opacity(0.8) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.selectRegion(region.id) }
    }

    /// Cantata (microfono) / strumentale (nota): le regioni strumentali non ricevono blocchi di testo (v4.14).
    private var instrumentalButton: some View {
        Button {
            if region.annotation {
                model.setRegionAnnotation(region.id, false)
            } else {
                model.setRegionInstrumental(region.id, !region.instrumental)
            }
        } label: {
            Image(systemName: instrumentalIcon)
                .frame(width: 14)
        }
        .buttonStyle(.plain)
        .help(instrumentalHelp)
    }

    private var instrumentalIcon: String {
        if region.annotation { return "note.text" }
        return region.instrumental ? "music.note" : "mic.fill"
    }

    private var instrumentalHelp: String {
        if region.annotation {
            return "Regione Annotazioni: mostra le Annotazioni Pre-Testo prima che parta il testo. Clicca per toglierle il ruolo (diventa strumentale)."
        }
        if region.instrumental {
            return "Strumentale: nessun testo, scorrimento del Teleprompter fermo. Clicca per segnarla come cantata."
        }
        return "Cantata: riceve il blocco di testo successivo. Clicca per segnarla come strumentale."
    }

    private var colorMenu: some View {
        Menu {
            ForEach(0..<QLabRegion.paletteCount, id: \.self) { i in
                Button(QLabRegionPalette.names[i]) { model.setRegionColor(region.id, i) }
            }
        } label: {
            Circle().fill(color).frame(width: 12, height: 12)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Colore della regione")
    }

    private var presetsMenu: some View {
        Menu {
            ForEach(QLabSyncModel.regionLabelPresets, id: \.self) { name in
                Button(name) { model.setRegionLabel(region.id, name) }
            }
            Divider()
            Button("Annotazioni (note pre-testo)") {
                model.setRegionAnnotation(region.id, true)
                if model.region(region.id)?.annotation == true { model.setRegionLabel(region.id, "Annotazioni") }
            }
        } label: {
            Image(systemName: "text.badge.plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Etichette suggerite")
    }
}

/// Etichetta che dipende dal piano del Teleprompter (frase collegata a un marker di testo, 4.20).
///
/// Il piano non è più nel modello QLab ma in `QLabTeleprompterStore` e si aggiorna in background. Le viste grandi (forma
/// d'onda, elenco dei marker) non osservano lo store, altrimenti ogni modifica del testo le ridisegnerebbe tutte: lo osserva
/// solo questa piccola vista, che rilegge `content` quando il piano cambia.
struct QLabPhraseLabel<Content: View>: View {
    @ObservedObject var teleprompter: QLabTeleprompterStore
    private let content: () -> Content

    init(teleprompter: QLabTeleprompterStore, @ViewBuilder content: @escaping () -> Content) {
        self.teleprompter = teleprompter
        self.content = content
    }

    var body: some View { content() }
}

/// Riga di un marker di testo: vai a, tempo, riga del blocco di testo a cui corrisponde, cestino.
struct QLabTextMarkerRow: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabTextMarker
    var onSeek: (Double) -> Void

    private var selected: Bool { model.selectedTextMarkerID == marker.id }

    var body: some View {
        HStack(spacing: 6) {
            Button { model.selectTextMarker(marker.id); onSeek(marker.time) } label: {
                Image(systemName: "arrow.right.to.line")
            }
            .buttonStyle(.plain)
            .help("Vai al marker (lo seleziona)")
            Circle().fill(QLabRegionPalette.textMarker).frame(width: 9, height: 9)
            FastBufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(marker.time) },
                set: { if let t = QLabTime.parse($0) { model.setTextMarkerTime(marker.id, t) } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 92)
            QLabPhraseLabel(teleprompter: model.teleprompter) {
                Text(phraseText)
                    .font(.caption)
                    .foregroundColor(model.phrase(for: marker) == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            Text("\(QLabTime.seconds(marker.time)) s")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 66, alignment: .trailing)
            Button { model.removeTextMarker(marker.id) } label: {
                Image(systemName: "trash").foregroundColor(Color.red.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Elimina marker di testo")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? QLabRegionPalette.textMarker.opacity(0.18) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? QLabRegionPalette.textMarker.opacity(0.8) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.selectTextMarker(marker.id) }
    }

    /// Riga del blocco di testo collegata (stesso ordine dei marker nella regione) oppure il motivo per cui manca.
    private var phraseText: String {
        if let phrase = model.phrase(for: marker) { return phrase }
        return model.region(at: marker.time) == nil ? "fuori da ogni regione" : "nessuna riga corrispondente nel testo della regione"
    }
}
