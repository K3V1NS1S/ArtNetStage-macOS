import Foundation
import Combine
import AppKit

/// Cronologia annulla/ripristina (⌘Z / ⇧⌘Z) basata su istantanee dello stato della scena.
///
/// Ogni modifica a catena DMX, libreria dei profili (canali, ruota colori, gobo, prisma, strobo…), palco, oggetti 3D,
/// luminosità o Net/SubNet viene rilevata osservando i modelli: non serve registrare le azioni una per una.
/// Le raffiche di modifiche (slider, digitazione, trascinamento) si fondono in un solo passo: il passo viene chiuso
/// dopo una pausa di 0,6 s, oppure al rilascio del mouse quando si trascina il Gumball.
///
/// 4.22: sul thread principale resta solo ciò che è a costo zero (prendere l'istantanea, che condivide gli array, e riavviare il
/// timer). Il confronto con l'ultimo passo (uguaglianza profonda di libreria, patch, palco e oggetti, con i PNG dei gobo) e la
/// gestione degli stack di annulla e ripristino girano su una coda seriale in background: prima ogni singola modifica a un
/// profilo confrontava l'intera scena sul thread principale.
final class SceneHistory: ObservableObject {

    /// Stato completo annullabile.
    struct Snapshot: Equatable {
        var library: [FixtureProfile]
        var patched: [PatchedFixture]
        var stage: StageConfig
        var objects: [StageObject]
        var ambient: Double
        var master: Double
        var spot: Double
        var net: Int
        var subNet: Int
    }

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private unowned let patch: PatchManager
    private unowned let scene: SceneModel
    private unowned let server: ArtNetServer

    /// Coda seriale a bassa priorità: possiede `undoStack`, `redoStack` e `committed`, che si toccano solo da qui.
    private let queue = DispatchQueue(label: "ArtNetStage.SceneHistory", qos: .utility)
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var committed: Snapshot

    // Solo thread principale.
    private var pendingWork: DispatchWorkItem?
    private var holdCount = 0
    private var suppressUntil = Date.distantPast
    private var bag = Set<AnyCancellable>()

    private static let limit = 200
    /// Pausa senza modifiche dopo la quale si chiude il passo (4.22: 0,6 s, prima 0,5 s).
    private static let quietInterval: TimeInterval = 0.6

    init(patch: PatchManager, scene: SceneModel, server: ArtNetServer) {
        self.patch = patch
        self.scene = scene
        self.server = server
        self.committed = Snapshot(
            library: patch.library, patched: patch.patched, stage: scene.stage, objects: scene.objects,
            ambient: scene.ambientLevel, master: scene.beamMaster, spot: scene.spotLevel, net: server.net, subNet: server.subNet
        )

        // I publisher @Published emettono prima dell'assegnazione: `receive(on:)` rimanda la lettura al ciclo successivo,
        // quando i modelli hanno già il valore nuovo.
        var triggers: [AnyPublisher<Void, Never>] = []
        triggers.append(Self.trigger(patch.$library))
        triggers.append(Self.trigger(patch.$patched))
        triggers.append(Self.trigger(scene.$stage))
        triggers.append(Self.trigger(scene.$objects))
        triggers.append(Self.trigger(scene.$ambientLevel))
        triggers.append(Self.trigger(scene.$beamMaster))
        triggers.append(Self.trigger(scene.$spotLevel))
        triggers.append(Self.trigger(server.$net))
        triggers.append(Self.trigger(server.$subNet))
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

    /// Istantanea dello stato attuale (thread principale). Gli array sono copie a costo zero: nessun dato viene duplicato.
    private func capture() -> Snapshot {
        Snapshot(
            library: patch.library, patched: patch.patched, stage: scene.stage, objects: scene.objects,
            ambient: scene.ambientLevel, master: scene.beamMaster, spot: scene.spotLevel, net: server.net, subNet: server.subNet
        )
    }

    // MARK: - Registrazione

    /// Ogni modifica: nessun confronto qui. Si riavvia solo il timer (a costo zero); il passo si chiude, in background, dopo 0,6 s
    /// senza altre modifiche.
    private func noteChange() {
        // Durante il trascinamento del Gumball non serve confrontare nulla: il passo si chiude al rilascio.
        if holdCount > 0 { return }
        // Subito dopo un annulla/ripristina o un'apertura file i modelli si assestano (riancoraggi, sincronizzazioni):
        // non sono modifiche dell'utente, quindi la base si aggiorna senza creare passi.
        if Date() < suppressUntil {
            let current = capture()
            queue.async { [weak self] in self?.committed = current }
            return
        }
        scheduleCommit()
    }

    private func scheduleCommit() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.holdCount > 0 { return }           // trascinamento in corso: si chiude al rilascio
            self.pendingWork = nil
            self.commitAsync()
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietInterval, execute: work)
    }

    /// Chiude il passo in corso senza aspettare: l'istantanea si prende subito (a costo zero) e il confronto con la base, lo
    /// stack di annulla e l'azzeramento di quello di ripristino avvengono sulla coda in background.
    func commitNow() {
        pendingWork?.cancel()
        pendingWork = nil
        commitAsync()
    }

    private func commitAsync() {
        let current = capture()
        queue.async { [weak self] in
            guard let self else { return }
            guard let flags = self.record(current) else { return }
            DispatchQueue.main.async { [weak self] in self?.apply(flags) }
        }
    }

    /// Solo sulla coda: se `current` differisce dalla base, la base entra nello stack di annulla. Restituisce i nuovi indicatori.
    private func record(_ current: Snapshot) -> (undo: Bool, redo: Bool)? {
        guard current != committed else { return nil }
        undoStack.append(committed)
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
        committed = current
        return (undo: !undoStack.isEmpty, redo: !redoStack.isEmpty)
    }

    private func apply(_ flags: (undo: Bool, redo: Bool)) {
        if canUndo != flags.undo { canUndo = flags.undo }
        if canRedo != flags.redo { canRedo = flags.redo }
    }

    /// Inizio/fine di un trascinamento continuo (Gumball): un solo passo, chiuso al rilascio del mouse.
    func beginHold() { holdCount += 1 }

    func endHold() {
        holdCount = max(holdCount - 1, 0)
        if holdCount == 0 { commitNow() }
    }

    // MARK: - Annulla / Ripristina

    func undo() {
        commitNow()                                    // accodato prima: la coda è seriale, quindi si vede già nello stack
        var target: Snapshot?
        var flags: (undo: Bool, redo: Bool) = (false, false)
        queue.sync {
            guard let t = undoStack.popLast() else { return }
            redoStack.append(committed)
            committed = t
            target = t
            flags = (undo: !undoStack.isEmpty, redo: !redoStack.isEmpty)
        }
        guard let target else { return }
        restore(target)
        apply(flags)
    }

    func redo() {
        commitNow()
        var target: Snapshot?
        var flags: (undo: Bool, redo: Bool) = (false, false)
        queue.sync {
            guard let t = redoStack.popLast() else { return }
            undoStack.append(committed)
            committed = t
            target = t
            flags = (undo: !undoStack.isEmpty, redo: !redoStack.isEmpty)
        }
        guard let target else { return }
        restore(target)
        apply(flags)
    }

    /// Dopo aperture di file o nuove scene: la cronologia riparte da zero.
    func reset() {
        pendingWork?.cancel()
        pendingWork = nil
        suppressUntil = Date().addingTimeInterval(0.8)
        let current = capture()
        queue.sync {
            undoStack.removeAll()
            redoStack.removeAll()
            committed = current
        }
        apply((undo: false, redo: false))
    }

    /// Riporta i modelli allo stato dell'istantanea (thread principale). La base (`committed`) è già stata impostata sulla coda.
    private func restore(_ s: Snapshot) {
        suppressUntil = Date().addingTimeInterval(0.6)

        patch.library = s.library
        scene.setStageWithoutReanchor(s.stage)        // niente riancoraggio delle luci: le loro posizioni sono nell'istantanea
        scene.objects = s.objects
        scene.ambientLevel = s.ambient
        scene.beamMaster = s.master
        scene.spotLevel = s.spot
        server.net = s.net
        server.subNet = s.subNet
        patch.patched = s.patched                     // per ultimo: prevale su sincronizzazioni e riancoraggi

        if let sel = scene.selectedEntityID,
           !s.patched.contains(where: { $0.id == sel }), !s.objects.contains(where: { $0.id == sel }) {
            scene.selectedEntityID = nil
        }
    }
}
