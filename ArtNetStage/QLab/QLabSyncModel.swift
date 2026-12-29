import Foundation
import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// Tempo di riproduzione, separato dal modello principale: cambia 60 volte al secondo e deve aggiornare solo
/// la testina e l'orologio, non l'intera scheda (né le altre schede).
final class QLabClock: ObservableObject {
    @Published var time: Double = 0
}

enum QLabTransport: Equatable {
    case stopped, playing, paused
}

/// Stato e logica della scheda QLab: analisi audio, marker, luci coinvolte (posizione e suggerimenti), riproduzione
/// della base e generazione del pacchetto di testo per l'IA. Dalla 4.1 non c'è più un simulatore di script: l'anteprima
/// 3D arriva dai pacchetti Art-Net reali inviati da QLab 5.
final class QLabSyncModel: ObservableObject {

    // Traccia
    @Published private(set) var audioURL: URL?
    @Published private(set) var analysis: AudioAnalysis?
    @Published private(set) var isAnalyzing = false
    @Published var statusMessage: String?
    @Published var markers: [QLabMarker] = []
    /// Marker selezionato (evidenziato sulla waveform e nell'elenco). Stato di sola interfaccia, non salvato.
    @Published var selectedMarkerID: UUID?
    /// Genere musicale del brano (incluso nel pacchetto per l'IA).
    @Published var genre: QLabGenre?
    @Published var customGenre: String = ""
    private var autoImported = false
    /// Testo per marker luci (v4.9). Dalla 4.14 non ha più interfaccia: resta nel file e, alla prima apertura di un
    /// progetto senza testo unico e senza regioni, viene unito nel testo unico del Teleprompter.
    @Published var lyrics: [String: String] = [:]
    /// Stato del Teleprompter (4.20): testo, annotazioni, Video Stage, font, anticipo, colore, formato schermo, modalità Stage e
    /// piano calcolato. Sta in un oggetto a parte: scrivere nel testo ridisegna solo box e anteprima del Teleprompter, non
    /// questa vista né forma d'onda, struttura o pannelli luci. I nomi `teleprompterText`, `teleprompterPlan`… restano
    /// disponibili qui come inoltri non osservabili (vedi `QLabTeleprompterPlan.swift`).
    let teleprompter = QLabTeleprompterStore()

    // Struttura del brano e Teleprompter avanzato (v4.12)
    /// Scheda attiva della finestra (Luci / Testo): decide anche i marker mostrati sulla forma d'onda. Solo interfaccia, non salvata.
    @Published var waveformMode: QLabWaveformMode = .luci
    /// Marker di testo: dove iniziano le frasi cantate.
    @Published var textMarkers: [QLabTextMarker] = []
    /// Regioni della struttura (Strofa, Ritornello, Bridge, Assolo…): i blocchi del testo unico le percorrono in ordine.
    /// Lo store del Teleprompter ne tiene una copia: il piano le percorre in ordine e si ricalcola quando cambiano.
    @Published var regions: [QLabRegion] = [] {
        didSet { teleprompter.setRegions(regions) }
    }
    /// Selezione sulla forma d'onda nella scheda Testo (solo interfaccia, non salvata).
    @Published var selectedTextMarkerID: UUID?
    @Published var selectedRegionID: UUID?
    /// 4.39: regione appena creata di cui aprire subito l'editor (etichetta già con il cursore). Solo interfaccia.
    @Published var regionEditRequest: UUID?
    // Cambi suono MIDI (4.33): marker con azioni Kemper / CQ-20B e configurazione dei due dispositivi. Le operazioni stanno in
    // `QLabMidiScript.swift`; marker e configurazione entrano nella cronologia Annulla / Ripristina e nel file del progetto.
    @Published var midiMarkers: [QLabMidiMarker] = []
    /// Configurazione e libreria Rig / Scene (4.37). Parte dalla libreria dell'app (`QLabMidiLibraryStore`) e a ogni modifica la aggiorna.
    @Published var midiSetup = QLabMidiLibraryStore.load() {
        didSet {
            if !midiLibrarySuspended { QLabMidiLibraryStore.save(midiSetup) }
        }
    }
    /// Vero mentre si apre un progetto: la libreria del file non deve sovrascrivere quella dell'app.
    var midiLibrarySuspended = false
    /// Marker MIDI selezionato (solo interfaccia, non salvato).
    @Published var selectedMidiMarkerID: UUID?
    // Macchina del fumo (4.40): le operazioni e lo script stanno in `QLabFog.swift`.
    @Published var fogMarkers: [QLabFogMarker] = []
    @Published var fogDefaultDuration: Double = QLabFog.defaultDuration
    @Published var fogDefaultRelay: Int = QLabFog.defaultRelay
    @Published var selectedFogMarkerID: UUID?
    // Luci coinvolte
    @Published var selected: [UUID] = []
    /// Suggerimenti scritti accanto a ogni luce.
    @Published var hints: [String: String] = [:]
    /// Posizione scelta a mano (se assente vale quella rilevata dalla coordinata X).
    @Published var positions: [String: String] = [:]
    /// Colori, strobo, gobo, prisma e pixel scelti per ogni luce (v4.3).
    @Published var lightConfigs: [String: QLabLightConfig] = [:]

    /// Cronologia annulla / ripristina della finestra QLab (v4.16), agganciata a questo modello in `init`.
    let history = QLabHistory()

    // Trasporto
    @Published private(set) var transport: QLabTransport = .stopped
    let clock = QLabClock()

    private weak var patch: PatchManager?
    private weak var scene: SceneModel?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    init(patch: PatchManager, scene: SceneModel) {
        self.patch = patch
        self.scene = scene
        patch.$patched
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fixtures in
                guard let self else { return }
                let ids = Set(fixtures.map { $0.id })
                let pruned = self.selected.filter { ids.contains($0) }
                if pruned != self.selected { self.selected = pruned }
            }
            .store(in: &bag)
        history.attach(self)
    }

    deinit { timer?.invalidate() }

    // MARK: - Dati del progetto

    /// I dati da salvare nel file. Prima di leggerli scrive nel modello le bozze dei campi di testo ancora in attesa del
    /// debounce (`TextBufferHub.shared.flushAll()`) e porta il piano del Teleprompter allineato agli ingressi
    /// (`ensurePlanUpToDate()`: con le larghezze già in cache costa poco).
    var projectData: QLabProjectData {
        TextBufferHub.shared.flushAll()
        teleprompter.ensurePlanUpToDate()
        return QLabProjectData(audioPath: audioURL?.path, markers: markers, selected: selected, hints: hints, positions: positions,
                         genre: genre, customGenre: customGenre, autoImported: autoImported,
                         lightConfigs: lightConfigs,
                         lyrics: lyrics, teleprompterStage: teleprompterStage, teleprompterFontSize: teleprompterFontSize,
                         textMarkers: textMarkers, regions: regions,
                         teleprompterLead: teleprompterLead, teleprompterText: teleprompterText,
                         teleprompterColor: teleprompterColor,
                         screenFormat: teleprompterScreen, stageMode: teleprompterStageMode,
                         annotationText: teleprompterAnnotations,
                         teleprompterRich: Self.richDocument(teleprompter.richText),
                         annotationRich: Self.richDocument(teleprompter.richAnnotations),
                         chordSheet: teleprompter.chordSheet,
                         teleprompterBackground: teleprompter.textBackground.isVisible ? teleprompter.textBackground : nil,
                         teleprompterHoldLast: teleprompter.holdLastText ? true : nil,
                         midi: midiProjectData, fog: fogProjectData)
    }

    /// Testo formattato per il file (4.24): solo se c'è davvero un colore o un allineamento, altrimenti il file resta com'era
    /// nella 4.23 (solo testo semplice).
    private static func richDocument(_ content: RichContent) -> RichTextDocument? {
        content.format.isEmpty ? nil : RichTextDocument(content: content)
    }

    /// Formato del file → modello (4.24). Si usa solo se il testo dei tratti coincide con il testo semplice del file: se il file
    /// è stato modificato da una versione precedente (che ignora i tratti), vale il testo semplice e i colori si scartano.
    private static func richFormat(_ document: RichTextDocument?, for plain: String) -> RichTextFormat {
        guard let document, !document.runs.isEmpty || !document.alignments.isEmpty || !document.kinds.isEmpty else { return .empty }
        let content = document.content()
        guard content.text == plain else { return .empty }
        return content.format.clamped(toUTF16Length: plain.utf16.count)
    }

    /// Ripristina i dati dal file di scena. Passando nil (file senza QLab) la scheda torna vuota.
    func load(_ data: QLabProjectData?) {
        stopPlayback()
        teleprompter.performBatch(resetPlan: true) {
            applyTeleprompterData(data)
        }
        loadRest(data)
    }

    /// Imposta tutto lo stato del Teleprompter dal file (dentro `performBatch`: il piano si ricalcola una volta sola).
    private func applyTeleprompterData(_ data: QLabProjectData?) {
        teleprompterStage = data?.teleprompterStage ?? ""
        teleprompterFontSize = data?.teleprompterFontSize ?? 60
        var loadedRegions: [QLabRegion] = (data?.regions ?? []).sorted { $0.start < $1.start }
        if let text = data?.teleprompterText {
            teleprompter.textFormat = Self.richFormat(data?.teleprompterRich, for: text)
            teleprompterText = text
        } else {
            teleprompter.textFormat = .empty
            // File ≤ 4.13: i blocchi per regione (o i testi per marker) diventano il testo unico.
            teleprompterText = Self.migratedTeleprompterText(regions: &loadedRegions, markers: data?.markers ?? [],
                                                             lyrics: data?.lyrics ?? [:])
        }
        regions = loadedRegions
        teleprompterColor = data?.teleprompterColor ?? .pureWhite
        teleprompterBackground = data?.teleprompterBackground ?? QLabTextBackground.clear
        teleprompter.holdLastText = data?.teleprompterHoldLast ?? false
        teleprompterLead = min(max(data?.teleprompterLead ?? 0, 0), 5)
        teleprompterScreen = data?.screenFormat ?? QLabScreenFormat()
        teleprompterStageMode = data?.stageMode ?? .fill
        let annotationPlain = data?.annotationText ?? ""
        teleprompter.annotationsFormat = Self.richFormat(data?.annotationRich, for: annotationPlain)
        teleprompterAnnotations = annotationPlain
        // 4.25: caselle Testo / Accordi e stili. Nessuna rigenerazione: il risultato è quello del file.
        teleprompter.applyChordSheet(data?.chordSheet, fallbackLyrics: teleprompterText)
    }

    private func loadRest(_ data: QLabProjectData?) {
        markers = data?.markers ?? []
        selected = data?.selected ?? []
        hints = data?.hints ?? [:]
        positions = data?.positions ?? [:]
        genre = data?.genre
        customGenre = data?.customGenre ?? ""
        autoImported = data?.autoImported ?? false
        lightConfigs = data?.lightConfigs ?? [:]
        lyrics = data?.lyrics ?? [:]
        textMarkers = (data?.textMarkers ?? []).sorted { $0.time < $1.time }
        // 4.33: cambi suono MIDI (file ≤ 4.32: configurazione predefinita e nessun marker).
        // 4.37: libreria Rig / Scene. Un progetto senza dati MIDI parte dalla libreria dell'app (patch, Rig, Scene); uno con dati MIDI
        // tiene la propria e, se è vuota, la riempie con quella dell'app. L'apertura non modifica la libreria dell'app.
        midiLibrarySuspended = true
        let appLibrary = QLabMidiLibraryStore.load()
        var loadedSetup: QLabMidiSetup = data?.midi?.setup.normalized() ?? appLibrary
        if data?.midi != nil {
            if loadedSetup.kemperRigs.isEmpty { loadedSetup.kemperRigs = appLibrary.kemperRigs }
            if loadedSetup.cqScenes.isEmpty { loadedSetup.cqScenes = appLibrary.cqScenes }
        }
        var loadedMarkers: [QLabMidiMarker] = (data?.midi?.markers ?? []).sorted { $0.time < $1.time }
        for j in loadedMarkers.indices {
            if let id = loadedMarkers[j].kemperRigID, loadedSetup.rig(id) == nil { loadedMarkers[j].kemperRigID = nil }
            if let id = loadedMarkers[j].cqSceneID, loadedSetup.scene(id) == nil { loadedMarkers[j].cqSceneID = nil }
        }
        midiSetup = loadedSetup
        midiMarkers = loadedMarkers
        midiLibrarySuspended = false
        selectedMidiMarkerID = nil
        fogMarkers = (data?.fog?.markers ?? []).sorted { $0.time < $1.time }
        fogDefaultDuration = data?.fog?.defaultDuration ?? QLabFog.defaultDuration
        fogDefaultRelay = data?.fog?.defaultRelay ?? QLabFog.defaultRelay
        selectedFogMarkerID = nil
        selectedTextMarkerID = nil
        selectedRegionID = nil
        selectedMarkerID = nil
        analysis = nil
        audioURL = nil
        player = nil
        statusMessage = nil
        if let path = data?.audioPath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                loadAudio(url: url)
            } else {
                statusMessage = "Traccia audio non trovata: \(url.lastPathComponent). Importala di nuovo."
            }
        }
        // Un progetto appena aperto non ha passi da annullare (v4.16).
        history.reset()
    }

    /// Applica un'istantanea della cronologia (solo i dati annullabili) e sistema le selezioni di sola interfaccia:
    /// luci che non esistono più nella catena, marker o regioni che l'istantanea non contiene.
    func applyHistorySnapshot(_ s: QLabHistory.Snapshot) {
        let patchedIDs: Set<UUID> = Set((patch?.patched ?? []).map { $0.id })
        markers = s.markers
        selected = patch == nil ? s.selected : s.selected.filter { patchedIDs.contains($0) }
        positions = s.positions
        lightConfigs = s.lightConfigs
        genre = s.genre
        textMarkers = s.textMarkers
        midiMarkers = s.midiMarkers
        midiSetup = s.midiSetup
        fogMarkers = s.fogMarkers
        fogDefaultDuration = s.fogDefaultDuration
        fogDefaultRelay = s.fogDefaultRelay
        if let id = selectedFogMarkerID, !s.fogMarkers.contains(where: { $0.id == id }) { selectedFogMarkerID = nil }
        teleprompter.performBatch {
            regions = s.regions
            teleprompterLead = s.lead
            teleprompterFontSize = s.fontSize
            teleprompterColor = s.color
            teleprompterScreen = s.screen
            teleprompterStageMode = s.stageMode
        }

        if let id = selectedMarkerID, !s.markers.contains(where: { $0.id == id }) { selectedMarkerID = nil }
        if let id = selectedTextMarkerID, !s.textMarkers.contains(where: { $0.id == id }) { selectedTextMarkerID = nil }
        if let id = selectedRegionID, !s.regions.contains(where: { $0.id == id }) { selectedRegionID = nil }
        if let id = selectedMidiMarkerID, !s.midiMarkers.contains(where: { $0.id == id }) { selectedMidiMarkerID = nil }
    }

    /// Migrazione dai file ≤ 4.13 (v4.14): unisce i blocchi di testo delle regioni (4.12 / 4.13) oppure, senza regioni, i
    /// testi per marker luci (4.9) in un unico testo, un blocco per regione cantata / marker, e svuota i blocchi delle
    /// regioni. Se un blocco contiene righe vuote i blocchi si separano con `---`, altrimenti con una riga vuota.
    static func migratedTeleprompterText(regions: inout [QLabRegion], markers: [QLabMarker], lyrics: [String: String]) -> String {
        var bodies: [String] = []
        if regions.isEmpty {
            for m in markers.sorted(by: { $0.time < $1.time }) {
                let body = (lyrics[m.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty { bodies.append(body) }
            }
        } else {
            for i in regions.indices {
                let body = regions[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty { bodies.append(body) }
                regions[i].text = ""
            }
        }
        let hasInnerBlank = bodies.contains { $0.contains("\n\n") || $0.contains("\r\n\r\n") }
        return bodies.joined(separator: hasInnerBlank ? "\n---\n" : "\n\n")
    }

    // MARK: - Audio

    func importAudio() {
        let panel = NSOpenPanel()
        panel.title = "Importa traccia audio"
        panel.prompt = "Importa"
        panel.allowedContentTypes = [.wav, .mp3, .aiff, .mpeg4Audio, .audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadAudio(url: url)
    }

    func loadAudio(url: URL) {
        stopPlayback()
        audioURL = url
        analysis = nil
        statusMessage = nil
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            player = p
        } catch {
            player = nil
            statusMessage = "Impossibile aprire l'audio: \(error.localizedDescription)"
            return
        }
        isAnalyzing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try AudioAnalyzer.analyze(url: url) }
            DispatchQueue.main.async {
                guard let self, self.audioURL == url else { return }
                self.isAnalyzing = false
                switch result {
                case .success(let a):
                    self.analysis = a
                    self.importAutomaticMarkers(from: a)
                case .failure(let e): self.statusMessage = "Analisi non riuscita: \(e.localizedDescription)"
                }
            }
        }
    }

    /// «Rimuovi audio»: ferma la riproduzione, azzera traccia, analisi e waveform e toglie i marker automatici della
    /// traccia (quelli personalizzati restano). Un'analisi ancora in corso viene ignorata al suo termine.
    func clearAudio() {
        stopPlayback()
        player = nil
        audioURL = nil
        analysis = nil
        isAnalyzing = false
        statusMessage = nil
        markers.removeAll { $0.kind.isAutomatic }
        if let id = selectedMarkerID, !markers.contains(where: { $0.id == id }) { selectedMarkerID = nil }
        autoImported = false
    }

    /// Durata della traccia (0 se non c'è audio).
    var duration: Double { player?.duration ?? analysis?.duration ?? 0 }

    var canPlay: Bool { player != nil }

    // MARK: - Marker

    /// Dalla 4.2 i cambi di sezione e i picchi rilevati diventano marker veri, modificabili come quelli manuali.
    /// Si importano una sola volta per progetto: se l'utente li cancella, non tornano.
    private func importAutomaticMarkers(from a: AudioAnalysis) {
        guard !autoImported else { return }
        autoImported = true
        var new: [QLabMarker] = a.sections.map {
            QLabMarker(time: $0.start, label: $0.label, kind: .section)
        }
        new += a.peaks.enumerated().map { QLabMarker(time: $0.element.time, label: "Picco \($0.offset + 1)", kind: .peak) }
        markers.append(contentsOf: new)
        markers.sort { $0.time < $1.time }
    }

    /// Rilegge l'analisi e rimette i marker automatici mancanti (dopo che sono stati cancellati).
    func restoreAutomaticMarkers() {
        guard let a = analysis else { return }
        markers.removeAll { $0.kind.isAutomatic }
        autoImported = false
        importAutomaticMarkers(from: a)
    }

    @discardableResult
    func addMarker(at time: Double, label: String? = nil) -> UUID {
        let n = markers.filter { $0.kind == .manual }.count + 1
        let m = QLabMarker(time: max(time, 0), label: label ?? "Marker \(n)", kind: .manual)
        markers.append(m)
        markers.sort { $0.time < $1.time }
        selectedMarkerID = m.id
        return m.id
    }

    func removeMarker(_ id: UUID) {
        markers.removeAll { $0.id == id }
        lyrics[id.uuidString] = nil
        if selectedMarkerID == id { selectedMarkerID = nil }
    }

    /// Elimina il marker selezionato. Restituisce true se ne è stato eliminato uno.
    @discardableResult
    func deleteSelectedMarker() -> Bool {
        // 4.12: nella scheda Testo ⌫ / Canc eliminano il marker di testo o la regione selezionati, mai i marker luci.
        // 4.33: nella scheda MIDI eliminano solo il marker MIDI selezionato.
        if waveformMode == .fumo {
            guard let id = selectedFogMarkerID, fogMarkers.contains(where: { $0.id == id }) else { return false }
            removeFogMarker(id)
            return true
        }
        if waveformMode == .midi {
            guard let id = selectedMidiMarkerID, midiMarkers.contains(where: { $0.id == id }) else { return false }
            removeMidiMarker(id)
            return true
        }
        if waveformMode == .testo {
            if let id = selectedTextMarkerID, textMarkers.contains(where: { $0.id == id }) {
                removeTextMarker(id)
                return true
            }
            if let id = selectedRegionID, regions.contains(where: { $0.id == id }) {
                removeRegion(id)
                return true
            }
            return false
        }
        guard let id = selectedMarkerID, markers.contains(where: { $0.id == id }) else { return false }
        removeMarker(id)
        return true
    }

    func setMarkerTime(_ id: UUID, _ time: Double) {
        guard let i = markers.firstIndex(where: { $0.id == id }) else { return }
        let t = min(max(time, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
        guard markers[i].time != t else { return }
        markers[i].time = t
        markers.sort { $0.time < $1.time }
    }

    func setMarkerLabel(_ id: UUID, _ label: String) {
        guard let i = markers.firstIndex(where: { $0.id == id }), markers[i].label != label else { return }
        markers[i].label = label
    }

    // MARK: - Luci coinvolte

    func isSelected(_ id: UUID) -> Bool { selected.contains(id) }

    func setSelected(_ id: UUID, _ on: Bool) {
        if on, !selected.contains(id) {
            let order = (patch?.patched ?? []).map { $0.id }       // ordine = ordine della Catena
            selected.append(id)
            selected.sort { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        } else if !on {
            selected.removeAll { $0 == id }
        }
    }

    var selectedFixtures: [PatchedFixture] {
        (patch?.patched ?? []).filter { selected.contains($0.id) }
    }

    func config(for id: UUID) -> QLabLightConfig { lightConfigs[id.uuidString] ?? QLabLightConfig() }

    func setConfig(_ config: QLabLightConfig, for id: UUID) {
        guard lightConfigs[id.uuidString] != config else { return }
        lightConfigs[id.uuidString] = config
    }

    /// BPM stimato dall'analisi (nil se non c'è una traccia analizzata).
    var bpm: Double? { analysis?.bpm }

    /// Soggetto = primo manichino/Kevin in scena (altrimenti l'asse centrale del palco, X = 0).
    private var subjectX: Double {
        scene?.objects.first(where: { $0.kind.isFigure })?.x ?? 0
    }

    /// Rilevata dalla coordinata X della luce rispetto al soggetto: X minore → Sinistra, maggiore → Destra.
    func autoPosition(of f: PatchedFixture) -> QLabPosition {
        let dx = f.x - subjectX
        if abs(dx) < 0.05 { return .centro }
        return dx < 0 ? .sinistra : .destra
    }

    func position(of f: PatchedFixture) -> QLabPosition {
        positions[f.id.uuidString].flatMap(QLabPosition.init(rawValue:)) ?? autoPosition(of: f)
    }

    func setPosition(_ p: QLabPosition, of f: PatchedFixture) {
        if p == autoPosition(of: f) { positions[f.id.uuidString] = nil } else { positions[f.id.uuidString] = p.rawValue }
    }

    // MARK: - Trasporto (solo audio)

    func play() {
        guard let p = player, transport != .playing else { return }
        if p.currentTime >= p.duration - 0.05 { p.currentTime = 0; clock.time = 0 }
        p.play()
        transport = .playing
        startTimer()
    }

    func pause() {
        guard transport == .playing else { return }
        player?.pause()
        timer?.invalidate()
        timer = nil
        transport = .paused
    }

    func togglePlay() { transport == .playing ? pause() : play() }

    func stop() { stopPlayback() }

    private func stopPlayback() {
        scrubbing = false
        player?.stop()
        player?.currentTime = 0
        timer?.invalidate()
        timer = nil
        if transport != .stopped { transport = .stopped }
        clock.time = 0
    }

    /// Salto esplicito dell'audio (click o rilascio sulla testina / waveform, click su un marker). Zoom e scorrimento
    /// della vista NON passano mai da qui (4.10).
    func seek(to time: Double) {
        scrubbing = false
        let t = min(max(time, 0), duration)
        player?.currentTime = t
        clock.time = t
    }

    /// Trascinamento della testina (4.10): durante il gesto si sposta solo la testina visiva, l'audio continua senza
    /// scatti; la posizione viene applicata al player al rilascio con `seek(to:)`.
    func scrub(to time: Double) {
        scrubbing = true
        clock.time = min(max(time, 0), duration)
    }
    private var scrubbing = false

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Aggiorna solo l'orologio (osservato dalla testina e dall'etichetta del tempo), mai il modello intero.
    private func tick() {
        guard let p = player else { return }
        if !scrubbing { clock.time = p.currentTime }
        if !p.isPlaying { stopPlayback() }                       // fine traccia
    }

    // MARK: - Pacchetto per l'IA

    /// Funzioni escluse dalla tabella: canali fini 16-bit, comandi di reset/controllo e canali inutilizzati.
    private static let hiddenRoles: Set<ChannelRole> = [.panFine, .tiltFine, .reset, .macro, .custom]

    private func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private func param(_ p: FixtureProfile, _ role: ChannelRole) -> String? {
        p.channels.first(where: { $0.role == role }).flatMap { clean($0.qlabParam) }
    }

    /// Descrizione strutturata della geometria del prisma a cerchi concentrici (4.17): per il prisma fisso e per quello in
    /// rotazione, livelli, copie del gobo, raggio relativo, sfalsamento e (4.21) dimensione relativa delle copie di ciascun
    /// anello e del punto centrale, più gli stessi dati in forma compatta.
    private func prismGeometryText(_ p: FixtureProfile) -> String {
        var out = "  - Geometria del prisma (cerchi concentrici attorno all'asse ottico: ogni copia riproduce il gobo attivo; con il prisma in rotazione l'intero disegno gira attorno all'asse, il punto centrale resta fermo; la dimensione di ogni copia è un diametro relativo a quello normale del fascio: 1× = normale, 0.2× = molto piccola, 2.5× = molto grande). Serve a scegliere l'effetto, non cambia i valori DMX:\n"
        func block(_ title: String, _ range: String, _ layout: PrismLayout) {
            out += "    - \(title) (\(range)): \(layout.levelsText) concentrici, \(layout.summary).\n"
            for line in layout.descriptionLines(indent: "      ") { out += line + "\n" }
            out += "      - Dati strutturati: `\(layout.jsonText)`\n"
        }
        let fixedRange = "`\(p.prismStaticFrom)`–`\(p.prismStaticTo)`"
        let spinRange = "`\(p.prismRotFrom)`–`\(p.prismRotTo)`"
        block("Prisma inserito fisso", fixedRange, p.prismFixedLayout)
        if p.prismRotLinked {
            out += "    - Prisma in rotazione (\(spinRange)): stessa geometria del prisma fisso, in rotazione continua.\n"
        } else {
            block("Prisma in rotazione", spinRange, p.prismSpinLayout)
        }
        if p.hasChannel(.prismRotation) {
            out += "    - Con il canale Prism Rotation sopra `0` vale la geometria «in rotazione».\n"
        }
        return out
    }

    /// Curva di velocità e tabella valore DMX → velocità di un effetto automatico a curva (Color Scroll, Alternanza Gobo, 4.18):
    /// così l'IA sa quale valore scegliere per una certa velocità di cambio.
    private func scrollCurveLines<C: ScrollCurve>(_ scroll: C, noun: String, indent: String = "") -> String {
        var out = "\(indent)  - Curva di velocità (valore DMX → % della velocità massima): \(scroll.curveText).\n"
        out += "\(indent)  - Tabella valore DMX → velocità:\n"
        for v in scroll.sampleValues() {
            let pct = scroll.percent(at: Double(v))
            let cps = scroll.changesPerSecond(at: v)
            let period = cps > 0.0005 ? "un cambio ogni \(String(format: "%.2f", 1 / cps)) s" : "ciclo fermo"
            out += "\(indent)    - `\(v)` = \(C.percentText(pct)) % = \(String(format: "%.2f", cps)) \(noun)/s (\(period))\n"
        }
        return out
    }

    /// Color Scroll della ruota (4.17, 4.21): colori coinvolti, zona DMX della rotazione oraria (CW) e di quella antioraria (CCW),
    /// ciascuna con frequenza massima, curva a punti e tabella valore DMX → velocità, così l'IA sa quale valore scegliere per un
    /// certo verso e una certa velocità di cambio colore.
    private func colorScrollLegend(_ p: FixtureProfile, slots: [ColorWheelSlot], param: String) -> String {
        let involved = p.colorScrollCycle
        let excluded = slots.filter { slot in !involved.contains { $0.id == slot.id } }
        let ascending = involved.map { $0.name }.joined(separator: " → ")
        let descending = involved.reversed().map { $0.name }.joined(separator: " → ")
        var zoneTexts: [String] = []
        if let cw = p.activeColorScroll { zoneTexts.append("`\(cw.from)`–`\(cw.to)` (orario, CW)") }
        if let ccw = p.activeColorScrollCCW { zoneTexts.append("`\(ccw.from)`–`\(ccw.to)` (antiorario, CCW)") }
        var out = "- Color Scroll (cambio colori automatico) su \(param): con un valore intero in \(zoneTexts.joined(separator: " oppure ")) la ruota NON seleziona un colore fisso ma scorre da sola, in ciclo, SOLO attraverso i colori coinvolti elencati qui sotto; gli slot a mezzo colore o a spicchi coinvolti sono un passo del ciclo come gli altri.\n"
        out += "  - Colori coinvolti nel ciclo (\(involved.count) di \(slots.count)), per valore DMX crescente: \(ascending)."
        if excluded.isEmpty {
            out += " Tutti gli slot della ruota partecipano.\n"
        } else {
            let names = excluded.map { "\($0.name) (`\($0.from)`–`\($0.to)`)" }.joined(separator: ", ")
            out += " Esclusi dal ciclo (si ottengono solo con il loro valore fisso): \(names).\n"
        }
        if let cw = p.activeColorScroll {
            let kind = cw.smooth ? "morbida (curva a S tra un punto e il successivo)" : "lineare"
            out += "  - Rotazione ORARIA (CW), valori interi `\(cw.from)`–`\(cw.to)`: i colori coinvolti si susseguono nell'ordine dei valori DMX crescenti (\(ascending)), poi ricomincia dal primo. "
            out += "Velocità massima \(String(format: "%g", cw.maxHz)) cambi colore al secondo (Hz) = 100 %, curva a punti con interpolazione \(kind).\n"
            out += scrollCurveLines(cw, noun: "cambi colore", indent: "  ")
        }
        if let ccw = p.activeColorScrollCCW {
            let kind = ccw.smooth ? "morbida (curva a S tra un punto e il successivo)" : "lineare"
            out += "  - Rotazione ANTIORARIA (CCW), valori interi `\(ccw.from)`–`\(ccw.to)`: gli stessi colori coinvolti si susseguono nell'ordine inverso, dei valori DMX decrescenti (\(descending)), poi ricomincia dall'ultimo. "
            out += "Velocità massima \(String(format: "%g", ccw.maxHz)) cambi colore al secondo (Hz) = 100 %, curva a punti con interpolazione \(kind).\n"
            out += scrollCurveLines(ccw, noun: "cambi colore", indent: "  ")
        }
        let zonesText = zoneTexts.joined(separator: " e ")
        out += "  - Per il verso voluto usa un valore della zona oraria (CW) o di quella antioraria (CCW); per una velocità di cambio colore voluta usa il valore intero della zona che si avvicina di più (la curva può raggiungere la stessa velocità in due punti: va bene uno qualsiasi). Nelle zone \(zonesText) il colore non è mai fisso: per un colore fermo usa i valori degli slot fuori da quelle zone. Il Color Scroll non si ferma su un colore preciso e non si sincronizza ai beat: scegli solo il verso e la velocità.\n"
        return out
    }

    /// Intensità (4.18): con gli intervalli personalizzati i valori DMX non sono lineari, quindi si elencano gli intervalli e una
    /// tabella percentuale → valore da usare in tutte le cue.
    private func dimmerLegend(_ r: DimmerRanges, param: String) -> String {
        var out = "- Dimmer \(param): valori interi 0–255, **NON lineari su tutto l'intervallo**: `\(r.offFrom)`–`\(r.offTo)` = fascio completamente spento (blackout, 0 %); `\(r.rampFrom)`–`\(r.rampTo)` = intensità che aumenta in modo lineare da 0 % (valore `\(r.rampFrom)`) a 100 % (valore `\(r.rampTo)`)"
        if r.rampTo < 255 { out += "; `\(r.rampTo + 1)`–`255` = sempre 100 %" }
        out += ". Qualsiasi altro valore sotto `\(r.rampFrom)` che non sia nell'intervallo spento resta a 0 %.\n"
        let steps = [0, 10, 25, 50, 75, 100]
        let table = steps.map { pct in "\(pct) % = `\(r.value(forLevel: Double(pct) / 100))`" }.joined(separator: " · ")
        out += "  - Tabella percentuale → valore da scrivere: \(table). Per una dissolvenza fluida resta dentro `\(r.rampFrom)`–`\(r.rampTo)`; per il blackout usa `\(r.offFrom)`; mai valori in `\(r.offFrom)`–`\(r.offTo)` se vuoi luce.\n"
        return out
    }

    /// Oscillazione del gobo (Gobo Shake, 4.18; gobo associati e curve 4.21): per ogni intervallo, i gobo coinvolti, la direzione,
    /// il tipo di curva di accelerazione e i valori DMX per alcune frequenze.
    private func goboShakeLegend(_ p: FixtureProfile, param: String) -> String {
        var out = "  - Oscillazione del gobo (Gobo Shake) su \(param): in questi intervalli il disco del gobo oscilla avanti e indietro attorno all'asse del fascio (ampiezza ±\(String(format: "%g", p.goboShakeAmplitude))°), SOLO come effetto ottico: la testa mobile (pan/tilt) non si muove. Dove un intervallo è associato a un gobo, quel gobo compare da solo e oscilla (non serve selezionarlo prima); senza associazione l'immagine è quella dello slot gobo che contiene lo stesso valore DMX.\n"
        for r in p.goboShakes.sorted(by: { $0.from < $1.from }) {
            let low = String(format: "%g", r.minHz)
            let high = String(format: "%g", r.maxHz)
            let trend = r.direction == .slowToFast
                ? "da piano a veloce: \(low) Hz al valore `\(r.from)` → \(high) Hz al valore `\(r.to)`"
                : "da veloce a piano: \(high) Hz al valore `\(r.from)` → \(low) Hz al valore `\(r.to)`"
            let involved = p.shakeGobos(r)
            let who: String
            if involved.isEmpty {
                who = "del gobo dello slot che contiene il valore DMX"
            } else if involved.count == 1 {
                who = "del gobo «\(involved[0].name)»"
            } else {
                who = "condivisa dai gobo \(involved.map { "«\($0.name)»" }.joined(separator: ", ")) (compare quello il cui slot contiene il valore DMX, altrimenti quello già in uso)"
            }
            out += "    - `\(r.from)`–`\(r.to)` = oscillazione \(who), \(trend); curva di accelerazione: \(r.curve.title) — \(r.curve.detail).\n"
            var samples: [String] = []
            for k in 0...4 {
                let v = r.from + Int((Double(r.to - r.from) * Double(k) / 4).rounded())
                samples.append("`\(v)` = \(String(format: "%.2f", r.hz(at: v))) Hz")
            }
            out += "      - Valori di esempio: \(samples.joined(separator: " · ")). La frequenza segue la curva «\(r.curve.shortName)» fra i due estremi: scegli il valore DMX della tabella più vicino alla frequenza voluta.\n"
        }
        return out
    }

    /// Alternanza gobo automatica (4.18): zona DMX, frequenza massima, curva a punti e tabella valore DMX → velocità.
    private func goboScrollLegend(_ scroll: GoboScrollConfig, p: FixtureProfile, param: String) -> String {
        let order = p.goboScrollCycle(scroll).map { $0.name }.joined(separator: " → ")
        let kind = scroll.smooth ? "morbida (curva a S tra un punto e il successivo)" : "lineare"
        var out = "  - Alternanza Gobo automatica su \(param): con un valore intero `\(scroll.from)`–`\(scroll.to)` il canale NON seleziona un gobo fisso ma la fixture alterna da sola, in ciclo, tutti i gobo configurati nell'ordine dei valori DMX crescenti (\(order)), poi ricomincia dal primo. "
        out += "La velocità dipende dal valore DMX: massimo \(String(format: "%g", scroll.maxHz)) cambi gobo al secondo (Hz) = 100 %, secondo una curva a punti con interpolazione \(kind).\n"
        out += scrollCurveLines(scroll, noun: "cambi gobo")
        out += "  - Per una velocità di alternanza voluta usa il valore intero della zona che si avvicina di più (la curva può raggiungere la stessa velocità in due punti: va bene uno qualsiasi). Nella zona il gobo non è mai fisso: per un gobo fermo usa i valori degli slot fuori da `\(scroll.from)`–`\(scroll.to)`. L'alternanza non si ferma su un gobo preciso e non si sincronizza ai beat: scegli solo la velocità.\n"
        return out
    }

    /// Gruppi Pan/Tilt/Speed, ruota colori, RGB(W), pixel, strobo, gobo, prisma: solo quelli presenti nella fixture,
    /// sempre con numeri interi 0–255.
    private func legend(for f: PatchedFixture) -> String {
        let p = f.profile
        var out = ""
        func has(_ r: ChannelRole) -> Bool { p.hasChannel(r) }
        func name(_ r: ChannelRole) -> String { param(p, r).map { "`\($0)`" } ?? "(parametro non mappato)" }

        if let ranges = p.dimmerRanges, has(.dimmer) {
            out += dimmerLegend(ranges, param: name(.dimmer))
        } else {
            out += "- Dimmer \(has(.dimmer) ? name(.dimmer) + ": " : "")numero intero 0–255 (0 = spento, 255 = massima intensità).\n"
        }
        if has(.pan) || has(.tilt) {
            var names: [String] = []
            if has(.pan) { names.append("Pan \(name(.pan))") }
            if has(.tilt) { names.append("Tilt \(name(.tilt))") }
            out += "- \(names.joined(separator: ", ")): numeri interi 0–255, con 128 = centro.\n"
            if has(.panTiltSpeed) {
                out += "- Pan/Tilt Speed \(name(.panTiltSpeed)): imposta `0` nel setup iniziale per ottenere la risposta immediata dei motori.\n"
            }
        }
        if has(.colorWheel), let wheel = p.channels.first(where: { $0.role == .colorWheel }) {
            out += "- Color Wheel \(name(.colorWheel)): usa solo questi valori interi 0–255 (un valore qualsiasi dentro l'intervallo seleziona quel colore):\n"
            if wheel.wheelSlots.isEmpty { out += "  - (nessun colore configurato: usa 0)\n" }
            let zones = p.colorScrollZones
            let involvedIDs = Set(p.colorScrollCycle.map { $0.id })
            let orderedSlots = wheel.wheelSlots.sorted(by: { $0.from < $1.from })
            for slot in orderedSlots {
                var line = "  - \(slot.from)–\(slot.to) = \(slot.name)"
                if slot.isMultiColor { line += " — \(slot.aiDescription)" }
                if !zones.isEmpty {
                    if let free = slot.freeRange(excludingZones: zones) {
                        if free != slot.from...slot.to {
                            line += " — usa solo `\(free.lowerBound)`–`\(free.upperBound)`: il resto è coperto dal Color Scroll"
                        }
                    } else {
                        line += " — NON selezionabile: coperto dal Color Scroll"
                    }
                    if !involvedIDs.contains(slot.id) { line += " — escluso dal ciclo del Color Scroll" }
                }
                out += line + "\n"
            }
            if p.hasColorScroll { out += colorScrollLegend(p, slots: orderedSlots, param: name(.colorWheel)) }
        }
        let hasRGB = has(.red) || has(.green) || has(.blue)
        if hasRGB {
            let white = has(.white)
            var names: [String] = []
            if has(.red) { names.append("Rosso \(name(.red))") }
            if has(.green) { names.append("Verde \(name(.green))") }
            if has(.blue) { names.append("Blu \(name(.blue))") }
            if white { names.append("Bianco \(name(.white))") }
            out += "- Colore a miscelazione additiva \(white ? "RGBW" : "RGB"): \(names.joined(separator: ", ")), ciascuno un numero intero 0–255. "
            out += white
                ? "Esempi: Rosso 255,0,0,0 · Verde 0,255,0,0 · Blu 0,0,255,0 · Bianco 0,0,0,255 (oppure 255,255,255,0).\n"
                : "Esempi: Rosso 255,0,0 · Verde 0,255,0 · Blu 0,0,255 · Bianco 255,255,255.\n"
        }
        let layout = p.pixelLayout
        if layout.count > 1 {
            let hasW = layout.contains { $0.w != nil }
            out += "- Barra multi-pixel: **\(layout.count) pixel indipendenti** (Pixel 1 … Pixel \(layout.count)), ciascuno \(hasW ? "RGBW" : "RGB") con i propri parametri QLab (vedi tabella). "
            out += "Puoi programmare sia accensioni uniformi su tutta la barra sia effetti pixel: onde, simmetrie centro-lati, inseguimenti (chase) a tempo di beat.\n"
        }
        if has(.strobe) {
            out += "- Strobe \(name(.strobe)): `\(p.strobeOffFrom)`–`\(p.strobeOffTo)` = shutter aperto, nessuno strobo (usa `0` per spegnerlo); `\(p.strobeActiveFrom)`–`\(p.strobeActiveTo)` = strobo attivo, più il valore è alto più è veloce.\n"
        }
        if has(.gobo) {
            out += "- Gobo \(name(.gobo)): valori interi 0–255, `0` = gobo aperto."
            let goboScroll = p.activeGoboScroll
            let goboZones = p.goboOverrideZones
            if p.gobos.isEmpty { out += "\n" } else {
                out += " Intervalli:\n"
                for g in p.gobos.sorted(by: { $0.from < $1.from }) {
                    var line = "  - \(g.from)–\(g.to) = \(g.name)"
                    if !goboZones.isEmpty {
                        if let free = g.freeRange(excludingZones: goboZones) {
                            if free != g.from...g.to {
                                line += " — usa solo `\(free.lowerBound)`–`\(free.upperBound)`: il resto è coperto dall'alternanza automatica o da un'oscillazione con gobo associato"
                            }
                        } else {
                            line += " — NON selezionabile: coperto dall'alternanza automatica o da un'oscillazione con gobo associato"
                        }
                    }
                    out += line + "\n"
                }
            }
            if !p.goboShakes.isEmpty { out += goboShakeLegend(p, param: name(.gobo)) }
            if let scroll = goboScroll { out += goboScrollLegend(scroll, p: p, param: name(.gobo)) }
        }
        if has(.prism) {
            out += "- Prism \(name(.prism)), 3 intervalli: `\(p.prismOffFrom)`–`\(p.prismOffTo)` = prisma spento (usa `0`); `\(p.prismStaticFrom)`–`\(p.prismStaticTo)` = prisma inserito fisso; `\(p.prismRotFrom)`–`\(p.prismRotTo)` = prisma inserito in rotazione (più alto = più veloce).\n"
            out += prismGeometryText(p)
        }
        if has(.prismRotation) {
            out += "- Prism Rotation \(name(.prismRotation)): `0` = ferma, `1`–`255` = rotazione sempre più veloce (agisce a prisma inserito).\n"
        }
        return out
    }

    /// Dove usare una scelta: tutto il brano oppure da un marker in poi.
    private func phrase(_ markerID: UUID?) -> String {
        guard let id = markerID, let m = markers.first(where: { $0.id == id }) else { return "per tutto il brano" }
        return "dal marker «\(m.label)» (\(QLabTime.format(m.time)) = \(QLabTime.seconds(m.time)) s) in poi, fino alla scelta successiva"
    }

    /// Blocco «Scelte dell'utente» per una luce: tutto ciò che l'interfaccia ha raccolto, con i valori DMX già calcolati.
    private func choices(for f: PatchedFixture) -> String {
        let p = f.profile
        let cfg = config(for: f.id)
        var out = ""

        // Colori
        let wheel = p.channels.first(where: { $0.role == .colorWheel })
        let usesWheel = p.qlabUsesColorWheel
        let hasColor = p.qlabHasColor
        if hasColor {
            let hasWhite = p.hasChannel(.white) || p.pixelLayout.contains(where: { $0.w != nil })
            let kind = usesWheel ? "ruota colori" : (hasWhite ? "RGBW" : "RGB")
            out += "- **Colori** (\(kind)): "
            if cfg.colors.isEmpty {
                out += "nessuna scelta dell'utente: proponi tu una palette coerente con il genere e con le sezioni.\n"
            } else {
                out += "sequenza scelta dall'utente, in quest'ordine:\n"
                for (i, c) in cfg.colors.enumerated() {
                    if usesWheel, let slot = wheel?.wheelSlots.first(where: { $0.id == c.slotID }) {
                        let look = slot.isMultiColor ? " (\(slot.aiDescription))" : ""
                        if let value = QLabDMX.wheelValue(slot, in: p) {
                            out += "  \(i + 1). \(slot.name)\(look) — slot della ruota DMX \(slot.from)–\(slot.to): usa il valore intero `\(value)` — \(phrase(c.markerID))\n"
                        } else {
                            out += "  \(i + 1). \(slot.name)\(look) — slot della ruota DMX \(slot.from)–\(slot.to) coperto dal Color Scroll: non selezionabile, salta questo colore — \(phrase(c.markerID))\n"
                        }
                    } else if !usesWheel {
                        let rgb = QLabColor.rgb(hex: c.hex)
                        out += "  \(i + 1). `\(c.hex.uppercased())` = R \(rgb.r), G \(rgb.g), B \(rgb.b) — \(phrase(c.markerID))\n"
                    }
                }
                out += "  Passaggio da un colore al successivo: **\(cfg.transition.rawValue.uppercased())** — "
                out += cfg.transition == .hard
                    ? "cambio istantaneo (`set duration of newCue to 0.0`).\n"
                    : "dissolvenza fluida (`duration` maggiore di 0, es. 0.5–2.0 s).\n"
            }
        }

        // Strobo
        if p.hasChannel(.strobe) {
            let sp = param(p, .strobe).map { "`\($0)`" } ?? "(parametro non mappato)"
            let open = QLabDMX.strobeOpen(p)
            if !cfg.strobePresent {
                out += "- **Strobo: ASSENTE.** Tieni \(sp) rigorosamente a `\(open)` (shutter aperto: intervallo «Strobo spento (Open)» `\(p.strobeOffFrom)`–`\(p.strobeOffTo)`) in TUTTE le cue di questa luce, setup iniziale incluso. Non usare nessun altro valore.\n"
            } else {
                out += "- **Strobo: PRESENTE** su \(sp), suddivisione musicale **\(cfg.strobeDivision.rawValue)**. "
                out += "Intervallo attivo `\(p.strobeActiveFrom)`–`\(p.strobeActiveTo)` (frequenza massima \(String(format: "%g", p.strobeMaxHz)) Hz); l'intervallo «Open» `\(p.strobeOffFrom)`–`\(p.strobeOffTo)` NON va usato per lampeggiare: quando non deve strobare riporta il parametro a `\(open)`. "
                out += "Formula: DMX = \(p.strobeActiveFrom) + Hz / \(String(format: "%g", p.strobeMaxHz)) × (\(p.strobeActiveTo) − \(p.strobeActiveFrom)), limitato a \(p.strobeActiveFrom)–\(p.strobeActiveTo).\n"
                if let bpm, bpm > 0 {
                    if let mult = cfg.strobeDivision.multiplier {
                        let r = QLabDMX.strobe(p, bpm: bpm, multiplier: mult)
                        out += "  Già calcolato con \(String(format: "%.1f", bpm)) BPM: \(String(format: "%.2f", r.hz)) Hz → **valore DMX `\(r.dmx)`** (\(String(format: "%.0f", r.normalized * 100)) %)\(r.clamped ? ", limitato al massimo della fixture" : "").\n"
                    } else {
                        let lo = QLabDMX.strobe(p, bpm: bpm, multiplier: 2), hi = QLabDMX.strobe(p, bpm: bpm, multiplier: 8)
                        out += "  Random: varia a caso il valore a ogni colpo tra `\(lo.dmx)` (1/8 = \(String(format: "%.2f", lo.hz)) Hz) e `\(hi.dmx)` (1/32 = \(String(format: "%.2f", hi.hz)) Hz), restando sempre dentro `\(p.strobeActiveFrom)`–`\(p.strobeActiveTo)`.\n"
                    }
                } else {
                    out += "  BPM non disponibile: calcola i Hz dal BPM del brano (Hz = BPM / 60 × moltiplicatore, dove 1/4 = ×1, 1/8 = ×2, 1/16 = ×4, 1/32 = ×8, 1/2 = ×0.5, 1/1 = ×0.25).\n"
                }
            }
        }

        // Gobo
        if p.hasChannel(.gobo) {
            let gp = param(p, .gobo).map { "`\($0)`" } ?? "(parametro non mappato)"
            if !cfg.goboPresent {
                out += "- **Gobo: ASSENTE.** Tieni \(gp) a `0` (gobo aperto) in tutte le cue.\n"
            } else if cfg.goboSteps.isEmpty {
                out += "- **Gobo: PRESENTE** su \(gp): scegli tu i gobo tra quelli mappati nella legenda.\n"
            } else {
                out += "- **Gobo: PRESENTE** su \(gp), gobo scelti dall'utente:\n"
                for (i, st) in cfg.goboSteps.enumerated() {
                    if let g = p.gobos.first(where: { $0.id == st.slotID }) {
                        if let value = QLabDMX.goboValue(g, in: p) {
                            out += "  \(i + 1). \(g.name) — DMX \(g.from)–\(g.to): usa `\(value)` — \(phrase(st.markerID))\n"
                        } else {
                            out += "  \(i + 1). \(g.name) — DMX \(g.from)–\(g.to) coperto dall'alternanza automatica: non selezionabile, salta questo gobo — \(phrase(st.markerID))\n"
                        }
                    }
                }
            }
        }

        // Prisma
        if p.hasChannel(.prism) {
            let pp = param(p, .prism).map { "`\($0)`" } ?? "(parametro non mappato)"
            if !cfg.prismPresent {
                out += "- **Prisma: ASSENTE.** Tieni \(pp) a `\(p.prismOffFrom)` (prisma spento) in tutte le cue.\n"
            } else if cfg.prismSteps.isEmpty {
                out += "- **Prisma: PRESENTE** su \(pp): scegli tu velocità e momenti, usando gli intervalli della legenda. Geometria dei sotto-fasci: fisso = \(p.prismFixedLayout.summary); rotazione = \(p.prismSpinLayout.summary).\n"
            } else {
                out += "- **Prisma: PRESENTE** su \(pp):\n"
                for (i, st) in cfg.prismSteps.enumerated() {
                    let r = QLabDMX.prism(p, st)
                    var line = "  \(i + 1). "
                    if st.rotating {
                        line += "in rotazione, velocità \(String(format: "%.0f", st.speed * 100)) % (≈ \(String(format: "%.0f", r.rpm ?? 0)) giri/min): `\(r.prismDMX)`"
                        if let rot = r.rotationDMX, let rp = param(p, .prismRotation) { line += " e `\(rp)` = `\(rot)`" }
                    } else {
                        line += "inserito fisso: `\(r.prismDMX)`"
                        if let rp = param(p, .prismRotation) { line += " e `\(rp)` = `0`" }
                    }
                    // 4.17: disegno proiettato in questa impostazione (livelli concentrici del prisma).
                    let geometry = p.prismLayout(rotating: st.rotating).summary
                    line += " — geometria: \(geometry)"
                    out += line + " — \(phrase(st.markerID))\n"
                }
            }
        }

        // Pixel
        let n = p.pixelLayout.count
        if n > 1 {
            func list(_ state: QLabPixelState) -> String {
                let ids = (0..<n).filter { cfg.pixelState($0) == state }.map { String($0 + 1) }
                return ids.isEmpty ? "—" : ids.joined(separator: ", ")
            }
            out += "- **Pixel LED** (\(n) LED, numerati da 1 a \(n) da sinistra a destra visti dal pubblico): "
            out += "Sempre acceso (fisso per tutto il brano): \(list(.on)) · Alternato acceso/spento (lampeggi, inseguimenti, a tempo di beat, con fase opposta tra pixel alternati adiacenti): \(list(.alternate)) · Spento: \(list(.off)). Rispetta questo schema alla lettera.\n"
        }

        let note = (hints[f.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        out += "- **Indicazioni extra dell'utente:** "
        out += note.isEmpty ? "nessuna.\n" : "\n> " + note.replacingOccurrences(of: "\n", with: "\n> ") + "\n"
        return out
    }

    /// Testo sicuro dentro una stringa AppleScript tra virgolette: senza apici doppi né barre inverse.
    private static func scriptSafe(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: " ")
            .replacingOccurrences(of: "\"", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Titolo del brano (nome del file senza estensione) per i nomi dei Group Cue.
    private var songTitle: String {
        let raw = audioURL?.deletingPathExtension().lastPathComponent ?? "Brano"
        let title = Self.scriptSafe(raw)
        return title.isEmpty ? "Brano" : title
    }

    /// Nome del Group Cue principale di una luce (v4.13): `<Nome Luce> — <Titolo Brano>`.
    private func groupCueName(for label: String) -> String {
        let name = Self.scriptSafe(label)
        return (name.isEmpty ? "Luce" : name) + " — " + songTitle
    }

    private func fixtureSection(_ f: PatchedFixture, number: Int, total: Int) -> String {
        let p = f.profile
        var s = "### Luce \(number) di \(total): \(f.label) — \(p.modelName) (\(p.type.rawValue))\n"
        s += "- Universo \(f.universe), indirizzo DMX \(f.startAddress)–\(f.endAddress) (\(p.channelCount) canali)\n"
        s += "- Intestazione obbligatoria dello script: `=== SCRIPT \(number) di \(total) · \(f.label) ===`\n"
        s += "- Nome obbligatorio del Group Cue principale (timeline) di questa luce: `\(groupCueName(for: f.label))`\n\n"

        s += "Parametri QLab mappati (usa ESCLUSIVAMENTE questi nomi esatti):\n\n"
        s += "| Canale | DMX | Funzione | Parametro QLab |\n|---|---|---|---|\n"
        for (i, ch) in p.channels.enumerated() where !Self.hiddenRoles.contains(ch.role) {
            let qp = clean(ch.qlabParam).map { "`\($0)`" } ?? "— (non mappato: non usarlo)"
            let extra = (ch.role.isPixelRole || ch.name.isEmpty) ? "" : " (\(ch.name))"
            s += "| CH \(i + 1) | \(f.startAddress + i) | \(ch.role.label)\(extra) | \(qp) |\n"
        }
        s += "\nLegenda dei valori (solo numeri interi grezzi 0–255, niente decimali, niente nomi tra virgolette, niente unità come %, deg, hz, rpm):\n"
        s += legend(for: f)

        s += "\nScelte dell'utente per questa luce:\n"
        s += choices(for: f)
        return s
    }

    /// Esempio AppleScript con i parametri reali della prima luce.
    private func example(for f: PatchedFixture?, total: Int) -> String {
        let p = f?.profile
        func pn(_ r: ChannelRole, _ fallback: String) -> String { p.flatMap { param($0, r) } ?? fallback }
        let name = f?.label ?? "Luce"
        let dimmer = pn(.dimmer, "Beam.dimmer")
        var setup = ["\(dimmer) = 0"]
        var move: [String] = []
        if p?.hasChannel(.pan) ?? true { setup.append("\(pn(.pan, "Beam.pan")) = 128"); move.append("\(pn(.pan, "Beam.pan")) = 200") }
        if p?.hasChannel(.tilt) ?? true { setup.append("\(pn(.tilt, "Beam.tilt")) = 128"); move.append("\(pn(.tilt, "Beam.tilt")) = 90") }
        if p?.hasChannel(.panTiltSpeed) ?? false { setup.append("\(pn(.panTiltSpeed, "Beam.speed")) = 0") }
        if p?.hasChannel(.colorWheel) ?? false { setup.append("\(pn(.colorWheel, "Beam.color")) = 0") }
        if let p, p.hasChannel(.strobe), !config(for: f?.id ?? UUID()).strobePresent { setup.append("\(pn(.strobe, "Beam.strobe")) = \(QLabDMX.strobeOpen(p))") }
        if p?.hasChannel(.red) ?? false { setup.append("\(pn(.red, "Par.red")) = 0"); setup.append("\(pn(.green, "Par.green")) = 0"); setup.append("\(pn(.blue, "Par.blue")) = 0") }
        func joined(_ lines: [String]) -> String { lines.map { "\"\($0)\"" }.joined(separator: " & return & ") }

        // Ogni cue viene creato, impostato e poi spostato nel Group Cue principale (v4.13).
        func cue(_ title: String, pre: String, duration: String, command: String, comment: String) -> String {
            var c = "    -- \(comment)\n"
            c += "    make type \"Light\"\n"
            c += "    set newCue to last item of (selected as list)\n"
            c += "    set q name of newCue to \"\(title)\"\n"
            c += "    set pre wait of newCue to \(pre)\n"
            c += "    set duration of newCue to \(duration)\n"
            c += "    set command text of newCue to \(command)\n"
            c += "    set newCueID to uniqueID of newCue\n"
            c += "    move cue id newCueID to end of mainGroup\n"
            return c
        }

        var s = "```applescript\n"
        s += "-- === SCRIPT 1 di \(total) · \(name) ===\n"
        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    -- Group Cue principale di questa luce (timeline): contiene tutti i suoi cue\n"
        s += "    make type \"Group\"\n"
        s += "    set mainGroup to last item of (selected as list)\n"
        s += "    set mode of mainGroup to timeline\n"
        s += "    set q name of mainGroup to \"\(groupCueName(for: name))\"\n"
        s += "    set mainGroupID to uniqueID of mainGroup\n\n"
        s += cue("Setup iniziale", pre: "0.0", duration: "0.0", command: joined(setup), comment: "Setup iniziale (tempo 0.0)")
        s += "\n"
        s += cue("Intro - dimmer", pre: "12.0", duration: "2.0", command: "\"\(dimmer) = 120\"", comment: "Ingresso: dissolvenza morbida del dimmer a 12.0 s")
        if !move.isEmpty {
            s += "\n"
            s += cue("Movimento 1", pre: "12.0", duration: "4.0", command: joined(move), comment: "Movimento continuo: la durata arriva esattamente alla cue di movimento successiva (16.0 - 12.0 = 4.0)")
        }
        s += "\n"
        s += cue("Blackout", pre: "180.0", duration: "0.0", command: "\"\(dimmer) = 0\"", comment: "Fine brano: blackout")
        s += "end tell\n```\n"
        return s
    }

    private var genreName: String {
        let c = customGenre.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? "genere non specificato" : c
    }

    private var genreDescription: String {
        guard let g = genre else { return "non indicato" }
        return g == .custom ? "Altro — \(genreName)" : g.rawValue
    }

    /// Prompt tecnico completo per qualsiasi assistente IA.
    func buildPackage() -> String {
        // 4.20: le note delle luci (editor con debounce di 1,2 s) entrano nel pacchetto anche se appena digitate.
        TextBufferHub.shared.flushAll()
        let fixtures = selectedFixtures
        let n = fixtures.count
        var s = "# Richiesta: script QLab 5 per una scaletta luci sincronizzata alla musica\n\n"

        s += "## 1. Traccia audio\n"
        s += "- File: \(audioURL?.lastPathComponent ?? "(nessuna traccia caricata)")\n"
        if let a = analysis {
            s += "- Durata totale: \(QLabTime.format(a.duration)) (\(QLabTime.seconds(a.duration)) s)\n"
            s += "- BPM stimato: \(a.bpm.map { String(format: "%.1f", $0) } ?? "non rilevato")\n"
        } else if let p = player {
            s += "- Durata totale: \(QLabTime.format(p.duration)) (\(QLabTime.seconds(p.duration)) s)\n- BPM stimato: analisi non disponibile\n"
        }

        s += "- Genere musicale: \(genreDescription)\n"
        if let g = genre {
            s += "- Istruzione di stile: calibra velocità dei movimenti, frequenza dei cambi colore, stacchi (blackout) e uso dello strobo sullo stile tipico del genere «\(g == .custom ? genreName : g.rawValue)»: \(g == .custom ? genreName : g.style).\n"
        } else {
            s += "- Istruzione di stile: genere non indicato, deduci lo stile dalla musica (BPM ed energia delle sezioni).\n"
        }

        s += "\n## 2. Cronologia degli eventi musicali\n"
        s += "Tutti i tempi partono da 00:00.00 all'inizio della traccia. Formato `MM:SS.cc` e secondi.\n\n"
        s += "| Tipo | Tempo MM:SS.cc | Secondi | Etichetta / energia |\n|---|---|---|---|\n"
        struct Row { var t: Double; var kind: String; var text: String }
        // Dalla 4.2 l'elenco è quello dei marker (automatici + personalizzati) con le eventuali modifiche dell'utente.
        let rows: [Row] = markers.map {
            let kind: String
            switch $0.kind {
            case .manual: kind = "Marker personalizzato"
            case .section: kind = "Cambio sezione"
            case .peak: kind = "Picco energetico"
            }
            return Row(t: $0.time, kind: kind, text: $0.label)
        }
        if rows.isEmpty { s += "| — | — | — | nessun evento disponibile |\n" }
        for r in rows.sorted(by: { $0.t < $1.t }) {
            s += "| \(r.kind) | \(QLabTime.format(r.t)) | \(QLabTime.seconds(r.t)) | \(r.text) |\n"
        }
        if let a = analysis, let bpm = a.bpm, let first = a.beats.first {
            s += "\nGriglia dei beat: \(String(format: "%.1f", bpm)) BPM, primo beat a \(QLabTime.seconds(first)) s, un beat ogni \(String(format: "%.3f", 60 / bpm)) s.\n"
        }

        s += "\n## 3. Luci coinvolte (N = \(n)): elenco numerato da 1 a \(n)\n"
        if fixtures.isEmpty { s += "Nessuna luce selezionata.\n" }
        for (i, f) in fixtures.enumerated() { s += "\n" + fixtureSection(f, number: i + 1, total: n) }

        let anyMover = fixtures.contains { $0.profile.hasChannel(.pan) || $0.profile.hasChannel(.tilt) }
        let anyDiscrete = fixtures.contains { $0.profile.hasChannel(.colorWheel) || $0.profile.hasChannel(.gobo) || $0.profile.hasChannel(.prism) }
        let anyPrism = fixtures.contains { $0.profile.hasChannel(.prism) }

        s += "\n## 4. Formato di risposta e regole (QLab 5)\n"
        s += "Restituisci **esattamente \(n) script AppleScript per QLab 5**, completamente separati e numerati da 1 a \(n): uno per ciascuna delle \(n) luci elencate sopra, nello stesso ordine, ciascuno in un proprio blocco di codice. "
        s += "Ogni script è preceduto dalla riga di intestazione indicata per quella luce e contiene solo codice, pronto da incollare in uno Script Cue distinto. "
        s += "Non unire le luci in un solo script, non saltarne nessuna. Rispetta alla lettera le «Scelte dell'utente» di ogni luce (colori, strobo, gobo, prisma, pixel, indicazioni extra). "
        s += "Ogni script crea da solo il proprio Group Cue in modalità timeline (nome indicato per ciascuna luce) e vi inserisce TUTTI i cue di quella luce.\n\n"

        var rules: [String] = []
        rules.append("**Sintassi AppleScript obbligatoria.** Ogni script inizia con `tell application id \"com.figure53.QLab.5\" to tell front workspace` e termina con `end tell`. Crea ogni cue con `make type \"Light\"` seguito da `set newCue to last item of (selected as list)`. Imposta nome, tempo dall'inizio della traccia e durata della transizione con `set q name of newCue to \"…\"`, `set pre wait of newCue to <secondi>` e `set duration of newCue to <secondi>`. Scrivi i comandi luce dentro `set command text of newCue to \"ParametroQLab = ValoreIntero\" & return & \"ParametroQLab2 = ValoreIntero2\"`: senza `set light`, senza virgolette attorno al parametro e senza `in X seconds`.")
        rules.append("**Group Cue principale obbligatorio, in modalità timeline.** Ogni script, come primissima operazione dentro il `tell`, crea il Group Cue della luce: `make type \"Group\"`, `set mainGroup to last item of (selected as list)`, `set mode of mainGroup to timeline`, `set q name of mainGroup to \"<Nome Luce> — <Titolo Brano>\"` (usa ESATTAMENTE il nome indicato per quella luce nella sezione 3) e `set mainGroupID to uniqueID of mainGroup`. Poi TUTTI i cue di controllo di quella luce (setup, movimenti, colori, dimmer, strobo, blackout) vanno DENTRO quel gruppo: dopo aver impostato ogni cue scrivi `set newCueID to uniqueID of newCue` e `move cue id newCueID to end of mainGroup`. Nessun cue resta fuori dal gruppo. In un gruppo timeline il `pre wait` di ogni cue interno è in secondi dall'inizio del gruppo, cioè dall'inizio della traccia: non impostare alcun `pre wait` sul gruppo stesso.")
        rules.append("**Solo numeri interi 0–255.** Tutti i valori sono interi grezzi da `0` a `255`, nelle legende della sezione 3. Nessun decimale, nessun nome di colore, nessuna unità (%, deg, hz, rpm). Usa solo i Parametri QLab presenti nelle tabelle della rispettiva luce.")
        if anyMover {
            rules.append("**Movimento continuo (solo fixture con Pan/Tilt).** Imposta Speed a `0` nel setup iniziale e crea una catena continua: la `duration` di ogni cue di movimento coincide esattamente con l'intervallo fino alla cue di movimento successiva (`next_pre_wait - current_pre_wait`), così la luce non resta mai ferma.")
        }
        var scatti = "**Scatti e dissolvenze.** "
        if anyDiscrete {
            scatti += "Sui canali discreti (Color Wheel, Gobo, Prism) usa sempre cue dedicate con `set duration of newCue to 0.0` allo stesso `pre wait` della cue di movimento, per evitare passaggi lenti su colori o gobo intermedi. "
        }
        if fixtures.contains(where: { $0.profile.hasColorScroll }) {
            scatti += "Il Color Scroll (valori delle zone indicate nella legenda della luce: rotazione oraria CW o antioraria CCW, solo sui colori coinvolti) è un cambio colori automatico continuo: per usarlo basta UNA cue con `duration` 0.0 sul valore scelto; la ruota prosegue da sola finché una cue successiva non riporta il canale a un valore fisso. Non simulare il ciclo con tante cue. "
        }
        if fixtures.contains(where: { $0.profile.hasChannel(.gobo) && ($0.profile.activeGoboScroll != nil || !$0.profile.goboShakes.isEmpty) }) {
            scatti += "L'oscillazione del gobo e l'alternanza gobo automatica (intervalli indicati nella legenda della luce) sono effetti continui: bastano UNA cue con `duration` 0.0 sul valore scelto e il gobo prosegue da solo finché una cue successiva non riporta il canale a un valore fisso; per la velocità usa le tabelle della legenda. "
        }
        scatti += "Sui canali continui (Dimmer, Red, Green, Blue, White e pixel) alterna scatti istantanei (`duration` = 0.0) sui colpi ritmici e dissolvenze fluide (`duration` > 0) sulle transizioni morbide."
        rules.append(scatti)
        if fixtures.contains(where: { $0.profile.hasChannel(.dimmer) && $0.profile.dimmerRanges != nil }) {
            rules.append("**Dimmer con intervalli (non lineare).** Le luci il cui Dimmer ha intervalli «Spenta» e «Aumenta» NON seguono la scala lineare 0–255: ogni indicazione di dimmer in queste istruzioni (`90`–`150`, `255`, `25`–`30`, ecc.) va letta come percentuale (valore ÷ 255) e convertita nel valore DMX con la tabella percentuale → valore della legenda di quella luce. Per il blackout usa il valore dell'intervallo «Spenta»; non usare mai valori dell'intervallo «Spenta» quando serve luce.")
        }
        var dyn = "**Alta dinamica e contrasto musicale.** Scala dimmer"
        dyn += anyPrism ? ", prisma" : ""
        dyn += " ed escursione dei movimenti sull'energia delle sezioni: Intro e Strofe calme → dimmer `90`–`150`"
        dyn += anyPrism ? ", prisma `0`" : ""
        dyn += ", cambi ampi ogni 3–5 secondi; Ritornelli e Picchi → dimmer `255`"
        dyn += anyPrism ? ", prisma attivo se presente" : ""
        dyn += ", cambi e movimenti ogni 1–2 beat. Inserisci un «respiro» di 1 beat (dimmer `25`–`30`) immediatamente prima dei picchi e dei ritornelli principali, per massimizzare l'impatto dell'ingresso."
        rules.append(dyn)
        if fixtures.contains(where: { $0.profile.hasChannel(.strobe) }) {
            rules.append("**Strobo.** Dove lo strobo è «ASSENTE» il parametro Strobe resta rigorosamente al valore dell'intervallo «Strobo spento (Open)» indicato per quella luce, in ogni cue. Dove è «PRESENTE» usa i valori DMX già calcolati, senza rifare i conti e senza mai entrare nell'intervallo Open per lampeggiare.")
        }
        rules.append("**Inizio e chiusura.** Inizia a `0.0` con una cue di setup iniziale completo (tutti i parametri usati dalla luce) e chiudi a fine brano con una cue di blackout (dimmer `0`, oppure RGB/RGBW a `0`).")
        for (i, r) in rules.enumerated() { s += "\(i + 1). \(r)\n" }

        s += "\nEsempio della struttura esatta di uno script:\n"
        s += example(for: fixtures.first, total: n)
        return s
    }

    func copyPackage() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildPackage(), forType: .string)
        statusMessage = "Pacchetto copiato negli appunti (\(selectedFixtures.count) luci)."
    }

    /// Salva il pacchetto come file di testo.
    func savePackage() {
        let panel = NSSavePanel()
        panel.title = "Salva pacchetto per IA"
        panel.prompt = "Salva"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Pacchetto QLab - \(audioURL?.deletingPathExtension().lastPathComponent ?? "ArtNet Stage").txt"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try buildPackage().write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Pacchetto salvato: \(url.lastPathComponent)"
        } catch {
            statusMessage = "Salvataggio non riuscito: \(error.localizedDescription)"
        }
    }
}
