import Foundation

// MARK: - Cambi suono MIDI per Kemper Profiler Head e Allen & Heath CQ-20B (v4.33, semplificati nella 4.37)
//
// Solo cambi suono sincronizzati con la forma d'onda e solo messaggi **Program Change**: nessun CC#0, CC#32 o CC#50…54, nessun
// BPM, MIDI Clock o Tap Tempo. Il Kemper usa il «MIDI PRG #» che si legge sul suo schermo (1…128): in QLab 5 il Program Number è
// quel numero meno 1. Il CQ-20B usa il numero della scena (1…128): in QLab 5 il Program Number è la scena meno 1.
// Tutto è calcolato qui, in modo deterministico, e coincide con quello che finisce nello script (`QLabMidiScript.swift`).

/// Un messaggio MIDI di una voce (senza canale: lo aggiunge il dispositivo).
struct QLabMidiMessage: Equatable {
    /// `rawValue` = costante usata dal dizionario di QLab 5 per la proprietà `command` del MIDI Cue.
    enum Command: String {
        case programChange = "program_change"
    }

    var command: Command
    var byteOne: Int
    /// `nil` = il messaggio non ha un secondo byte (Program Change).
    var byteTwo: Int?
    /// Testo breve, es. «PC 7».
    var detail: String

    static func programChange(_ program: Int) -> QLabMidiMessage {
        QLabMidiMessage(command: .programChange, byteOne: program, byteTwo: nil, detail: "PC \(program)")
    }
}

private func midiClamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
    min(max(value, range.lowerBound), range.upperBound)
}

// MARK: - Rig del Kemper Profiler Head

/// Voce della libreria Kemper: il nome del Rig e il «MIDI PRG #» letto sullo schermo del Kemper (1…128).
struct QLabKemperRig: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String = ""
    /// «MIDI PRG #» come si legge sul display del Kemper, 1…128 (Performance 1 · Slot 1 = 1, Performance 2 · Slot 3 = 8).
    var prg: Int = 1

    static let prgRange = 1...128
    static let performanceRange = 1...125
    static let slotRange = 1...5
    /// Canale MIDI del Kemper (fisso).
    static let channel = 2

    init(id: UUID = UUID(), name: String = "", prg: Int = 1) {
        self.id = id
        self.name = name
        self.prg = midiClamp(prg, Self.prgRange)
    }

    private enum CodingKeys: String, CodingKey { case id, name, prg }

    /// Tollerante: ogni campo è facoltativo.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let storedPRG: Int = try c.decodeIfPresent(Int.self, forKey: .prg) ?? 1
        prg = midiClamp(storedPRG, Self.prgRange)
    }

    func normalized() -> QLabKemperRig {
        QLabKemperRig(id: id, name: name, prg: prg)
    }

    /// Program Number di QLab 5 (`byte one`): MIDI PRG # − 1, da 0 a 127.
    var qlabProgram: Int { midiClamp(prg, Self.prgRange) - 1 }

    var message: QLabMidiMessage { QLabMidiMessage.programChange(qlabProgram) }

    /// Distintivo: «QLab Program Number: 7».
    var badge: String { "QLab Program Number: \(qlabProgram)" }

    /// MIDI PRG # per Performance 1…125 e Slot 1…5: `(Performance − 1) × 5 + Slot`. Può superare 128 (Performance 26 · Slot 4 e oltre):
    /// con i soli Program Change non si raggiunge, e chi chiama lo controlla.
    static func prgNumber(performance: Int, slot: Int) -> Int {
        (midiClamp(performance, performanceRange) - 1) * 5 + midiClamp(slot, slotRange)
    }

    /// Performance e Slot che corrispondono a un MIDI PRG # (1…128).
    static func performanceAndSlot(forPRG prg: Int) -> (performance: Int, slot: Int) {
        let index = midiClamp(prg, prgRange) - 1
        return (index / 5 + 1, index % 5 + 1)
    }
}

// MARK: - Scene del mixer CQ-20B

/// Voce della libreria CQ-20B: il nome della scena e il suo numero (1…128).
struct QLabCQScene: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String = ""
    var scene: Int = 1

    static let sceneRange = 1...128
    /// Canale MIDI del CQ-20B (fisso).
    static let channel = 1

    init(id: UUID = UUID(), name: String = "", scene: Int = 1) {
        self.id = id
        self.name = name
        self.scene = midiClamp(scene, Self.sceneRange)
    }

    private enum CodingKeys: String, CodingKey { case id, name, scene }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let storedScene: Int = try c.decodeIfPresent(Int.self, forKey: .scene) ?? 1
        scene = midiClamp(storedScene, Self.sceneRange)
    }

    func normalized() -> QLabCQScene {
        QLabCQScene(id: id, name: name, scene: scene)
    }

    /// Program Number di QLab 5 (`byte one`): numero scena − 1, da 0 a 127.
    var qlabProgram: Int { midiClamp(scene, Self.sceneRange) - 1 }

    var message: QLabMidiMessage { QLabMidiMessage.programChange(qlabProgram) }

    var badge: String { "QLab Program Number: \(qlabProgram)" }
}

// MARK: - Marker e configurazione

/// Marker dei cambi suono: un istante del brano e, per ognuno dei due dispositivi, il Rig o la Scena scelti dalla libreria (o nessuno).
struct QLabMidiMarker: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Secondi dall'inizio del brano, sempre arrotondati ai centesimi (`MM:SS.cc`): il testo che vedi è il `pre wait` dello script.
    var time: Double
    var label: String = ""
    /// Rig Kemper scelto dalla libreria (4.37).
    var kemperRigID: UUID?
    /// Scena CQ-20B scelta dalla libreria (4.37).
    var cqSceneID: UUID?
    /// Azione di un file 4.33–4.36 che non è un semplice Program Change (Slot rapido, Stomp, Morph, Soft Key, banco oltre 128):
    /// non si può convertire, resta scritta qui finché non scegli un Rig / una Scena.
    var legacyKemper: String?
    var legacyCQ: String?

    init(id: UUID = UUID(), time: Double, label: String = "", kemperRigID: UUID? = nil, cqSceneID: UUID? = nil,
         legacyKemper: String? = nil, legacyCQ: String? = nil) {
        self.id = id
        self.time = time
        self.label = label
        self.kemperRigID = kemperRigID
        self.cqSceneID = cqSceneID
        self.legacyKemper = legacyKemper
        self.legacyCQ = legacyCQ
    }

    private enum CodingKeys: String, CodingKey { case id, time, label, kemperRigID, cqSceneID, legacyKemper, legacyCQ }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try c.decode(Double.self, forKey: .time)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        let storedRig: UUID? = try? c.decodeIfPresent(UUID.self, forKey: .kemperRigID)
        let storedScene: UUID? = try? c.decodeIfPresent(UUID.self, forKey: .cqSceneID)
        let storedLegacyKemper: String? = try? c.decodeIfPresent(String.self, forKey: .legacyKemper)
        let storedLegacyCQ: String? = try? c.decodeIfPresent(String.self, forKey: .legacyCQ)
        kemperRigID = storedRig
        cqSceneID = storedScene
        legacyKemper = storedLegacyKemper
        legacyCQ = storedLegacyCQ
    }

    var hasAction: Bool { kemperRigID != nil || cqSceneID != nil }
}

/// Configurazione dei due dispositivi e libreria di Rig e Scene. Salvata nel progetto e, a ogni modifica, anche tra i preset
/// dell'app (`QLabMidiLibraryStore`), così un brano nuovo ritrova subito i tuoi nomi.
struct QLabMidiSetup: Codable, Equatable {
    /// Patch / destinazione di QLab del Kemper. Un numero (1, 2…) è il numero della patch MIDI di QLab; un testo è il suo nome.
    var kemperPatch: String = "Kemper Profiler"
    /// Patch / destinazione di QLab del CQ-20B.
    var cqPatch: String = "CQ-20B"
    var kemperRigs: [QLabKemperRig] = []
    var cqScenes: [QLabCQScene] = []

    init(kemperPatch: String = "Kemper Profiler", cqPatch: String = "CQ-20B",
         kemperRigs: [QLabKemperRig] = [], cqScenes: [QLabCQScene] = []) {
        self.kemperPatch = kemperPatch
        self.cqPatch = cqPatch
        self.kemperRigs = kemperRigs
        self.cqScenes = cqScenes
    }

    private enum CodingKeys: String, CodingKey { case kemperPatch, cqPatch, kemperRigs, cqScenes }

    /// Tollerante. Le chiavi delle versioni precedenti (`kemperChannel`, `kemperPresets`, `cqPresets`) sono ignorate qui:
    /// le converte `QLabMidiMigration`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kemperPatch = try c.decodeIfPresent(String.self, forKey: .kemperPatch) ?? "Kemper Profiler"
        cqPatch = try c.decodeIfPresent(String.self, forKey: .cqPatch) ?? "CQ-20B"
        let storedRigs: [QLabKemperRig]? = try? c.decodeIfPresent([QLabKemperRig].self, forKey: .kemperRigs)
        let storedScenes: [QLabCQScene]? = try? c.decodeIfPresent([QLabCQScene].self, forKey: .cqScenes)
        kemperRigs = storedRigs ?? []
        cqScenes = storedScenes ?? []
    }

    func rig(_ id: UUID?) -> QLabKemperRig? {
        guard let id else { return nil }
        return kemperRigs.first(where: { $0.id == id })
    }

    func scene(_ id: UUID?) -> QLabCQScene? {
        guard let id else { return nil }
        return cqScenes.first(where: { $0.id == id })
    }

    func normalized() -> QLabMidiSetup {
        QLabMidiSetup(kemperPatch: kemperPatch, cqPatch: cqPatch,
                      kemperRigs: kemperRigs.map { $0.normalized() },
                      cqScenes: cqScenes.map { $0.normalized() })
    }
}

/// Parte MIDI salvata in `qlab.midi` del file `.artnetstage` (v4.33). Campo facoltativo: i file ≤ 4.32 non lo hanno e si aprono
/// con la configurazione predefinita e nessun marker. I file 4.33–4.36 vengono convertiti in apertura (`QLabMidiMigration`).
struct QLabMidiProjectData: Codable, Equatable {
    var setup = QLabMidiSetup()
    var markers: [QLabMidiMarker] = []

    init(setup: QLabMidiSetup = QLabMidiSetup(), markers: [QLabMidiMarker] = []) {
        self.setup = setup
        self.markers = markers
    }

    private enum CodingKeys: String, CodingKey { case setup, markers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let storedSetup: QLabMidiSetup? = try? c.decodeIfPresent(QLabMidiSetup.self, forKey: .setup)
        let storedLegacySetup: QLabLegacyMidiSetup? = try? c.decodeIfPresent(QLabLegacyMidiSetup.self, forKey: .setup)
        let storedMarkers: [QLabMidiMarker] = try c.decodeIfPresent([QLabMidiMarker].self, forKey: .markers) ?? []
        let storedLegacyMarkers: [QLabLegacyMidiMarker] = (try? c.decodeIfPresent([QLabLegacyMidiMarker].self, forKey: .markers)) ?? []
        let migrated = QLabMidiMigration.migrate(setup: storedSetup ?? QLabMidiSetup(), legacySetup: storedLegacySetup,
                                                 markers: storedMarkers, legacyMarkers: storedLegacyMarkers)
        setup = migrated.setup.normalized()
        markers = migrated.markers
    }

    var isDefault: Bool { markers.isEmpty && setup == QLabMidiSetup() }
}

// MARK: - Libreria globale dell'app (UserDefaults)

/// Copia della libreria (nomi delle patch, Rig, Scene) tra i preset persistenti dell'app: si aggiorna a ogni modifica e riempie i
/// brani nuovi o senza libreria. La libreria salvata nel file `.artnetstage` resta quella del progetto.
enum QLabMidiLibraryStore {
    private static let key = "qlabMidiLibrary.v1"

    static func load() -> QLabMidiSetup {
        guard let data = UserDefaults.standard.data(forKey: key),
              let setup = try? JSONDecoder().decode(QLabMidiSetup.self, from: data) else { return QLabMidiSetup() }
        return setup.normalized()
    }

    static func save(_ setup: QLabMidiSetup) {
        guard let data = try? JSONEncoder().encode(setup.normalized()) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - Lettura dei file 4.33–4.36

/// Azione Kemper delle versioni 4.33–4.36 (solo per leggere i vecchi file).
struct QLabLegacyKemperAction: Decodable {
    var kind: String = "performanceSlot"
    var performance: Int = 1
    var slot: Int = 1
    var quickSlot: Int = 1
    var stompCC: Int = 17
    var stompOn: Bool = true
    var morph: Int = 0

    private enum CodingKeys: String, CodingKey { case kind, performance, slot, quickSlot, stompCC, stompOn, morph }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "performanceSlot"
        performance = (try? c.decodeIfPresent(Int.self, forKey: .performance)) ?? 1
        slot = (try? c.decodeIfPresent(Int.self, forKey: .slot)) ?? 1
        quickSlot = (try? c.decodeIfPresent(Int.self, forKey: .quickSlot)) ?? 1
        stompCC = (try? c.decodeIfPresent(Int.self, forKey: .stompCC)) ?? 17
        stompOn = (try? c.decodeIfPresent(Bool.self, forKey: .stompOn)) ?? true
        morph = (try? c.decodeIfPresent(Int.self, forKey: .morph)) ?? 0
    }

    private var safePerformance: Int { midiClamp(performance, QLabKemperRig.performanceRange) }
    private var safeSlot: Int { midiClamp(slot, QLabKemperRig.slotRange) }

    /// MIDI PRG # (1…128) se era un cambio Performance + Slot raggiungibile con il solo Program Change (banco 0); altrimenti nil.
    var prg: Int? {
        guard kind == "performanceSlot" else { return nil }
        let index = (safePerformance - 1) * 5 + (safeSlot - 1)
        return index < 128 ? index + 1 : nil
    }

    /// Nome proposto per il Rig creato da un'azione senza preset.
    var rigName: String { "Perf \(safePerformance) Slot \(safeSlot)" }

    /// Descrizione dell'azione, per i marker che non si possono convertire.
    var summary: String {
        switch kind {
        case "quickSlot":
            return "Kemper Slot rapido \(midiClamp(quickSlot, QLabKemperRig.slotRange))"
        case "stomp":
            let names: [Int: String] = [17: "Stomp A", 18: "Stomp B", 19: "Stomp C", 20: "Stomp D", 22: "Stomp X", 24: "Mod", 27: "Delay"]
            let name: String = names[stompCC] ?? "CC#\(stompCC)"
            return "Kemper \(name) \(stompOn ? "ON" : "OFF")"
        case "morph":
            return "Kemper Morph \(midiClamp(morph, 0...127))"
        default:
            return "Kemper Perf \(safePerformance) Slot \(safeSlot) (oltre MIDI PRG # 128)"
        }
    }
}

/// Azione CQ-20B delle versioni 4.33–4.36.
struct QLabLegacyCQAction: Decodable {
    var kind: String = "scene"
    var scene: Int = 1
    var softKey: Int = 1

    private enum CodingKeys: String, CodingKey { case kind, scene, softKey }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "scene"
        scene = (try? c.decodeIfPresent(Int.self, forKey: .scene)) ?? 1
        softKey = (try? c.decodeIfPresent(Int.self, forKey: .softKey)) ?? 1
    }

    /// Numero scena se era una scena; nil per le Soft Key.
    var sceneNumber: Int? {
        kind == "softKey" ? nil : midiClamp(scene, QLabCQScene.sceneRange)
    }

    var summary: String {
        if kind == "softKey" { return "CQ-20B Soft Key \(midiClamp(softKey, 1...3))" }
        return "CQ-20B Scena \(midiClamp(scene, QLabCQScene.sceneRange))"
    }
}

struct QLabLegacyKemperPreset: Decodable {
    var id = UUID()
    var name: String = ""
    var action: QLabLegacyKemperAction?

    private enum CodingKeys: String, CodingKey { case id, name, action }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        action = try? c.decodeIfPresent(QLabLegacyKemperAction.self, forKey: .action)
    }
}

struct QLabLegacyCQPreset: Decodable {
    var id = UUID()
    var name: String = ""
    var action: QLabLegacyCQAction?

    private enum CodingKeys: String, CodingKey { case id, name, action }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        action = try? c.decodeIfPresent(QLabLegacyCQAction.self, forKey: .action)
    }
}

/// Parte `setup` dei file 4.34–4.36: la libreria di preset con le loro azioni.
struct QLabLegacyMidiSetup: Decodable {
    var kemperPresets: [QLabLegacyKemperPreset] = []
    var cqPresets: [QLabLegacyCQPreset] = []

    private enum CodingKeys: String, CodingKey { case kemperPresets, cqPresets }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kemperPresets = (try? c.decodeIfPresent([QLabLegacyKemperPreset].self, forKey: .kemperPresets)) ?? []
        cqPresets = (try? c.decodeIfPresent([QLabLegacyCQPreset].self, forKey: .cqPresets)) ?? []
    }
}

/// Marker dei file 4.33–4.36: l'azione e il preset da cui veniva.
struct QLabLegacyMidiMarker: Decodable {
    var kemper: QLabLegacyKemperAction?
    var cq: QLabLegacyCQAction?
    var kemperPresetID: UUID?
    var cqPresetID: UUID?

    private enum CodingKeys: String, CodingKey { case kemper, cq, kemperPresetID, cqPresetID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kemper = try? c.decodeIfPresent(QLabLegacyKemperAction.self, forKey: .kemper)
        cq = try? c.decodeIfPresent(QLabLegacyCQAction.self, forKey: .cq)
        kemperPresetID = try? c.decodeIfPresent(UUID.self, forKey: .kemperPresetID)
        cqPresetID = try? c.decodeIfPresent(UUID.self, forKey: .cqPresetID)
    }
}

/// Converte in apertura i file 4.33–4.36 nella libreria di Rig e Scene (4.37). Solo i cambi raggiungibili con un semplice Program Change
/// diventano Rig / Scene: Performance + Slot nel banco 0 (MIDI PRG # = indice + 1) e le scene del CQ-20B. Gli altri (Slot rapido, Stomp,
/// Morph, Soft Key, banco oltre 128) restano come nota sul marker (`legacyKemper` / `legacyCQ`) e non generano cue.
enum QLabMidiMigration {

    static func migrate(setup inputSetup: QLabMidiSetup, legacySetup: QLabLegacyMidiSetup?,
                        markers inputMarkers: [QLabMidiMarker], legacyMarkers: [QLabLegacyMidiMarker])
        -> (setup: QLabMidiSetup, markers: [QLabMidiMarker]) {
        var setup = inputSetup
        var markers = inputMarkers

        // Preset delle versioni 4.34–4.36 → voci della libreria (stesso nome, stesso id quando è libero).
        var rigForPreset: [UUID: UUID] = [:]
        var sceneForPreset: [UUID: UUID] = [:]
        if let legacy = legacySetup {
            for preset in legacy.kemperPresets {
                guard let prg = preset.action?.prg else { continue }
                rigForPreset[preset.id] = rigID(in: &setup, name: preset.name, prg: prg, preferredID: preset.id)
            }
            for preset in legacy.cqPresets {
                guard let number = preset.action?.sceneNumber else { continue }
                sceneForPreset[preset.id] = sceneID(in: &setup, name: preset.name, scene: number, preferredID: preset.id)
            }
        }

        guard legacyMarkers.count == markers.count else { return (setup, markers) }
        for index in markers.indices {
            let legacy = legacyMarkers[index]
            if markers[index].kemperRigID == nil, let action = legacy.kemper {
                if let presetID = legacy.kemperPresetID, let id = rigForPreset[presetID] {
                    markers[index].kemperRigID = id
                } else if let prg = action.prg {
                    markers[index].kemperRigID = rigID(in: &setup, name: action.rigName, prg: prg, preferredID: nil)
                } else {
                    markers[index].legacyKemper = action.summary
                }
            }
            if markers[index].cqSceneID == nil, let action = legacy.cq {
                if let presetID = legacy.cqPresetID, let id = sceneForPreset[presetID] {
                    markers[index].cqSceneID = id
                } else if let number = action.sceneNumber {
                    markers[index].cqSceneID = sceneID(in: &setup, name: "Scena \(number)", scene: number, preferredID: nil)
                } else {
                    markers[index].legacyCQ = action.summary
                }
            }
        }
        return (setup, markers)
    }

    /// Id di un Rig con quel nome e quel numero: riusa quello che c'è già, altrimenti lo aggiunge.
    private static func rigID(in setup: inout QLabMidiSetup, name: String, prg: Int, preferredID: UUID?) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let clean: String = trimmed.isEmpty ? "PRG \(prg)" : trimmed
        if let found = setup.kemperRigs.first(where: { $0.prg == prg && $0.name == clean }) { return found.id }
        var id: UUID = preferredID ?? UUID()
        if setup.kemperRigs.contains(where: { $0.id == id }) { id = UUID() }
        setup.kemperRigs.append(QLabKemperRig(id: id, name: clean, prg: prg))
        return id
    }

    private static func sceneID(in setup: inout QLabMidiSetup, name: String, scene: Int, preferredID: UUID?) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let clean: String = trimmed.isEmpty ? "Scena \(scene)" : trimmed
        if let found = setup.cqScenes.first(where: { $0.scene == scene && $0.name == clean }) { return found.id }
        var id: UUID = preferredID ?? UUID()
        if setup.cqScenes.contains(where: { $0.id == id }) { id = UUID() }
        setup.cqScenes.append(QLabCQScene(id: id, name: clean, scene: scene))
        return id
    }
}

// MARK: - Piano dei cue

/// Un MIDI Cue dello script: un messaggio, a un istante, per un dispositivo.
struct QLabMidiCue: Equatable {
    enum Device: String {
        case kemper = "Kemper"
        case cq = "CQ-20B"
    }

    var device: Device
    var time: Double
    var name: String
    var message: QLabMidiMessage
    var channel: Int
    var patch: String
}

enum QLabMidiPlan {

    /// Etichetta su una sola riga, senza spazi in testa e in coda.
    static func cleanLabel(_ raw: String) -> String {
        let flat = raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        return flat.trimmingCharacters(in: .whitespaces)
    }

    /// Arrotonda ai centesimi di secondo (quello che si legge in `MM:SS.cc`).
    static func quantized(_ time: Double) -> Double {
        guard time.isFinite else { return 0 }
        return (max(time, 0) * 100).rounded() / 100
    }

    /// Patch come la vuole lo script: numero (> 0) oppure nome. Testo vuoto = nessuna patch (MIDI Cue non assegnato).
    static func patchArguments(_ patch: String) -> (number: Int, name: String) {
        let trimmed = patch.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Int(trimmed), number > 0 { return (number, "") }
        return (0, trimmed)
    }

    /// `q name` di un cue del Kemper: «Kemper - KEVIN SOLO» (nome vuoto: «Kemper - PRG 7»).
    static func kemperCueName(_ rig: QLabKemperRig) -> String {
        let name = cleanLabel(rig.name)
        return "Kemper - " + (name.isEmpty ? "PRG \(rig.prg)" : name)
    }

    /// `q name` di un cue del CQ-20B: «CQ20B - Riverbero lungo» (nome vuoto: «CQ20B - Scena 2»).
    static func cqCueName(_ scene: QLabCQScene) -> String {
        let name = cleanLabel(scene.name)
        return "CQ20B - " + (name.isEmpty ? "Scena \(scene.scene)" : name)
    }

    /// Riepilogo di una riga dell'elenco, es. «Kemper - KEVIN SOLO + CQ20B - Riverbero lungo».
    static func rowSummary(_ marker: QLabMidiMarker, setup: QLabMidiSetup = QLabMidiSetup()) -> String {
        var parts: [String] = []
        if let rig = setup.rig(marker.kemperRigID) { parts.append(kemperCueName(rig)) }
        if let scene = setup.scene(marker.cqSceneID) { parts.append(cqCueName(scene)) }
        return parts.isEmpty ? "nessuna azione" : parts.joined(separator: " + ")
    }

    /// Tutti i MIDI Cue in ordine cronologico (a parità di tempo vale l'ordine dell'elenco). Per ogni marker prima il Kemper, poi il
    /// CQ-20B: **un solo Program Change** per dispositivo, nessun Bank Select. Il nome del cue è solo «Kemper - <Rig>» o
    /// «CQ20B - <Scena>», senza tempo né numeri.
    static func cues(markers: [QLabMidiMarker], setup rawSetup: QLabMidiSetup) -> [QLabMidiCue] {
        let setup = rawSetup.normalized()
        let order: [Int] = markers.indices.sorted { i, j in
            if markers[i].time != markers[j].time { return markers[i].time < markers[j].time }
            return i < j
        }
        var out: [QLabMidiCue] = []
        for index in order {
            let marker = markers[index]
            let time = quantized(marker.time)
            if let rig = setup.rig(marker.kemperRigID) {
                out.append(QLabMidiCue(device: .kemper, time: time, name: kemperCueName(rig), message: rig.message,
                                       channel: QLabKemperRig.channel, patch: setup.kemperPatch))
            }
            if let scene = setup.scene(marker.cqSceneID) {
                out.append(QLabMidiCue(device: .cq, time: time, name: cqCueName(scene), message: scene.message,
                                       channel: QLabCQScene.channel, patch: setup.cqPatch))
            }
        }
        return out
    }
}
