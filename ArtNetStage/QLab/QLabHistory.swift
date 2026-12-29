import Foundation
import Combine

/// Cronologia annulla / ripristina della finestra QLab (v4.16): ⌘Z e ⇧⌘Z, più i due pulsanti in alto.
///
/// Funziona per istantanee leggere dello stato annullabile della finestra (marker luci, marker di testo, regioni con
/// durate e velocità, marker MIDI con azioni e configurazione Kemper / CQ-20B (4.33), luci coinvolte con posizioni e
/// configurazioni, genere, anticipo, font, colore, formato schermo, modalità Stage): ogni modifica viene rilevata osservando il modello, non serve registrare le azioni una per una.
/// Le raffiche (slider, digitazione di un'etichetta) si fondono in un solo passo, chiuso dopo una breve pausa; i
/// trascinamenti di marker e regioni scrivono nel modello solo al rilascio, quindi sono già un solo passo.
///
/// I testi liberi (testo della canzone, Annotazioni Pre-Testo, suggerimenti delle luci, nome del Video Stage, genere
/// personalizzato) **non** sono nelle istantanee: li annulla il campo di testo stesso con l'undo nativo, che ha la
/// precedenza quando il focus è dentro un campo (vedi `AppViewModel.performUndo`).
final class QLabHistory: ObservableObject {

    /// Stato annullabile della finestra QLab.
    struct Snapshot: Equatable {
        var markers: [QLabMarker]
        var selected: [UUID]
        var positions: [String: String]
        var lightConfigs: [String: QLabLightConfig]
        var genre: QLabGenre?
        var textMarkers: [QLabTextMarker]
        var regions: [QLabRegion]
        var lead: Double
        var fontSize: Double
        var color: QLabRGB
        var screen: QLabScreenFormat
        var stageMode: QLabStageMode
        /// 4.33: marker MIDI (con le azioni Kemper / CQ-20B) e configurazione dei due dispositivi.
        var midiMarkers: [QLabMidiMarker]
        var midiSetup: QLabMidiSetup
        /// 4.40: macchina del fumo.
        var fogMarkers: [QLabFogMarker]
        var fogDefaultDuration: Double
        var fogDefaultRelay: Int
    }

    /// C'è qualcosa da annullare / ripetere (include una modifica non ancora chiusa).
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private weak var model: QLabSyncModel?
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var committed: Snapshot?
    private var pendingWork: DispatchWorkItem?
    private var suppressUntil = Date.distantPast
    private var bag = Set<AnyCancellable>()

    private static let limit = 200
    private static let quietInterval: TimeInterval = 0.45

    init() {}

    // MARK: - Collegamento al modello

    /// Si aggancia al modello (una sola volta): da qui ogni modifica ai dati annullabili viene osservata.
    func attach(_ model: QLabSyncModel) {
        guard self.model == nil else { return }
        self.model = model
        committed = capture()

        // I publisher @Published emettono prima dell'assegnazione: `receive(on:)` rimanda la lettura al ciclo successivo,
        // quando il modello ha già il valore nuovo. Elenco esplicito di AnyPublisher<Void, Never>, uno per riga.
        var triggers: [AnyPublisher<Void, Never>] = []
        triggers.append(Self.trigger(model.$markers))
        triggers.append(Self.trigger(model.$selected))
        triggers.append(Self.trigger(model.$positions))
        triggers.append(Self.trigger(model.$lightConfigs))
        triggers.append(Self.trigger(model.$genre))
        triggers.append(Self.trigger(model.$textMarkers))
        triggers.append(Self.trigger(model.$regions))
        triggers.append(Self.trigger(model.$midiMarkers))
        triggers.append(Self.trigger(model.$midiSetup))
        triggers.append(Self.trigger(model.$fogMarkers))
        triggers.append(Self.trigger(model.$fogDefaultDuration))
        triggers.append(Self.trigger(model.$fogDefaultRelay))
        triggers.append(Self.trigger(model.teleprompter.$lead))
        triggers.append(Self.trigger(model.teleprompter.$fontSize))
        triggers.append(Self.trigger(model.teleprompter.$color))
        triggers.append(Self.trigger(model.teleprompter.$screen))
        triggers.append(Self.trigger(model.teleprompter.$stageMode))
        let merged: AnyPublisher<Void, Never> = Publishers.MergeMany(triggers).eraseToAnyPublisher()
        merged
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteChange() }
            .store(in: &bag)
    }

    /// Trasforma qualsiasi publisher in un semplice «qualcosa è cambiato» (tipo esplicito).
    private static func trigger<P: Publisher>(_ publisher: P) -> AnyPublisher<Void, Never> where P.Failure == Never {
        publisher.map { _ -> Void in () }.eraseToAnyPublisher()
    }

    // MARK: - Istantanee

    private func capture() -> Snapshot? {
        guard let m = model else { return nil }
        return Snapshot(markers: m.markers, selected: m.selected, positions: m.positions,
                        lightConfigs: m.lightConfigs, genre: m.genre, textMarkers: m.textMarkers,
                        regions: m.regions, lead: m.teleprompterLead, fontSize: m.teleprompterFontSize,
                        color: m.teleprompterColor, screen: m.teleprompterScreen, stageMode: m.teleprompterStageMode,
                        midiMarkers: m.midiMarkers, midiSetup: m.midiSetup,
                        fogMarkers: m.fogMarkers, fogDefaultDuration: m.fogDefaultDuration,
                        fogDefaultRelay: m.fogDefaultRelay)
    }

    // MARK: - Registrazione

    private func noteChange() {
        // Subito dopo un annulla / ripristina o un'apertura di file il modello si assesta: non sono modifiche
        // dell'utente, quindi la base si aggiorna senza creare passi.
        if Date() < suppressUntil {
            committed = capture()
            return
        }
        guard let current = capture() else { return }
        if current == committed {
            pendingWork?.cancel()
            pendingWork = nil
            refreshFlags()
            return
        }
        scheduleCommit()
    }

    private func scheduleCommit() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.commitNow()
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietInterval, execute: work)
        refreshFlags()
    }

    /// Chiude il passo in corso: la base precedente entra nello stack di annulla.
    func commitNow() {
        pendingWork?.cancel()
        pendingWork = nil
        guard let current = capture(), let base = committed, current != base else {
            refreshFlags()
            return
        }
        undoStack.append(base)
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
        committed = current
        refreshFlags()
    }

    // MARK: - Annulla / Ripristina

    func undo() {
        commitNow()
        guard let target = undoStack.popLast(), let now = committed else { return }
        redoStack.append(now)
        restore(target)
    }

    func redo() {
        commitNow()
        guard let target = redoStack.popLast(), let now = committed else { return }
        undoStack.append(now)
        restore(target)
    }

    /// Dopo l'apertura di un progetto la cronologia riparte da zero.
    func reset() {
        pendingWork?.cancel()
        pendingWork = nil
        undoStack.removeAll()
        redoStack.removeAll()
        suppressUntil = Date().addingTimeInterval(0.8)
        committed = capture()
        refreshFlags()
    }

    private func restore(_ snapshot: Snapshot) {
        guard let m = model else { return }
        suppressUntil = Date().addingTimeInterval(0.5)
        m.applyHistorySnapshot(snapshot)
        committed = snapshot
        refreshFlags()
    }

    private func refreshFlags() {
        let hasPending = pendingWork != nil
        let undoAvailable = hasPending || !undoStack.isEmpty
        let redoAvailable = !hasPending && !redoStack.isEmpty
        if canUndo != undoAvailable { canUndo = undoAvailable }
        if canRedo != redoAvailable { canRedo = redoAvailable }
    }
}
