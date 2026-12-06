import SwiftUI
import AppKit

/// «Testo / Teleprompter» (v4.16): un unico campo di testo continuo, scorrimento dal basso verso l'alto pilotato dalle
/// regioni della forma d'onda, Formato Schermo (proporzioni o pixel) con modalità Stage Fill / Fit, Annotazioni
/// Pre-Testo, colore del testo attivo, anteprima proporzionata con barra del font, velocità di scorrimento per regione
/// (v4.16) e script QLab 5.
///
/// Il testo è un solo «file»: una riga vuota (oppure `---`) separa i blocchi, e il 1° blocco va alla 1ª regione cantata,
/// il 2° alla 2ª e così via. Le regioni strumentali (Intro, Assolo, Finale) si saltano e lo scorrimento resta fermo.
/// La velocità di ogni regione è righe-del-blocco ÷ durata-della-regione, dove le righe sono quelle **a schermo** dopo
/// l'a-capo sulla larghezza dello stage; `Anticipo` (0–5 s, passo 0,5) fa arrivare il testo nella fascia di lettura prima
/// dell'inizio della regione. La regione «Annotazioni» (ambra, una sola) mostra prima le annotazioni, poi parte il testo.
struct QLabTeleprompterBox: View {
    @ObservedObject var model: QLabSyncModel
    @AppStorage("qlabTeleprompterOpen") private var expanded = true

    private var sortedRegions: [QLabRegion] { model.regions.sorted { $0.start < $1.start } }

    private static let pixelFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .none
        f.allowsFloats = false
        f.usesGroupingSeparator = false
        f.minimum = NSNumber(value: QLabScreenFormat.minPixels)
        f.maximum = NSNumber(value: QLabScreenFormat.maxPixels)
        return f
    }()

    var body: some View {
        let plan = model.teleprompterPlan
        let issue = model.teleprompterIssueMessage(for: plan)
        GroupBox {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(introText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    settingsSection
                    annotationSection(plan)
                    editorSection(plan)
                    mappingSection(plan)
                    QLabTelePreview(model: model)
                    actionRow(plan, issue: issue)

                    Text(footnote)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } label: {
                Label("Testo / Teleprompter", systemImage: "text.alignleft")
                    .font(.headline)
            }
            .padding(6)
        }
    }

    // MARK: Testi

    private var introText: String {
        "Scrivi o incolla qui tutto il testo della canzone come un unico file continuo. Una riga vuota (oppure una riga «---») separa i blocchi: il 1° blocco va alla 1ª regione cantata della forma d'onda, il 2° alla 2ª e così via. Intro, assoli e finali si segnano come strumentali (icona nota nell'elenco sotto): vengono saltati e lo scorrimento resta fermo. Se nel testo c'è almeno un «---», dividono i blocchi solo i «---» e le righe vuote restano spazi dentro il blocco. Le righe troppo lunghe vanno a capo da sole sulla larghezza dello schermo scelto (Formato Schermo e Fill / Fit)."
    }

    private var footnote: String {
        "Lo script crea in QLab 5 un Group Cue in modalità Timeline con un Text Cue per il testo (tutte le righe, nel colore e nel font scelti, sul Video Stage indicato, in basso all'inizio), un Fade Cue per ogni regione cantata che ne anima la translation y (pre wait = inizio regione − anticipo, durata = durata della regione; lo spostamento è quello del blocco moltiplicato per la velocità della regione, 0,25×–3,0×, e dove la velocità non è 1,00× un breve Fade Cue di riallineamento riporta il testo al blocco successivo) e, se c'è la regione Annotazioni, un secondo Text Cue ambra con le annotazioni, che finisce quando il testo parte. Altezza righe, riga di lettura e a-capo seguono i pixel del Formato Schermo; in QLab i Text Cue restano in Custom Geometry (è la modalità che permette di animare translation y) e Fill / Fit si traducono in larghezza utile, a-capo e fixed width. In QLab il Text Cue è un unico blocco: tutto il testo ha il colore scelto; la differenza tra riga attiva e righe non ancora raggiunte si vede solo nell'anteprima. Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }

    // MARK: Impostazioni

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            optionsRow
            screenRow
            stageModeRow
            leadRow
            colorRow
        }
    }

    private var optionsRow: some View {
        HStack(spacing: 12) {
            Text("Video Stage")
                .font(.caption)
            FastBufferedTextField("Vuoto = stage predefinito (es. Teleprompter)", text: $model.teleprompterStage)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
            Text("Il font si regola sopra l'anteprima")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: Formato schermo

    private var usesManualBinding: Binding<Bool> {
        Binding<Bool>(
            get: { model.teleprompterScreen.usesManualPixels },
            set: { newValue in
                var format = model.teleprompterScreen
                if newValue, !format.usesManualPixels {
                    // Passando ai pixel parte dalle dimensioni del preset in uso.
                    format.manualWidth = format.preset.pixelWidth
                    format.manualHeight = format.preset.pixelHeight
                }
                format.usesManualPixels = newValue
                model.setTeleprompterScreen(format)
            }
        )
    }

    private var presetBinding: Binding<QLabAspectPreset> {
        Binding<QLabAspectPreset>(
            get: { model.teleprompterScreen.preset },
            set: { newValue in
                var format = model.teleprompterScreen
                format.preset = newValue
                model.setTeleprompterScreen(format)
            }
        )
    }

    private var widthBinding: Binding<Int> {
        Binding<Int>(
            get: { model.teleprompterScreen.manualWidth },
            set: { newValue in
                var format = model.teleprompterScreen
                format.manualWidth = QLabScreenFormat.clampPixels(newValue)
                model.setTeleprompterScreen(format)
            }
        )
    }

    private var heightBinding: Binding<Int> {
        Binding<Int>(
            get: { model.teleprompterScreen.manualHeight },
            set: { newValue in
                var format = model.teleprompterScreen
                format.manualHeight = QLabScreenFormat.clampPixels(newValue)
                model.setTeleprompterScreen(format)
            }
        )
    }

    private var screenRow: some View {
        HStack(spacing: 10) {
            Text("Formato Schermo")
                .font(.caption)
            Picker("Formato Schermo", selection: usesManualBinding) {
                Text("Proporzioni").tag(false)
                Text("Pixel").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 170)
            if model.teleprompterScreen.usesManualPixels {
                manualPixelFields
            } else {
                Picker("Proporzioni", selection: presetBinding) {
                    ForEach(QLabAspectPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }
            Text(model.teleprompterScreen.summary)
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .help("Formato dello schermo / Video Stage: l'anteprima assume queste proporzioni e lo script usa questi pixel per righe, riga di lettura e a-capo. Con i pixel manuali valgono sempre i pixel scritti (es. 1920 × 1080, 1280 × 720).")
    }

    private var manualPixelFields: some View {
        HStack(spacing: 6) {
            Text("Larghezza (px)")
                .font(.caption2)
            TextField("1920", value: widthBinding, formatter: Self.pixelFormatter)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 64)
            Text("×")
                .font(.caption)
            Text("Altezza (px)")
                .font(.caption2)
            TextField("1080", value: heightBinding, formatter: Self.pixelFormatter)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 64)
        }
    }

    private var stageModeRow: some View {
        HStack(spacing: 10) {
            Text("Modalità Stage")
                .font(.caption)
            Picker("Modalità Stage", selection: $model.teleprompterStageMode) {
                ForEach(QLabStageMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)
            Text(model.teleprompterStageMode.detail)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .help("Come «Fill Stage» di QLab 5: Fill = il testo usa tutta la larghezza utile dello schermo; Fit = il blocco resta contenuto nel frame con i margini, senza forzare la larghezza piena.")
    }

    private var leadRow: some View {
        HStack(spacing: 10) {
            Text("Anticipo")
                .font(.caption)
            Slider(value: $model.teleprompterLead, in: 0...5, step: 0.5)
                .frame(maxWidth: 260)
            Text(String(format: "%.1f s", model.teleprompterLead))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 48, alignment: .trailing)
            Text("il testo (e le annotazioni) arrivano X secondi prima dell'inizio della regione")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .help("Ogni Fade Cue e il Text Cue delle annotazioni partono prima della loro regione: pre wait = max(0, inizio − anticipo)")
    }

    // MARK: Colore

    private var colorBinding: Binding<Color> {
        Binding<Color>(
            get: { model.teleprompterColor.color },
            set: { model.setTeleprompterColor(QLabRGB($0)) }
        )
    }

    private var colorRow: some View {
        HStack(spacing: 8) {
            Text("Colore testo attivo")
                .font(.caption)
            ForEach(0..<QLabRGB.presets.count, id: \.self) { index in
                presetButton(index)
            }
            ColorPicker("Colore libero", selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
                .help("Colore libero")
            Text("RGB \(model.teleprompterColor.rgb255Text)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .help("Colore della riga attiva nell'anteprima e di tutto il testo nello script QLab. Le righe non ancora raggiunte restano in bianco tenue, quelle già passate in grigio. Le annotazioni sono sempre ambra.")
    }

    private func presetButton(_ index: Int) -> some View {
        let preset = QLabRGB.presets[index]
        let selected = model.teleprompterColor.isClose(to: preset.value)
        return Button {
            model.setTeleprompterColor(preset.value)
        } label: {
            Circle()
                .fill(preset.value.color)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.95 : 0.25), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help(preset.name)
    }

    // MARK: Annotazioni Pre-Testo

    private func annotationSection(_ plan: QLabTelePlan) -> some View {
        let note: String = plan.annotationNote ?? "Tonalità, tempo, attacco, indicazioni di palco: compaiono a schermo prima del testo, nella regione Annotazioni (ambra) della forma d'onda."
        let amber = QLabRGB.annotationAmber.color
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Label("Annotazioni Pre-Testo", systemImage: "note.text")
                    .font(.caption.bold())
                    .foregroundColor(amber)
                Text(note)
                    .font(.caption2)
                    .foregroundColor(plan.annotationWarn ? Color.orange : Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                annotationRegionButton
            }
            FastBufferedTextEditor(text: Binding<String>(
                get: { model.teleprompterAnnotations },
                set: { model.setTeleprompterAnnotations($0) }
            ))
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(height: 84)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(amber.opacity(0.35)))
        }
    }

    @ViewBuilder
    private var annotationRegionButton: some View {
        if let region = model.annotationRegion {
            Button { model.selectRegion(region.id) } label: {
                Label("Seleziona regione", systemImage: "scope")
                    .font(.caption)
            }
            .buttonStyle(GlassButtonStyle())
            .controlSize(.small)
            .help("Seleziona la regione Annotazioni sulla forma d'onda: trascinala o ridimensionala come le altre")
        } else {
            Button { model.addAnnotationRegion() } label: {
                Label("Crea regione Annotazioni", systemImage: "plus.rectangle")
                    .font(.caption)
            }
            .buttonStyle(GlassButtonStyle())
            .controlSize(.small)
            .help("Crea la regione Annotazioni (ambra) nel primo spazio libero all'inizio del brano")
        }
    }

    // MARK: Testo unico

    private func editorStatus(_ plan: QLabTelePlan) -> (text: String, warn: Bool) {
        if plan.blockCount == 0 { return ("nessun testo", false) }
        var text = "\(plan.blockCount) blocchi · \(plan.sourceLineCount) righe"
        if plan.textRowCount != plan.sourceLineCount {
            text += " (\(plan.textRowCount) a schermo)"
        }
        text += " · \(plan.sungRegionCount) regioni cantate · \(plan.instrumentalCount) strumentali"
        var warn = false
        if plan.surplusBlocks > 0 {
            text += " · ⚠︎ \(plan.surplusBlocks) blocchi in più: confluiscono nell'ultima regione cantata"
            warn = true
        }
        if plan.missingBlocks > 0 {
            text += " · ⚠︎ \(plan.missingBlocks) regioni cantate senza blocco"
            warn = true
        }
        if plan.overflowRows > 0 {
            text += " · ⚠︎ \(plan.overflowRows) parole più larghe dello schermo: riduci il font"
            warn = true
        }
        return (text, warn)
    }

    private func editorSection(_ plan: QLabTelePlan) -> some View {
        let status = editorStatus(plan)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Testo della canzone")
                    .font(.caption.bold())
                Text(status.text)
                    .font(.caption2)
                    .foregroundColor(status.warn ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            FastBufferedTextEditor(text: Binding<String>(
                get: { model.teleprompterText },
                set: { model.setTeleprompterText($0) }
            ))
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(height: 300)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.10)))
        }
    }

    // MARK: Regioni e blocchi

    private func mappingSection(_ plan: QLabTelePlan) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Regioni e blocchi (in ordine di tempo)")
                .font(.caption.bold())
            if model.regions.isEmpty {
                Text("Nessuna regione: trascina sulla forma d'onda (qui sopra, scheda Testo) per creare Intro, Strofa 1, Ritornello, Assolo… Lo scorrimento è guidato dalle regioni.")
                    .font(.caption2)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(sortedRegions) { region in
                    QLabTeleMappingRow(model: model, region: region, plan: plan)
                }
            }
        }
    }

    // MARK: Script

    private func actionRow(_ plan: QLabTelePlan, issue: String?) -> some View {
        let counts = model.teleprompterCueCounts(for: plan)
        let textWord: String = counts.texts == 1 ? "1 Text Cue" : "\(counts.texts) Text Cue"
        let leadText = String(format: "%.1f s", plan.lead)
        let summary = "\(textWord) · \(counts.fades) Fade Cue · \(model.teleprompterScreen.summary) · \(plan.geometry.mode.title) · font \(Int(plan.fontSize)) pt · anticipo \(leadText)"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button { model.copyTextCueScript() } label: {
                    Label("Copia Script Text Cue QLab 5", systemImage: "text.badge.checkmark")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(GlassButtonStyle(prominent: true))
                .disabled(issue != nil)
                Text(issue == nil ? summary : "")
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

/// Riga di una regione nell'elenco «Regioni e blocchi»: cantata / strumentale / annotazioni, etichetta, tempi e blocco
/// assegnato.
private struct QLabTeleMappingRow: View {
    @ObservedObject var model: QLabSyncModel
    let region: QLabRegion
    let plan: QLabTelePlan

    private var color: Color { QLabRegionPalette.color(for: region) }

    private var iconName: String {
        if region.annotation { return "note.text" }
        return region.instrumental ? "music.note" : "mic.fill"
    }

    private var detail: (text: String, warn: Bool) {
        if region.annotation {
            if let a = plan.annotation, a.regionID == region.id {
                return ("annotazioni pre-testo · a schermo \(QLabTime.format(a.begin)) → \(QLabTime.format(a.finish)) · \(a.rows.count) righe", false)
            }
            let reason: String = plan.annotationNote ?? "nessun testo nelle Annotazioni Pre-Testo"
            return ("annotazioni pre-testo · \(reason)", plan.annotationWarn)
        }
        if region.instrumental { return ("strumentale · scorrimento fermo", false) }
        guard let index = plan.segments.firstIndex(where: { $0.regionID == region.id }) else {
            return ("⚠︎ nessun blocco di testo per questa regione", true)
        }
        let seg = plan.segments[index]
        let first: String = plan.rows.indices.contains(seg.firstRow) ? plan.rows[seg.firstRow] : ""
        let rate = String(format: "%.2f righe/s", seg.rowsPerSecond)
        var text = "blocco \(index + 1) · \(seg.rowCount) righe a schermo"
        if abs(seg.speed - 1.0) > 0.001 {
            let multiplier = String(format: "%.2f", seg.speed)
            let travel = String(format: "%.1f", seg.travelRows)
            text += " · ×\(multiplier) → scorre \(travel) righe"
            if seg.catchUp != nil { text += ", poi si riallinea" }
        }
        text += " · \(rate) · «\(first)»"
        return (text, false)
    }

    var body: some View {
        let info = detail
        return HStack(spacing: 6) {
            Button {
                model.setRegionInstrumental(region.id, !region.instrumental)
            } label: {
                Image(systemName: iconName)
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .disabled(region.annotation)
            .help(region.annotation
                  ? "Regione Annotazioni: mostra le Annotazioni Pre-Testo prima che parta il testo."
                  : (region.instrumental
                     ? "Strumentale: nessun testo, scorrimento fermo. Clicca per segnarla come cantata."
                     : "Cantata: riceve il blocco di testo successivo. Clicca per segnarla come strumentale."))
            Circle().fill(color).frame(width: 8, height: 8)
            Text(region.label.isEmpty ? "Regione" : region.label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(minWidth: 84, alignment: .leading)
            Text("[\(QLabTime.format(region.start)) → \(QLabTime.format(region.end))]")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(info.text)
                .font(.caption2)
                .foregroundColor(info.warn ? Color.orange : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if !region.instrumental && !region.annotation {
                QLabSpeedControl(model: model, regionID: region.id, sliderWidth: 90)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }
}
