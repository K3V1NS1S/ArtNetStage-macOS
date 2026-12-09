import SwiftUI
import AppKit

// MARK: - Colori (v4.33)

/// Colori dei marker MIDI: arancio = Kemper, azzurro = CQ-20B, viola = entrambi, grigio = nessuna azione.
enum QLabMidiPalette {
    static let kemper = Color(red: 1.0, green: 0.55, blue: 0.15)
    static let cq = Color(red: 0.25, green: 0.65, blue: 1.0)
    static let both = Color(red: 0.75, green: 0.45, blue: 1.0)
    static let idle = Color(white: 0.62)

    static func color(for marker: QLabMidiMarker) -> Color {
        let hasKemper = marker.kemper != nil
        let hasCQ = marker.cq != nil
        if hasKemper && hasCQ { return both }
        if hasKemper { return kemper }
        if hasCQ { return cq }
        return idle
    }
}

// MARK: - Strato sulla forma d'onda: marker MIDI

/// Disegna sopra il corpo della forma d'onda i marker MIDI (linea colorata e targhetta con la descrizione). Solo nella scheda MIDI.
/// Click = seleziona, trascinamento = sposta (il modello si aggiorna al rilascio, un solo passo di Annulla), doppio click = modifica
/// descrizione, tempo e azioni in un popover, ⌫ / Canc = elimina il marker selezionato.
struct WaveformMidiLayer: View {
    @ObservedObject var model: QLabSyncModel
    let duration: Double
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat

    private struct MarkerDrag {
        var id: UUID
        var origin: Double
        var time: Double
    }

    @State private var drag: MarkerDrag?
    @State private var editingID: UUID?

    private func x(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * width }

    private var visibleMarkers: [(index: Int, marker: QLabMidiMarker)] {
        var out: [(index: Int, marker: QLabMidiMarker)] = []
        for (i, m) in model.midiMarkers.enumerated() {
            if drag?.id == m.id {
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
            ForEach(visibleMarkers, id: \.marker.id) { item in
                markerView(item.marker, index: item.index)
            }
            dragBadge
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func chipText(_ m: QLabMidiMarker) -> String {
        let label = QLabMidiPlan.cleanLabel(m.label)
        return label.isEmpty ? QLabMidiPlan.rowSummary(m) : label
    }

    private func markerView(_ m: QLabMidiMarker, index: Int) -> some View {
        let isSelected = model.selectedMidiMarkerID == m.id
        let t: Double = (drag?.id == m.id) ? (drag?.time ?? m.time) : m.time
        let color = QLabMidiPalette.color(for: m)
        let lane = index % 3
        let chip = Text(chipText(m))
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(.black)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(isSelected ? 1 : 0.9)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0), lineWidth: 1))
            .offset(x: 9, y: 6 + CGFloat(lane) * 15)
        return ZStack {
            Rectangle()
                .fill(color.opacity(isSelected ? 1 : 0.9))
                .frame(width: isSelected ? 3 : 1.5, height: height)
                .shadow(color: color.opacity(isSelected ? 0.9 : 0), radius: 4)
        }
        .frame(width: 14, height: height)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) { chip }
        .offset(x: x(t) - 7, y: 0)
        .onTapGesture(count: 2) {
            resignTextFocus()
            model.selectMidiMarker(m.id)
            editingID = m.id
        }
        .onTapGesture {
            resignTextFocus()
            model.selectMidiMarker(m.id)
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
                .onChanged { v in
                    if drag?.id != m.id {
                        resignTextFocus()
                        drag = MarkerDrag(id: m.id, origin: m.time, time: m.time)
                        model.selectMidiMarker(m.id)
                    }
                    guard let origin = drag?.origin, width > 0 else { return }
                    let dt = Double(v.translation.width / width) * span
                    drag?.time = min(max(origin + dt, 0), duration)
                }
                .onEnded { _ in
                    if let d = drag, d.id == m.id { model.setMidiMarkerTime(m.id, d.time) }
                    drag = nil
                }
        )
        .popover(isPresented: Binding(
            get: { editingID == m.id },
            set: { if !$0 { editingID = nil } }
        ), arrowEdge: .bottom) {
            QLabMidiMarkerPopover(model: model, markerID: m.id) { editingID = nil }
        }
        .help("Marker MIDI: trascina per spostarlo, doppio click per modificare descrizione, tempo e azioni, ⌫ per eliminarlo")
    }

    @ViewBuilder
    private var dragBadge: some View {
        if let d = drag {
            Text("\(QLabTime.format(QLabMidiPlan.quantized(d.time)))  ·  \(QLabTime.seconds(QLabMidiPlan.quantized(d.time))) s")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.95)))
                .fixedSize()
                .offset(x: min(max(x(d.time), 100), max(width - 100, 100)) - 90, y: height - 28)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Modifica di un marker (popover dalla forma d'onda)

struct QLabMidiMarkerPopover: View {
    @ObservedObject var model: QLabSyncModel
    let markerID: UUID
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Marker MIDI").font(.headline)
                Spacer(minLength: 0)
                Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .help("Chiudi")
            }
            QLabMidiMarkerFields(model: model, markerID: markerID)
            QLabMidiActionEditor(model: model, markerID: markerID)
            Button(role: .destructive) {
                model.removeMidiMarker(markerID)
                onClose()
            } label: {
                Label("Elimina marker", systemImage: "trash")
            }
            .buttonStyle(GlassButtonStyle())
        }
        .padding(14)
        .frame(width: 440)
    }
}

/// Descrizione e tempo (`MM:SS.cc`) di un marker MIDI, sul modello.
struct QLabMidiMarkerFields: View {
    @ObservedObject var model: QLabSyncModel
    let markerID: UUID

    private var marker: QLabMidiMarker? { model.midiMarkers.first(where: { $0.id == markerID }) }

    var body: some View {
        HStack(spacing: 8) {
            FastBufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(marker?.time ?? 0) },
                set: { if let t = QLabTime.parse($0) { model.setMidiMarkerTime(markerID, t) } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 92)
            FastBufferedTextField("Descrizione (es. Ritornello Crunch)", text: Binding(
                get: { marker?.label ?? "" },
                set: { model.setMidiMarkerLabel(markerID, $0) }
            ))
            .textFieldStyle(.glass)
            labelPresets
        }
    }

    private var labelPresets: some View {
        Menu {
            ForEach(QLabSyncModel.midiLabelPresets, id: \.self) { preset in
                Button(preset) { model.setMidiMarkerLabel(markerID, preset) }
            }
        } label: {
            Image(systemName: "text.badge.plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Descrizioni suggerite")
    }
}

// MARK: - Azioni Kemper / CQ-20B di un marker

/// Le due schede di azione di un marker: Kemper Profiler Head e Allen & Heath CQ-20B. Ognuna si accende e si spegne a sé; un marker può
/// avere l'una, l'altra o entrambe.
struct QLabMidiActionEditor: View {
    @ObservedObject var model: QLabSyncModel
    let markerID: UUID

    private var marker: QLabMidiMarker? { model.midiMarkers.first(where: { $0.id == markerID }) }

    var body: some View {
        if marker != nil {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    kemperCard
                    cqCard
                }
                VStack(alignment: .leading, spacing: 10) {
                    kemperCard
                    cqCard
                }
            }
        }
    }

    // MARK: Binding sul modello

    private func kemperValue<T>(_ keyPath: WritableKeyPath<QLabKemperAction, T>, or fallback: T) -> Binding<T> {
        Binding<T>(
            get: { model.midiMarkers.first(where: { $0.id == markerID })?.kemper?[keyPath: keyPath] ?? fallback },
            set: { newValue in
                model.updateMidiMarker(markerID) { m in
                    m.kemper?[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private func cqValue<T>(_ keyPath: WritableKeyPath<QLabCQAction, T>, or fallback: T) -> Binding<T> {
        Binding<T>(
            get: { model.midiMarkers.first(where: { $0.id == markerID })?.cq?[keyPath: keyPath] ?? fallback },
            set: { newValue in
                model.updateMidiMarker(markerID) { m in
                    m.cq?[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private var kemperEnabled: Binding<Bool> {
        Binding<Bool>(
            get: { marker?.kemper != nil },
            set: { on in
                model.updateMidiMarker(markerID) { m in
                    if on {
                        if m.kemper == nil { m.kemper = QLabKemperAction() }
                    } else {
                        m.kemper = nil
                    }
                }
            }
        )
    }

    private var cqEnabled: Binding<Bool> {
        Binding<Bool>(
            get: { marker?.cq != nil },
            set: { on in
                model.updateMidiMarker(markerID) { m in
                    if on {
                        if m.cq == nil { m.cq = QLabCQAction() }
                    } else {
                        m.cq = nil
                    }
                }
            }
        )
    }

    private var morphSlider: Binding<Double> {
        Binding<Double>(
            get: { Double(marker?.kemper?.morph ?? 0) },
            set: { value in
                model.updateMidiMarker(markerID) { m in
                    m.kemper?.morph = Int(value.rounded())
                }
            }
        )
    }

    // MARK: Kemper

    private var kemperCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: kemperEnabled) {
                Label("Kemper Profiler Head · canale \(model.midiSetup.kemperChannel)", systemImage: "slider.horizontal.3")
                    .font(.caption.bold())
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            if let k = marker?.kemper {
                kemperBody(k)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(QLabMidiPalette.kemper.opacity(marker?.kemper != nil ? 0.7 : 0.2), lineWidth: 1))
    }

    private func kemperBody(_ k: QLabKemperAction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Azione", selection: kemperValue(\.kind, or: QLabKemperKind.performanceSlot)) {
                ForEach(QLabKemperKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .labelsHidden()
            kemperFields(k)
            Text("Invia: \(k.badge)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(QLabMidiPalette.kemper)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func kemperFields(_ k: QLabKemperAction) -> some View {
        switch k.kind {
        case .performanceSlot:
            VStack(alignment: .leading, spacing: 6) {
                Stepper("Performance: \(k.performance)", value: kemperValue(\.performance, or: 1), in: QLabKemperAction.performanceRange)
                    .font(.caption)
                slotPicker(title: "Slot", binding: kemperValue(\.slot, or: 1))
            }
        case .quickSlot:
            slotPicker(title: "Slot rapido", binding: kemperValue(\.quickSlot, or: 1))
        case .stomp:
            VStack(alignment: .leading, spacing: 6) {
                Picker("Stomp / FX", selection: kemperValue(\.stompCC, or: 17)) {
                    ForEach(Array(QLabKemperAction.stompRange), id: \.self) { cc in
                        Text(QLabKemperAction.stompLabel(cc)).tag(cc)
                    }
                }
                .font(.caption)
                Picker("Stato", selection: kemperValue(\.stompOn, or: true)) {
                    Text("ON (1)").tag(true)
                    Text("OFF (0)").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        case .morph:
            HStack(spacing: 8) {
                Text("Morph").font(.caption)
                Slider(value: morphSlider, in: 0...127, step: 1)
                Text("\(k.morph)")
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }

    private func slotPicker(title: String, binding: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption)
            Picker(title, selection: binding) {
                ForEach(Array(QLabKemperAction.slotRange), id: \.self) { slot in
                    Text("\(slot)").tag(slot)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    // MARK: CQ-20B

    private var cqCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: cqEnabled) {
                Label("Allen & Heath CQ-20B · canale \(QLabCQAction.channel)", systemImage: "slider.vertical.3")
                    .font(.caption.bold())
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            if let c = marker?.cq {
                cqBody(c)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(QLabMidiPalette.cq.opacity(marker?.cq != nil ? 0.7 : 0.2), lineWidth: 1))
    }

    private func cqBody(_ c: QLabCQAction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Azione", selection: cqValue(\.kind, or: QLabCQKind.scene)) {
                ForEach(QLabCQKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            cqFields(c)
            Text("Invia: \(c.badge)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(QLabMidiPalette.cq)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func cqFields(_ c: QLabCQAction) -> some View {
        switch c.kind {
        case .scene:
            Stepper("Scena: \(c.scene)", value: cqValue(\.scene, or: 1), in: QLabCQAction.sceneRange)
                .font(.caption)
        case .softKey:
            HStack(spacing: 8) {
                Text("Soft Key").font(.caption)
                Picker("Soft Key", selection: cqValue(\.softKey, or: 1)) {
                    ForEach(Array(QLabCQAction.softKeyRange), id: \.self) { key in
                        let note = QLabCQAction.note(forSoftKey: key)
                        Text("\(key) · \(QLabCQAction.noteName(note))").tag(key)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }
}

// MARK: - Elenco dei marker MIDI (sotto la forma d'onda)

struct QLabMidiMarkerList: View {
    @ObservedObject var model: QLabSyncModel
    var onSeek: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            toolbar
            if model.midiMarkers.isEmpty {
                Text("Nessun marker MIDI. Attiva «Click sulla forma d'onda = nuovo marker MIDI», usa «Marker alla testina» durante l'ascolto oppure importa i marker già presenti sul brano; poi scegli per ognuno l'azione Kemper e / o CQ-20B.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.midiMarkers) { m in
                            QLabMidiMarkerRow(model: model, marker: m, onSeek: onSeek)
                        }
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 460)
                .boundedFocus()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Marker MIDI (\(model.midiMarkers.count)) · in ordine cronologico").font(.caption.bold())
            legend(color: QLabMidiPalette.kemper, text: "Kemper")
            legend(color: QLabMidiPalette.cq, text: "CQ-20B")
            legend(color: QLabMidiPalette.both, text: "entrambi")
            Spacer(minLength: 0)
        }
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption2).foregroundColor(.secondary)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                model.addMidiMarker(at: model.clock.time)
            } label: {
                Label("Marker alla testina", systemImage: "mappin.and.ellipse")
            }
            .buttonStyle(GlassButtonStyle())
            .help("Aggiunge un marker MIDI alla posizione della testina (anche durante l'ascolto)")
            Menu {
                Button(QLabMidiImportSource.lightMarkers.title) { model.importMidiMarkers(from: .lightMarkers) }
                    .disabled(model.markers.isEmpty)
                Button(QLabMidiImportSource.textMarkers.title) { model.importMidiMarkers(from: .textMarkers) }
                    .disabled(model.textMarkers.isEmpty)
                Button(QLabMidiImportSource.regions.title) { model.importMidiMarkers(from: .regions) }
                    .disabled(model.regions.isEmpty)
            } label: {
                Label("Importa dal brano", systemImage: "square.and.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Crea marker MIDI (senza azioni) nei punti dei marker luci, dei marker di testo o delle regioni già presenti")
            Button {
                if let id = model.selectedMidiMarkerID { model.duplicateMidiMarker(id) }
            } label: {
                Label("Duplica alla testina", systemImage: "plus.square.on.square")
            }
            .buttonStyle(GlassButtonStyle())
            .disabled(model.selectedMidiMarkerID == nil)
            .help("Copia il marker selezionato (azioni comprese) alla posizione della testina")
            Spacer(minLength: 0)
        }
    }
}

/// Riga di un marker MIDI: vai a, colore, tempo `MM:SS.cc`, descrizione, riepilogo delle azioni, duplica, cestino. Selezionata, si
/// apre con le schede Kemper e CQ-20B.
struct QLabMidiMarkerRow: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabMidiMarker
    var onSeek: (Double) -> Void

    private var selected: Bool { model.selectedMidiMarkerID == marker.id }

    var body: some View {
        let color = QLabMidiPalette.color(for: marker)
        VStack(alignment: .leading, spacing: 8) {
            headerRow(color: color)
            if selected {
                QLabMidiActionEditor(model: model, markerID: marker.id)
                    .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? color.opacity(0.14) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? color.opacity(0.8) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.selectMidiMarker(marker.id) }
    }

    private func headerRow(color: Color) -> some View {
        HStack(spacing: 6) {
            Button {
                model.selectMidiMarker(marker.id)
                onSeek(marker.time)
            } label: {
                Image(systemName: "arrow.right.to.line")
            }
            .buttonStyle(.plain)
            .help("Vai al marker (lo seleziona)")
            Circle().fill(color).frame(width: 9, height: 9)
            QLabMidiMarkerFields(model: model, markerID: marker.id)
            Text(QLabMidiPlan.rowSummary(marker))
                .font(.caption2)
                .foregroundColor(marker.hasAction ? .secondary : .orange)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 200, alignment: .trailing)
            Button { model.selectMidiMarker(marker.id); model.duplicateMidiMarker(marker.id) } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.plain)
            .help("Duplica alla testina (azioni comprese)")
            Button { model.removeMidiMarker(marker.id) } label: {
                Image(systemName: "trash").foregroundColor(Color.red.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Elimina marker MIDI")
        }
    }
}

// MARK: - Configurazione dei dispositivi e script QLab 5

/// Sezione «Cambi suono MIDI»: patch e canale di Kemper e CQ-20B (salvati nel progetto), pulsanti dello script e anteprima.
struct QLabMidiBox: View {
    @ObservedObject var model: QLabSyncModel
    @State private var expanded = true
    @State private var showPreview = false

    var body: some View {
        let issue = model.midiIssue
        GroupBox {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Cambi suono sincronizzati con la traccia: ogni marker è un istante del brano con un'azione per il Kemper Profiler Head, per il CQ-20B o per entrambi. Nessuna sincronizzazione del tempo: niente BPM, MIDI Clock o Tap Tempo.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    devicePanel
                    messagesReference
                    scriptRow(issue: issue)
                    QLabMidiPreviewDisclosure(model: model, expanded: $showPreview)
                    Text("Lo script crea in QLab 5 un Group Cue in modalità Timeline con un MIDI Cue per messaggio: tempo esatto del marker (pre wait), nome leggibile, comando, canale, byte e patch. Eseguilo da Script Editor con il workspace aperto. Le proprietà che la tua versione di QLab non accetta vengono saltate e annotate nel Log.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } label: {
                Label("Cambi suono MIDI · Kemper / CQ-20B", systemImage: "pianokeys")
                    .font(.headline)
            }
            .padding(6)
        }
    }

    // MARK: Dispositivi

    private var devicePanel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                kemperPanel
                cqPanel
            }
            VStack(alignment: .leading, spacing: 12) {
                kemperPanel
                cqPanel
            }
        }
    }

    private func deviceCard<Content: View>(title: String, systemImage: String, color: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundColor(color)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color.opacity(0.5), lineWidth: 1))
    }

    private var kemperPanel: some View {
        deviceCard(title: "Kemper Profiler Head", systemImage: "slider.horizontal.3", color: QLabMidiPalette.kemper) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Patch / destinazione di QLab").font(.caption.bold())
                FastBufferedTextField("Kemper Profiler", text: $model.midiSetup.kemperPatch)
                    .textFieldStyle(.glass)
                Stepper("Canale MIDI: \(model.midiSetup.kemperChannel)", value: Binding<Int>(
                    get: { model.midiSetup.kemperChannel },
                    set: { model.setKemperChannel($0) }
                ), in: QLabMidiSetup.channelRange)
                    .font(.caption)
                Text("Predefiniti: patch «Kemper Profiler», canale 2. Un numero (1, 2…) è il numero della patch MIDI del workspace QLab, un testo è il suo nome.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cqPanel: some View {
        deviceCard(title: "Allen & Heath CQ-20B", systemImage: "slider.vertical.3", color: QLabMidiPalette.cq) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Patch / destinazione di QLab").font(.caption.bold())
                FastBufferedTextField("CQ-20B", text: $model.midiSetup.cqPatch)
                    .textFieldStyle(.glass)
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.caption2).foregroundColor(.secondary)
                    Text("Canale MIDI: \(QLabCQAction.channel) (fisso)").font(.caption)
                }
                Text("Predefiniti: patch «CQ-20B», canale 1. Il CQ-20B usa il canale 1 per tutti i messaggi di controllo.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Messaggi generati

    private var messagesReference: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Messaggi generati").font(.caption.bold())
            Text("Kemper · Performance + Slot: CC#32 = ((Perf−1)×5+(Slot−1)) div 128, poi Program Change = … mod 128 (due cue allo stesso istante) · Slot rapido: CC#50…54 = 1 · Stomp / FX: CC#17…28 (1 ON, 0 OFF) · Morph: CC#11 (0…127).")
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("CQ-20B · Scena N: CC#0 = 0 (Bank Select MSB), poi Program Change = N−1 · Soft Key 1 / 2 / 3: nota 48 / 49 / 50 (C3, C#3, D3), Note On velocity 127 poi Note Off velocity 0.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Script

    private func scriptRow(issue: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button { model.copyMidiScript() } label: {
                    Label("Copia Script MIDI QLab 5", systemImage: "text.badge.checkmark")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(GlassButtonStyle(prominent: true))
                .disabled(issue != nil)
                Button { model.exportMidiScript() } label: {
                    Label("Esporta Script…", systemImage: "square.and.arrow.up")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(GlassButtonStyle())
                .disabled(issue != nil)
                .help("Salva lo script come testo (.txt) oppure come script compilato (.scpt)")
                Text(issue == nil ? model.midiSummary : "")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            if let issue {
                Text(issue)
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// «Anteprima dello script»: il testo esatto che verrebbe copiato, in sola lettura e selezionabile. Lo script si costruisce solo
/// quando la sezione è aperta.
private struct QLabMidiPreviewDisclosure: View {
    @ObservedObject var model: QLabSyncModel
    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            QLabMidiScriptPreview(model: model)
                .padding(.top, 4)
        } label: {
            Label("Anteprima dello script (sola lettura)", systemImage: "doc.text.magnifyingglass")
                .font(.caption.bold())
        }
    }
}

private struct QLabMidiScriptPreview: View {
    @ObservedObject var model: QLabSyncModel

    private static let maxLines = 600

    var body: some View {
        let script = model.buildMidiScript()
        let lines = script.components(separatedBy: "\n")
        let truncated = lines.count > Self.maxLines
        let shown: [String] = truncated ? Array(lines.prefix(Self.maxLines)) : lines
        let text = shown.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 4) {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(height: 300)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            if truncated {
                Text("Anteprima limitata alle prime \(Self.maxLines) righe su \(lines.count): lo script copiato o esportato è completo.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }
}
