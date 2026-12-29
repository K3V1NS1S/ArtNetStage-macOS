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
///
/// 4.20: il box osserva solo `QLabTeleprompterStore` (testo, annotazioni, impostazioni, regioni e piano); il modello QLab
/// serve solo per le azioni (seleziona / crea regione, strumentale, copia script) e non viene osservato: scrivere nel testo
/// non ridisegna `QLabSyncView`, la struttura sulla forma d'onda né i pannelli luci.
struct QLabTeleprompterBox: View {
    /// Non osservato: vedi sopra.
    let model: QLabSyncModel
    @ObservedObject var teleprompter: QLabTeleprompterStore
    @AppStorage("qlabTeleprompterOpen") private var expanded = true

    init(model: QLabSyncModel) {
        self.model = model
        self.teleprompter = model.teleprompter
    }

    private var sortedRegions: [QLabRegion] { teleprompter.regions.sorted { $0.start < $1.start } }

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
        let plan = teleprompter.plan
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
                    QLabTelePreview(teleprompter: teleprompter, clock: model.clock)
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
        "Scrivi o incolla qui il testo della canzone nella casella «Testo della canzone» e, se vuoi, gli accordi nella casella «Accordi» (una riga di accordi per ogni riga di testo). Il programma li unisce da solo riga per riga (Accordi 1, Testo 1, Accordi 2, Testo 2…) nel «Risultato», che è il testo mostrato in anteprima e inviato a QLab: lo puoi modificare a mano e non viene riscritto finché non cambi una delle due caselle o premi «Rigenera». Nelle due caselle (a spaziatura fissa) metti ogni accordo sopra la lettera giusta con gli spazi: il programma misura il testo in pixel con il font e il corpo scelti (per esempio testo 150 pt e accordi 100 pt) e ricalcola gli spazi della riga di accordi nel «Risultato», così in anteprima e in QLab ogni accordo parte dalla stessa X di quella lettera (precisione circa mezzo spazio, ±14 px a 100 pt). Una riga vuota (oppure una riga «---») separa i blocchi: il 1° blocco va alla 1ª regione cantata della forma d'onda, il 2° alla 2ª e così via. Intro, assoli e finali si segnano come strumentali (icona nota nell'elenco sotto): vengono saltati e lo scorrimento resta fermo. Se nel testo c'è almeno un «---», dividono i blocchi solo i «---» e le righe vuote restano spazi dentro il blocco. Senza accordi le righe troppo lunghe vanno a capo da sole sulla larghezza dello schermo scelto (Formato Schermo e Fill / Fit). Nel risultato seleziona una parola, una frase o tutto (⌘A) e scegli un colore dalla barra per colorare solo quella parte; i pulsanti di allineamento valgono per il paragrafo selezionato, «Testo» e «Accordi» cambiano il tipo delle righe selezionate."
    }

    private var footnote: String {
        "Lo script crea in QLab 5 un Group Cue in modalità Timeline con un Text Cue per il testo (tutte le righe del risultato, ognuna con il suo font, corpo e colore, sul Video Stage indicato, in basso all'inizio), un Fade Cue per ogni regione cantata che ne anima la translation y (pre wait = inizio regione − anticipo, durata = durata della regione; lo spostamento è quello del blocco moltiplicato per la velocità della regione, 0,25×–3,0×, e dove la velocità non è 1,00× un breve Fade Cue di riallineamento riporta il testo al blocco successivo) e, se c'è la regione Annotazioni, un secondo Text Cue ambra con le annotazioni, che finisce quando il testo parte. Altezza righe, riga di lettura e a-capo seguono i pixel del Formato Schermo; in QLab i Text Cue restano in Custom Geometry (è la modalità che permette di animare translation y) e Fill / Fit si traducono in larghezza utile, a-capo e fixed width. Con gli accordi le righe non vanno a capo da sole, la larghezza del Text Cue è automatica e l'allineamento predefinito è a sinistra. In QLab il Text Cue è un unico blocco: font, corpo e colore di ogni riga e i tratti colorati nell'editor sono record text format con range; l'allineamento è uno solo per Text Cue (quello prevalente tra i paragrafi). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }

    // MARK: Impostazioni

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            optionsRow
            screenRow
            stageModeRow
            leadRow
        }
    }

    private var optionsRow: some View {
        HStack(spacing: 12) {
            Text("Video Stage")
                .font(.caption)
            FastBufferedTextField("Vuoto = stage predefinito (es. Teleprompter)", text: $teleprompter.stage)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
            Text("Font, corpo e colore del testo e degli accordi si scelgono nelle due caselle")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: Formato schermo

    private var usesManualBinding: Binding<Bool> {
        Binding<Bool>(
            get: { teleprompter.screen.usesManualPixels },
            set: { newValue in
                var format = teleprompter.screen
                if newValue, !format.usesManualPixels {
                    // Passando ai pixel parte dalle dimensioni del preset in uso.
                    format.manualWidth = format.preset.pixelWidth
                    format.manualHeight = format.preset.pixelHeight
                }
                format.usesManualPixels = newValue
                teleprompter.setScreen(format)
            }
        )
    }

    private var presetBinding: Binding<QLabAspectPreset> {
        Binding<QLabAspectPreset>(
            get: { teleprompter.screen.preset },
            set: { newValue in
                var format = teleprompter.screen
                format.preset = newValue
                teleprompter.setScreen(format)
            }
        )
    }

    private var widthBinding: Binding<Int> {
        Binding<Int>(
            get: { teleprompter.screen.manualWidth },
            set: { newValue in
                var format = teleprompter.screen
                format.manualWidth = QLabScreenFormat.clampPixels(newValue)
                teleprompter.setScreen(format)
            }
        )
    }

    private var heightBinding: Binding<Int> {
        Binding<Int>(
            get: { teleprompter.screen.manualHeight },
            set: { newValue in
                var format = teleprompter.screen
                format.manualHeight = QLabScreenFormat.clampPixels(newValue)
                teleprompter.setScreen(format)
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
            if teleprompter.screen.usesManualPixels {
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
            Text(teleprompter.screen.summary)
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
                .plainTextInput()                       // 4.23
                .multilineTextAlignment(.trailing)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 64)
            Text("×")
                .font(.caption)
            Text("Altezza (px)")
                .font(.caption2)
            TextField("1080", value: heightBinding, formatter: Self.pixelFormatter)
                .textFieldStyle(.roundedBorder)
                .plainTextInput()                       // 4.23
                .multilineTextAlignment(.trailing)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 64)
        }
    }

    private var stageModeRow: some View {
        HStack(spacing: 10) {
            Text("Modalità Stage")
                .font(.caption)
            Picker("Modalità Stage", selection: $teleprompter.stageMode) {
                ForEach(QLabStageMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)
            Text(teleprompter.stageMode.detail)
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
            Slider(value: $teleprompter.lead, in: 0...5, step: 0.5)
                .frame(maxWidth: 260)
            Text(String(format: "%.1f s", teleprompter.lead))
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
            QLabRichTextEditor(content: Binding<RichContent>(
                get: { teleprompter.richAnnotations },
                set: { teleprompter.setRichAnnotations($0) }
            ), styles: RichKindStyles.annotations, height: 84, borderColor: amber.opacity(0.35))
            richNoteLine(styled: teleprompter.styledAnnotations, format: teleprompter.annotationsFormat)
        }
    }

    @ViewBuilder
    private var annotationRegionButton: some View {
        if let region = teleprompter.annotationRegion {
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
            if plan.chordMode {
                text += " · ⚠︎ \(plan.overflowRows) righe più larghe dello schermo (con gli accordi non vanno a capo): riduci il font"
            } else {
                text += " · ⚠︎ \(plan.overflowRows) parole più larghe dello schermo: riduci il font"
            }
            warn = true
        }
        return (text, warn)
    }

    /// Stili di base di testo e accordi per le caselle e il risultato (corpo ridotto in scala: vedi `RichKindStyles`).
    private var editorStyles: RichKindStyles {
        RichKindStyles.forText(lyrics: teleprompter.lyricsStyle, chords: teleprompter.chordsStyle)
    }

    private func editorSection(_ plan: QLabTelePlan) -> some View {
        let status = editorStatus(plan)
        let styles = editorStyles
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Testo e accordi")
                    .font(.caption.bold())
                Text(status.text)
                    .font(.caption2)
                    .foregroundColor(status.warn ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 10) {
                sourceColumn(.lyrics, styles: styles)
                sourceColumn(.chords, styles: styles)
            }
            spacingRow
            backgroundRow
            holdRow
            resultHeader
            QLabRichTextEditor(content: Binding<RichContent>(
                get: { teleprompter.richText },
                set: { teleprompter.editResult($0) }
            ), styles: styles, showsKinds: true, height: 300, borderColor: Color.white.opacity(0.10))
            richNoteLine(styled: teleprompter.styledText, format: teleprompter.textFormat)
            chordNoteLine(plan)
        }
    }

    // MARK: Caselle sorgente (4.25)

    private func sourceBinding(_ kind: RichLineKind) -> Binding<String> {
        Binding<String>(
            get: { kind == .chords ? teleprompter.chordsText : teleprompter.lyricsText },
            set: { newValue in
                if kind == .chords { teleprompter.setChords(newValue) } else { teleprompter.setLyrics(newValue) }
            }
        )
    }

    private func familyBinding(_ kind: RichLineKind) -> Binding<String> {
        Binding<String>(
            get: { kind == .chords ? teleprompter.chordsFamily : teleprompter.lyricsFamily },
            set: { newValue in
                if kind == .chords { teleprompter.chordsFamily = newValue } else { teleprompter.lyricsFamily = newValue }
            }
        )
    }

    private func sizeBinding(_ kind: RichLineKind) -> Binding<Int> {
        Binding<Int>(
            get: { Int(kind == .chords ? teleprompter.effectiveChordsSize : teleprompter.effectiveFont) },
            set: { newValue in
                if kind == .chords { teleprompter.setChordsSize(Double(newValue)) } else { teleprompter.setFontSize(Double(newValue)) }
            }
        )
    }

    private func colorBinding(_ kind: RichLineKind) -> Binding<Color> {
        Binding<Color>(
            get: { (kind == .chords ? teleprompter.chordsColor : teleprompter.color).color },
            set: { newValue in
                if kind == .chords { teleprompter.setChordsColor(QLabRGB(newValue)) } else { teleprompter.setColor(QLabRGB(newValue)) }
            }
        )
    }

    private func sourceColumn(_ kind: RichLineKind, styles: RichKindStyles) -> some View {
        let isChords = kind == .chords
        let title: String = isChords ? "Accordi" : "Testo della canzone"
        let symbol: String = isChords ? "music.note" : "text.alignleft"
        let tint: Color = (isChords ? teleprompter.chordsColor : teleprompter.color).color
        return VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol)
                .font(.caption.bold())
                .foregroundColor(tint)
            styleRow(kind)
            swatchRow(kind)
            FastBufferedTextEditor(text: sourceBinding(kind), style: styles.style(for: kind), wraps: false)
                .frame(height: 190)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint.opacity(0.35)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Famiglia di font e corpo in pt (1 pt = 1 px dello stage) di una casella.
    private func styleRow(_ kind: RichLineKind) -> some View {
        let current: String = kind == .chords ? teleprompter.chordsFamily : teleprompter.lyricsFamily
        let families = QLabFonts.options(including: current)
        return HStack(spacing: 6) {
            Picker("Font", selection: familyBinding(kind)) {
                ForEach(families, id: \.self) { family in
                    Text(family).tag(family)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 140)
            .help("Famiglia di font: sans-serif e a spaziatura fissa (Menlo, Monaco, Courier New, SF Mono). Gli accordi si allineano in pixel al testo qualunque sia il font: cambiando famiglia o corpo il Risultato si ricalcola (se non l'hai modificato a mano).")
            IntTextField(title: "pt", value: sizeBinding(kind), minimum: 12, maximum: 300)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 52)
                .help("Corpo del font in pt (1 pt = 1 px dello stage), da 12 a 300.")
            Text("pt")
                .font(.caption2)
                .foregroundColor(.secondary)
            Stepper("", value: sizeBinding(kind), in: 12...300, step: 2)
                .labelsHidden()
            Spacer(minLength: 0)
        }
    }

    /// Colori rapidi, selettore libero e valore RGB di una casella.
    private func swatchRow(_ kind: RichLineKind) -> some View {
        let current: QLabRGB = kind == .chords ? teleprompter.chordsColor : teleprompter.color
        return HStack(spacing: 5) {
            ForEach(0..<QLabSwatches.all.count, id: \.self) { index in
                swatchButton(kind, index: index, current: current)
            }
            ColorPicker("Colore libero", selection: colorBinding(kind), supportsOpacity: false)
                .labelsHidden()
                .help("Colore libero")
            Spacer(minLength: 0)
        }
        .help("Colore di base delle righe di questa casella: nell'anteprima e in QLab. I tratti colorati a mano nel risultato mantengono il loro colore.")
    }

    private func swatchButton(_ kind: RichLineKind, index: Int, current: QLabRGB) -> some View {
        let entry = QLabSwatches.all[index]
        let selected = current.isClose(to: entry.value)
        return Button {
            if kind == .chords { teleprompter.setChordsColor(entry.value) } else { teleprompter.setColor(entry.value) }
        } label: {
            Circle()
                .fill(entry.value.color)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.95 : 0.25), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help(entry.name)
    }

    // MARK: Mantieni ultimo testo (4.27)

    private var holdRow: some View {
        Toggle("Mantieni ultimo testo fermo fino a fine canzone", isOn: Binding<Bool>(
            get: { teleprompter.holdLastText },
            set: { teleprompter.holdLastText = $0 }
        ))
        .toggleStyle(.checkbox)
        .font(.caption)
        .help("Acceso: finite le parole l'ultimo blocco resta a schermo fino alla fine del brano (anteprima e durata del Text Cue). Spento: il testo sparisce 1 s dopo l'ultima regione cantata")
    }

    // MARK: Sfondo del testo (4.26)

    private static let backgroundChoices: [(name: String, value: QLabTextBackground)] = [
        (name: "Trasparente / Nessuno", value: QLabTextBackground.clear),
        (name: "Nero", value: QLabTextBackground.black),
        (name: "Grigio scuro", value: QLabTextBackground(color: QLabRGB(r: 0.15, g: 0.15, b: 0.15), alpha: 1)),
        (name: "Blu notte", value: QLabTextBackground(color: QLabRGB(r: 0.05, g: 0.10, b: 0.30), alpha: 1)),
        (name: "Bianco", value: QLabTextBackground(color: QLabRGB(r: 1, g: 1, b: 1), alpha: 1))
    ]

    private var backgroundBinding: Binding<Color> {
        Binding<Color>(
            get: { teleprompter.textBackground.swiftUIColor },
            set: { newValue in
                let value = QLabTextBackground(newValue)
                if !teleprompter.textBackground.isClose(to: value) { teleprompter.textBackground = value }
            }
        )
    }

    /// Colore di sfondo del testo: scelte rapide (Trasparente, Nero…) e selettore libero con opacità. Vale per il testo e per
    /// le annotazioni, nell'anteprima e nello script (`backgroundRgbaColor`).
    private var backgroundRow: some View {
        HStack(spacing: 8) {
            Text("Sfondo del testo")
                .font(.caption)
            ForEach(0..<Self.backgroundChoices.count, id: \.self) { index in
                backgroundButton(index)
            }
            ColorPicker("Sfondo libero", selection: backgroundBinding, supportsOpacity: true)
                .labelsHidden()
                .help("Colore di sfondo libero, con opacità")
            Text(teleprompter.textBackground.isVisible ? "RGB \(teleprompter.textBackground.color.rgb255Text) · opacità \(Int((teleprompter.textBackground.alpha * 100).rounded())) %" : "trasparente")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .help("Sfondo dietro il testo: anteprima in tempo reale e backgroundRgbaColor nello script QLab 5 (trasparente = alpha 0)")
    }

    private func backgroundButton(_ index: Int) -> some View {
        let entry = Self.backgroundChoices[index]
        let selected = teleprompter.textBackground.isClose(to: entry.value)
        let transparent = !entry.value.isVisible
        return Button {
            teleprompter.textBackground = entry.value
        } label: {
            ZStack {
                Circle().fill(transparent ? Color.clear : entry.value.swiftUIColor)
                if transparent {
                    Image(systemName: "nosign").font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.95 : 0.3), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help(entry.name)
    }

    /// Spazio tra una coppia (Accordi + Testo) e la successiva.
    private var spacingRow: some View {
        HStack(spacing: 10) {
            Text("Interlinea tra le coppie")
                .font(.caption)
            Slider(value: Binding<Double>(
                get: { teleprompter.effectiveSpacing },
                set: { teleprompter.setPairSpacing($0) }
            ), in: 0...3, step: 0.25)
                .frame(maxWidth: 240)
            Text(String(format: "%.2f righe", teleprompter.effectiveSpacing))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 80, alignment: .trailing)
            Text("righe di testo vuote tra una coppia Accordi + Testo e la successiva (0 = nessuna)")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .help("Spazio verticale tra la fine di una coppia (riga di accordi + riga di testo) e l'inizio della successiva, in righe di testo. Anteprima e script QLab lo riproducono con righe-spaziatore.")
    }

    /// Titolo del risultato con «Rigenera» e «Ripristina».
    private var resultHeader: some View {
        HStack(spacing: 8) {
            Text("Risultato (modificabile)")
                .font(.caption.bold())
            if teleprompter.resultEdited {
                Text("modificato a mano: le caselle non lo riscrivono finché non cambi il loro testo o premi Rigenera")
                    .font(.caption2)
                    .foregroundColor(Color.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("generato dalle due caselle")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            if teleprompter.overwrittenResult != nil {
                Button {
                    resignTextFocus()
                    teleprompter.restoreOverwrittenResult()
                } label: {
                    Label("Ripristina", systemImage: "arrow.uturn.backward")
                        .font(.caption)
                }
                .buttonStyle(GlassButtonStyle())
                .controlSize(.small)
                .help("Rimette il risultato con le tue modifiche a mano, che l'ultima rigenerazione ha sostituito")
            }
            Button {
                resignTextFocus()
                TextBufferHub.shared.flushAll()
                teleprompter.regenerate()
            } label: {
                Label("Rigenera", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
            }
            .buttonStyle(GlassButtonStyle())
            .controlSize(.small)
            .help("Riscrive il risultato dalle due caselle (Accordi 1, Testo 1, Accordi 2, Testo 2…). Le modifiche a mano si possono riprendere con «Ripristina».")
        }
    }

    /// Avvisi sugli accordi: a capo disattivato, larghezza automatica, font diversi.
    private func chordNote(_ plan: QLabTelePlan) -> String? {
        guard plan.chordMode else { return nil }
        var text = "Con gli accordi le righe non vanno a capo da sole e il Text Cue ha larghezza automatica, allineato a sinistra."
        text += " Gli spazi delle righe di accordi sono ricalcolati in pixel sul testo sotto (testo \(Int(teleprompter.effectiveFont)) pt, accordi \(Int(teleprompter.effectiveChordsSize)) pt): ogni accordo cade a ±½ spazio dalla lettera scelta."
        if teleprompter.resultEdited {
            text += " Il Risultato è modificato a mano: premi «Rigenera» per ricalcolare gli spazi."
        }
        return text
    }

    @ViewBuilder
    private func chordNoteLine(_ plan: QLabTelePlan) -> some View {
        if let note = chordNote(plan) {
            Text(note)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Riga di stato sotto l'editor (4.24): quanti tratti hanno un colore proprio e quale allineamento va a QLab, con
    /// l'avviso quando i paragrafi hanno allineamenti diversi (QLab 5 ne ammette uno solo per Text Cue).
    @ViewBuilder
    private func richNoteLine(styled: QLabStyledRows, format: RichTextFormat) -> some View {
        let note = richNote(styled: styled, format: format)
        if let note {
            Text(note.text)
                .font(.caption2)
                .foregroundColor(note.warn ? Color.orange : Color.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func richNote(styled: QLabStyledRows, format: RichTextFormat) -> (text: String, warn: Bool)? {
        if format.isEmpty { return nil }
        var parts: [String] = []
        var warn = false
        if format.hasColors {
            if styled.colorsUnmapped && teleprompter.planIsCurrent {
                parts.append("⚠︎ colori non riportabili sulle righe a schermo: in QLab il testo esce nel colore base")
                warn = true
            } else if styled.coloredRunCount > 0 {
                parts.append("\(styled.coloredRunCount) tratti con colore proprio (anche in anteprima e nello script)")
            }
        }
        if !format.alignments.isEmpty {
            parts.append("allineamento del Text Cue: \(styled.alignment.title.lowercased())")
            if styled.mixedAlignment {
                parts.append("⚠︎ \(styled.differingParagraphs) paragrafi con allineamento diverso: QLab 5 ne applica uno solo per Text Cue (il prevalente)")
                warn = true
            }
        }
        if parts.isEmpty { return nil }
        return (parts.joined(separator: " · "), warn)
    }

    // MARK: Regioni e blocchi

    private func mappingSection(_ plan: QLabTelePlan) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Regioni e blocchi (in ordine di tempo)")
                .font(.caption.bold())
            if teleprompter.regions.isEmpty {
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
        let summary = "\(textWord) · \(counts.fades) Fade Cue · \(teleprompter.screen.summary) · \(plan.geometry.mode.title) · font \(Int(plan.fontSize)) pt · anticipo \(leadText)"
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
