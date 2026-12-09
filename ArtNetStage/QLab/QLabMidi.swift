import Foundation

// MARK: - Cambi suono MIDI per Kemper Profiler Head e Allen & Heath CQ-20B (v4.33)
//
// Solo cambi suono sincronizzati con la forma d'onda: nessun BPM, nessun MIDI Clock, nessun Tap Tempo (il CC#30 del Kemper non si
// genera mai). Tutti i messaggi sono calcolati qui, in modo deterministico, e sono gli stessi che finiscono nello script QLab 5
// (`QLabMidiScript.swift`) e nelle etichette dell'interfaccia.

/// Un messaggio MIDI di una voce (senza canale: lo aggiunge il dispositivo).
struct QLabMidiMessage: Equatable {
    /// `rawValue` = costante usata dal dizionario di QLab 5 per la proprietà `command` del MIDI Cue.
    enum Command: String {
        case controlChange = "control_change"
        case programChange = "program_change"
        case noteOn = "note_on"
        case noteOff = "note_off"
    }

    var command: Command
    var byteOne: Int
    /// `nil` = il messaggio non ha un secondo byte (Program Change).
    var byteTwo: Int?
    /// Testo breve per i nomi dei cue e i distintivi: «CC#32 = 0», «PC 11», «Note On 48 · vel. 127».
    var detail: String

    static func controlChange(_ number: Int, _ value: Int) -> QLabMidiMessage {
        QLabMidiMessage(command: .controlChange, byteOne: number, byteTwo: value, detail: "CC#\(number) = \(value)")
    }

    static func programChange(_ program: Int) -> QLabMidiMessage {
        QLabMidiMessage(command: .programChange, byteOne: program, byteTwo: nil, detail: "PC \(program)")
    }
}

private func midiClamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
    min(max(value, range.lowerBound), range.upperBound)
}

// MARK: - Kemper Profiler Head

enum QLabKemperKind: String, Codable, CaseIterable, Identifiable {
    case performanceSlot
    case quickSlot
    case stomp
    case morph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .performanceSlot: return "Performance + Slot"
        case .quickSlot: return "Slot rapido (performance attiva)"
        case .stomp: return "Stomp / FX (ON / OFF)"
        case .morph: return "Morph"
        }
    }
}

/// Azione del Kemper di un marker. Un solo record con tutti i campi (ognuno vale solo per il suo `kind`): i controlli
/// dell'interfaccia lavorano su singoli campi e cambiare tipo non perde i valori già scelti.
struct QLabKemperAction: Codable, Equatable {
    var kind: QLabKemperKind = .performanceSlot
    /// Performance 1…125 e Slot 1…5 (tipo «Performance + Slot»).
    var performance: Int = 1
    var slot: Int = 1
    /// Slot rapido 1…5 nella performance attiva (CC#50…54, valore 1).
    var quickSlot: Int = 1
    /// Stomp / FX: numero del CC (17…28) e stato (1 = ON, 0 = OFF).
    var stompCC: Int = 17
    var stompOn: Bool = true
    /// Morph (CC#11), valore 0…127.
    var morph: Int = 0

    static let performanceRange = 1...125
    static let slotRange = 1...5
    static let stompRange = 17...28
    static let morphRange = 0...127
    /// Bank Select LSB: porta la parte alta dell'indice (0…4) quando performance × slot supera 128 programmi.
    static let bankSelectCC = 32
    static let morphCC = 11
    /// CC#50…54 = slot rapido 1…5.
    static let quickSlotFirstCC = 50

    init(kind: QLabKemperKind = .performanceSlot, performance: Int = 1, slot: Int = 1, quickSlot: Int = 1,
         stompCC: Int = 17, stompOn: Bool = true, morph: Int = 0) {
        self.kind = kind
        self.performance = performance
        self.slot = slot
        self.quickSlot = quickSlot
        self.stompCC = stompCC
        self.stompOn = stompOn
        self.morph = morph
        self = normalized()
    }

    private enum CodingKeys: String, CodingKey { case kind, performance, slot, quickSlot, stompCC, stompOn, morph }

    /// Tollerante: ogni campo è facoltativo (e un tipo sconosciuto di una versione futura torna «Performance + Slot»).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let storedKind: QLabKemperKind? = try? c.decodeIfPresent(QLabKemperKind.self, forKey: .kind)
        kind = storedKind ?? .performanceSlot
        performance = try c.decodeIfPresent(Int.self, forKey: .performance) ?? 1
        slot = try c.decodeIfPresent(Int.self, forKey: .slot) ?? 1
        quickSlot = try c.decodeIfPresent(Int.self, forKey: .quickSlot) ?? 1
        stompCC = try c.decodeIfPresent(Int.self, forKey: .stompCC) ?? 17
        stompOn = try c.decodeIfPresent(Bool.self, forKey: .stompOn) ?? true
        morph = try c.decodeIfPresent(Int.self, forKey: .morph) ?? 0
        self = normalized()
    }

    /// Valori riportati negli intervalli ammessi.
    func normalized() -> QLabKemperAction {
        var a = self
        a.performance = midiClamp(performance, Self.performanceRange)
        a.slot = midiClamp(slot, Self.slotRange)
        a.quickSlot = midiClamp(quickSlot, Self.slotRange)
        a.stompCC = midiClamp(stompCC, Self.stompRange)
        a.morph = midiClamp(morph, Self.morphRange)
        return a
    }

    /// Indice assoluto del Rig: `(Perf − 1) × 5 + (Slot − 1)`, da 0 (Performance 1 · Slot 1) a 624 (Performance 125 · Slot 5).
    static func rigIndex(performance: Int, slot: Int) -> Int {
        (midiClamp(performance, performanceRange) - 1) * 5 + (midiClamp(slot, slotRange) - 1)
    }

    /// `CC#32 = indice div 128` (Bank Select LSB), `PC = indice mod 128` (Program Change).
    static func bankAndProgram(performance: Int, slot: Int) -> (bank: Int, program: Int) {
        let index = rigIndex(performance: performance, slot: slot)
        return (index / 128, index % 128)
    }

    /// Nome dello stomp / modulo per un CC (17…28). Solo i CC documentati hanno un nome; gli altri restano «CC#n».
    static func stompName(_ cc: Int) -> String? {
        switch cc {
        case 17: return "Stomp A"
        case 18: return "Stomp B"
        case 19: return "Stomp C"
        case 20: return "Stomp D"
        case 22: return "Stomp X"
        case 24: return "Mod"
        case 27: return "Delay"
        default: return nil
        }
    }

    static func stompLabel(_ cc: Int) -> String {
        if let name = stompName(cc) { return "CC#\(cc) · \(name)" }
        return "CC#\(cc)"
    }

    /// Messaggi nell'ordine in cui vanno inviati (Performance + Slot: prima il Bank Select, poi il Program Change).
    var messages: [QLabMidiMessage] {
        let a = normalized()
        switch a.kind {
        case .performanceSlot:
            let pair = Self.bankAndProgram(performance: a.performance, slot: a.slot)
            return [QLabMidiMessage.controlChange(Self.bankSelectCC, pair.bank), QLabMidiMessage.programChange(pair.program)]
        case .quickSlot:
            return [QLabMidiMessage.controlChange(Self.quickSlotFirstCC + a.quickSlot - 1, 1)]
        case .stomp:
            return [QLabMidiMessage.controlChange(a.stompCC, a.stompOn ? 1 : 0)]
        case .morph:
            return [QLabMidiMessage.controlChange(Self.morphCC, a.morph)]
        }
    }

    /// Distintivo dei messaggi, es. `CC#32=0 · PC 11`.
    var badge: String {
        messages.map { $0.detail.replacingOccurrences(of: " = ", with: "=") }.joined(separator: " · ")
    }

    /// Testo per il nome del cue e per l'elenco, es. «Kemper Perf 2 Slot 3».
    var summary: String {
        let a = normalized()
        switch a.kind {
        case .performanceSlot: return "Kemper Perf \(a.performance) Slot \(a.slot)"
        case .quickSlot: return "Kemper Slot rapido \(a.quickSlot)"
        case .stomp:
            let name = Self.stompName(a.stompCC) ?? "CC#\(a.stompCC)"
            return "Kemper \(name) \(a.stompOn ? "ON" : "OFF")"
        case .morph: return "Kemper Morph \(a.morph)"
        }
    }
}

// MARK: - Allen & Heath CQ-20B

enum QLabCQKind: String, Codable, CaseIterable, Identifiable {
    case scene
    case softKey

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scene: return "Scena (1–128)"
        case .softKey: return "Soft Key (1–3)"
        }
    }
}

/// Azione del CQ-20B di un marker (canale MIDI sempre 1).
struct QLabCQAction: Codable, Equatable {
    var kind: QLabCQKind = .scene
    /// Scena 1…128: Bank Select MSB (CC#0) = 0, poi Program Change = scena − 1.
    var scene: Int = 1
    /// Soft Key 1…3: nota 48 (C3), 49 (C#3), 50 (D3); Note On velocity 127 poi Note Off velocity 0.
    var softKey: Int = 1

    static let sceneRange = 1...128
    static let softKeyRange = 1...3
    /// Canale MIDI del CQ-20B (fisso).
    static let channel = 1
    static let firstSoftKeyNote = 48

    init(kind: QLabCQKind = .scene, scene: Int = 1, softKey: Int = 1) {
        self.kind = kind
        self.scene = midiClamp(scene, Self.sceneRange)
        self.softKey = midiClamp(softKey, Self.softKeyRange)
    }

    private enum CodingKeys: String, CodingKey { case kind, scene, softKey }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let storedKind: QLabCQKind? = try? c.decodeIfPresent(QLabCQKind.self, forKey: .kind)
        kind = storedKind ?? .scene
        let storedScene: Int = try c.decodeIfPresent(Int.self, forKey: .scene) ?? 1
        let storedSoftKey: Int = try c.decodeIfPresent(Int.self, forKey: .softKey) ?? 1
        scene = midiClamp(storedScene, Self.sceneRange)
        softKey = midiClamp(storedSoftKey, Self.softKeyRange)
    }

    func normalized() -> QLabCQAction {
        QLabCQAction(kind: kind, scene: scene, softKey: softKey)
    }

    static func note(forSoftKey key: Int) -> Int {
        firstSoftKeyNote + midiClamp(key, softKeyRange) - 1
    }

    /// Nome della nota con C3 = 48 (la numerazione del protocollo del CQ): 48 → C3, 49 → C#3, 50 → D3.
    static func noteName(_ note: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let value = max(note, 0)
        return names[value % 12] + String(value / 12 - 1)
    }

    var messages: [QLabMidiMessage] {
        let a = normalized()
        switch a.kind {
        case .scene:
            return [QLabMidiMessage.controlChange(0, 0), QLabMidiMessage.programChange(a.scene - 1)]
        case .softKey:
            let note = Self.note(forSoftKey: a.softKey)
            let on = QLabMidiMessage(command: .noteOn, byteOne: note, byteTwo: 127, detail: "Note On \(note) · vel. 127")
            let off = QLabMidiMessage(command: .noteOff, byteOne: note, byteTwo: 0, detail: "Note Off \(note) · vel. 0")
            return [on, off]
        }
    }

    var badge: String {
        let a = normalized()
        switch a.kind {
        case .scene: return "CC#0=0 · PC \(a.scene - 1)"
        case .softKey:
            let note = Self.note(forSoftKey: a.softKey)
            return "Note \(note) (\(Self.noteName(note))) · On vel. 127 → Off vel. 0"
        }
    }

    var summary: String {
        let a = normalized()
        switch a.kind {
        case .scene: return "CQ-20B Scena \(a.scene)"
        case .softKey: return "CQ-20B Soft Key \(a.softKey)"
        }
    }
}

// MARK: - Marker e configurazione

/// Marker dei cambi suono: un istante del brano e, per ognuno dei due dispositivi, l'azione da inviare (o nessuna).
struct QLabMidiMarker: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Secondi dall'inizio del brano, sempre arrotondati ai centesimi (`MM:SS.cc`): il testo che vedi è il `pre wait` dello script.
    var time: Double
    var label: String = ""
    var kemper: QLabKemperAction?
    var cq: QLabCQAction?

    init(id: UUID = UUID(), time: Double, label: String = "", kemper: QLabKemperAction? = nil, cq: QLabCQAction? = nil) {
        self.id = id
        self.time = time
        self.label = label
        self.kemper = kemper
        self.cq = cq
    }

    private enum CodingKeys: String, CodingKey { case id, time, label, kemper, cq }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try c.decode(Double.self, forKey: .time)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        let storedKemper: QLabKemperAction? = try? c.decodeIfPresent(QLabKemperAction.self, forKey: .kemper)
        let storedCQ: QLabCQAction? = try? c.decodeIfPresent(QLabCQAction.self, forKey: .cq)
        kemper = storedKemper
        cq = storedCQ
    }

    var hasAction: Bool { kemper != nil || cq != nil }
}

/// Configurazione dei due dispositivi (salvata nel progetto; i valori predefiniti sono già quelli di tutti i giorni).
struct QLabMidiSetup: Codable, Equatable {
    /// Patch / destinazione di QLab del Kemper. Un numero (1, 2…) è il numero della patch MIDI di QLab; un testo è il suo nome.
    var kemperPatch: String = "Kemper Profiler"
    /// Canale MIDI del Kemper (1…16).
    var kemperChannel: Int = 2
    /// Patch / destinazione di QLab del CQ-20B (il canale è sempre 1).
    var cqPatch: String = "CQ-20B"

    static let channelRange = 1...16

    init(kemperPatch: String = "Kemper Profiler", kemperChannel: Int = 2, cqPatch: String = "CQ-20B") {
        self.kemperPatch = kemperPatch
        self.kemperChannel = midiClamp(kemperChannel, Self.channelRange)
        self.cqPatch = cqPatch
    }

    private enum CodingKeys: String, CodingKey { case kemperPatch, kemperChannel, cqPatch }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kemperPatch = try c.decodeIfPresent(String.self, forKey: .kemperPatch) ?? "Kemper Profiler"
        let storedChannel: Int = try c.decodeIfPresent(Int.self, forKey: .kemperChannel) ?? 2
        kemperChannel = midiClamp(storedChannel, Self.channelRange)
        cqPatch = try c.decodeIfPresent(String.self, forKey: .cqPatch) ?? "CQ-20B"
    }

    func normalized() -> QLabMidiSetup {
        QLabMidiSetup(kemperPatch: kemperPatch, kemperChannel: kemperChannel, cqPatch: cqPatch)
    }
}

/// Parte MIDI salvata in `qlab.midi` del file `.artnetstage` (v4.33). Campo facoltativo: i file ≤ 4.32 non lo hanno e si aprono
/// con la configurazione predefinita e nessun marker; viene scritto solo se c'è almeno un marker o una scelta diversa dal predefinito.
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
        setup = storedSetup ?? QLabMidiSetup()
        markers = try c.decodeIfPresent([QLabMidiMarker].self, forKey: .markers) ?? []
    }

    var isDefault: Bool { markers.isEmpty && setup == QLabMidiSetup() }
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

    /// Riepilogo di una riga dell'elenco, es. «Kemper Perf 2 Slot 3 + CQ-20B Soft Key 1».
    static func rowSummary(_ marker: QLabMidiMarker) -> String {
        var parts: [String] = []
        if let k = marker.kemper { parts.append(k.summary) }
        if let c = marker.cq { parts.append(c.summary) }
        return parts.isEmpty ? "nessuna azione" : parts.joined(separator: " + ")
    }

    /// Tutti i MIDI Cue in ordine cronologico (a parità di tempo vale l'ordine dell'elenco). Per ogni marker prima il Kemper, poi il
    /// CQ-20B; le azioni a due messaggi (CC + PC, Note On + Note Off) danno due cue **con lo stesso tempo**, nell'ordine dei messaggi.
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
            let stamp = QLabTime.format(time)
            let label = cleanLabel(marker.label)
            let prefix: String = label.isEmpty ? stamp : "\(stamp) · \(label)"
            if let kemper = marker.kemper {
                let action = kemper.normalized()
                let messages = action.messages
                for message in messages {
                    let suffix: String = messages.count > 1 ? " · \(message.detail)" : ""
                    out.append(QLabMidiCue(device: .kemper, time: time, name: "\(prefix) — \(action.summary)\(suffix)",
                                           message: message, channel: setup.kemperChannel, patch: setup.kemperPatch))
                }
            }
            if let cq = marker.cq {
                let action = cq.normalized()
                let messages = action.messages
                for message in messages {
                    let suffix: String = messages.count > 1 ? " · \(message.detail)" : ""
                    out.append(QLabMidiCue(device: .cq, time: time, name: "\(prefix) — \(action.summary)\(suffix)",
                                           message: message, channel: QLabCQAction.channel, patch: setup.cqPatch))
                }
            }
        }
        return out
    }
}
