import SwiftUI

// MARK: - Colore della scheda Fumo (v4.40)

enum QLabFogPalette {
    static let fog = Color(red: 0.36, green: 0.82, blue: 0.80)
    static let tab = Color(red: 0.10, green: 0.56, blue: 0.56)
}

// MARK: - Forma d'onda: barre dei getti di fumo

/// Barra da `tempo` a `tempo + durata`. Solo linea e targhetta ricevono i click: la barra lascia passare il gesto dell'onda.
struct WaveformFogLayer: View {
    @ObservedObject var model: QLabSyncModel
    let duration: Double
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat

    private struct FogDrag {
        var id: UUID
        var origin: Double
        var time: Double
    }

    @State private var drag: FogDrag?
    @State private var editingID: UUID?

    private func x(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * width }

    private var visible: [(index: Int, marker: QLabFogMarker)] {
        var out: [(index: Int, marker: QLabFogMarker)] = []
        for (i, m) in model.fogMarkers.enumerated() {
            if drag?.id == m.id || (x(m.end) > -80 && x(m.time) < width + 80) { out.append((i, m)) }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(visible, id: \.marker.id) { item in
                markerView(item.marker, index: item.index)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func markerView(_ m: QLabFogMarker, index: Int) -> some View {
        let selected = model.selectedFogMarkerID == m.id
        let t: Double = (drag?.id == m.id) ? (drag?.time ?? m.time) : m.time
        let barWidth = max(CGFloat(m.duration / span) * width, 2)
        let label = QLabFog.cleanLabel(m.label)
        let title = (label.isEmpty ? "Fumo" : label) + " · " + QLabFog.displaySeconds(m.duration) + "s"
        let bar = Rectangle()
            .fill(QLabFogPalette.fog.opacity(selected ? 0.42 : 0.26))
            .frame(width: barWidth, height: height)
            .allowsHitTesting(false)
        let chip = Text(title)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(.black)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(QLabFogPalette.fog))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.95 : 0), lineWidth: 1))
            .offset(x: 9, y: 6 + CGFloat(index % 3) * 15)
        let handle = Rectangle()
            .fill(QLabFogPalette.fog)
            .frame(width: selected ? 3 : 1.5, height: height)
            .frame(width: 14, height: height)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) { chip }
        return ZStack(alignment: .topLeading) {
            bar.offset(x: x(t))
            handle
                .offset(x: x(t) - 7)
                .onTapGesture(count: 2) {
                    resignTextFocus()
                    model.selectFogMarker(m.id)
                    editingID = m.id
                }
                .onTapGesture {
                    resignTextFocus()
                    model.selectFogMarker(m.id)
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
                        .onChanged { v in
                            if drag?.id != m.id {
                                resignTextFocus()
                                drag = FogDrag(id: m.id, origin: m.time, time: m.time)
                                model.selectFogMarker(m.id)
                            }
                            guard let origin = drag?.origin, width > 0 else { return }
                            let dt = Double(v.translation.width / width) * span
                            drag?.time = min(max(origin + dt, 0), duration)
                        }
                        .onEnded { _ in
                            if let d = drag, d.id == m.id { model.updateFogMarker(m.id) { $0.time = d.time } }
                            drag = nil
                        }
                )
                .popover(isPresented: Binding(
                    get: { editingID == m.id },
                    set: { if !$0 { editingID = nil } }
                ), arrowEdge: .bottom) {
                    QLabFogMarkerFields(model: model, markerID: m.id)
                        .padding(12)
                }
                .help("Marker fumo: trascina per spostarlo, doppio click per modificarlo, ⌫ per eliminarlo")
        }
    }
}

// MARK: - Campi di un marker

struct QLabFogMarkerFields: View {
    @ObservedObject var model: QLabSyncModel
    let markerID: UUID

    private var marker: QLabFogMarker? { model.fogMarkers.first(where: { $0.id == markerID }) }

    private var durationBinding: Binding<Double> {
        Binding<Double>(
            get: { marker?.duration ?? QLabFog.defaultDuration },
            set: { v in model.updateFogMarker(markerID) { $0.duration = v } }
        )
    }

    private var relayBinding: Binding<Int> {
        Binding<Int>(
            get: { marker?.relay ?? QLabFog.defaultRelay },
            set: { v in model.updateFogMarker(markerID) { $0.relay = v } }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            FastBufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(marker?.time ?? 0) },
                set: { if let t = QLabTime.parse($0) { model.updateFogMarker(markerID) { $0.time = t } } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 92)
            FastBufferedTextField("Etichetta (es. Intro, Drop, Ritornello)", text: Binding(
                get: { marker?.label ?? "" },
                set: { v in model.updateFogMarker(markerID) { $0.label = v } }
            ))
            .textFieldStyle(.glass)
            .frame(minWidth: 150)
            FastBufferedTextField("s", text: Binding(
                get: { QLabFog.displaySeconds(marker?.duration ?? QLabFog.defaultDuration) },
                set: { if let v = QLabTime.parse($0) { durationBinding.wrappedValue = v } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .frame(width: 56)
            .help("Secondi di relè acceso (0.5 – 30)")
            Stepper("Durata (s)", value: durationBinding, in: QLabFog.durationRange, step: 0.5)
                .labelsHidden()
            Stepper(value: relayBinding, in: QLabFog.relayRange) {
                Text("Relè \(marker?.relay ?? QLabFog.defaultRelay)").font(.caption)
            }
            .fixedSize()
        }
    }
}

// MARK: - Elenco dei marker

struct QLabFogMarkerList: View {
    @ObservedObject var model: QLabSyncModel
    var onSeek: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Marker fumo (\(model.fogMarkers.count)) · in ordine cronologico").font(.caption.bold())
            if model.fogMarkers.isEmpty {
                Text("Nessun marker fumo. Usa «Nuovo marker fumo qui» oppure attiva il click sulla forma d'onda.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.fogMarkers) { m in
                            row(m)
                        }
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 420)
                .boundedFocus()
            }
        }
    }

    private func row(_ m: QLabFogMarker) -> some View {
        let selected = model.selectedFogMarkerID == m.id
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                iconButton("arrow.right.to.line", help: "Vai al marker") {
                    model.selectFogMarker(m.id)
                    onSeek(m.time)
                }
                Circle().fill(QLabFogPalette.fog).frame(width: 9, height: 9)
                QLabFogMarkerFields(model: model, markerID: m.id)
                iconButton("arrow.down.to.line", help: "Sposta alla testina") {
                    let now = model.clock.time
                    model.updateFogMarker(m.id) { $0.time = now }
                    model.selectFogMarker(m.id)
                }
                iconButton("plus.square.on.square", help: "Duplica alla testina") {
                    model.duplicateFogMarker(m.id)
                }
                iconButton("trash", help: "Elimina marker fumo") {
                    model.removeFogMarker(m.id)
                }
            }
            if model.fogOverlaps(m) {
                Text("Il getto successivo sullo stesso relè parte prima della fine di questo: il relè si spegnerà in anticipo.")
                    .font(.caption2)
                    .foregroundColor(.orange)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? QLabFogPalette.fog.opacity(0.14) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { model.selectFogMarker(m.id) }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(.plain)
            .help(help)
    }
}

// MARK: - Riquadro: predefiniti, script, anteprima

struct QLabFogBox: View {
    @ObservedObject var model: QLabSyncModel
    @State private var showPreview = false

    var body: some View {
        let issue = model.fogIssue
        GroupBox(label: Label("Macchina del fumo · relè USB", systemImage: "smoke.fill").font(.headline)) {
            VStack(alignment: .leading, spacing: 10) {
                defaultsRow
                HStack(spacing: 10) {
                    Button { model.copyFogScript() } label: {
                        Label("Copia Script Fumo QLab 5", systemImage: "text.badge.checkmark")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(GlassButtonStyle(prominent: true))
                    .disabled(issue != nil)
                    Button { model.exportFogScript() } label: {
                        Label("Esporta Script...", systemImage: "square.and.arrow.up")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(issue != nil)
                    .help("Salva come testo (.txt) o script compilato (.scpt)")
                    Spacer(minLength: 0)
                }
                if let issue {
                    Text(issue)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup(isExpanded: $showPreview) {
                    if showPreview { preview }
                } label: {
                    Label("Anteprima dello script (sola lettura)", systemImage: "doc.text.magnifyingglass")
                        .font(.caption.bold())
                }
                Text("Lo script crea un Group Cue in modalità Timeline con una Script Cue per marker. Sul Mac di scena servono Python 3, pyhid_usb_relay, libusb e il relè collegato.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private var defaultsRow: some View {
        HStack(spacing: 14) {
            Stepper(value: $model.fogDefaultDuration, in: QLabFog.durationRange, step: 0.5) {
                Text("Durata default nuovi marker: \(QLabFog.displaySeconds(model.fogDefaultDuration)) s").font(.caption)
            }
            .fixedSize()
            Button("Applica a tutti") { model.applyFogDefaultDurationToAll() }
                .buttonStyle(GlassButtonStyle())
                .disabled(model.fogMarkers.isEmpty)
            Stepper(value: $model.fogDefaultRelay, in: QLabFog.relayRange) {
                Text("Relè nuovi marker: \(model.fogDefaultRelay)").font(.caption)
            }
            .fixedSize()
            Spacer(minLength: 0)
        }
    }

    private var preview: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(model.buildFogScript())
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: 260)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35)))
    }
}
