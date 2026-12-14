import SwiftUI

// MARK: - Editor dei livelli concentrici del prisma (4.17)

/// Editor della geometria del prisma (scheda Luci): numero di livelli (1…4), punto centrale, copie del gobo per ogni livello
/// (1…24), sfalsamento angolare e (4.21) dimensione relativa delle copie di ciascun livello e del punto centrale (0,2×…2,5×,
/// 1,0× = normale), con la mini-anteprima circolare che si aggiorna a ogni modifica.
/// Con spazio a sufficienza l'anteprima sta accanto ai controlli, altrimenti subito sotto.
///
/// 4.22: `Equatable` (con `.equatable()` al punto d'uso). `ViewThatFits` costruisce entrambe le disposizioni, quindi ogni
/// rivalutazione costava il doppio di tutti i campi e gli slider: ora l'editor si rivaluta solo se cambiano il disegno, la
/// rotazione dell'anteprima o l'abilitazione, non quando si modifica un'altra sezione della fixture.
struct PrismLayoutEditor: View, Equatable {
    @Binding var layout: PrismLayout
    /// L'anteprima ruota (modalità «Rotazione»).
    var spinning: Bool = false
    /// Falso = i controlli sono bloccati (geometria ereditata dal prisma fisso); l'anteprima resta visibile.
    var isEnabled: Bool = true

    static func == (lhs: PrismLayoutEditor, rhs: PrismLayoutEditor) -> Bool {
        lhs.layout == rhs.layout && lhs.spinning == rhs.spinning && lhs.isEnabled == rhs.isEnabled
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                controls
                previewColumn
            }
            VStack(alignment: .leading, spacing: 10) {
                previewColumn
                controls
            }
        }
    }

    // MARK: Anteprima

    private var previewColumn: some View {
        VStack(spacing: 6) {
            PrismLayoutPreview(layout: layout, diameter: 148, spinning: spinning)
            Text(layout.summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 148)
        }
    }

    // MARK: Controlli

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            levelsRow
            if layout.center { centerSizeRow }
            ringHeader
            ForEach(0..<layout.rings.count, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    ringRow(i)
                    sizeRow(i)
                }
            }
            toolsRow
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .frame(minWidth: 280, idealWidth: 330, maxWidth: .infinity, alignment: .leading)
    }

    private var levelsRow: some View {
        HStack(spacing: 8) {
            Text("Livelli").font(.caption.bold())
            Picker("", selection: levelsBinding) {
                ForEach(1...PrismLayout.maxLevels, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .help("Numero di cerchi concentrici: da 1 a \(PrismLayout.maxLevels) livelli")
            Toggle("Punto centrale", isOn: $layout.center)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("Aggiunge un sotto-fascio sull'asse ottico, al centro dei livelli")
            Spacer(minLength: 0)
        }
    }

    private var ringHeader: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 9, height: 1)
            Color.clear.frame(width: 74, height: 1)
            Text("Copie").frame(width: 62, alignment: .leading)
            Text("Sfalsamento").frame(width: 70, alignment: .leading)
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    /// Dimensione della copia del punto centrale (4.21).
    private var centerSizeRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(PrismPalette.center)
                .frame(width: 9, height: 9)
            Text("Centro").font(.caption.bold()).frame(width: 74, alignment: .leading)
            sizeControls(centerScaleBinding, help: "Dimensione della copia centrale rispetto a quella normale (0,2×…2,5×)")
            Spacer(minLength: 0)
        }
    }

    /// Dimensione delle copie di un livello (4.21): cursore + campo numerico, da 0,2× a 2,5×.
    private func sizeRow(_ i: Int) -> some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 9, height: 1)
            Text("Dimensione").font(.caption2).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            sizeControls(scaleBinding(i), help: "Diametro di ciascuna copia di questo livello rispetto a quello normale (0,2×…2,5×; 1× = normale)")
            Spacer(minLength: 0)
        }
    }

    private func sizeControls(_ value: Binding<Double>, help: String) -> some View {
        HStack(spacing: 6) {
            Slider(value: value, in: PrismRing.scaleRange, step: 0.05)
                .controlSize(.small)
                .frame(minWidth: 90, idealWidth: 120, maxWidth: 150)
                .help(help)
            DecimalTextField(value: value, minimum: PrismRing.scaleRange.lowerBound,
                             maximum: PrismRing.scaleRange.upperBound, maxFractionDigits: 2, alignment: .trailing)
                .frame(width: 50)
                .help(help)
            Text("×").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func ringRow(_ i: Int) -> some View {
        let role = PrismLayout.levelRole(i, of: layout.rings.count)
        let roleText = role.isEmpty ? " " : role
        return HStack(spacing: 6) {
            Circle()
                .fill(PrismPalette.color(level: i))
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 0) {
                Text(PrismLayout.levelName(i)).font(.caption.bold())
                Text(roleText).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 74, alignment: .leading)
            IntTextField(value: countBinding(i), minimum: PrismRing.minCount, maximum: PrismRing.maxCount)
                .frame(width: 40)
                .help("Copie del gobo su questo livello (1–\(PrismRing.maxCount))")
            Stepper("", value: countBinding(i), in: PrismRing.minCount...PrismRing.maxCount)
                .labelsHidden()
            DecimalTextField(value: offsetBinding(i), minimum: -180, maximum: 180, maxFractionDigits: 1, alignment: .trailing)
                .frame(width: 54)
                .help("Sfalsamento angolare del livello, in gradi (−180…180), dall'alto in senso orario")
            Text("°").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private var toolsRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(Array(PrismLayout.presets.enumerated()), id: \.offset) { item in
                    Button(item.element.name) { layout = item.element.layout }
                }
            } label: {
                Label("Modelli", systemImage: "square.grid.2x2")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button("Sfalsa alterni") { layout.staggerRings() }
                .help("Ruota di mezzo passo i livelli pari, così le copie cadono tra quelle del livello sottostante")
            Button("Allinea") { layout.alignRings() }
                .help("Azzera lo sfalsamento di tutti i livelli")
            Button("Dimensioni 1×") { layout.resetScales() }
                .disabled(!layout.hasCustomScale)
                .help("Riporta alla dimensione normale (1×) le copie di tutti i livelli e del punto centrale")
            Spacer(minLength: 0)
        }
        .controlSize(.small)
    }

    // MARK: Binding (con controllo degli indici: cambiando il numero di livelli una riga può sparire a metà aggiornamento)

    private var levelsBinding: Binding<Int> {
        Binding(
            get: { layout.rings.count },
            set: { layout.setLevels($0) }
        )
    }

    private func countBinding(_ i: Int) -> Binding<Int> {
        Binding(
            get: { i < layout.rings.count ? layout.rings[i].count : PrismRing.minCount },
            set: { newValue in
                guard i < layout.rings.count else { return }
                layout.rings[i].count = min(max(newValue, PrismRing.minCount), PrismRing.maxCount)
            }
        )
    }

    private var centerScaleBinding: Binding<Double> {
        Binding(
            get: { layout.centerScale },
            set: { layout.centerScale = min(max($0, PrismRing.scaleRange.lowerBound), PrismRing.scaleRange.upperBound) }
        )
    }

    private func scaleBinding(_ i: Int) -> Binding<Double> {
        Binding(
            get: { i < layout.rings.count ? layout.rings[i].scale : 1 },
            set: { newValue in
                guard i < layout.rings.count else { return }
                layout.rings[i].scale = min(max(newValue, PrismRing.scaleRange.lowerBound), PrismRing.scaleRange.upperBound)
            }
        )
    }

    private func offsetBinding(_ i: Int) -> Binding<Double> {
        Binding(
            get: { i < layout.rings.count ? layout.rings[i].offsetDeg : 0 },
            set: { newValue in
                guard i < layout.rings.count else { return }
                layout.rings[i].offsetDeg = min(max(newValue, -180), 180)
            }
        )
    }
}
