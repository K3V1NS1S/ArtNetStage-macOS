import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Colori dei marker (v4.2): automatici = ciano / azzurro elettrico, personalizzati = giallo ambra / oro.
enum QLabPalette {
    static let automatic = Color(red: 0.0, green: 0.85, blue: 1.0)
    static let custom = Color(red: 1.0, green: 0.75, blue: 0.0)
    static func color(for kind: QLabMarker.Kind) -> Color { kind.isAutomatic ? automatic : custom }
}

/// Toglie il focus da un eventuale campo di testo: serve perché ⌫ / Canc, dopo un click su un marker della
/// forma d'onda, eliminino il marker e non cancellino lettere in un campo rimasto attivo.
func resignTextFocus() {
    if NSApp.keyWindow?.firstResponder is NSText { NSApp.keyWindow?.makeFirstResponder(nil) }
}

/// Contenuto della finestra «ArtNet Stage — QLab» (v4.6): A) audio, forma d'onda con zoom e marker, genere;
/// B) luci con opzioni per fixture; C) pacchetto per l'IA; scheda Testo: testo unico e Teleprompter con scorrimento
/// guidato dalle regioni (4.14). Lo Stage 3D è nella finestra principale.
struct QLabSyncView: View {
    @ObservedObject var model: QLabSyncModel
    /// Altezza della forma d'onda: cresce con la finestra (4.7), 240 pt come minimo.
    var waveformHeight: CGFloat = 240
    @EnvironmentObject var patch: PatchManager
    @EnvironmentObject var scene: SceneModel
    @Environment(\.sectionTheme) private var theme
    /// Mini-waveform flottante (4.25): compare quando la forma d'onda principale esce dall'area visibile. Le misure arrivano in
    /// un oggetto non osservabile (`QLabScrollTracker`): solo il passaggio visibile ↔ nascosta cambia lo `@State`.
    @State private var tracker = QLabScrollTracker()
    @State private var waveformOutOfView = false

    var body: some View {
        VStack(spacing: 0) {
            modeTabs.boundedFocus()        // 4.13: sempre in alto, fuori dallo scorrimento (4.23: sezione di focus a sé)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    topBar
                    // La forma d'onda (sezione A) resta in entrambe le schede; cambiano i suoi marker.
                    QLabAudioBox(model: model, waveformHeight: waveformHeight)
                        .boundedFocus()
                    // 4.19: le due sezioni sono sempre montate (keep-alive): passare da Luci a Testo cambia solo opacità,
                    // hit-test e ordine, quindi non c'è nulla da ricostruire né da caricare.
                    ZStack(alignment: .topLeading) {
                        lightsSection
                            .boundedFocus()                  // 4.23: luci coinvolte / pacchetto = sezione di focus a sé
                            .keepAliveSection(model.waveformMode == .luci)
                        QLabTeleprompterBox(model: model)
                            .boundedFocus()                  // 4.23: regioni, testo e teleprompter = sezione di focus a sé
                            .keepAliveSection(model.waveformMode == .testo)
                        QLabMidiBox(model: model)
                            .boundedFocus()                  // 4.33: configurazione Kemper / CQ-20B e script MIDI = sezione di focus a sé
                            .keepAliveSection(model.waveformMode == .midi)
                        QLabFogBox(model: model)
                            .boundedFocus()                  // 4.40: macchina del fumo
                            .keepAliveSection(model.waveformMode == .fumo)
                    }
                    if let message = model.statusMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(name: qlabScrollSpaceName)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: QLabViewportHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(QLabWaveformFrameKey.self) { frame in
                tracker.waveformFrame = frame
                refreshMiniWaveform()
            }
            .onPreferenceChange(QLabViewportHeightKey.self) { height in
                tracker.viewportHeight = height
                refreshMiniWaveform()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) { miniWaveformOverlay }
        .animation(.easeInOut(duration: 0.28), value: showsMiniWaveform)
    }

    // MARK: Mini-waveform flottante (4.25)

    private var showsMiniWaveform: Bool { waveformOutOfView && model.duration > 0 }

    @ViewBuilder
    private var miniWaveformOverlay: some View {
        if showsMiniWaveform {
            QLabMiniWaveform(analysis: model.analysis,
                             duration: model.duration,
                             isPlaying: model.transport == .playing,
                             canPlay: model.canPlay,
                             clock: model.clock,
                             accent: theme.accent,
                             onToggle: { model.togglePlay() },
                             onScrub: { model.scrub(to: $0) },
                             onSeek: { model.seek(to: $0) })
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Aggiorna lo stato solo quando la forma d'onda passa da visibile a nascosta o viceversa.
    private func refreshMiniWaveform() {
        let outOfView = tracker.isWaveformOutOfView
        if outOfView != waveformOutOfView { waveformOutOfView = outOfView }
    }

    // MARK: Schede Luci / Testo (4.13)

    /// Sezione «Luci»: luci coinvolte (B) e Pacchetto per l'IA (C).
    private var lightsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            fixturesBox
            packageBox
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Due pulsanti grandi e ben visibili. Cambiare scheda cambia anche i marker mostrati sulla forma d'onda
    /// (marker luci oppure marker di testo e regioni): `model.waveformMode` è l'unica fonte di verità.
    private var modeTabs: some View {
        HStack(spacing: 10) {
            ForEach(QLabWaveformMode.allCases) { mode in
                modeTabButton(mode)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func modeTabButton(_ mode: QLabWaveformMode) -> some View {
        let selected = model.waveformMode == mode
        return Button {
            // 4.19: i campi della sezione che sta per nascondersi non devono tenere il focus della tastiera.
            resignTextFocus()
            if model.waveformMode != mode { model.waveformMode = mode }
        } label: {
            Label(mode.rawValue, systemImage: mode.systemImage)
                .font(.system(.body, design: .rounded).weight(.bold))
                .foregroundColor(selected ? Color.white : Color.white.opacity(0.78))
                .frame(minWidth: 118)
                .padding(.vertical, 7)
                .padding(.horizontal, 18)
                .background(Capsule().fill(selected ? (mode == .fumo ? QLabFogPalette.tab : theme.accent) : Color.white.opacity(0.09)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.55 : 0.18), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(mode.tooltip)
    }

    /// Testo introduttivo della scheda attiva.
    private var topBarText: String {
        switch model.waveformMode {
        case .luci:
            return "Finestra QLab indipendente: la luce reale arriva da QLab 5 via Art-Net e si vede in tempo reale nello Stage 3D della finestra principale. Affianca le due finestre per seguire la simulazione."
        case .testo:
            return "Scheda Testo: regioni della struttura (Strofa, Ritornello, Assolo…) e marker di testo sulla forma d'onda; sotto, il testo unico della canzone che scorre dal basso verso l'alto guidato dalle regioni, l'anteprima e lo script del Teleprompter per QLab 5."
        case .midi:
            return "Scheda MIDI: marker dei cambi suono sulla forma d'onda, ognuno con un'azione per il Kemper Profiler Head, per il CQ-20B o per entrambi; sotto, la configurazione dei due dispositivi e lo script per QLab 5 (un MIDI Cue per messaggio, al tempo esatto del marker). Nessun BPM, MIDI Clock o Tap Tempo."
        case .fumo:
            return "Scheda Fumo: getti della macchina del fumo (relè USB) sulla forma d'onda, ognuno con durata e numero del relè; sotto, lo script per QLab 5 (una Script Cue per marker)."
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(topBarText)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: B — Fixture

    /// Gruppi di luci che condividono universo e indirizzo di partenza.
    private var sharedKeys: Set<String> {
        var counts: [String: Int] = [:]
        for f in patch.patched { counts["\(f.universe):\(f.startAddress)", default: 0] += 1 }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    private var fixturesBox: some View {
        GroupBox(label: Label("B · Luci coinvolte", systemImage: "lightbulb.led.fill")) {
            // 4.23: `LazyVStack` — ogni luce spuntata porta con sé decine di controlli (colori, strobo, gobo, prisma, pixel,
            // note): fuori dalla zona visibile le righe non vengono create. Lo stato «opzioni nascoste» di ogni riga vive in
            // `QLabLightRowState`, così sopravvive alla ricreazione della riga.
            LazyVStack(alignment: .leading, spacing: 8) {
                if patch.patched.isEmpty {
                    Text("Nessuna luce in Catena. Aggiungi le luci nella scheda Catena.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    HStack(spacing: 10) {
                        Text("\(model.selected.count) di \(patch.patched.count) luci incluse")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Button("Tutte") { model.selected = patch.patched.map { $0.id } }
                            .disabled(model.selected.count == patch.patched.count)
                        Button("Nessuna") { model.selected = [] }
                            .disabled(model.selected.isEmpty)
                    }
                    .buttonStyle(GlassButtonStyle())
                    .controlSize(.small)
                    Text("Spunta solo le luci da programmare: il pacchetto contiene esattamente un blocco e un script per ogni luce spuntata. Sotto ogni luce spuntata compaiono le opzioni adatte alla fixture (colori, strobo, gobo, prisma, pixel). Con più proiettori sullo stesso indirizzo DMX spunta una sola luce «Master».")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let shared = sharedKeys
                ForEach(patch.patched) { f in
                    QLabLightRow(model: model, fixture: f, sharedAddress: shared.contains("\(f.universe):\(f.startAddress)"))
                    Divider().opacity(0.4)
                }
            }
            .padding(6)
        }
    }

    // MARK: C — Pacchetto

    private var packageBox: some View {
        GroupBox(label: Label("C · Pacchetto per l'IA", systemImage: "doc.on.clipboard")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Durata, BPM, genere, marker (automatici e personalizzati); per ciascuna delle \(model.selected.count) luci coinvolte Parametri QLab, legenda dei valori 0–255 e tutte le scelte fatte qui sopra (colori, strobo con Hz e DMX già calcolati, gobo, prisma, pixel, note); regole e un esempio per ottenere \(model.selected.count) script AppleScript QLab 5 separati e numerati; ogni script crea da solo un Group Cue in modalità timeline («Nome Luce — Titolo Brano») e vi inserisce tutti i cue della luce. Va bene per qualsiasi assistente IA.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { model.copyPackage() } label: {
                        Label("Copia Pacchetto per IA", systemImage: "doc.on.clipboard.fill")
                            .font(.callout.weight(.semibold))
                    }
                    Button { model.savePackage() } label: {
                        Label("Salva Pacchetto .txt", systemImage: "square.and.arrow.down")
                            .font(.callout.weight(.semibold))
                    }
                    Spacer()
                }
                .disabled(model.selected.isEmpty)
                if model.selected.isEmpty {
                    Text("Includi almeno una luce nella sezione B.")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                if model.genre == nil {
                    Text("Suggerimento: scegli il genere musicale nella sezione A, così l'IA calibra movimenti, colori e strobo.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Text("Incolla il testo nell'IA, poi incolla ciascuno script ricevuto in uno Script Cue di QLab 5. L'anteprima si vede nello Stage 3D della finestra principale quando QLab invia l'Art-Net tramite la rete virtuale (scheda Rete).")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }
}

// MARK: - Sezione A: audio, forma d'onda, marker

/// Contiene lo stato della finestra di visualizzazione (zoom e inizio): ogni gesto della rotellina o del pizzico
/// aggiorna solo questa vista, non l'intera scheda.
struct QLabAudioBox: View {
    @ObservedObject var model: QLabSyncModel
    var waveformHeight: CGFloat = 240
    @Environment(\.sectionTheme) private var theme
    @Environment(\.panelActive) private var panelActive

    @State private var markerMode = false
    @State private var zoom: Double = 1            // 1 = traccia intera
    @State private var start: Double = 0           // secondi all'estremo sinistro
    @State private var filter: MarkerFilter = .all
    @State private var isAudioDropTargeted = false      // trascinamento sopra la card
    @State private var isWaveDropTargeted = false       // trascinamento sopra la waveform

    private static let audioExtensions: Set<String> = ["wav", "mp3", "aif", "aiff", "m4a", "aac", "caf"]

    enum MarkerFilter: String, CaseIterable, Identifiable {
        case all = "Tutti", automatic = "Automatici", custom = "Personalizzati"
        var id: String { rawValue }
    }

    // Zoom massimo: finestra minima di 0,4 s (≈ 3 ms per pixel su un pannello largo).
    private static let minSpan = 0.4
    private var duration: Double { model.duration }
    private var maxZoom: Double { max(duration / Self.minSpan, 1) }
    private var span: Double { duration > 0 ? duration / zoom : 1 }

    var body: some View {
        GroupBox(label: Label("A · Traccia audio, forma d'onda e marker", systemImage: "waveform")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { model.importAudio() } label: { Label("Importa traccia…", systemImage: "square.and.arrow.down") }
                    if model.audioURL != nil {
                        Button { model.clearAudio() } label: { Label("Rimuovi audio", systemImage: "xmark.circle") }
                            .help("Ferma la riproduzione, svuota analisi e waveform e toglie i marker automatici (i personalizzati restano)")
                    }
                    if model.isAnalyzing {
                        ProgressView().controlSize(.small)
                        Text("Analisi in corso…").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                metadataRow
                transport
                zoomControls

                WaveformPanel(
                    model: model,
                    clock: model.clock,
                    duration: duration,
                    zoom: zoom,
                    start: start,
                    accent: theme.accent,
                    markerMode: markerMode,
                    enabled: panelActive,
                    onSeek: { model.seek(to: $0) },
                    onScrub: { model.scrub(to: $0) },
                    onZoom: { factor, anchor in zoomBy(factor, anchor: anchor) },
                    onPan: { seconds in pan(by: seconds) }
                )
                .frame(height: waveformHeight + 12)       // 4.11: righello a 28 pt (era 16), il corpo resta alto uguale
                .reportsWaveformFrame()                   // 4.25: serve alla mini-waveform flottante
                .overlay(dropOverlay(visible: isWaveDropTargeted))
                .onDrop(of: [.fileURL], isTargeted: $isWaveDropTargeted, perform: handleDrop)

                if duration > 0 {
                    WaveformNavigator(duration: duration,
                                      markers: navigatorMarkers,
                                      regions: model.waveformMode == .testo ? model.regions : [],
                                      start: start, span: span) { s in
                        start = clampedStart(s)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(zoom > 1.001 ? 1 : 0.45)
                }

                HStack(spacing: 10) {
                    Toggle(isOn: $markerMode) {
                        Text(markerToggleTitle)
                            .font(.caption)
                    }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(helpText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if model.waveformMode == .luci, let a = model.analysis { analysisSummary(a) }
                // 4.19: elenco marker luci e struttura del testo restano entrambi montati (keep-alive).
                ZStack(alignment: .topLeading) {
                    markersList
                        .keepAliveSection(model.waveformMode == .luci)
                    QLabStructureList(model: model) { t in
                        model.seek(to: t)
                        reveal(t)
                    }
                    .keepAliveSection(model.waveformMode == .testo)
                    QLabMidiMarkerList(model: model) { t in
                        model.seek(to: t)
                        reveal(t)
                    }
                    .keepAliveSection(model.waveformMode == .midi)
                    QLabFogMarkerList(model: model) { t in
                        model.seek(to: t)
                        reveal(t)
                    }
                    .keepAliveSection(model.waveformMode == .fumo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .overlay(dropOverlay(visible: isAudioDropTargeted && !isWaveDropTargeted))
        .onDrop(of: [.fileURL], isTargeted: $isAudioDropTargeted, perform: handleDrop)
        .onChange(of: model.duration) { _ in zoom = 1; start = 0 }
        // 4.10: nessuno scorrimento automatico. La vista si muove solo per gesti dell'utente (rotella, trackpad,
        // navigatore, slider) o con il pulsante «Centra playhead»; la riproduzione non la sposta mai.
    }

    /// Feedback del trascinamento: bordo nel colore della sezione e scritta.
    @ViewBuilder
    private func dropOverlay(visible: Bool) -> some View {
        if visible {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.accent.opacity(0.18))
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.accent, lineWidth: 2.5)
                Label("Rilascia qui la traccia audio", systemImage: "waveform.badge.plus")
                    .font(.callout.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(theme.accent.opacity(0.9)))
            }
            .allowsHitTesting(false)
        }
    }

    /// Carica e analizza il file rilasciato, come «Importa traccia…».
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let id = UTType.fileURL.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(id) }) else { return false }
        let model = self.model
        let allowed = Self.audioExtensions
        provider.loadItem(forTypeIdentifier: id, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let u = item as? URL { url = u }
            DispatchQueue.main.async {
                guard let url, allowed.contains(url.pathExtension.lowercased()) else {
                    model.statusMessage = "Formato non supportato: trascina un file WAV, MP3, AIFF, M4A o AAC."
                    return
                }
                model.loadAudio(url: url)
            }
        }
        return true
    }

    /// Marker mostrati nel navigatore sotto la forma d'onda: luci, oppure (4.33) i marker MIDI della scheda MIDI.
    private var navigatorMarkers: [QLabMarker] {
        switch model.waveformMode {
        case .luci: return model.markers
        case .testo: return []
        case .midi: return model.midiMarkers.map { QLabMarker(id: $0.id, time: $0.time, label: $0.label) }
        case .fumo: return model.fogMarkers.map { QLabMarker(id: $0.id, time: $0.time, label: $0.label) }
        }
    }

    private var markerToggleTitle: String {
        switch model.waveformMode {
        case .luci: return "Click sulla forma d'onda = nuovo marker"
        case .testo: return "Click sulla forma d'onda = nuovo marker di testo"
        case .midi: return "Click sulla forma d'onda = nuovo marker MIDI"
        case .fumo: return "Click sulla forma d'onda = nuovo marker fumo"
        }
    }

    private var helpText: String {
        if model.waveformMode == .fumo {
            return markerMode
                ? "Modalità marker fumo: ogni click aggiunge un getto di fumo al punto cliccato."
                : "Click sullo sfondo: deseleziona · trascina un marker fumo per spostarlo (⌫ / Canc lo elimina), doppio click per modificarlo · il righello in alto sposta la testina."
        }
        if model.waveformMode == .midi {
            return markerMode
                ? "Modalità marker MIDI: ogni click aggiunge un marker al punto cliccato (poi scegli l'azione Kemper e / o CQ-20B nell'elenco sotto)."
                : "Click sullo sfondo: deseleziona · click su un marker MIDI lo seleziona, trascinalo per spostarlo (⌫ / Canc lo elimina), doppio click per modificarlo · il righello in alto sposta la testina · rotellina / pizzico: scorrimento e zoom."
        }
        if model.waveformMode == .testo {
            return markerMode
                ? "Modalità marker di testo: ogni click aggiunge un marker (inizio frase) al punto cliccato. Il trascinamento crea comunque una regione."
                : "Trascina sull'onda: crea una regione (poi trascina i bordi per ridimensionarla, l'etichetta per spostarla, doppio click sull'etichetta per modificarla) · click su un marker di testo lo seleziona, trascinalo per spostarlo (⌫ / Canc lo elimina) · il righello in alto sposta la testina · rotellina / pizzico: scorrimento e zoom."
        }
        return markerMode
            ? "Modalità marker: ogni click aggiunge un marker personalizzato al punto cliccato."
            : "Click o trascinamento: sposta la testina. Rotellina / due dita: scorre a destra e sinistra · ⌘ o ⌥ + rotellina, o pizzico: zoom · trascina un marker per spostarlo · click su un marker lo seleziona (⌫ / Canc lo elimina) · doppio click: rinomina e modifica il tempo."
    }

    // MARK: Metadati e genere

    private var metadataRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.waveformMode != .luci {
                // Schede Testo (4.13) e MIDI (4.33): niente impostazioni delle luci, solo il nome del file.
                fileNameText
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        fileNameText
                        Spacer(minLength: 8)
                        genrePicker
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        fileNameText
                        genrePicker
                    }
                }
                if model.genre == .custom {
                    FastBufferedTextField("Descrivi il genere (es. Swing, Metal sinfonico, Cumbia…)", text: $model.customGenre)
                        .textFieldStyle(.glass)
                }
            }
        }
    }

    private var fileNameText: some View {
        Group {
            if let url = model.audioURL {
                Text(url.lastPathComponent)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Formati: WAV, MP3, AIFF, M4A, AAC: importa o trascina il file qui. L'analisi avviene tutta in locale.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var genrePicker: some View {
        HStack(spacing: 6) {
            Text("Genere").font(.caption.bold())
            Picker("Genere musicale", selection: $model.genre) {
                Text("Non indicato").tag(QLabGenre?.none)
                ForEach(QLabGenre.allCases) { g in
                    Text(g.rawValue).tag(QLabGenre?.some(g))
                }
            }
            .labelsHidden()
            .frame(width: 230)
            .help("Il genere entra nel pacchetto per l'IA: guida velocità dei movimenti, cambi colore, stacchi e strobo")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var transport: some View {
        HStack(spacing: 8) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.transport == .playing ? "pause.fill" : "play.fill")
            }
            .disabled(!model.canPlay)
            .help(model.transport == .playing ? "Pausa" : "Play: riproduce la base musicale")
            Button { model.stop() } label: { Image(systemName: "stop.fill") }
                .disabled(model.transport == .stopped)
                .help("Stop: testina a 00:00.00")
            Button {
                switch model.waveformMode {
                case .luci: model.addMarker(at: model.clock.time)
                case .testo: model.addTextMarker(at: model.clock.time)
                case .midi: model.addMidiMarker(at: model.clock.time)
                case .fumo: model.addFogMarker(at: model.clock.time)
                }
            } label: {
                Label(addMarkerTitle, systemImage: "mappin.and.ellipse")
            }
            .disabled(!model.canPlay)
            .help(addMarkerHelp)
            if model.waveformMode == .testo {
                Button {
                    model.addRegionAtPlayhead()
                } label: {
                    Label("Nuova regione qui", systemImage: "plus.rectangle.on.rectangle")
                }
                .disabled(!model.canPlay)
                .help("Crea una regione dalla testina: 4 secondi, o fino alla regione successiva / alla fine del brano. Poi scrivi subito l'etichetta.")
            }
            Spacer()
            ClockLabel(clock: model.clock, duration: model.duration)
        }
        .controlSize(.regular)
    }

    private var addMarkerTitle: String {
        switch model.waveformMode {
        case .luci: return "Marker qui"
        case .testo: return "Marker testo qui"
        case .midi: return "Marker MIDI qui"
        case .fumo: return "Nuovo marker fumo qui"
        }
    }

    private var addMarkerHelp: String {
        switch model.waveformMode {
        case .luci: return "Aggiunge un marker personalizzato alla posizione della testina (anche durante l'ascolto)"
        case .testo: return "Aggiunge un marker di testo (inizio frase) alla posizione della testina, anche durante l'ascolto"
        case .midi: return "Aggiunge un marker MIDI (cambio suono) alla posizione della testina, anche durante l'ascolto"
        case .fumo: return "Aggiunge un getto di fumo alla posizione della testina, anche durante l'ascolto"
        }
    }

    // MARK: Zoom e scorrimento

    private var zoomSlider: Binding<Double> {
        Binding(
            get: { maxZoom > 1 ? log(zoom) / log(maxZoom) : 0 },
            set: { v in
                let target = pow(maxZoom, min(max(v, 0), 1))
                zoomBy(target / zoom, anchor: 0.5)
            }
        )
    }

    private var zoomControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                zoomOutButton
                zoomSliderView.frame(minWidth: 140, maxWidth: 320)
                zoomInButton
                zoomLabelText
                resetZoomButton
                followToggle
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    zoomOutButton
                    zoomSliderView
                    zoomInButton
                }
                HStack(spacing: 8) {
                    zoomLabelText
                    Spacer(minLength: 0)
                    resetZoomButton
                    followToggle
                }
            }
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
    }

    private var zoomOutButton: some View {
        Button { zoomBy(1 / 1.6, anchor: 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
            .disabled(zoom <= 1.001)
            .help("Zoom indietro")
    }

    private var zoomInButton: some View {
        Button { zoomBy(1.6, anchor: 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
            .disabled(zoom >= maxZoom - 0.001)
            .help("Zoom avanti")
    }

    private var zoomSliderView: some View {
        Slider(value: zoomSlider, in: 0...1)
            .disabled(duration <= 0)
    }

    private var zoomLabelText: some View {
        Text(zoomLabel)
            .font(.system(.caption, design: .monospaced))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var resetZoomButton: some View {
        Button("1×") { zoom = 1; start = 0 }
            .disabled(zoom <= 1.001)
            .help("Vista intera della traccia")
    }

    /// Riporta la vista sulla testina, una volta, solo su richiesta (4.10).
    private var followToggle: some View {
        Button {
            guard zoom > 1.001 else { return }
            start = clampedStart(model.clock.time - span / 2)
        } label: {
            Label("Centra playhead", systemImage: "scope")
                .font(.caption)
                .lineLimit(1)
        }
        .disabled(zoom <= 1.001 || duration <= 0)
        .fixedSize(horizontal: true, vertical: false)
        .help("Porta una volta la vista sulla testina; non segue la riproduzione")
    }

    private var zoomLabel: String {
        guard duration > 0 else { return "—" }
        return String(format: "×%.1f · %@ visibili", zoom, span >= 10 ? String(format: "%.0f s", span) : String(format: "%.2f s", span))
    }

    private func clampedStart(_ s: Double) -> Double { min(max(s, 0), max(duration - span, 0)) }

    /// `anchor` = posizione orizzontale (0…1) che resta ferma durante lo zoom.
    private func zoomBy(_ factor: Double, anchor: Double) {
        guard duration > 0, factor.isFinite, factor > 0 else { return }
        let oldSpan = span
        let anchorTime = start + anchor * oldSpan
        zoom = min(max(zoom * factor, 1), maxZoom)
        start = clampedStart(anchorTime - anchor * span)
    }

    private func pan(by seconds: Double) {
        guard zoom > 1.001, seconds.isFinite else { return }
        start = clampedStart(start + seconds)
    }

    /// Porta in vista un istante (senza cambiare lo zoom).
    private func reveal(_ t: Double) {
        guard zoom > 1.001 else { return }
        if t < start || t > start + span { start = clampedStart(t - span / 2) }
    }

    private func revealSelected() {
        if let id = model.selectedMarkerID, let m = model.markers.first(where: { $0.id == id }) { reveal(m.time) }
    }

    // MARK: Riepilogo analisi e marker

    private func analysisSummary(_ a: AudioAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 8) {
                stat("Durata", QLabTime.format(a.duration))
                stat("BPM stimato", a.bpm.map { String(format: "%.1f", $0) } ?? "—")
                stat("Beat", "\(a.beats.count)")
                stat("Marker auto", "\(model.markers.filter { $0.kind.isAutomatic }.count)")
                stat("Personalizzati", "\(model.markers.filter { !$0.kind.isAutomatic }.count)")
            }
            Button { model.restoreAutomaticMarkers() } label: { Label("Rileva di nuovo", systemImage: "arrow.counterclockwise") }
                .buttonStyle(GlassButtonStyle())
                .controlSize(.small)
                .help("Ricrea i marker automatici (sezioni e picchi) dall'analisi: elimina quelli automatici attuali, anche modificati. I personalizzati restano.")
        }
        .font(.callout)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.system(.callout, design: .monospaced).weight(.semibold))
        }
    }

    private var filteredMarkers: [QLabMarker] {
        switch filter {
        case .all: return model.markers
        case .automatic: return model.markers.filter { $0.kind.isAutomatic }
        case .custom: return model.markers.filter { !$0.kind.isAutomatic }
        }
    }

    private var markersList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    markersTitle
                    Spacer(minLength: 8)
                    filterPicker.frame(width: 280)
                }
                VStack(alignment: .leading, spacing: 6) {
                    markersTitle
                    filterPicker
                }
            }
            let rows = filteredMarkers
            if rows.isEmpty {
                Text("Nessun marker. Aggiungine durante l'ascolto, con «Marker qui», o cliccando sulla forma d'onda in modalità marker.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(rows) { m in
                            QLabMarkerRow(model: model, marker: m) { t in
                                model.seek(to: t)
                                reveal(t)
                            }
                        }
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 300)
                .boundedFocus()                              // 4.23: elenco marker = sezione di focus a sé
            }
        }
    }

    private var markersTitle: some View {
        HStack(spacing: 10) {
            Text("Marker (\(model.markers.count))").font(.caption.bold())
            legendDot(QLabPalette.automatic, "automatici")
            legendDot(QLabPalette.custom, "personalizzati")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var filterPicker: some View {
        Picker("", selection: $filter) {
            ForEach(MarkerFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption2).foregroundColor(.secondary)
        }
    }
}

// MARK: - Orologio

struct ClockLabel: View {
    @ObservedObject var clock: QLabClock
    let duration: Double

    var body: some View {
        Text("\(QLabTime.format(clock.time)) / \(QLabTime.format(duration))")
            .font(.system(.callout, design: .monospaced).weight(.semibold))
            .monospacedDigit()
    }
}

// MARK: - Riga marker

/// Riga di un marker (automatico o personalizzato): selezione, vai a, tempo e etichetta modificabili, cestino.
struct QLabMarkerRow: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabMarker
    var onSeek: (Double) -> Void

    private var color: Color { QLabPalette.color(for: marker.kind) }
    private var selected: Bool { model.selectedMarkerID == marker.id }

    var body: some View {
        HStack(spacing: 6) {
            Button { model.selectedMarkerID = marker.id; onSeek(marker.time) } label: {
                Image(systemName: "arrow.right.to.line")
            }
            .buttonStyle(.plain)
            .help("Vai al marker (lo seleziona)")
            Circle().fill(color).frame(width: 9, height: 9)
                .help(marker.kind.title)
            FastBufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(marker.time) },
                set: { if let t = QLabTime.parse($0) { model.setMarkerTime(marker.id, t) } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 92)
            FastBufferedTextField("Etichetta (es. Assolo, Ritornello 1)", text: Binding(
                get: { marker.label },
                set: { model.setMarkerLabel(marker.id, $0) }
            ))
            .textFieldStyle(.glass)
            Text("\(QLabTime.seconds(marker.time)) s")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 66, alignment: .trailing)
            Button { model.removeMarker(marker.id) } label: {
                Image(systemName: "trash").foregroundColor(Color.red.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Elimina marker")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? color.opacity(0.18) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? color.opacity(0.8) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.selectedMarkerID = marker.id }
    }
}

// MARK: - Card di una fixture

/// 4.23: memoria (solo in sessione, solo thread principale) delle righe luci della sezione B con le opzioni nascoste.
/// Non è `@Published` di proposito: cambiarla non deve rivalutare nessuna vista.
enum QLabLightRowState {
    private static var collapsed = Set<UUID>()

    static func isCollapsed(_ id: UUID) -> Bool { collapsed.contains(id) }

    static func setCollapsed(_ id: UUID, _ value: Bool) {
        if value { collapsed.insert(id) } else { collapsed.remove(id) }
    }
}

/// Riga di una luce nella sezione B: spunta, nome e DMX; quando è spuntata si espande il pannello di opzioni
/// (colori, strobo, gobo, prisma, pixel, note) in base alla tipologia della fixture.
struct QLabLightRow: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture
    let sharedAddress: Bool
    /// 4.23: con `LazyVStack` la riga può essere ricreata uscendo e rientrando nella zona visibile: il valore iniziale si
    /// rilegge da `QLabLightRowState`, quindi «Nascondi le opzioni» non si perde scorrendo.
    @State private var collapsed: Bool

    init(model: QLabSyncModel, fixture: PatchedFixture, sharedAddress: Bool) {
        self._model = ObservedObject(wrappedValue: model)
        self.fixture = fixture
        self.sharedAddress = sharedAddress
        self._collapsed = State(initialValue: QLabLightRowState.isCollapsed(fixture.id))
    }

    private var included: Bool { model.isSelected(fixture.id) }

    private var header: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { model.isSelected(fixture.id) },
                set: { model.setSelected(fixture.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .help("Includi questa luce nel pacchetto (uno script per ogni luce spuntata)")
            VStack(alignment: .leading, spacing: 1) {
                Text(fixture.label).font(.callout.weight(.semibold)).lineLimit(1)
                Text("\(fixture.profile.type.rawValue) · Uni \(fixture.universe) · DMX \(fixture.startAddress)–\(fixture.endAddress)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            if sharedAddress {
                Image(systemName: "link")
                    .foregroundColor(.orange)
                    .help("Più luci usano lo stesso universo e indirizzo: includi una sola luce come Master.")
            }
            Spacer(minLength: 4)
            if included {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        collapsed.toggle()
                        QLabLightRowState.setCollapsed(fixture.id, collapsed)
                    }
                } label: {
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                }
                .buttonStyle(.plain)
                .help(collapsed ? "Mostra le opzioni" : "Nascondi le opzioni")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if included && !collapsed {
                QLabLightOptionsView(model: model, fixture: fixture)
                    .padding(.leading, 26)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Forma d'onda con zoom, scorrimento e marker

/// Forma d'onda interattiva. Lo zoom e l'inizio della finestra arrivano dal contenitore; la rotellina, lo scorrimento
/// a due dita e il pizzico sono intercettati da `WaveformEventCatcher` (solo mentre il puntatore è sull'onda), così
/// non fanno scorrere la pagina. Il trascinamento dei marker è un gesto proprio del marker: non sposta la vista.
struct WaveformPanel: View {
    @ObservedObject var model: QLabSyncModel
    @ObservedObject var clock: QLabClock
    let duration: Double
    let zoom: Double
    let start: Double
    let accent: Color
    let markerMode: Bool
    let enabled: Bool
    var onSeek: (Double) -> Void
    /// Trascinamento della testina: solo spostamento visivo; l'audio salta al rilascio (`onSeek`).
    var onScrub: (Double) -> Void
    var onZoom: (_ factor: Double, _ anchor: Double) -> Void
    var onPan: (_ seconds: Double) -> Void

    private struct DragState { var id: UUID; var origin: Double; var time: Double }
    @State private var drag: DragState?
    @State private var renamingID: UUID?

    private var span: Double { duration > 0 ? duration / zoom : 1 }

    /// Inizi delle sezioni luci per le bande di sfondo; vuoto nella scheda Testo (4.12).
    private var sectionStartTimes: [Double] {
        guard model.waveformMode == .luci else { return [] }
        return model.markers.filter { $0.kind == .section }.map { $0.time }.sorted()
    }

    /// Altezza del righello dei secondi (4.11): 28 pt, per averlo sempre a portata di click.
    static let rulerHeight: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let rulerH = Self.rulerHeight
            let bodyH = max(h - rulerH, 1)
            // 4.12: nella scheda Testo le bande dei cambi di sezione luci non si disegnano (la struttura è delle regioni).
            let sectionStarts = sectionStartTimes
            ZStack(alignment: .topLeading) {
                // 4.11: due viste distinte impilate, ciascuna con il proprio `contentShape` e i propri gesti.
                // Righello = unico punto di seek. Corpo = zoom / scorrimento (eventi NSEvent) e marker, mai seek.
                VStack(spacing: 0) {
                    TimeRulerView(duration: duration, start: start, span: span, accent: accent,
                                  onScrub: onScrub, onSeek: onSeek)
                        .frame(width: w, height: rulerH)
                    WaveformBodyView(model: model, duration: duration, start: start, span: span, accent: accent,
                                     markerMode: markerMode, mode: model.waveformMode, sectionStarts: sectionStarts)
                        .frame(width: w, height: bodyH)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35)))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))

                // Testina su tutta l'altezza (righello + corpo), senza hit-test.
                PlayheadView(clock: clock, duration: duration, start: start, span: span, width: w, height: h, accent: accent)

                // Marker: solo sul corpo, sotto il righello, così il righello resta sempre cliccabile.
                if model.waveformMode == .testo {
                    // 4.12: regioni e marker di testo al posto dei marker luci (che in questa modalità sono nascosti).
                    if duration > 0 {
                        WaveformStructureLayer(model: model, duration: duration, start: start, span: span, width: w, height: bodyH)
                            .frame(width: w, height: bodyH, alignment: .topLeading)
                            .offset(y: rulerH)
                    }
                } else if model.waveformMode == .fumo {
                    if duration > 0 {
                        WaveformFogLayer(model: model, duration: duration, start: start, span: span, width: w, height: bodyH)
                            .frame(width: w, height: bodyH, alignment: .topLeading)
                            .offset(y: rulerH)
                    }
                } else if model.waveformMode == .midi {
                    // 4.33: solo i marker MIDI (cambi suono Kemper / CQ-20B).
                    if duration > 0 {
                        WaveformMidiLayer(model: model, duration: duration, start: start, span: span, width: w, height: bodyH)
                            .frame(width: w, height: bodyH, alignment: .topLeading)
                            .offset(y: rulerH)
                    }
                } else if model.analysis != nil {
                    ZStack(alignment: .topLeading) { markerLayer(width: w, height: bodyH) }
                        .frame(width: w, height: bodyH, alignment: .topLeading)
                        .offset(y: rulerH)
                }
            }
            .coordinateSpace(name: "wave")
            .background(
                WaveformEventCatcher(
                    enabled: enabled && duration > 0,
                    onScroll: { dx, dy, precise, flags, fraction, width in
                        if !flags.intersection([.command, .option, .control]).isEmpty {
                            // ⌘ / ⌥ + rotella: zoom attorno al puntatore (solo vista, mai l'audio).
                            onZoom(exp(Double(dy) * (precise ? 0.012 : 0.10)), Double(fraction))
                        } else {
                            // Scorrimento orizzontale (anche con la rotella verticale del mouse).
                            let d = abs(dx) > abs(dy) ? dx : dy
                            onPan(-Double(d) * (precise ? 1 : 14) * span / Double(max(width, 1)))
                        }
                    },
                    onMagnify: { magnification, fraction in onZoom(1 + Double(magnification), Double(fraction)) }
                )
            )
        }
    }

    // MARK: Marker

    @ViewBuilder
    private func markerLayer(width w: CGFloat, height h: CGFloat) -> some View {
        let visible = model.markers.enumerated().filter { _, m in
            if drag?.id == m.id { return true }
            let x = CGFloat((m.time - start) / span) * w
            return x > -80 && x < w + 80
        }
        ForEach(visible, id: \.element.id) { item in
            markerHandle(item.element, lane: item.offset % 3, width: w, height: h)
        }
        if let d = drag {
            // Tempo in tempo reale durante il trascinamento.
            Text("\(QLabTime.format(d.time))  ·  \(QLabTime.seconds(d.time)) s")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.black)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.95)))
                .fixedSize()
                .offset(x: min(max(CGFloat((d.time - start) / span) * w, 70), w - 70) - 55, y: h - 28)
                .allowsHitTesting(false)
        }
    }

    private func markerHandle(_ m: QLabMarker, lane: Int, width w: CGFloat, height h: CGFloat) -> some View {
        let isSelected = model.selectedMarkerID == m.id
        let t = (drag?.id == m.id) ? (drag?.time ?? m.time) : m.time
        let x = CGFloat((t - start) / span) * w
        let color = QLabPalette.color(for: m.kind)
        return ZStack {
            Rectangle()
                .fill(color.opacity(isSelected ? 1 : 0.85))
                .frame(width: isSelected ? 3 : 1.5, height: h)
                .shadow(color: color.opacity(isSelected ? 0.9 : 0), radius: 4)
        }
        .frame(width: 14, height: h)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            Text(m.label.isEmpty ? "—" : m.label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.black)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(Capsule().fill(color.opacity(isSelected ? 1 : 0.85)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0), lineWidth: 1))
                .offset(x: 9, y: 6 + CGFloat(lane) * 15)
        }
        .offset(x: x - 7, y: 0)
        .onTapGesture(count: 2) {
            resignTextFocus()
            model.selectedMarkerID = m.id
            renamingID = m.id
        }
        .onTapGesture {
            resignTextFocus()
            model.selectedMarkerID = m.id
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
                .onChanged { v in
                    if drag?.id != m.id {
                        resignTextFocus()
                        drag = DragState(id: m.id, origin: m.time, time: m.time)
                        model.selectedMarkerID = m.id
                    }
                    guard let origin = drag?.origin else { return }
                    let dt = Double(v.translation.width / w) * span
                    drag?.time = min(max(origin + dt, 0), duration)
                }
                .onEnded { _ in
                    if let d = drag, d.id == m.id { model.setMarkerTime(m.id, d.time) }
                    drag = nil
                }
        )
        .popover(isPresented: Binding(
            get: { renamingID == m.id },
            set: { if !$0 { renamingID = nil } }
        ), arrowEdge: .bottom) {
            markerEditor(m)
        }
        .help("\(m.kind.title): trascina per spostare, doppio click per modificare, ⌫ per eliminare")
    }

    private func markerEditor(_ m: QLabMarker) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(QLabPalette.color(for: m.kind)).frame(width: 9, height: 9)
                Text(m.kind.title).font(.caption.bold())
            }
            FastBufferedTextField("Etichetta", text: Binding(
                get: { m.label },
                set: { model.setMarkerLabel(m.id, $0) }
            ))
            .textFieldStyle(.roundedBorder)
            FastBufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(model.markers.first(where: { $0.id == m.id })?.time ?? m.time) },
                set: { if let t = QLabTime.parse($0) { model.setMarkerTime(m.id, t) } }
            ), debounce: nil)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
            HStack {
                Button("Elimina", role: .destructive) { renamingID = nil; model.removeMarker(m.id) }
                Spacer()
                Button("Fine") { renamingID = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}

/// Navigatore: la traccia intera in miniatura con il rettangolo della parte visibile, trascinabile.
struct WaveformNavigator: View {
    let duration: Double
    let markers: [QLabMarker]
    /// Regioni della struttura (4.12): bande colorate nella miniatura, in modalità la scheda Testo.
    var regions: [QLabRegion] = []
    let start: Double
    let span: Double
    var onMove: (Double) -> Void

    @State private var grab: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let d = max(duration, 0.001)
            let vw = min(max(CGFloat(span / d) * w, 8), w)
            let x0 = min(max(CGFloat(start / d) * w, 0), w - vw)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                ForEach(regions) { r in
                    Rectangle()
                        .fill(QLabRegionPalette.color(for: r).opacity(0.55))
                        .frame(width: max(CGFloat((r.end - r.start) / d) * w, 1), height: 10)
                        .offset(x: CGFloat(r.start / d) * w)
                }
                ForEach(markers) { m in
                    Rectangle()
                        .fill(QLabPalette.color(for: m.kind).opacity(0.85))
                        .frame(width: 1, height: 8)
                        .offset(x: CGFloat(m.time / d) * w)
                }
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                    .frame(width: vw)
                    .offset(x: x0)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        if grab == nil {
                            let inside = v.startLocation.x >= x0 && v.startLocation.x <= x0 + vw
                            grab = inside ? v.startLocation.x - x0 : vw / 2
                        }
                        onMove(Double((v.location.x - (grab ?? 0)) / w) * d)
                    }
                    .onEnded { _ in grab = nil }
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .clipped()
        .help("Parte visibile della traccia: trascina per scorrere")
    }
}

// MARK: - Rotellina e pizzico sull'onda

/// Intercetta rotellina / trackpad e pizzico solo quando il puntatore è sopra l'onda. Il view è trasparente al mouse
/// (`hitTest` nil): click e trascinamenti arrivano ai gesti SwiftUI.
struct WaveformEventCatcher: NSViewRepresentable {
    var enabled: Bool
    var onScroll: (_ dx: CGFloat, _ dy: CGFloat, _ precise: Bool, _ flags: NSEvent.ModifierFlags,
                   _ xFraction: CGFloat, _ width: CGFloat) -> Void
    var onMagnify: (_ magnification: CGFloat, _ xFraction: CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.owner = self
        return v
    }

    func updateNSView(_ nsView: CatcherView, context: Context) { nsView.owner = self }

    /// La vista esce dalla gerarchia: il monitor viene sempre rimosso (4.11).
    static func dismantleNSView(_ nsView: CatcherView, coordinator: Void) { nsView.removeMonitor() }

    final class CatcherView: NSView {
        var owner: WaveformEventCatcher?
        private var monitor: Any?
        /// Invalida le registrazioni differite se la vista cambia finestra prima che partano.
        private var attachToken = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                attachToken += 1
                removeMonitor()
            }
        }

        // 4.11: il monitor NSEvent NON si registra mai in `init` né durante l'inserimento nella finestra: solo dopo che
        // la vista è montata in una finestra reale, al giro successivo del run loop (equivalente di `.onAppear`).
        // Si rimuove quando la vista lascia la finestra (`viewWillMove(toWindow: nil)`), allo smontaggio e in `deinit`.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            attachToken += 1
            let token = attachToken
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.attachToken, self.window != nil else { return }
                self.installMonitor()
            }
        }

        private func installMonitor() {
            guard monitor == nil, NSApp != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func removeMonitor() {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
        }

        deinit { removeMonitor() }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let owner, owner.enabled, let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  bounds.width > 1 else { return event }
            let p = convert(event.locationInWindow, from: nil)
            guard bounds.contains(p) else { return event }
            let fraction = min(max(p.x / bounds.width, 0), 1)
            switch event.type {
            case .scrollWheel:
                owner.onScroll(event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas,
                               event.modifierFlags, fraction, bounds.width)
                return nil
            case .magnify:
                owner.onMagnify(event.magnification, fraction)
                return nil
            default:
                return event
            }
        }
    }
}

// MARK: - Disegno

/// Passo del righello e della griglia, condiviso da `TimeRulerView` (tacche) e `WaveformCanvas` (linee verticali).
enum WaveformGrid {
    static let steps: [Double] = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
    static func step(span: Double, width: CGFloat) -> Double {
        guard span > 0 else { return 1800 }
        return steps.first { CGFloat($0 / span) * width >= 90 } ?? 1800
    }
}

/// Disegna sezioni, griglia, beat e inviluppo del CORPO della forma d'onda (il righello è `TimeRulerView`, 4.11).
/// I marker sono viste a parte (cliccabili e trascinabili). Non osserva l'orologio: non si ridisegna in riproduzione.
struct WaveformCanvas: View {
    let analysis: AudioAnalysis?
    let duration: Double
    let sectionStarts: [Double]
    let start: Double
    let span: Double
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0, duration.isFinite, span > 0, span.isFinite, start.isFinite,
                  size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return }
            let w = size.width, h = size.height
            let bodyH = h
            let mid = bodyH / 2
            func xOf(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * w }

            // Bande delle sezioni (derivate dai marker di sezione, quindi seguono le modifiche dell'utente).
            for (i, s0) in sectionStarts.enumerated() where i % 2 == 0 {
                let s1 = i + 1 < sectionStarts.count ? sectionStarts[i + 1] : duration
                let x0 = max(xOf(s0), 0), x1 = min(xOf(s1), w)
                if x1 > x0 {
                    ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: bodyH)), with: .color(accent.opacity(0.07)))
                }
            }

            // Linee verticali della griglia, allineate alle tacche del righello.
            let step = WaveformGrid.step(span: span, width: w)
            var k = Int(ceil(start / step))
            var grid = Path()
            while Double(k) * step <= start + span {
                let x = xOf(Double(k) * step)
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: h))
                k += 1
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.05)), lineWidth: 0.5)

            guard let a = analysis, a.hop > 0, !a.envelope.isEmpty else { return }

            // Beat (solo se abbastanza distanziati).
            if let bpm = a.bpm, a.beats.count > 1, CGFloat(60 / bpm / span) * w >= 4 {
                var p = Path()
                for b in a.beats where b >= start - 1 && b <= start + span + 1 {
                    let x = xOf(b)
                    p.move(to: CGPoint(x: x, y: h - 6))
                    p.addLine(to: CGPoint(x: x, y: h))
                }
                ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
            }

            // Forma d'onda.
            let env = a.envelope
            let amp = bodyH / 2 - 6
            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [accent, accent.opacity(0.55)]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h))
            let samplesPerPixel = span / a.hop / Double(w)
            if samplesPerPixel >= 1 {
                // Massimo dell'inviluppo per colonna di pixel.
                var path = Path()
                let columns = max(Int(w), 1)
                for c in 0..<columns {
                    let t0 = start + Double(c) / Double(w) * span
                    let t1 = start + Double(c + 1) / Double(w) * span
                    let lo = max(Int(t0 / a.hop), 0)
                    if lo >= env.count { break }
                    let hi = min(max(Int(t1 / a.hop), lo + 1), env.count)
                    var m: Float = 0
                    var i = lo
                    while i < hi { m = max(m, env[i]); i += 1 }
                    let half = CGFloat(m) * amp
                    path.move(to: CGPoint(x: CGFloat(c) + 0.5, y: mid - half))
                    path.addLine(to: CGPoint(x: CGFloat(c) + 0.5, y: mid + half))
                }
                ctx.stroke(path, with: gradient, lineWidth: 1)
            } else {
                // Zoom spinto: poche misure per pixel, profilo continuo che le collega.
                let i0 = max(Int(floor(start / a.hop)) - 1, 0)
                let i1 = min(Int(ceil((start + span) / a.hop)) + 1, env.count - 1)
                if i1 > i0 {
                    var path = Path()
                    path.move(to: CGPoint(x: xOf(Double(i0) * a.hop), y: mid - CGFloat(env[i0]) * amp))
                    for i in (i0 + 1)...i1 {
                        path.addLine(to: CGPoint(x: xOf(Double(i) * a.hop), y: mid - CGFloat(env[i]) * amp))
                    }
                    for i in stride(from: i1, through: i0, by: -1) {
                        path.addLine(to: CGPoint(x: xOf(Double(i) * a.hop), y: mid + CGFloat(env[i]) * amp))
                    }
                    path.closeSubpath()
                    ctx.fill(path, with: gradient)
                }
            }
        }
    }
}

struct PlayheadView: View {
    @ObservedObject var clock: QLabClock
    let duration: Double
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat
    let accent: Color

    var body: some View {
        let x = duration > 0 && span > 0 ? CGFloat((clock.time - start) / span) * width : -20
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.white)
                .frame(width: 2, height: height)
                .shadow(color: accent.opacity(0.9), radius: 4)
                .offset(x: x - 1)
            // Cappuccio a freccia nel righello (4.11): indica con chiarezza dove si afferra la testina.
            PlayheadCap()
                .fill(Color.white)
                .frame(width: 14, height: 10)
                .shadow(color: accent.opacity(0.9), radius: 3)
                .offset(x: x - 7, y: 1)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .opacity(x >= -7 && x <= width + 7 ? 1 : 0)
        .allowsHitTesting(false)
    }
}

/// Triangolo rivolto verso il basso.
struct PlayheadCap: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Righello dei secondi e corpo della forma d'onda (4.11)

/// Righello superiore dei secondi: l'UNICA vista della waveform che sposta la testina / l'audio. Click o trascinamento:
/// durante il gesto si muove solo la testina visiva (`onScrub`); l'audio salta una volta, al rilascio (`onSeek`).
struct TimeRulerView: View {
    let duration: Double
    let start: Double
    let span: Double
    let accent: Color
    var onScrub: (Double) -> Void
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            Canvas { ctx, size in
                let h = size.height
                // Sfondo contrastato e filo inferiore.
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.09)))
                ctx.fill(Path(CGRect(x: 0, y: h - 1, width: size.width, height: 1)), with: .color(accent.opacity(0.55)))
                guard duration > 0, duration.isFinite, span > 0, span.isFinite, start.isFinite,
                      size.width.isFinite, size.width >= 1 else { return }
                func xOf(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * size.width }
                let step = WaveformGrid.step(span: span, width: size.width)
                let minor = step / 5
                // Tacche minori (solo se abbastanza distanziate).
                if CGFloat(minor / span) * size.width >= 7 {
                    var m = Path()
                    var j = Int(ceil(start / minor))
                    while Double(j) * minor <= start + span {
                        let x = xOf(Double(j) * minor)
                        m.move(to: CGPoint(x: x, y: h - 6)); m.addLine(to: CGPoint(x: x, y: h - 1))
                        j += 1
                    }
                    ctx.stroke(m, with: .color(.white.opacity(0.28)), lineWidth: 0.75)
                }
                // Tacche maggiori con etichetta.
                var ticks = Path()
                var k = Int(ceil(start / step))
                while Double(k) * step <= start + span {
                    let t = Double(k) * step
                    let x = xOf(t)
                    ticks.move(to: CGPoint(x: x, y: h - 13)); ticks.addLine(to: CGPoint(x: x, y: h - 1))
                    let label = step < 1 ? QLabTime.format(t) : String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
                    ctx.draw(Text(label).font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(Color.white.opacity(0.85)),
                             at: CGPoint(x: x + 4, y: 9), anchor: .leading)
                    k += 1
                }
                ctx.stroke(ticks, with: .color(.white.opacity(0.6)), lineWidth: 1)
            }
            .contentShape(Rectangle())                       // area di click: tutto il righello, 28 pt
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        resignTextFocus()
                        onScrub(time(atX: v.location.x, width: w))
                    }
                    .onEnded { v in
                        guard duration > 0 else { return }
                        onSeek(time(atX: v.location.x, width: w))
                    }
            )
            .onHover { inside in
                if inside, duration > 0 { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
            }
            .help("Righello dei secondi: click o trascina per spostare la riproduzione")
        }
    }

    private func time(atX x: CGFloat, width: CGFloat) -> Double {
        min(max(start + Double(x / width) * span, 0), duration)
    }
}

/// Corpo della forma d'onda (4.11): disegno, griglia e riquadro vuoto. Nessun gesto di seek, di trascinamento della
/// testina o di scrubbing: zoom e scorrimento arrivano solo dagli eventi NSEvent (rotella, trackpad, pizzico) gestiti
/// da `WaveformPanel` e agiscono su zoom / inizio vista, mai sul player. In «Luci» l'unico gesto è un tap per i marker;
/// nella scheda Testo (4.12) il trascinamento crea una regione e il tap aggiunge un marker di testo o seleziona.
struct WaveformBodyView: View {
    @ObservedObject var model: QLabSyncModel
    let duration: Double
    let start: Double
    let span: Double
    let accent: Color
    let markerMode: Bool
    var mode: QLabWaveformMode = .luci
    let sectionStarts: [Double]

    /// Trascinamento in corso per creare una regione. Vive in un oggetto a parte, osservato solo dall'anteprima
    /// tratteggiata: durante il gesto non si ricalcola il corpo della waveform (il modello cambia al rilascio).
    @State private var draftHolder = RegionDraftHolder()

    private func time(atX x: CGFloat, width w: CGFloat) -> Double {
        min(max(start + Double(x / w) * span, 0), duration)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack {
                // Rasterizzata su Metal: il Canvas non osserva l'orologio, cambia solo con traccia, zoom, scorrimento.
                WaveformCanvas(analysis: model.analysis, duration: duration, sectionStarts: sectionStarts,
                               start: start, span: span, accent: accent)
                    .drawingGroup(opaque: false)
                if model.analysis == nil {
                    WaveformEmptyState(isAnalyzing: model.isAnalyzing, accent: accent)
                }
            }
            .overlay(alignment: .topLeading) {
                RegionDraftOverlay(model: model, holder: draftHolder, start: start, span: span, width: w, height: geo.size.height)
            }
            .contentShape(Rectangle())
            // 4.39: UN SOLO gesto per tutte le schede. Prima erano tre `.gesture(..., including: .none)` impilati: con `.none`
            // il modificatore più esterno spegneva anche i gesti interni (compreso il trascinamento della scheda Testo).
            .gesture(unifiedGesture(width: w))
        }
    }

    /// Click (< 5 pt) o trascinamento (solo scheda Testo: crea la regione con anteprima tratteggiata).
    private func unifiedGesture(width w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard mode == .testo, duration > 0, abs(v.translation.width) >= 5 else { return }
                draftHolder.anchor = time(atX: v.startLocation.x, width: w)
                draftHolder.current = time(atX: v.location.x, width: w)
            }
            .onEnded { v in
                draftHolder.anchor = nil
                guard duration > 0 else { return }
                resignTextFocus()
                let t = time(atX: v.location.x, width: w)
                let isTap = abs(v.translation.width) < 5
                switch mode {
                case .luci:
                    guard isTap else { return }
                    if markerMode { model.addMarker(at: t) } else { model.selectedMarkerID = nil }
                case .midi:
                    guard isTap else { return }
                    if markerMode { model.addMidiMarker(at: t) } else { model.selectMidiMarker(nil) }
                case .fumo:
                    guard isTap else { return }
                    if markerMode { model.addFogMarker(at: t) } else { model.selectFogMarker(nil) }
                case .testo:
                    if isTap {
                        if markerMode {
                            model.addTextMarker(at: t)
                        } else {
                            model.selectTextMarker(nil)
                            model.selectRegion(model.region(at: t)?.id)
                        }
                    } else if let id = model.addRegion(start: time(atX: v.startLocation.x, width: w), end: t) {
                        model.regionEditRequest = id      // subito modificabile: l'etichetta ha già il cursore
                    }
                }
            }
    }
}

/// Stato del trascinamento che crea una regione (4.12).
final class RegionDraftHolder: ObservableObject {
    @Published var anchor: Double?
    @Published var current: Double = 0
}

/// Anteprima tratteggiata della regione che si sta creando (4.12): limitata alle regioni vicine come lo sarà al rilascio.
struct RegionDraftOverlay: View {
    @ObservedObject var model: QLabSyncModel
    @ObservedObject var holder: RegionDraftHolder
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if let a = holder.anchor, let r = model.regionDraft(anchor: a, current: holder.current) {
            let x0 = CGFloat((r.start - start) / span) * width
            let x1 = CGFloat((r.end - start) / span) * width
            Rectangle()
                .fill(Color.white.opacity(0.16))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 3])))
                .frame(width: max(x1 - x0, 1), height: height)
                .offset(x: x0)
                .allowsHitTesting(false)
        }
    }
}

/// Riquadro vuoto: icona e «Drag and drop». Il drop del file è gestito dal riquadro intero (`QLabAudioBox`).
struct WaveformEmptyState: View {
    let isAnalyzing: Bool
    let accent: Color

    var body: some View {
        if isAnalyzing {
            VStack(spacing: 8) {
                ProgressView().controlSize(.regular)
                Text("Analisi in corso…")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 30, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundColor(accent)
                Text("Drag and drop")
                    .font(.system(.headline, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
                Text("mp3 · wav · m4a · aiff")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Sezioni sempre montate (4.19)

/// Mantiene una sezione montata anche quando non è quella attiva: opacità 0, nessun hit-test, dietro alle altre. La sezione
/// nascosta non occupa altezza (altrimenti l'area scorrevole resterebbe alta quanto la più alta delle due), ma la vista non
/// viene mai distrutta: stato, scorrimento e campi di testo restano com'erano e il ritorno è immediato.
struct KeepAliveSection: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: active ? nil : 0, alignment: .topLeading)
            .clipped()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }
}

extension View {
    /// `ZStack` keep-alive: `.opacity`, `.allowsHitTesting` e `.zIndex` secondo la sezione attiva.
    func keepAliveSection(_ active: Bool) -> some View {
        modifier(KeepAliveSection(active: active))
    }
}
