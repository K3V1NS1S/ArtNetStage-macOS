import SwiftUI
import AppKit

/// «Testo / Teleprompter» (v4.14): un unico campo di testo continuo, scorrimento dal basso verso l'alto pilotato dalle
/// regioni della forma d'onda, colore del testo attivo, anteprima sincronizzata con la testina e script QLab 5.
///
/// Il testo è un solo «file»: una riga vuota (oppure `---`) separa i blocchi, e il 1° blocco va alla 1ª regione cantata,
/// il 2° alla 2ª e così via. Le regioni strumentali (Intro, Assolo, Finale) si saltano e lo scorrimento resta fermo.
/// La velocità di ogni regione è righe-del-blocco ÷ durata-della-regione; `Anticipo` (0–5 s, passo 0,5) fa arrivare il
/// testo nella fascia di lettura prima dell'inizio della regione. Dalla 4.14 non ci sono più la modalità
/// «Cambio pagina netto» né i box di testo per marker o per regione.
struct QLabTeleprompterBox: View {
    @ObservedObject var model: QLabSyncModel
    @AppStorage("qlabTeleprompterOpen") private var expanded = true

    private var sortedRegions: [QLabRegion] { model.regions.sorted { $0.start < $1.start } }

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

                    optionsRow
                    leadRow
                    colorRow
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
        "Scrivi o incolla qui tutto il testo della canzone come un unico file continuo. Una riga vuota (oppure una riga «---») separa i blocchi: il 1° blocco va alla 1ª regione cantata della forma d'onda, il 2° alla 2ª e così via. Intro, assoli e finali si segnano come strumentali (icona nota nell'elenco sotto): vengono saltati e lo scorrimento resta fermo. Se nel testo c'è almeno un «---», dividono i blocchi solo i «---» e le righe vuote restano spazi dentro il blocco."
    }

    private var footnote: String {
        "Lo script crea in QLab 5 un Group Cue in modalità Timeline con un unico Text Cue (tutto il testo, nel colore e nel font scelti, sul Video Stage indicato, in basso all'inizio) e un Fade Cue per ogni regione cantata che ne anima la translation y: pre wait = inizio regione − anticipo, durata = durata della regione, quindi la velocità cambia da una regione all'altra. In QLab il Text Cue è un unico blocco: tutto il testo ha il colore scelto; la differenza tra riga attiva e righe non ancora raggiunte si vede solo nell'anteprima. Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }

    // MARK: Opzioni

    private var optionsRow: some View {
        HStack(spacing: 12) {
            Text("Video Stage")
                .font(.caption)
            BufferedTextField("Vuoto = stage predefinito (es. Teleprompter)", text: $model.teleprompterStage)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
            Text("Font")
                .font(.caption)
            Stepper(value: $model.teleprompterFontSize, in: 16...300, step: 4) {
                Text("\(Int(model.teleprompterFontSize)) pt")
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 52, alignment: .trailing)
            }
            .fixedSize()
            Spacer(minLength: 0)
        }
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
            Text("il testo arriva nella fascia di lettura X secondi prima dell'inizio della regione")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .help("Ogni Fade Cue parte prima della sua regione: pre wait = max(0, inizio − anticipo)")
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
        .help("Colore della riga attiva nell'anteprima e di tutto il testo nello script QLab. Le righe non ancora raggiunte restano in bianco tenue, quelle già passate in grigio.")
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

    // MARK: Testo unico

    private func editorStatus(_ plan: QLabTelePlan) -> (text: String, warn: Bool) {
        if plan.blockCount == 0 { return ("nessun testo", false) }
        var text = "\(plan.blockCount) blocchi · \(plan.textRowCount) righe · \(plan.sungRegionCount) regioni cantate · \(plan.instrumentalCount) strumentali"
        var warn = false
        if plan.surplusBlocks > 0 {
            text += " · ⚠︎ \(plan.surplusBlocks) blocchi in più: confluiscono nell'ultima regione cantata"
            warn = true
        }
        if plan.missingBlocks > 0 {
            text += " · ⚠︎ \(plan.missingBlocks) regioni cantate senza blocco"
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
            BufferedTextEditor(text: Binding<String>(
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
        let fades = plan.segments.count + (plan.entry == nil ? 0 : 1)
        let summary = "1 Text Cue · \(fades) Fade Cue · anticipo " + String(format: "%.1f s", plan.lead)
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

/// Riga di una regione nell'elenco «Regioni e blocchi»: cantata / strumentale, etichetta, tempi e blocco assegnato.
private struct QLabTeleMappingRow: View {
    @ObservedObject var model: QLabSyncModel
    let region: QLabRegion
    let plan: QLabTelePlan

    private var color: Color { QLabRegionPalette.color(region.colorIndex) }

    private var detail: (text: String, warn: Bool) {
        if region.instrumental { return ("strumentale · scorrimento fermo", false) }
        guard let index = plan.segments.firstIndex(where: { $0.regionID == region.id }) else {
            return ("⚠︎ nessun blocco di testo per questa regione", true)
        }
        let seg = plan.segments[index]
        let first: String = plan.rows.indices.contains(seg.firstRow) ? plan.rows[seg.firstRow] : ""
        let speed = String(format: "%.2f righe/s", seg.rowsPerSecond)
        return ("blocco \(index + 1) · \(seg.rowCount) righe · \(speed) · «\(first)»", false)
    }

    var body: some View {
        let info = detail
        return HStack(spacing: 6) {
            Button {
                model.setRegionInstrumental(region.id, !region.instrumental)
            } label: {
                Image(systemName: region.instrumental ? "music.note" : "mic.fill")
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(region.instrumental
                  ? "Strumentale: nessun testo, scorrimento fermo. Clicca per segnarla come cantata."
                  : "Cantata: riceve il blocco di testo successivo. Clicca per segnarla come strumentale.")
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
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }
}
