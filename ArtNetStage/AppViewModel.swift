import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

enum PanelSection: String, CaseIterable, Identifiable {
    case network = "Rete"
    case patch = "Catena"
    case fixtures = "Luci"
    case stage = "Palco"
    case monitor = "DMX"
    case qlab = "QLab"

    var id: String { rawValue }

    /// Le 5 schede della finestra principale, sempre affiancate alla viewport 3D (4.6). `qlab` non è più una scheda:
    /// vive nella finestra «ArtNet Stage — QLab»; il caso resta solo per tema e sfondo di quella finestra.
    static let mainTabs: [PanelSection] = [.network, .patch, .fixtures, .stage, .monitor]
}

/// Identificatori e titolo della finestra QLab indipendente (4.6).
enum QLabWindow {
    static let id = "qlab-window"
    static let title = "ArtNet Stage — QLab"
}

/// Coordinatore dell'applicazione (MVVM): possiede i servizi, li tiene sincronizzati
/// e gestisce il salvataggio/apertura della scena come file `.artnetstage`.
final class AppViewModel: ObservableObject {
    /// Scheda attiva. Statistiche Art-Net verso la UI a pieno ritmo solo con Rete o DMX in primo piano (4.4: nessun
    /// sink Combine in init(); `didSet` non scatta durante l'inizializzazione).
    @Published var section: PanelSection = .network {
        didSet {
            guard section != oldValue else { return }
            server.statsActive = (section == .network || section == .monitor)
        }
    }

    /// File della scena corrente (nil = scena non ancora salvata).
    @Published private(set) var currentFileURL: URL?
    /// Ci sono modifiche non salvate rispetto al file (o alla scena iniziale).
    @Published private(set) var isDirty = false

    let dmx: DMXStore
    let patch: PatchManager
    let server: ArtNetServer
    let stage: StageController
    let scene: SceneModel
    /// Cronologia annulla/ripristina (⌘Z / ⇧⌘Z).
    let history: SceneHistory
    /// Scheda QLab (v4.0): analisi audio, suggerimenti, script e simulazione.
    let qlab: QLabSyncModel

    /// Schermata di avvio (4.7): visibile all'apertura dell'app (non si riapre più l'ultimo lavoro da sola) e riapribile da
    /// File → «Schermata di Avvio…». Stato di sola interfaccia: non rende il file «Modificato».
    @Published var showLauncher: Bool = true
    /// Progetti recenti mostrati nella schermata di avvio.
    let recents = RecentProjectsStore()

    /// Finestra «ArtNet Stage — QLab» (4.6), se aperta: la imposta la vista della finestra. Non pubblicata: serve solo a
    /// sapere quale finestra ha il focus (⌫ / Canc eliminano il marker selezionato quando è questa).
    weak var qlabWindow: NSWindow?

    /// La vista della finestra QLab comunica la sua `NSWindow` (4.19): da qui in poi la finestra viene nascosta, non distrutta,
    /// quando la si chiude, così riaprirla è istantaneo.
    func qlabWindowAttached(_ window: NSWindow?) {
        qlabWindow = window
        guard let window else { return }
        qlabKeeper.onHide = { [weak self] in self?.qlab.stop() }          // chiudendo la finestra l'audio si ferma, come prima
        qlabKeeper.attach(window)
    }

    /// Mostra la finestra QLab: se è già in memoria (nascosta con la X) la riporta in primo piano, altrimenti la crea.
    /// 4.25: la finestra nasce solo da qui, cioè dal pulsante «QLab» (nessuna pre-inizializzazione all'apertura dei progetti).
    func showQLabWindow(open: () -> Void) {
        if let w = qlabWindow {
            qlabKeeper.reveal(w)
            return
        }
        open()
    }

    /// Porta in primo piano la finestra principale (Stage 3D), senza ridimensionarla.
    func showMainWindow() {
        guard let w = AppDelegate.mainWindow else { return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
    }

    /// Pulsante «Orto» della barra viste: proiezione ortogonale in Frontale / Laterale / Superiore.
    @Published var isOrthographic: Bool = false {
        didSet { if isOrthographic != oldValue { stage.setOrthographic(isOrthographic) } }
    }

    /// «Test» nella viewport (4.5): override temporaneo di rendering (colori e movimenti casuali su tutte le luci) più
    /// macchina del fumo. Fuori dal test il fumo resta spento.
    /// Non è dato di progetto: non passa dal DMX, non entra nella cronologia annulla/ripristina e non rende il file «Modificato».
    @Published var isTestActive: Bool = false {
        didSet { if isTestActive != oldValue { stage.setLightTest(isTestActive) } }
    }

    /// Anteprima live di un singolo canale nella scheda Luci (4.18): il faro in vista 3D si comporta come se quel canale
    /// ricevesse il valore scelto, gli altri a riposo (fascio bianco). Come «Test», non è dato di progetto: non passa dal DMX,
    /// non entra nella cronologia annulla/ripristina e non rende il file «Modificato». `nil` = stato DMX reale.
    ///
    /// 4.19: lo stato sta nel sub-store `previewStore` (osservato solo dai controlli «Anteprima»), non più in un `@Published`
    /// del ViewModel: lo slider, che cambia valore a ogni movimento del mouse, non ridisegna più le schede.
    let previewStore = ChannelPreviewStore()

    /// Accesso comodo (non osservabile) all'anteprima corrente: leggere o azzerare l'anteprima non fa ridisegnare nessuna vista.
    var channelPreview: ChannelPreview? {
        get { previewStore.current }
        set { previewStore.current = newValue }
    }

    // MARK: - Cancellazione con Backspace / Canc (v3.0)

    private var keyMonitor: Any?

    /// Installa (una sola volta) il monitor della tastiera: ⌫ (keyCode 51) o Canc (keyCode 117) rimuovono l'elemento
    /// selezionato (oggetto 3D o fixture). Non agisce se si sta scrivendo in un campo di testo, se c'è un pannello
    /// modale o se sono premuti ⌘ ⌥ ⌃ ⇧.
    /// Rimuove il monitor della tastiera (⌫ / Canc / Spazio): chiamato quando la finestra principale scompare.
    func removeDeleteKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    func installDeleteKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 51 || event.keyCode == 117 || event.keyCode == 49 else { return event }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            guard NSApp.modalWindow == nil, let window = NSApp.keyWindow, !(window is NSPanel) else { return event }
            // Un campo di testo ha il focus: il tasto serve a cancellare il testo / scrivere lo spazio (il field editor
            // di TextField e TextEditor è un NSText).
            if window.firstResponder is NSText { return event }
            if event.keyCode == 49 {
                // 4.10: Barra Spaziatrice = Play / Pausa della traccia, solo nella finestra QLab e fuori dai campi di testo.
                guard !event.isARepeat, window === self.qlabWindow, self.qlab.canPlay else { return event }
                self.qlab.togglePlay()
                return nil
            }
            return self.deleteSelectedElement() ? nil : event
        }
    }

    /// Rimuove l'elemento selezionato: la modifica passa dal modello, quindi entra in Annulla/Ripristina (⌘Z)
    /// e rende il documento «Modificato». Restituisce `false` se non c'era nulla da rimuovere.
    @discardableResult
    func deleteSelectedElement() -> Bool {
        if showLauncher { return false }           // schermata di avvio in primo piano: nessuna cancellazione sotto
        // Finestra QLab in primo piano: ⌫ / Canc eliminano il marker selezionato sulla waveform (4.2 / 4.6).
        if let w = NSApp.keyWindow, w === qlabWindow { return qlab.deleteSelectedMarker() }
        guard let id = scene.selectedEntityID else { return false }
        if scene.objects.contains(where: { $0.id == id }) {
            scene.removeObject(id)
            return true
        }
        if patch.patched.contains(where: { $0.id == id }) {
            patch.remove(id)
            scene.selectedEntityID = nil
            return true
        }
        return false
    }

    /// `true` se ci sono modifiche non salvate (alimenta l'etichetta «Modificato» / «Salvato» nel footer).
    var hasUnsavedChanges: Bool { isDirty }

    // Trascinamento Gumball di una luce: la scena 3D si aggiorna a ogni movimento del mouse (anteprima),
    // il modello dati e le viste SwiftUI a ~30 Hz e al rilascio, così il cursore non aspetta mai l'interfaccia.
    private var liveFixture: PatchedFixture?
    private var liveFlushWork: DispatchWorkItem?

    private var bag = Set<AnyCancellable>()
    private var ignoreDirty = false

    // MARK: Stato del salvataggio asincrono (4.19)

    /// Contatore delle modifiche dell'utente (non pubblicato): cresce a ogni modifica al progetto. Confrontato con la
    /// revisione dello snapshot salvato dice se, mentre il file veniva scritto in background, l'utente ha modificato altro.
    private var editRevision = 0
    /// Revisione più recente già scritta su disco.
    private var savedRevision = 0
    /// Cambia a ogni «Nuovo» / «Apri»: un salvataggio che termina dopo un cambio di progetto non tocca il progetto nuovo.
    private var projectGeneration = 0
    /// Numero progressivo degli snapshot salvati: un file non viene mai sovrascritto da uno snapshot più vecchio.
    private var saveSequence = 0
    /// Salvataggi in corso in background.
    private var activeSaves = 0
    /// 4.37: vero per circa due secondi dopo un salvataggio riuscito (conferma visiva «Salvato», `SavedFlashBadge`).
    @Published private(set) var savedFlash = false
    private var savedFlashToken = 0
    /// File scelto con «Salva con nome» il cui salvataggio non è ancora terminato (un secondo ⌘S non riapre il pannello).
    private var pendingSaveURL: URL?
    /// Un salvataggio è in corso in background (il footer mostra «Salvataggio…»).
    @Published private(set) var isSaving = false

    /// Finestra QLab pre-inizializzata (4.19): resta in memoria anche quando è chiusa.
    let qlabKeeper = QLabWindowKeeper()

    init() {
        let dmx = DMXStore()
        let patch = PatchManager()
        let server = ArtNetServer(dmx: dmx)
        let stage = StageController(dmx: dmx)
        let scene = SceneModel()
        self.dmx = dmx
        self.patch = patch
        self.server = server
        self.stage = stage
        self.scene = scene
        self.history = SceneHistory(patch: patch, scene: scene, server: server)
        self.qlab = QLabSyncModel(patch: patch, scene: scene)

        // 4.19: l'anteprima di un canale arriva alla scena 3D dal suo sub-store, senza passare da SwiftUI.
        previewStore.onChange = { [weak stage] preview in stage?.setChannelPreview(preview) }

        // Le nuove luci nascono dentro le dimensioni attuali del palco.
        patch.stageProvider = { [weak scene] in scene?.stage ?? StageConfig() }

        // Se l'utente cambia altezza/profondità, le luci appese alle americane restano ancorate.
        scene.onStageEdited = { [weak patch] old, new in
            patch?.reanchor(from: old, to: new)
        }

        // Click nella vista 3D → selezione condivisa + apertura del pannello corrispondente.
        stage.onPick = { [weak self] id in
            self?.pick(id)
        }

        // Gumball 3D: i valori trascinati scrivono direttamente nel modello (anche i campi numerici della sidebar).
        stage.onGizmoTranslate = { [weak self] id, axis, value in
            self?.gizmoTranslate(id, axis: axis, value: value)
        }
        stage.onGizmoRotate = { [weak self] id, axis, value in
            self?.gizmoRotate(id, axis: axis, value: value)
        }
        // Un trascinamento del Gumball è un solo passo di cronologia, chiuso al rilascio del mouse.
        let history = self.history
        stage.onGizmoDragBegan = { history.beginHold() }
        stage.onGizmoDragEnded = { [weak self] in
            self?.finishLiveFixtureDrag()          // l'ultimo valore entra nel modello prima di chiudere il passo di cronologia
            history.endHold()
        }

        server.statsActive = (section == .network || section == .monitor)

        // Ogni modifica alla patch o a Net/SubNet aggiorna scena 3D e universi dichiarati nell'ArtPollReply.
        Publishers.CombineLatest3(patch.$patched, server.$net, server.$subNet)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fixtures, net, subNet in
                self?.apply(fixtures: fixtures, net: net, subNet: subNet)
            }
            .store(in: &bag)

        // Palco, oggetti e selezione → scena 3D.
        scene.$stage
            .sink { [weak stage] value in stage?.setStage(value) }
            .store(in: &bag)
        scene.$objects
            .sink { [weak self] value in
                self?.stage.setObjects(value)
                // Le luci agganciate a uno stativo seguono i suoi spostamenti, rotazioni e misure.
                self?.patch.reattach(objects: value)
            }
            .store(in: &bag)
        Publishers.CombineLatest3(scene.$ambientLevel, scene.$beamMaster, scene.$spotLevel)
            .sink { [weak stage] ambient, master, spot in stage?.setBrightness(ambient: ambient, master: master, spot: spot) }
            .store(in: &bag)
        scene.$selectedEntityID
            .removeDuplicates()
            .sink { [weak stage] id in stage?.setSelection(id) }
            .store(in: &bag)

        // Qualsiasi modifica a patch, palco o oggetti segna la scena come "modificata".
        // Le emissioni iniziali dei publisher (alla sottoscrizione) non sono modifiche dell'utente: vengono ignorate
        // con `ignoreDirty`, così in init() `isDirty` non viene mai assegnato.
        ignoreDirty = true
        // 4.9: elenco esplicito di `AnyPublisher<Void, Never>` (una riga per publisher) invece di un'unica espressione
        // gigante, così il type-checker compila subito. Raggruppati in MergeMany separati (scena e QLab).
        var scenePart: [AnyPublisher<Void, Never>] = []
        var qlabPart: [AnyPublisher<Void, Never>] = []
        scenePart.append(Self.trigger(patch.$patched))
        scenePart.append(Self.trigger(patch.$library))
        scenePart.append(Self.trigger(server.$net))
        scenePart.append(Self.trigger(server.$subNet))
        scenePart.append(Self.trigger(scene.$stage))
        scenePart.append(Self.trigger(scene.$objects))
        scenePart.append(Self.trigger(scene.$ambientLevel))
        scenePart.append(Self.trigger(scene.$beamMaster))
        scenePart.append(Self.trigger(scene.$spotLevel))
        qlabPart.append(Self.trigger(qlab.$audioURL))
        qlabPart.append(Self.trigger(qlab.$markers))
        qlabPart.append(Self.trigger(qlab.$selected))
        qlabPart.append(Self.trigger(qlab.$hints))
        qlabPart.append(Self.trigger(qlab.$positions))
        qlabPart.append(Self.trigger(qlab.$lightConfigs))
        qlabPart.append(Self.trigger(qlab.$genre))
        qlabPart.append(Self.trigger(qlab.$customGenre))
        qlabPart.append(Self.trigger(qlab.$lyrics))
        qlabPart.append(Self.trigger(qlab.teleprompter.$stage))
        qlabPart.append(Self.trigger(qlab.teleprompter.$fontSize))
        qlabPart.append(Self.trigger(qlab.$textMarkers))
        qlabPart.append(Self.trigger(qlab.$regions))
        qlabPart.append(Self.trigger(qlab.teleprompter.$lead))
        qlabPart.append(Self.trigger(qlab.teleprompter.$text))
        qlabPart.append(Self.trigger(qlab.teleprompter.$color))
        qlabPart.append(Self.trigger(qlab.teleprompter.$screen))
        qlabPart.append(Self.trigger(qlab.teleprompter.$stageMode))
        qlabPart.append(Self.trigger(qlab.teleprompter.$annotations))
        qlabPart.append(Self.trigger(qlab.teleprompter.$textFormat))
        qlabPart.append(Self.trigger(qlab.teleprompter.$annotationsFormat))
        // 4.25: testo + accordi (caselle sorgente, stili, interlinea, risultato modificato a mano).
        qlabPart.append(Self.trigger(qlab.teleprompter.$lyricsText))
        qlabPart.append(Self.trigger(qlab.teleprompter.$chordsText))
        qlabPart.append(Self.trigger(qlab.teleprompter.$lyricsFamily))
        qlabPart.append(Self.trigger(qlab.teleprompter.$chordsFamily))
        qlabPart.append(Self.trigger(qlab.teleprompter.$chordsSize))
        qlabPart.append(Self.trigger(qlab.teleprompter.$chordsColor))
        qlabPart.append(Self.trigger(qlab.teleprompter.$pairSpacing))
        qlabPart.append(Self.trigger(qlab.teleprompter.$resultEdited))
        qlabPart.append(Self.trigger(qlab.teleprompter.$textBackground))
        qlabPart.append(Self.trigger(qlab.teleprompter.$holdLastText))
        // 4.33: marker MIDI e configurazione Kemper / CQ-20B (cambiano il file del progetto).
        qlabPart.append(Self.trigger(qlab.$midiMarkers))
        qlabPart.append(Self.trigger(qlab.$midiSetup))
        qlabPart.append(Self.trigger(qlab.$fogMarkers))
        qlabPart.append(Self.trigger(qlab.$fogDefaultDuration))
        qlabPart.append(Self.trigger(qlab.$fogDefaultRelay))
        let dirtyTriggers: [AnyPublisher<Void, Never>] = [
            Publishers.MergeMany(scenePart).eraseToAnyPublisher(),
            Publishers.MergeMany(qlabPart).eraseToAnyPublisher()
        ]
        let dirtySource: AnyPublisher<Void, Never> = Publishers.MergeMany(dirtyTriggers).eraseToAnyPublisher()
        dirtySource
            .sink { [weak self] _ in
                guard let self, !self.ignoreDirty else { return }
                self.editRevision &+= 1
                // 4.19: `@Published` notifica anche se il valore non cambia: assegnare `true` a ogni modifica ridisegnava
                // tutte le viste che osservano il ViewModel a ogni carattere confermato o passo di trascinamento.
                if !self.isDirty { self.isDirty = true }
            }
            .store(in: &bag)
        ignoreDirty = false

        // 4.4: il nodo Art-Net NON parte da qui. `ContentView` chiama `startServicesWhenReady()` quando la finestra è
        // comparsa (vedi sotto): init() non apre socket, non avvia timer e non pubblica modifiche.
    }

    /// Trasforma qualsiasi publisher in un semplice «qualcosa è cambiato» (tipo esplicito, nessuna inferenza lunga).
    private static func trigger<P: Publisher>(_ publisher: P) -> AnyPublisher<Void, Never> where P.Failure == Never {
        publisher.map { _ -> Void in () }.eraseToAnyPublisher()
    }

    // MARK: - Avvio dei servizi di rete (v4.4)

    private var servicesRequested = false

    /// Avvia il nodo Art-Net (scansione interfacce, statistiche, socket UDP su coda di background) un istante DOPO la
    /// comparsa dell'interfaccia principale. Chiamabile più volte: parte una sola volta.
    func startServicesWhenReady() {
        guard !servicesRequested else { return }
        servicesRequested = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.server.begin()
        }
    }

    private var lastDeclaredUniverses: [Int]?

    /// Anteprima immediata in 3D + scrittura del modello con cadenza limitata.
    private func commitLive(_ f: PatchedFixture) {
        liveFixture = f
        stage.previewFixture(f)
        guard liveFlushWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.liveFlushWork = nil
            self?.flushLiveFixture()
        }
        liveFlushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.033, execute: work)
    }

    private func flushLiveFixture() {
        guard let f = liveFixture, let i = patch.patched.firstIndex(where: { $0.id == f.id }) else { return }
        if patch.patched[i] != f { patch.patched[i] = f }
    }

    private func finishLiveFixtureDrag() {
        liveFlushWork?.cancel()
        liveFlushWork = nil
        flushLiveFixture()
        liveFixture = nil
    }

    private func apply(fixtures: [PatchedFixture], net: Int, subNet: Int) {
        let base = ((net & 0x7F) << 8) | ((subNet & 0x0F) << 4)
        var fixtures = fixtures
        // Durante il trascinamento la luce mostra sempre l'ultima anteprima, mai un valore del modello più vecchio.
        if let live = liveFixture, let i = fixtures.firstIndex(where: { $0.id == live.id }) { fixtures[i] = live }
        stage.setFixtures(fixtures, portBase: base)
        // Gli universi dichiarati cambiano di rado: durante il trascinamento di una luce non si ricostruisce la configurazione del nodo.
        let universes = Set(fixtures.map(\.universe)).sorted()
        if universes != lastDeclaredUniverses {
            lastDeclaredUniverses = universes
            server.setPatchedUniverses(universes)
        }
    }

    // MARK: - Titolo e informazioni

    var fileDisplayName: String {
        currentFileURL?.deletingPathExtension().lastPathComponent ?? "Senza titolo"
    }

    var windowTitle: String {
        "\(AppInfo.name) — \(fileDisplayName)\(isDirty ? " — modificato" : "")"
    }

    func showAbout() {
        let credits = NSAttributedString(
            string: "\(AppInfo.name) \(AppInfo.version)\nNodo Art-Net virtuale e visualizzatore 3D per testare show luci senza luci fisiche.\nFormato scene: .\(ProjectFileType.fileExtension)",
            attributes: [.font: NSFont.systemFont(ofSize: 11)]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.name,
            .applicationVersion: AppInfo.version,
            .version: AppInfo.build,
            .credits: credits
        ])
    }

    // MARK: - Selezione

    /// Selezione proveniente dalla vista 3D: aggiorna lo stato condiviso e porta in primo piano la lista giusta.
    private func pick(_ id: UUID?) {
        scene.selectedEntityID = id
        guard let id else { return }
        if patch.patched.contains(where: { $0.id == id }) {
            section = .patch
        } else if scene.objects.contains(where: { $0.id == id }) {
            section = .stage
        }
    }

    // MARK: - Gumball

    /// Nuova coordinata di una fixture o di un oggetto (asse 0 = X, 1 = Y altezza sul palco, 2 = Z).
    /// Spostare a mano una luce agganciata a uno stativo la stacca dallo stativo.
    private func gizmoTranslate(_ id: UUID, axis: Int, value: Double) {
        guard value.isFinite else { return }
        if let i = patch.patched.firstIndex(where: { $0.id == id }) {
            // Una sola scrittura per evento di trascinamento (una sola notifica ai modelli e alla scena 3D),
            // con il valore esatto del cursore: nessun arrotondamento.
            var f = (liveFixture?.id == id ? liveFixture : nil) ?? patch.patched[i]
            switch axis {
            case 0: f.x = value
            case 1: f.y = value
            default: f.z = value
            }
            if f.mountedOn != nil {
                f.mountedOn = nil
                f.mountSlot = nil
            }
            commitLive(f)
        } else if let i = scene.objects.firstIndex(where: { $0.id == id }) {
            switch axis {
            case 0: scene.objects[i].x = value
            case 1: scene.objects[i].y = value
            default: scene.objects[i].z = value
            }
        }
    }

    /// Nuovo angolo in gradi. Arco verde (1) = orientamento base (yaw); arco rosso (0) = tilt della luce /
    /// inclinazione dell'oggetto; arco blu (2) = pan della luce / rollio dell'oggetto.
    private func gizmoRotate(_ id: UUID, axis: Int, value: Double) {
        guard value.isFinite else { return }
        if let i = patch.patched.firstIndex(where: { $0.id == id }) {
            var f = (liveFixture?.id == id ? liveFixture : nil) ?? patch.patched[i]
            switch axis {
            case 0: f.staticTilt = value
            case 1:
                f.yaw = value
                if f.mountedOn != nil {
                    f.mountedOn = nil
                    f.mountSlot = nil
                }
            default: f.staticPan = value
            }
            commitLive(f)
        } else if let i = scene.objects.firstIndex(where: { $0.id == id }) {
            switch axis {
            case 0: scene.objects[i].pitch = value
            case 1: scene.objects[i].yaw = value
            default: scene.objects[i].roll = value
            }
        }
    }

    // MARK: - Annulla / Ripristina

    /// Campo di testo modificabile con il focus nella finestra in primo piano: il field editor di un `TextField` oppure
    /// l'`NSTextView` di un `TextEditor` (anche dentro un popover). Dalla 4.16 vale anche per i `TextEditor`, che non
    /// sono field editor.
    private var editingTextView: NSTextView? {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable else { return nil }
        return tv
    }

    /// La finestra QLab è quella attiva, anche quando a tenere il focus è un suo popover (editor di regione o di marker).
    private var isQLabWindowActive: Bool {
        guard let q = qlabWindow else { return false }
        return NSApp.keyWindow === q || NSApp.mainWindow === q
    }

    /// ⌘Z. Se si sta scrivendo in un campo di testo, annulla prima la digitazione (undo nativo del testo). Altrimenti, con
    /// la finestra QLab in primo piano annulla l'ultima azione della finestra QLab (marker, regioni, luci, parametri);
    /// nella finestra principale annulla l'ultima modifica alla scena.
    func performUndo() {
        if let tv = editingTextView, let um = tv.undoManager, um.canUndo {
            um.undo()
        } else if isQLabWindowActive {
            undoQLab()
        } else {
            history.undo()
        }
    }

    /// ⇧⌘Z: stessa precedenza di `performUndo`.
    func performRedo() {
        if let tv = editingTextView, let um = tv.undoManager, um.canRedo {
            um.redo()
        } else if isQLabWindowActive {
            redoQLab()
        } else {
            history.redo()
        }
    }

    /// Annulla l'ultima azione della finestra QLab (pulsante in alto, oppure ⌘Z quando il testo non ha più nulla da annullare).
    func undoQLab() {
        runQLabHistory { $0.undo() }
    }

    /// Ripristina l'azione della finestra QLab appena annullata.
    func redoQLab() {
        runQLabHistory { $0.redo() }
    }

    /// Esegue un passo di cronologia QLab. Se un campo di testo ha il focus, prima lo rilascia (la bozza viene scritta nel
    /// modello) e solo dopo un attimo applica l'istantanea, così il campo non riscrive un valore vecchio.
    private func runQLabHistory(_ action: @escaping (QLabHistory) -> Void) {
        let qlabHistory = qlab.history
        if let window = NSApp.keyWindow, let tv = window.firstResponder as? NSTextView, tv.isEditable {
            _ = window.makeFirstResponder(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { action(qlabHistory) }
        } else {
            action(qlabHistory)
        }
    }

    // MARK: - File di scena (.artnetstage)

    /// Fotografia dell'intero stato del progetto.
    func makeProject() -> ProjectFile {
        ProjectFile(
            format: ProjectFile.currentFormat,
            appVersion: AppInfo.version,
            savedAt: Date(),
            nodeName: server.shortName,
            net: server.net,
            subNet: server.subNet,
            stage: scene.stage,
            fixtures: patch.patched,
            library: patch.library,
            objects: scene.objects,
            camera: stage.cameraSnapshot(),
            ambientLevel: scene.ambientLevel,
            beamMaster: scene.beamMaster,
            spotLevel: scene.spotLevel,
            qlab: qlab.projectData
        )
    }

    /// ⌘S / ⇧⌘S dal monitor della tastiera (4.37): porta nel modello il testo ancora in digitazione, poi salva (⌘S: nel file corrente
    /// senza dialoghi, oppure «Salva con nome…» se il progetto è nuovo) o apre sempre «Salva con nome…» (⇧⌘S).
    func performSaveShortcut(saveAs: Bool) {
        TextBufferHub.shared.flushAll()
        perform(saveAs ? .saveAs : .save)
    }

    /// Mostra per un attimo la conferma «Salvato».
    private func flashSaved() {
        savedFlash = true
        savedFlashToken &+= 1
        let token = savedFlashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, self.savedFlashToken == token else { return }
            self.savedFlash = false
        }
    }

    /// Punto d'ingresso unico dei comandi file (4.17): lo usano il menu File (⌘O, ⌘S, ⇧⌘S) e i pulsanti dell'interfaccia
    /// (barra in alto, schermata di avvio). Prima chiude l'eventuale digitazione in corso, così il file contiene anche
    /// l'ultima frase scritta, poi esegue il comando.
    func perform(_ command: FileCommand) {
        commitPendingEdits { [weak self] in
            guard let self else { return }
            switch command {
            case .new: self.newProject()
            case .open: self.openProject()
            case .save: self.saveProject()
            case .saveAs: self.saveProjectAs()
            }
        }
    }

    /// I campi con bozza (`FastBufferedTextField`, `DecimalTextField`, editor di testo) scrivono nel modello dopo una breve pausa
    /// o quando perdono il focus: con ⌘S subito dopo aver digitato l'ultima parte non sarebbe ancora nel progetto da salvare.
    /// Se un campo di testo ha il focus lo rilascia (la bozza entra nel modello), esegue `action` dopo un attimo e rimette
    /// il cursore dov'era; senza campi in modifica esegue `action` subito.
    private func commitPendingEdits(then action: @escaping () -> Void) {
        // 4.19: prima di tutto le bozze dei campi di testo entrano subito nel modello (nessuna attesa del debounce).
        TextBufferHub.shared.flushAll()
        guard let window = NSApp.keyWindow,
              let editor = window.firstResponder as? NSTextView, editor.isEditable else {
            action()
            return
        }
        // Per un TextField il vero «campo» è l'NSTextField che ha l'editor come delegate; per un TextEditor è l'NSTextView stesso.
        let owner = editor.delegate as AnyObject?
        let target: NSResponder = (owner as? NSTextField) ?? editor
        let selection = editor.selectedRange()
        guard window.makeFirstResponder(nil) else {
            action()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak window] in
            action()
            // Se l'azione ha sostituito la vista (es. un altro progetto aperto) il campo non c'è più: niente da ripristinare.
            if let view = target as? NSView, view.window !== window { return }
            guard let window, window.isVisible, window.makeFirstResponder(target) else { return }
            if let restored = window.firstResponder as? NSTextView {
                let length = (restored.string as NSString).length
                if selection.location + selection.length <= length { restored.setSelectedRange(selection) }
            }
        }
    }

    /// Porta nel modello tutto ciò che si sta scrivendo (4.19): le bozze dei campi con debounce (`TextBufferHub`) e l'eventuale
    /// campo di testo ancora in modifica (`makeFirstResponder(nil)` ne conferma il valore).
    private func flushTextInput() {
        TextBufferHub.shared.flushAll()
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// Salva (⌘S): scrive nel file corrente, oppure apre "Salva con nome" se la scena non ha ancora un file.
    /// 4.19: la scrittura avviene in background (`Task.detached`); `blocking` serve solo prima di chiudere l'app o di sostituire
    /// il progetto, quando il file deve essere già su disco al ritorno della chiamata.
    func saveProject(blocking: Bool = false) {
        flushTextInput()
        if let url = currentFileURL ?? pendingSaveURL {
            write(to: url, blocking: blocking)
        } else {
            saveProjectAs(blocking: blocking)
        }
    }

    /// Salva con nome… (⇧⌘S) con il pannello nativo.
    func saveProjectAs(blocking: Bool = false) {
        flushTextInput()
        let panel = NSSavePanel()
        panel.title = "Salva con nome"
        panel.prompt = "Salva"
        panel.allowedContentTypes = [ProjectFileType.utType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(currentFileURL == nil ? "Nuova scena" : fileDisplayName).\(ProjectFileType.fileExtension)"
        if let dir = currentFileURL?.deletingLastPathComponent() { panel.directoryURL = dir }

        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != ProjectFileType.fileExtension {
            url.appendPathExtension(ProjectFileType.fileExtension)
        }
        write(to: url, blocking: blocking)
    }

    /// Apri… (⌘O) con il pannello nativo. Se la scena ha modifiche non salvate chiede prima se salvarle.
    func openProject() {
        guard confirmDiscardChanges(.open) else { return }
        let panel = NSOpenPanel()
        panel.title = "Apri progetto"
        panel.prompt = "Apri"
        panel.allowedContentTypes = [ProjectFileType.utType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url: url)
    }

    /// Nuovo progetto (4.7): scena pulita standard (palco predefinito, nessuna luce né oggetto, QLab vuoto).
    func newProject() {
        guard confirmDiscardChanges(.new) else { return }
        let blank = ProjectFile(
            format: ProjectFile.currentFormat,
            appVersion: AppInfo.version,
            savedAt: Date(),
            nodeName: nil,
            net: 0,
            subNet: 0,
            stage: StageConfig(),
            fixtures: [],
            library: nil,
            objects: [],
            camera: nil,
            ambientLevel: nil,
            beamMaster: nil,
            spotLevel: nil,
            qlab: nil
        )
        apply(blank)
        stage.setPreset(.threeQuarter)
        history.reset()
        projectGeneration &+= 1
        savedRevision = editRevision
        pendingSaveURL = nil
        currentFileURL = nil
        isDirty = false
        showLauncher = false
    }

    /// Apre un progetto recente (ritrova il file anche se spostato, grazie al segnalibro).
    func openRecent(_ item: RecentProject) {
        let url = item.resolvedURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            showError("File non trovato", detail: "«\(item.name)» non esiste più in \(url.deletingLastPathComponent().path). Puoi toglierlo dall'elenco.")
            return
        }
        guard confirmDiscardChanges(.open) else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        load(url: url)
    }

    /// Riapre la schermata di avvio (File → «Schermata di Avvio…») portando in primo piano la finestra principale.
    func presentLauncher() {
        showLauncher = true
        showMainWindow()
    }

    /// Chiude la schermata di avvio e continua con la scena attuale.
    func dismissLauncher() {
        showLauncher = false
    }

    /// Apertura da Finder (doppio click su un file .artnetstage).
    func open(url: URL) {
        guard confirmDiscardChanges(.open) else { return }
        load(url: url)
    }

    /// Scrive il progetto su disco (4.19). Lo snapshot (`makeProject()`) si fotografa sul thread principale in pochi microsecondi;
    /// la codifica JSON e la scrittura atomica (`.atomic`) avvengono interamente in background (`Task.detached`), quindi
    /// l'interfaccia non si blocca nemmeno con molti gobo e dati QLab incorporati. Solo al termine, sul `MainActor`, si aggiornano
    /// `currentFileURL` e `isDirty`: se nel frattempo l'utente ha modificato altro il file resta «Modificato».
    private func write(to url: URL, blocking: Bool = false) {
        let project = makeProject()
        let revision = editRevision
        let generation = projectGeneration
        saveSequence += 1
        let sequence = saveSequence
        pendingSaveURL = url

        if blocking {
            do {
                let data = try project.encoded()
                try SaveGate.write(data, to: url, sequence: sequence)
                finishSave(url: url, revision: revision, generation: generation)
            } catch {
                failSave(error)
            }
            return
        }

        activeSaves += 1
        isSaving = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let failure: Error?
            do {
                let data = try project.encoded()
                try SaveGate.write(data, to: url, sequence: sequence)
                failure = nil
            } catch {
                failure = error
            }
            await MainActor.run {
                guard let self else { return }
                self.activeSaves -= 1
                if self.activeSaves <= 0 { self.activeSaves = 0; self.isSaving = false }
                if let failure {
                    self.failSave(failure)
                } else {
                    self.finishSave(url: url, revision: revision, generation: generation)
                }
            }
        }
    }

    /// Chiude un salvataggio riuscito (sul thread principale).
    private func finishSave(url: URL, revision: Int, generation: Int) {
        if pendingSaveURL == url { pendingSaveURL = nil }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        flashSaved()
        // Il progetto è stato sostituito (Nuovo / Apri) mentre il file veniva scritto: niente da aggiornare nel nuovo progetto.
        guard generation == projectGeneration else {
            recents.register(url: url, lightCount: patch.patched.count)
            return
        }
        savedRevision = max(savedRevision, revision)
        if currentFileURL != url { currentFileURL = url }
        let dirty = editRevision != savedRevision
        if isDirty != dirty { isDirty = dirty }
        recents.register(url: url, lightCount: patch.patched.count)
    }

    private func failSave(_ error: Error) {
        pendingSaveURL = nil
        showError("Impossibile salvare la scena", detail: error.localizedDescription)
    }

    private func load(url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let project = try ProjectFile.decode(from: data)
            apply(project)
            history.reset()                  // dopo l'apertura di un file la cronologia riparte da zero
            projectGeneration &+= 1
            savedRevision = editRevision
            pendingSaveURL = nil
            currentFileURL = url
            isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            recents.register(url: url, lightCount: patch.patched.count)
            showLauncher = false                 // progetto scelto: si entra nella finestra di lavoro
        } catch {
            showError("Impossibile aprire «\(url.lastPathComponent)»", detail: error.localizedDescription)
        }
    }

    /// Sostituisce lo stato corrente con quello del file.
    private func apply(_ p: ProjectFile) {
        ignoreDirty = true
        defer { ignoreDirty = false }

        scene.selectedEntityID = nil
        // Le posizioni delle luci nel file sono già coerenti con il palco salvato: niente riancoraggio.
        scene.setStageWithoutReanchor(p.stage)
        scene.objects = p.objects
        scene.ambientLevel = p.ambientLevel ?? SceneModel.defaultAmbient
        scene.beamMaster = p.beamMaster ?? SceneModel.defaultBeamMaster
        scene.spotLevel = min(max(p.spotLevel ?? p.ambientLevel ?? SceneModel.defaultSpot, 0), 1)
        if let lib = p.library { patch.mergeLibrary(lib) }
        patch.replacePatch(with: p.fixtures)
        server.net = p.net
        server.subNet = p.subNet
        if let n = p.nodeName, !n.isEmpty { server.shortName = n }
        if let c = p.camera { stage.applyCamera(c) }
        // 4.20: gli editor nativi non sovrascrivono mai il testo mentre hanno il focus: prima di sostituire il progetto il
        // focus lascia il campo (la bozza ancora in sospeso entra nel vecchio modello, che sta per essere scartato).
        NSApp.keyWindow?.makeFirstResponder(nil)
        qlab.load(p.qlab)          // file ≤ 3.1: nil → scheda QLab vuota
    }

    /// Chiusura della finestra (X rossa, ⌘W) o dell'app (⌘Q, Esci): `true` se si può chiudere.
    /// Senza modifiche non chiede nulla; altrimenti mostra Salva / Non salvare / Annulla.
    func confirmClose() -> Bool {
        confirmDiscardChanges(.close)
    }

    /// Che cosa sta per far perdere le modifiche non salvate: cambia solo la frase della domanda.
    private enum DiscardReason {
        case close, open, new

        var question: String {
            switch self {
            case .close: return "Vuoi salvare le modifiche apportate al progetto corrente prima di chiudere?"
            case .open: return "Vuoi salvare le modifiche apportate al progetto corrente prima di aprirne un altro?"
            case .new: return "Vuoi salvare le modifiche apportate al progetto corrente prima di crearne uno nuovo?"
            }
        }
    }

    /// Aspetta (al massimo `timeout` secondi) che i salvataggi in background già partiti terminino, lasciando girare il run loop
    /// perché il loro completamento (sul thread principale) possa aggiornare `isDirty`. Serve solo prima di chiudere l'app o di
    /// sostituire il progetto: nel lavoro normale l'interfaccia non aspetta mai.
    private func waitForPendingSaves(timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while activeSaves > 0, Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
    }

    /// Se ci sono modifiche non salvate chiede cosa fare. Restituisce `false` se l'operazione va annullata.
    private func confirmDiscardChanges(_ reason: DiscardReason = .close) -> Bool {
        TextBufferHub.shared.flushAll()          // 4.19: l'ultima frase digitata conta come modifica
        waitForPendingSaves()                    // un salvataggio in background già partito deve finire prima di decidere
        guard hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = reason.question
        alert.informativeText = "Scena: «\(fileDisplayName)». Se non salvi, le modifiche andranno perse."
        alert.addButton(withTitle: "Salva")
        alert.addButton(withTitle: "Non salvare")
        alert.addButton(withTitle: "Annulla")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            saveProject(blocking: true)   // il file deve essere su disco prima di chiudere o sostituire il progetto (4.19)
            return !isDirty               // pannello annullato o salvataggio fallito: si resta dov'ero
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func showError(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Test locale (senza software esterno)

    /// Accende tutte le luci patchate scrivendo direttamente nel buffer DMX locale.
    /// Viene sovrascritto non appena arrivano pacchetti Art-Net reali sullo stesso universo.
    func testAllOn() {
        let base = UInt16(((server.net & 0x7F) << 8) | ((server.subNet & 0x0F) << 4))
        var buffers: [UInt16: [UInt8]] = [:]
        for f in patch.patched {
            let port = base + UInt16(max(0, min(15, f.universe)))
            var buf = buffers[port] ?? dmx.universe(port)
            for (i, ch) in f.profile.channels.enumerated() {
                let a = f.startAddress - 1 + i
                guard a >= 0, a < 512 else { continue }
                switch ch.role {
                case .dimmer, .red, .green, .blue, .white, .pixel, .pixelRed, .pixelGreen, .pixelBlue, .pixelWhite, .smoke:
                    buf[a] = 255
                case .pan, .tilt:
                    buf[a] = 128
                case .panFine, .tiltFine, .strobe, .colorWheel, .gobo, .prism, .prismRotation, .macro, .reset, .panTiltSpeed, .custom:
                    buf[a] = 0
                }
            }
            buffers[port] = buf
        }
        for (port, buf) in buffers { dmx.write(port: port, bytes: buf) }
    }

    func blackout() {
        dmx.blackout()
    }

    // MARK: - Accesso DMX per fixture (anteprima pixel, test)

    /// Port-Address dell'universo `universe` (0–15) con Net/SubNet correnti.
    private func portAddress(_ universe: Int) -> UInt16 {
        let base = UInt16(((server.net & 0x7F) << 8) | ((server.subNet & 0x0F) << 4))
        return base + UInt16(max(0, min(15, universe)))
    }

    /// Valori DMX correnti dei canali della luce, nell'ordine del suo profilo.
    func channelValues(of f: PatchedFixture) -> [UInt8] {
        let buf = dmx.universe(portAddress(f.universe))
        return (0..<f.profile.channelCount).map { i in
            let a = f.startAddress - 1 + i
            return (a >= 0 && a < 512) ? buf[a] : 0
        }
    }

    /// Scrive alcuni canali (indice 0-based nella fixture → valore) nel buffer DMX locale.
    func setChannels(of f: PatchedFixture, _ changes: [Int: UInt8]) {
        let port = portAddress(f.universe)
        var buf = dmx.universe(port)
        for (i, v) in changes {
            let a = f.startAddress - 1 + i
            if a >= 0 && a < 512 { buf[a] = v }
        }
        dmx.write(port: port, bytes: buf)
    }

    /// Canali di un singolo LED per un colore (R, G, B, W). Il bianco usa il canale W se esiste, altrimenti R+G+B.
    /// I canali sono quelli del LED nel layout dinamico (v3.1): non servono più indici fissi.
    private func pixelChanges(_ f: PatchedFixture, pixel: Int, color: (UInt8, UInt8, UInt8, UInt8)) -> [Int: UInt8] {
        let layout = f.profile.pixelLayout
        guard pixel >= 0, pixel < layout.count else { return [:] }
        let px = layout[pixel]
        var (r, g, b, w) = color
        if w > 0 && px.w == nil {
            r = w; g = w; b = w; w = 0
        }
        var out: [Int: UInt8] = [:]
        if let i = px.r { out[i] = r }
        if let i = px.g { out[i] = g }
        if let i = px.b { out[i] = b }
        if let i = px.w { out[i] = w }
        if !out.isEmpty {
            for (i, ch) in f.profile.channels.enumerated() where ch.role == .dimmer { out[i] = 255 }
        }
        return out
    }

    /// Accende il LED con il colore di prova, oppure lo spegne se è già acceso.
    func togglePixel(of f: PatchedFixture, pixel: Int, color: (UInt8, UInt8, UInt8, UInt8)) {
        let layout = f.profile.pixelLayout
        guard pixel >= 0, pixel < layout.count else { return }
        let values = channelValues(of: f)
        let lit = layout[pixel].indices.contains { $0 < values.count && values[$0] > 0 }
        setChannels(of: f, pixelChanges(f, pixel: pixel, color: lit ? (0, 0, 0, 0) : color))
    }

    func setAllPixels(of f: PatchedFixture, color: (UInt8, UInt8, UInt8, UInt8)) {
        var all: [Int: UInt8] = [:]
        for p in 0..<f.profile.pixelLayout.count {
            for (k, v) in pixelChanges(f, pixel: p, color: color) { all[k] = v }
        }
        setChannels(of: f, all)
    }
}

// MARK: - Scrittura su disco ordinata (4.19)

/// Serializza le scritture dei file di progetto. Con i salvataggi in background (`Task.detached`) due snapshot dello stesso file
/// possono finire in ordine diverso da quello di partenza: ogni snapshot ha un numero progressivo e quello più vecchio, se
/// arriva dopo uno più recente, viene scartato, così un file non torna mai a una versione precedente. La codifica JSON, la parte
/// pesante, resta fuori dal blocco: qui dentro c'è solo la scrittura atomica.
enum SaveGate {
    private static let lock = NSLock()
    private static var lastSequence: [URL: Int] = [:]

    static func write(_ data: Data, to url: URL, sequence: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastSequence[url], last > sequence { return }
        try data.write(to: url, options: .atomic)
        lastSequence[url] = sequence
    }
}
