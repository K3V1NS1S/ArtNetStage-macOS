import SwiftUI

// MARK: - Strobo per sezione (v4.41)

/// Elenco delle sezioni (una per marker) con lo strobo di una luce.
struct QLabStrobeSectionsView: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture

    private var p: FixtureProfile { fixture.profile }

    var body: some View {
        let list = model.strobeSectionMarkers
        let config = model.config(for: fixture.id)
        VStack(alignment: .leading, spacing: 8) {
            if config.strobePresent && config.strobeSections.isEmpty && !list.isEmpty {
                legacyNotice(config.strobeDivision)
            }
            if list.isEmpty {
                Text("Nessun marker: lo strobo resta spento (DMX \(QLabDMX.strobeOpen(p))). Importa la traccia o aggiungi dei marker per creare le sezioni.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    Text("Sezioni (\(list.count)) · predefinito: spento").font(.caption2).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    Button("Spegni su tutte") { model.turnOffAllStrobe(fixture: fixture) }
                        .controlSize(.small)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(list) { m in
                            QLabStrobeSectionRow(model: model, fixture: fixture, marker: m)
                        }
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 320)
            }
        }
    }

    private func legacyNotice(_ division: QLabStrobeDivision) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("In questo progetto lo strobo era «Presente» per tutto il brano (\(division.rawValue)). Ora si imposta per sezione ed è spento finché non lo scegli.")
                .font(.caption2)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Riattiva su tutte") { model.restoreLegacyStrobe(fixture: fixture) }
                .controlSize(.small)
        }
    }
}

private struct QLabStrobeSectionRow: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture
    let marker: QLabMarker

    private var p: FixtureProfile { fixture.profile }
    private var strobe: QLabSectionStrobe { model.sectionStrobe(fixture.id, marker.id) }

    private var activeBinding: Binding<Bool> {
        Binding<Bool>(
            get: { strobe.active },
            set: { model.setSectionStrobeActive($0, fixture: fixture, marker: marker.id) }
        )
    }

    private var valueBinding: Binding<Int> {
        Binding<Int>(
            get: { strobe.active ? QLabDMX.clampStrobe(strobe.value, p) : QLabDMX.strobeOpen(p) },
            set: { model.setSectionStrobeValue($0, fixture: fixture, marker: marker.id) }
        )
    }

    private var sliderBinding: Binding<Double> {
        Binding<Double>(
            get: { Double(valueBinding.wrappedValue) },
            set: { valueBinding.wrappedValue = Int($0.rounded()) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("\(QLabTime.format(marker.time)) · \(marker.label.isEmpty ? "—" : marker.label)")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Picker("", selection: activeBinding) {
                    Text("Spento (Open)").tag(false)
                    Text("Attivo").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Button { model.applyStrobeToAllSections(fixture: fixture, from: marker.id) } label: {
                    Image(systemName: "square.stack.3d.down.right")
                }
                .buttonStyle(.plain)
                .help("Applica a tutte le sezioni")
            }
            if strobe.active {
                activeControls
            } else {
                Text("DMX \(QLabDMX.strobeOpen(p)) (Open)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(strobe.active ? 0.09 : 0.03)))
    }

    private var activeControls: some View {
        let range = QLabDMX.strobeActiveRange(p)
        return HStack(spacing: 8) {
            if range.lowerBound < range.upperBound {
                Slider(value: sliderBinding, in: Double(range.lowerBound)...Double(range.upperBound))
            }
            IntTextField(title: "DMX", value: valueBinding, minimum: range.lowerBound, maximum: range.upperBound)
                .frame(width: 54)
            bpmMenu
        }
    }

    private var bpmMenu: some View {
        Menu("BPM") {
            ForEach(QLabStrobeDivision.allCases.filter { $0.multiplier != nil }) { d in
                Button(d.rawValue) {
                    if let bpm = model.bpm, let mult = d.multiplier {
                        valueBinding.wrappedValue = QLabDMX.strobe(p, bpm: bpm, multiplier: mult).dmx
                    }
                }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled((model.bpm ?? 0) <= 0)
        .help("Calcola il valore DMX da una suddivisione del battito")
    }
}
