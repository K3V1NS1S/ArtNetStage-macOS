import Foundation
import AppKit

// MARK: - Cambi suono MIDI: operazioni del modello, script QLab 5, copia ed esportazione (v4.33)

/// Da dove importare i marker MIDI (marker già presenti sul brano).
enum QLabMidiImportSource {
    case lightMarkers
    case textMarkers
    case regions

    var title: String {
        switch self {
        case .lightMarkers: return "Marker luci (sezioni, picchi, personalizzati)"
        case .textMarkers: return "Marker di testo (inizio frasi)"
        case .regions: return "Inizio delle regioni (Strofa, Ritornello…)"
        }
    }
}

private struct QLabMidiCandidate {
    var time: Double
    var label: String
}

extension QLabSyncModel {

    /// Descrizioni suggerite per i marker (si possono sempre scrivere a mano).
    static let midiLabelPresets = ["Intro Clean", "Strofa Clean", "Ritornello Crunch", "Assolo Lead", "Delay Voce ON", "Delay Voce OFF", "Finale"]

    private var midiTimeCeiling: Double { duration > 0 ? duration : Double.greatestFiniteMagnitude }

    /// Tempo ammesso per un marker MIDI: dentro la traccia e arrotondato ai centesimi.
    private func midiClampTime(_ t: Double) -> Double {
        min(max(QLabMidiPlan.quantized(t), 0), midiTimeCeiling)
    }

    // MARK: Dati del progetto

    /// Parte MIDI da salvare nel file: `nil` se tutto è come predefinito (il file resta identico a quello della 4.32).
    var midiProjectData: QLabMidiProjectData? {
        let data = QLabMidiProjectData(setup: midiSetup.normalized(), markers: midiMarkers)
        return data.isDefault ? nil : data
    }

    // MARK: Marker

    func selectMidiMarker(_ id: UUID?) {
        if selectedMidiMarkerID != id { selectedMidiMarkerID = id }
    }

    @discardableResult
    func addMidiMarker(at time: Double, label: String = "", kemper: QLabKemperAction? = nil, cq: QLabCQAction? = nil) -> UUID {
        let marker = QLabMidiMarker(time: midiClampTime(time), label: label, kemper: kemper, cq: cq)
        midiMarkers.append(marker)
        midiMarkers.sort { $0.time < $1.time }
        selectedMidiMarkerID = marker.id
        return marker.id
    }

    func removeMidiMarker(_ id: UUID) {
        midiMarkers.removeAll { $0.id == id }
        if selectedMidiMarkerID == id { selectedMidiMarkerID = nil }
    }

    /// Modifica un marker in un solo passo (un solo passo di Undo): tempo ai centesimi dentro la traccia, azioni nei loro intervalli,
    /// elenco sempre in ordine cronologico.
    func updateMidiMarker(_ id: UUID, _ change: (inout QLabMidiMarker) -> Void) {
        guard let index = midiMarkers.firstIndex(where: { $0.id == id }) else { return }
        let before = midiMarkers[index]
        var marker = before
        change(&marker)
        marker.time = midiClampTime(marker.time)
        marker.label = marker.label.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        if let k = marker.kemper { marker.kemper = k.normalized() } else { marker.kemperPresetID = nil }
        if let c = marker.cq { marker.cq = c.normalized() } else { marker.cqPresetID = nil }
        guard marker != before else { return }
        midiMarkers[index] = marker
        if marker.time != before.time { midiMarkers.sort { $0.time < $1.time } }
    }

    // MARK: Libreria Suoni (4.34)

    func kemperPreset(_ id: UUID?) -> QLabKemperPreset? {
        guard let id else { return nil }
        return midiSetup.kemperPresets.first(where: { $0.id == id })
    }

    func cqPreset(_ id: UUID?) -> QLabCQPreset? {
        guard let id else { return nil }
        return midiSetup.cqPresets.first(where: { $0.id == id })
    }

    @discardableResult
    func addKemperPreset(name: String, action: QLabKemperAction = QLabKemperAction()) -> UUID {
        let preset = QLabKemperPreset(name: name, action: action.normalized())
        midiSetup.kemperPresets.append(preset)
        return preset.id
    }

    @discardableResult
    func addCQPreset(name: String, action: QLabCQAction = QLabCQAction()) -> UUID {
        let preset = QLabCQPreset(name: name, action: action.normalized())
        midiSetup.cqPresets.append(preset)
        return preset.id
    }

    /// Modifica un preset Kemper; i marker collegati ne seguono subito l'azione.
    func updateKemperPreset(_ id: UUID, _ change: (inout QLabKemperPreset) -> Void) {
        guard let index = midiSetup.kemperPresets.firstIndex(where: { $0.id == id }) else { return }
        let before = midiSetup.kemperPresets[index]
        var preset = before
        change(&preset)
        preset.name = preset.name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        preset.action = preset.action.normalized()
        guard preset != before else { return }
        midiSetup.kemperPresets[index] = preset
        for j in midiMarkers.indices where midiMarkers[j].kemperPresetID == id {
            midiMarkers[j].kemper = preset.action
        }
    }

    func updateCQPreset(_ id: UUID, _ change: (inout QLabCQPreset) -> Void) {
        guard let index = midiSetup.cqPresets.firstIndex(where: { $0.id == id }) else { return }
        let before = midiSetup.cqPresets[index]
        var preset = before
        change(&preset)
        preset.name = preset.name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        preset.action = preset.action.normalized()
        guard preset != before else { return }
        midiSetup.cqPresets[index] = preset
        for j in midiMarkers.indices where midiMarkers[j].cqPresetID == id {
            midiMarkers[j].cq = preset.action
        }
    }

    /// Elimina un preset: i marker che lo usavano conservano l'azione, come personalizzata.
    func removeKemperPreset(_ id: UUID) {
        midiSetup.kemperPresets.removeAll { $0.id == id }
        for j in midiMarkers.indices where midiMarkers[j].kemperPresetID == id { midiMarkers[j].kemperPresetID = nil }
    }

    func removeCQPreset(_ id: UUID) {
        midiSetup.cqPresets.removeAll { $0.id == id }
        for j in midiMarkers.indices where midiMarkers[j].cqPresetID == id { midiMarkers[j].cqPresetID = nil }
    }

    /// Sceglie il preset Kemper di un marker (nil = azione personalizzata, resta quella attuale).
    func setMarkerKemperPreset(_ markerID: UUID, _ presetID: UUID?) {
        let preset = kemperPreset(presetID)
        updateMidiMarker(markerID) { m in
            if let preset {
                m.kemper = preset.action
                m.kemperPresetID = preset.id
            } else {
                m.kemperPresetID = nil
            }
        }
    }

    func setMarkerCQPreset(_ markerID: UUID, _ presetID: UUID?) {
        let preset = cqPreset(presetID)
        updateMidiMarker(markerID) { m in
            if let preset {
                m.cq = preset.action
                m.cqPresetID = preset.id
            } else {
                m.cqPresetID = nil
            }
        }
    }

    /// «Salva come preset»: crea un preset dall'azione personalizzata del marker (nome = descrizione del marker o riepilogo) e lo collega.
    func saveMarkerKemperAsPreset(_ markerID: UUID) {
        guard let marker = midiMarkers.first(where: { $0.id == markerID }), let action = marker.kemper else { return }
        let label = QLabMidiPlan.cleanLabel(marker.label)
        let id = addKemperPreset(name: label.isEmpty ? action.summary : label, action: action)
        setMarkerKemperPreset(markerID, id)
    }

    func saveMarkerCQAsPreset(_ markerID: UUID) {
        guard let marker = midiMarkers.first(where: { $0.id == markerID }), let action = marker.cq else { return }
        let label = QLabMidiPlan.cleanLabel(marker.label)
        let id = addCQPreset(name: label.isEmpty ? action.summary : label, action: action)
        setMarkerCQPreset(markerID, id)
    }

    func setMidiMarkerTime(_ id: UUID, _ time: Double) {
        updateMidiMarker(id) { $0.time = time }
    }

    func setMidiMarkerLabel(_ id: UUID, _ label: String) {
        updateMidiMarker(id) { $0.label = label }
    }

    /// Copia di un marker (azioni comprese) alla posizione della testina; se la testina è già lì, un secondo più avanti.
    @discardableResult
    func duplicateMidiMarker(_ id: UUID) -> UUID? {
        guard let source = midiMarkers.first(where: { $0.id == id }) else { return nil }
        var time = clock.time
        if abs(time - source.time) < 0.005 { time = source.time + 1.0 }
        let newID = addMidiMarker(at: time, label: source.label, kemper: source.kemper, cq: source.cq)
        updateMidiMarker(newID) { m in
            m.kemperPresetID = source.kemperPresetID
            m.cqPresetID = source.cqPresetID
        }
        return newID
    }

    /// Importa come marker MIDI (senza azioni: le scegli tu) i marker già presenti sul brano. Salta quelli che cadono dove c'è già
    /// un marker MIDI. Restituisce quanti ne ha aggiunti.
    @discardableResult
    func importMidiMarkers(from source: QLabMidiImportSource) -> Int {
        var candidates: [QLabMidiCandidate] = []
        switch source {
        case .lightMarkers:
            for m in markers {
                let label: String = m.label.trimmingCharacters(in: .whitespaces).isEmpty ? "Marker" : m.label
                candidates.append(QLabMidiCandidate(time: m.time, label: label))
            }
        case .textMarkers:
            for (index, m) in textMarkers.enumerated() {
                candidates.append(QLabMidiCandidate(time: m.time, label: "Frase \(index + 1)"))
            }
        case .regions:
            for r in regions where !r.annotation {
                candidates.append(QLabMidiCandidate(time: r.start, label: r.label))
            }
        }
        var added = 0
        var lastID: UUID?
        for candidate in candidates {
            let time = midiClampTime(candidate.time)
            if midiMarkers.contains(where: { abs($0.time - time) < 0.005 }) { continue }
            let marker = QLabMidiMarker(time: time, label: QLabMidiPlan.cleanLabel(candidate.label))
            midiMarkers.append(marker)
            lastID = marker.id
            added += 1
        }
        if added > 0 {
            midiMarkers.sort { $0.time < $1.time }
            selectedMidiMarkerID = lastID
            statusMessage = "Importati \(added) marker MIDI da: \(source.title). Scegli per ognuno l'azione Kemper e / o CQ-20B."
        } else {
            statusMessage = "Nessun marker da importare da: \(source.title) (non ce ne sono, oppure ci sono già marker MIDI negli stessi punti)."
        }
        return added
    }

    func setKemperChannel(_ channel: Int) {
        let clamped = min(max(channel, QLabMidiSetup.channelRange.lowerBound), QLabMidiSetup.channelRange.upperBound)
        guard midiSetup.kemperChannel != clamped else { return }
        midiSetup.kemperChannel = clamped
    }

    // MARK: Stato per l'interfaccia

    var midiSongName: String { audioURL.map { $0.deletingPathExtension().lastPathComponent } ?? "" }

    var midiCues: [QLabMidiCue] { QLabMidiPlan.cues(markers: midiMarkers, setup: midiSetup) }

    /// Perché lo script non si può ancora generare (nil = pronto).
    var midiIssue: String? {
        if midiMarkers.isEmpty {
            return "Aggiungi almeno un marker MIDI: «Marker alla testina», un click sulla forma d'onda (con l'interruttore attivo) oppure «Importa dal brano»."
        }
        if !midiMarkers.contains(where: { $0.hasAction }) {
            return "Nessun marker ha un'azione: attiva Kemper e / o CQ-20B su almeno un marker."
        }
        return nil
    }

    /// Riepilogo breve: «4 marker · 7 MIDI Cue (Kemper 5 · CQ-20B 2)».
    var midiSummary: String {
        let cues = midiCues
        let kemperCount = cues.filter { $0.device == .kemper }.count
        let cqCount = cues.filter { $0.device == .cq }.count
        let withAction = midiMarkers.filter { $0.hasAction }.count
        var text = "\(withAction) marker con azione · \(cues.count) MIDI Cue (Kemper \(kemperCount) · CQ-20B \(cqCount))"
        let without = midiMarkers.count - withAction
        if without > 0 { text += " · \(without) senza azione (saltati)" }
        return text
    }

    // MARK: Script AppleScript per QLab 5

    /// Script deterministico (nessuna IA): un Group Cue in modalità Timeline «MIDI — <brano>» con un MIDI Cue per messaggio, in ordine
    /// cronologico. Ogni cue ha `pre wait` = tempo esatto del marker (centesimi), nome leggibile, `command`, `channel`, `byte one`,
    /// `byte two` e patch, impostati con `qlTry` (un'impostazione non accettata dalla tua versione di QLab viene saltata e annotata nel
    /// Log senza fermare lo script). Le azioni a due messaggi danno due cue con lo stesso `pre wait`, il Bank Select / Note On per primo.
    func buildMidiScript() -> String {
        let setup = midiSetup.normalized()
        let cues = midiCues
        let song = midiSongName
        let groupName: String = song.isEmpty ? "MIDI — canzone" : "MIDI — " + song
        let groupLiteral = Self.asString(groupName)
        let kemperCount = cues.filter { $0.device == .kemper }.count
        let cqCount = cues.filter { $0.device == .cq }.count
        let withAction = midiMarkers.filter { $0.hasAction }.count
        let without = midiMarkers.count - withAction
        let kemperPatchText: String = setup.kemperPatch.trimmingCharacters(in: .whitespaces).isEmpty ? "(nessuna: MIDI Cue non assegnato)" : setup.kemperPatch
        let cqPatchText: String = setup.cqPatch.trimmingCharacters(in: .whitespaces).isEmpty ? "(nessuna: MIDI Cue non assegnato)" : setup.cqPatch

        var s = "-- ArtNet Stage \(AppInfo.version) · Cambi suono MIDI sincronizzati: Kemper Profiler Head e Allen & Heath CQ-20B (QLab 5)\n"
        s += "-- Group Cue in modalità Timeline «\(groupName)» con \(cues.count) MIDI Cue da \(withAction) marker (Kemper \(kemperCount) · CQ-20B \(cqCount)).\n"
        s += "-- Ogni MIDI Cue parte al tempo esatto del marker: pre wait = secondi dall'inizio del brano (centesimi, come MM:SS.cc).\n"
        s += "-- Solo cambi suono: nessun BPM, MIDI Clock o Tap Tempo (il CC#30 non viene mai inviato).\n"
        s += "-- Kemper Profiler Head: patch «\(kemperPatchText)» · canale MIDI \(setup.kemperChannel).\n"
        s += "-- Allen & Heath CQ-20B: patch «\(cqPatchText)» · canale MIDI \(QLabCQAction.channel) (fisso).\n"
        s += "-- Kemper Performance + Slot (0-based): indice = (Performance − 1) × 5 + (Slot − 1); CC#32 (Bank Select LSB) = indice div 128 (0…4), Program Change = indice mod 128 (0…127).\n"
        s += "--   Banco 0 (fino a Performance 26 · Slot 3): solo il Program Change, nessun CC#0 / CC#32. Dal banco 1 (Performance 26 · Slot 4): prima il CC#32 poi il PC, allo stesso istante.\n"
        s += "--   Slot rapido nella Performance attiva (Manuale 14.2): CC#50…54 = 127 (pressione) e subito dopo = 0 (rilascio), stesso pre wait, nessun PC · Stomp / FX: CC#17…28 (1 = ON, 0 = OFF) · Morph: CC#11 (0…127).\n"
        s += "--   Ogni cue del Kemper imposta la propria patch MIDI e il canale \(setup.kemperChannel), diversi da quelli del CQ-20B (canale 1).\n"
        s += "-- CQ-20B Scena N: Bank Select MSB CC#0 = 0, poi Program Change = N − 1 · Soft Key 1 / 2 / 3 = nota 48 / 49 / 50 (C3, C#3, D3): Note On velocity 127, poi Note Off velocity 0.\n"
        s += "-- Patch: un numero (es. 1) è il numero della patch MIDI del workspace (Workspace Settings > MIDI, consigliato); un testo è il nome della patch.\n"
        s += "-- Se la tua versione di QLab non accetta una proprietà (command, channel, byte one, byte two, patch) lo script la salta e lo scrive nel Log di Script Editor.\n"
        if without > 0 {
            s += "-- \(without) marker senza azione Kemper / CQ-20B: non generano cue.\n"
        }
        s += "-- Cue in ordine cronologico (\(cues.count)):\n"
        for cue in cues {
            s += "--   \(cue.name)   [canale \(cue.channel) · \(Self.midiMessageText(cue.message))]\n"
        }
        s += "\n"
        s += QLabMidiScriptText.handlers
        s += "\n\n"
        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Group\"\n"
        s += "    set grp to last item of (selected as list)\n"
        s += "    set q name of grp to \(groupLiteral)\n"
        s += "    set mode of grp to timeline\n"
        s += "    set grpID to uniqueID of grp\n"
        for cue in cues {
            let patch = QLabMidiPlan.patchArguments(cue.patch)
            let nameLiteral = Self.asString(cue.name)
            let patchNameLiteral = Self.asString(Self.plainName(patch.name))
            let secondByte: Int = cue.message.byteTwo ?? -1
            s += "\n    -- \(cue.name)   [\(cue.device.rawValue) · canale \(cue.channel) · \(Self.midiMessageText(cue.message))]\n"
            var call = "    my addMidi(grpID, \(nameLiteral), \(Self.num(cue.time, 2)), \"\(cue.message.command.rawValue)\", "
            call += "\(cue.channel), \(cue.message.byteOne), \(secondByte), \(patch.number), \(patchNameLiteral))\n"
            s += call
        }
        s += "end tell\n\n"
        s += "log \"ArtNet Stage \(AppInfo.version): creato il gruppo MIDI con \" & cueCount & \" MIDI Cue.\"\n"
        s += "if patchFailures > 0 then log \"ATTENZIONE: patch non assegnata su \" & patchFailures & \" MIDI Cue: assegnala dall'Inspector (scheda MIDI) oppure scrivi nella configurazione il numero della patch di QLab.\"\n"
        return s
    }

    /// «control_change 32 0», «program_change 11», «note_on 48 127».
    private static func midiMessageText(_ message: QLabMidiMessage) -> String {
        var text = "\(message.command.rawValue) \(message.byteOne)"
        if let second = message.byteTwo { text += " \(second)" }
        return text
    }

    // MARK: Copia ed esportazione

    func copyMidiScript() {
        TextBufferHub.shared.flushAll()
        if let issue = midiIssue {
            statusMessage = issue
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildMidiScript(), forType: .string)
        statusMessage = "Script MIDI QLab 5 copiato negli appunti: \(midiSummary). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }

    /// «Esporta Script…»: testo AppleScript (.txt) oppure script compilato (.scpt, con `osacompile`; se la compilazione non riesce
    /// — per esempio QLab non è installato su questo Mac — resta il file di testo).
    func exportMidiScript() {
        TextBufferHub.shared.flushAll()
        if let issue = midiIssue {
            statusMessage = issue
            return
        }
        let script = buildMidiScript()
        let song: String = midiSongName.isEmpty ? "ArtNet Stage" : midiSongName
        let baseName = "Script MIDI QLab - " + song
        let panel = NSSavePanel()
        panel.title = "Esporta Script MIDI QLab 5"
        panel.prompt = "Esporta"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = baseName + ".txt"
        let chooser = QLabMidiExportChooser(panel: panel, baseName: baseName)
        panel.accessoryView = chooser.view
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let wantsCompiled = chooser.isCompiled
        var url = picked
        let ext = url.pathExtension.lowercased()
        if wantsCompiled && ext != "scpt" {
            url = url.deletingPathExtension().appendingPathExtension("scpt")
        } else if !wantsCompiled && ext == "scpt" {
            url = url.deletingPathExtension().appendingPathExtension("txt")
        }
        if wantsCompiled {
            if let failure = Self.compileAppleScript(Self.asciiOnly(script), to: url) {
                let fallback = url.deletingPathExtension().appendingPathExtension("txt")
                do {
                    try script.write(to: fallback, atomically: true, encoding: .utf8)
                    statusMessage = "Compilazione non riuscita (\(failure)): ho salvato lo script come testo, \(fallback.lastPathComponent). Aprilo in Script Editor."
                } catch {
                    statusMessage = "Esportazione non riuscita: \(error.localizedDescription)"
                }
            } else {
                statusMessage = "Script compilato salvato: \(url.lastPathComponent) (\(midiSummary))."
            }
            return
        }
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Script MIDI salvato: \(url.lastPathComponent) (\(midiSummary))."
        } catch {
            statusMessage = "Esportazione non riuscita: \(error.localizedDescription)"
        }
    }

    /// Per la compilazione: solo ASCII (le lettere accentate e i simboli stanno nei commenti; nei testi del codice ci sono già `my ch(n)`).
    static func asciiOnly(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive], locale: nil)
        var out = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if scalar.value < 0x80 {
                out.append(scalar)
                continue
            }
            switch scalar.value {
            case 0x2013, 0x2014, 0x2212: out.append("-")
            case 0x00B7, 0x2022: out.append(".")
            case 0x2026: out.append(".")
            case 0x00AB, 0x00BB: out.append("\"")
            default: out.append("?")
            }
        }
        return String(out)
    }

    /// Compila `source` in `destination` con `/usr/bin/osacompile`. Restituisce nil se è andata bene, altrimenti il motivo.
    static func compileAppleScript(_ source: String, to destination: URL) -> String? {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("ArtNetStage-midi-\(UUID().uuidString).applescript")
        do {
            try source.write(to: temporary, atomically: true, encoding: .utf8)
        } catch {
            return error.localizedDescription
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        task.arguments = ["-o", destination.path, temporary.path]
        let errorPipe = Pipe()
        task.standardError = errorPipe
        task.standardOutput = Pipe()
        do {
            try task.run()
        } catch {
            return error.localizedDescription
        }
        let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        if task.terminationStatus == 0 { return nil }
        let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "osacompile ha restituito il codice \(task.terminationStatus)" : text
    }
}

/// Accessorio del pannello «Esporta Script…»: scelta del formato (testo oppure compilato) e adeguamento del nome del file.
final class QLabMidiExportChooser: NSObject {
    let view: NSView
    private let popup: NSPopUpButton
    private weak var panel: NSSavePanel?
    private let baseName: String

    var isCompiled: Bool { popup.indexOfSelectedItem == 1 }

    init(panel: NSSavePanel, baseName: String) {
        let label = NSTextField(labelWithString: "Formato:")
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Testo AppleScript (.txt)", "Script compilato (.scpt)"])
        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        self.view = stack
        self.popup = popup
        self.panel = panel
        self.baseName = baseName
        super.init()
        popup.target = self
        popup.action = #selector(formatChanged(_:))
    }

    @objc private func formatChanged(_ sender: Any?) {
        panel?.nameFieldStringValue = baseName + (isCompiled ? ".scpt" : ".txt")
    }
}

// MARK: - Testo fisso dello script

/// Handler AppleScript dello script MIDI (testo fisso: gli argomenti di ogni cue arrivano dalle chiamate `my addMidi(…)`).
/// Tutto ASCII: lo stesso testo si compila con `osacompile` senza sorprese di codifica.
private enum QLabMidiScriptText {
    static let handlers = #"""
property cueCount : 0
property patchFailures : 0

-- Carattere dal suo codice Unicode: i nomi con lettere accentate o trattini lunghi sono scritti cosi (my ch(233) = e accentata),
-- qualunque sia la codifica con cui il testo e stato copiato o salvato.
on ch(n)
    return character id n
end ch

-- Impostazioni facoltative: se la tua versione di QLab non le accetta vengono saltate senza interrompere lo script.
on qlTry(cmd)
    try
        run script "tell application id \"com.figure53.QLab.5\" to tell front workspace to " & cmd
        return true
    on error
        return false
    end try
end qlTry

-- Sostituisce ogni findText con replText (serve per provare sia program_change sia program change).
on swapText(sourceText, findText, replText)
    set oldDelims to AppleScript's text item delimiters
    set AppleScript's text item delimiters to findText
    set pieces to text items of sourceText
    set AppleScript's text item delimiters to replText
    set joined to pieces as text
    set AppleScript's text item delimiters to oldDelims
    return joined
end swapText

-- Collega il MIDI Cue alla sua patch: numero (> 0, numero della patch MIDI del workspace) oppure nome. Senza patch non fa nulla.
on setPatch(mID, patchNum, patchName)
    if patchNum > 0 then
        if my qlTry("set midi patch number of cue id \"" & mID & "\" to " & patchNum) then return true
        if my qlTry("set patch of cue id \"" & mID & "\" to " & patchNum) then return true
    else if patchName is not "" then
        if my qlTry("set midi patch name of cue id \"" & mID & "\" to \"" & patchName & "\"") then return true
        if my qlTry("set patch of cue id \"" & mID & "\" to \"" & patchName & "\"") then return true
    else
        return true
    end if
    set my patchFailures to (my patchFailures) + 1
    return false
end setPatch

-- Crea un MIDI Cue dentro il gruppo grpID: parte al secondo atTime (pre wait). secondByte = -1: il messaggio non ha un secondo byte
-- (Program Change). cmdName e la costante del dizionario di QLab 5: control_change, program_change, note_on, note_off.
on addMidi(grpID, cueName, atTime, cmdName, chan, firstByte, secondByte, patchNum, patchName)
    set mID to ""
    tell application id "com.figure53.QLab.5" to tell front workspace
        make type "MIDI"
        set newCue to last item of (selected as list)
        set q name of newCue to cueName
        set pre wait of newCue to atTime
        set mID to uniqueID of newCue
        move cue id mID to end of cue id grpID
    end tell
    set my cueCount to (my cueCount) + 1
    my qlTry("set message type of cue id \"" & mID & "\" to voice")
    if not (my qlTry("set command of cue id \"" & mID & "\" to " & cmdName)) then
        if not (my qlTry("set command of cue id \"" & mID & "\" to " & (my swapText(cmdName, "_", " ")))) then
            log "MIDI Cue " & cueName & ": il comando " & cmdName & " non e stato accettato (impostalo dall'Inspector)."
        end if
    end if
    my qlTry("set channel of cue id \"" & mID & "\" to " & chan)
    my qlTry("set byte one of cue id \"" & mID & "\" to " & firstByte)
    if secondByte >= 0 then my qlTry("set byte two of cue id \"" & mID & "\" to " & secondByte)
    my setPatch(mID, patchNum, patchName)
end addMidi
"""#
}
