import Foundation
import AppKit

// MARK: - Fumo (v4.40): marker della macchina del fumo comandata da un relè USB

/// Un getto di fumo: istante sulla traccia, etichetta facoltativa, secondi di relè acceso, numero del relè.
struct QLabFogMarker: Identifiable, Codable, Equatable {
    var id = UUID()
    var time: Double
    var label: String = ""
    var duration: Double = QLabFog.defaultDuration
    var relay: Int = QLabFog.defaultRelay

    var end: Double { time + duration }

    init(id: UUID = UUID(), time: Double, label: String = "",
         duration: Double = QLabFog.defaultDuration, relay: Int = QLabFog.defaultRelay) {
        self.id = id
        self.time = max(time, 0)
        self.label = label
        self.duration = QLabFog.clampDuration(duration)
        self.relay = QLabFog.clampRelay(relay)
    }

    private enum CodingKeys: String, CodingKey { case id, time, label, duration, relay }

    /// Tollerante: solo il tempo è indispensabile.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try? c.decodeIfPresent(UUID.self, forKey: .id)
        let t = try c.decode(Double.self, forKey: .time)
        let l = try? c.decodeIfPresent(String.self, forKey: .label)
        let d = try? c.decodeIfPresent(Double.self, forKey: .duration)
        let r = try? c.decodeIfPresent(Int.self, forKey: .relay)
        self.init(id: rawID ?? UUID(), time: t, label: l ?? "",
                  duration: d ?? QLabFog.defaultDuration, relay: r ?? QLabFog.defaultRelay)
    }
}

/// Parte «fumo» del file `.artnetstage` (chiave `qlab.fog`).
struct QLabFogData: Codable, Equatable {
    var markers: [QLabFogMarker] = []
    var defaultDuration: Double = QLabFog.defaultDuration
    var defaultRelay: Int = QLabFog.defaultRelay

    var isDefault: Bool {
        markers.isEmpty && defaultDuration == QLabFog.defaultDuration && defaultRelay == QLabFog.defaultRelay
    }

    init(markers: [QLabFogMarker] = [], defaultDuration: Double = QLabFog.defaultDuration,
         defaultRelay: Int = QLabFog.defaultRelay) {
        self.markers = markers
        self.defaultDuration = defaultDuration
        self.defaultRelay = defaultRelay
    }

    private enum CodingKeys: String, CodingKey { case markers, defaultDuration, defaultRelay }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        markers = try c.decodeIfPresent([QLabFogMarker].self, forKey: .markers) ?? []
        let d = try? c.decodeIfPresent(Double.self, forKey: .defaultDuration)
        let r = try? c.decodeIfPresent(Int.self, forKey: .defaultRelay)
        defaultDuration = QLabFog.clampDuration(d ?? QLabFog.defaultDuration)
        defaultRelay = QLabFog.clampRelay(r ?? QLabFog.defaultRelay)
    }
}

/// Regole e testi deterministici del fumo (nessuna dipendenza dall'interfaccia).
enum QLabFog {
    static let defaultDuration = 3.0
    static let defaultRelay = 1
    static let durationRange: ClosedRange<Double> = 0.5...30.0
    static let relayRange: ClosedRange<Int> = 1...8

    static func clampDuration(_ d: Double) -> Double {
        guard d.isFinite else { return defaultDuration }
        let rounded = (d * 100).rounded() / 100
        return min(max(rounded, durationRange.lowerBound), durationRange.upperBound)
    }

    static func clampRelay(_ r: Int) -> Int { min(max(r, relayRange.lowerBound), relayRange.upperBound) }

    /// Secondi per Python: `3`, `5.5`, `2.25`.
    static func pythonSeconds(_ d: Double) -> String {
        var s = String(format: "%.2f", clampDuration(d))
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// Secondi per i nomi: `3.0`, `5.5`, `2.25`.
    static func displaySeconds(_ d: Double) -> String {
        let s = pythonSeconds(d)
        return s.contains(".") ? s : s + ".0"
    }

    static func cleanLabel(_ label: String) -> String {
        label.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// `01:12.50 · Fumo 3.0s — Drop`
    static func cueName(_ m: QLabFogMarker) -> String {
        var name = "\(QLabTime.format(m.time)) · Fumo \(displaySeconds(m.duration))s"
        let label = cleanLabel(m.label)
        if !label.isEmpty { name += " — " + label }
        return name
    }

    /// Il contenuto esatto della Script Cue (una sola riga di AppleScript).
    static func scriptSource(relay: Int, duration: Double) -> String {
        let r = clampRelay(relay)
        let d = pythonSeconds(duration)
        return "do shell script \"DYLD_LIBRARY_PATH=/opt/homebrew/lib /usr/bin/python3 -c \\\"import pyhid_usb_relay, time; r = pyhid_usb_relay.find(); r.set_state(\(r), True); time.sleep(\(d)); r.set_state(\(r), False)\\\" > /dev/null 2>&1 &\""
    }
}

extension QLabSyncModel {

    private var fogTimeCeiling: Double { duration > 0 ? duration : .greatestFiniteMagnitude }

    private func fogClampTime(_ t: Double) -> Double {
        min(max((t * 100).rounded() / 100, 0), fogTimeCeiling)
    }

    /// Parte fumo da salvare: `nil` se è tutto come predefinito.
    var fogProjectData: QLabFogData? {
        let data = QLabFogData(markers: fogMarkers, defaultDuration: fogDefaultDuration, defaultRelay: fogDefaultRelay)
        return data.isDefault ? nil : data
    }

    // MARK: Marker fumo

    func selectFogMarker(_ id: UUID?) {
        if selectedFogMarkerID != id { selectedFogMarkerID = id }
    }

    @discardableResult
    func addFogMarker(at time: Double, label: String = "", duration: Double? = nil, relay: Int? = nil) -> UUID {
        let marker = QLabFogMarker(time: fogClampTime(time), label: label,
                                   duration: duration ?? fogDefaultDuration, relay: relay ?? fogDefaultRelay)
        fogMarkers.append(marker)
        fogMarkers.sort { $0.time < $1.time }
        selectedFogMarkerID = marker.id
        return marker.id
    }

    func removeFogMarker(_ id: UUID) {
        fogMarkers.removeAll { $0.id == id }
        if selectedFogMarkerID == id { selectedFogMarkerID = nil }
    }

    /// Modifica un marker in un solo passo di Annulla; l'elenco resta in ordine cronologico.
    func updateFogMarker(_ id: UUID, _ change: (inout QLabFogMarker) -> Void) {
        guard let index = fogMarkers.firstIndex(where: { $0.id == id }) else { return }
        let before = fogMarkers[index]
        var marker = before
        change(&marker)
        marker.time = fogClampTime(marker.time)
        marker.duration = QLabFog.clampDuration(marker.duration)
        marker.relay = QLabFog.clampRelay(marker.relay)
        guard marker != before else { return }
        fogMarkers[index] = marker
        if marker.time != before.time { fogMarkers.sort { $0.time < $1.time } }
    }

    /// Copia il marker alla testina (o 1 s dopo l'originale se la testina è sullo stesso istante).
    func duplicateFogMarker(_ id: UUID) {
        guard let s = fogMarkers.first(where: { $0.id == id }) else { return }
        var t = clock.time
        if abs(t - s.time) < 0.005 { t = s.time + max(s.duration, 1.0) }
        addFogMarker(at: t, label: s.label, duration: s.duration, relay: s.relay)
    }

    func applyFogDefaultDurationToAll() {
        let d = QLabFog.clampDuration(fogDefaultDuration)
        var all = fogMarkers
        for i in all.indices { all[i].duration = d }
        if all != fogMarkers { fogMarkers = all }
    }

    /// Il getto successivo sullo stesso relè parte prima che questo sia finito: il primo comando spegnerebbe il relè in anticipo.
    func fogOverlaps(_ m: QLabFogMarker) -> Bool {
        fogMarkers.contains { o in
            o.id != m.id && o.relay == m.relay && o.time >= m.time && o.time < m.end
        }
    }

    // MARK: Script AppleScript per QLab 5

    var fogIssue: String? {
        fogMarkers.isEmpty ? "Aggiungi almeno un marker fumo: «Nuovo marker fumo qui» oppure un click sulla forma d'onda (con l'interruttore attivo)." : nil
    }

    var fogSummary: String { "\(fogMarkers.count) Script Cue fumo" }

    func buildFogScript() -> String {
        let cues = fogMarkers.sorted { $0.time < $1.time }
        let song = midiSongName
        let groupName: String = song.isEmpty ? "Fumo — canzone" : "Fumo — " + song

        var s = "-- ArtNet Stage \(AppInfo.version) · Macchina del fumo su relè USB (QLab 5)\n"
        s += "-- Group Cue in modalità Timeline con \(cues.count) Script Cue; pre wait = secondi dall'inizio del brano.\n"
        for m in cues {
            s += "--   \(QLabFog.cueName(m))   [relè \(m.relay)]\n"
        }
        s += "\n"
        s += """
        property cueCount : 0

        on ch(n)
            return character id n
        end ch

        on addFog(grpID, cueName, atTime, cueSource)
            set cueID to ""
            tell application id "com.figure53.QLab.5" to tell front workspace
                make type "Script"
                set newCue to last item of (selected as list)
                set q name of newCue to cueName
                set pre wait of newCue to atTime
                set script source of newCue to cueSource
                set cueID to uniqueID of newCue
                move cue id cueID to end of cue id grpID
            end tell
            set my cueCount to (my cueCount) + 1
        end addFog
        """
        s += "\n\n"
        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Group\"\n"
        s += "    set grp to last item of (selected as list)\n"
        s += "    set q name of grp to \(Self.asString(groupName))\n"
        s += "    set mode of grp to timeline\n"
        s += "    set grpID to uniqueID of grp\n"
        for m in cues {
            let source = QLabFog.scriptSource(relay: m.relay, duration: m.duration)
            s += "\n    my addFog(grpID, \(Self.asString(QLabFog.cueName(m))), \(Self.num(m.time, 2)), \(Self.asString(source)))\n"
        }
        s += "end tell\n\n"
        s += "log \"ArtNet Stage \(AppInfo.version): creato il gruppo Fumo con \" & cueCount & \" Script Cue.\"\n"
        return s
    }

    func copyFogScript() {
        TextBufferHub.shared.flushAll()
        if let issue = fogIssue {
            statusMessage = issue
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildFogScript(), forType: .string)
        statusMessage = "Script Fumo QLab 5 copiato negli appunti: \(fogSummary). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }

    func exportFogScript() {
        TextBufferHub.shared.flushAll()
        if let issue = fogIssue {
            statusMessage = issue
            return
        }
        let script = buildFogScript()
        let song: String = midiSongName.isEmpty ? "ArtNet Stage" : midiSongName
        let baseName = "Script Fumo QLab - " + song
        let panel = NSSavePanel()
        panel.title = "Esporta Script Fumo QLab 5"
        panel.prompt = "Esporta"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = baseName + ".txt"
        let chooser = QLabMidiExportChooser(panel: panel, baseName: baseName)
        panel.accessoryView = chooser.view
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        var url = picked
        let ext = url.pathExtension.lowercased()
        if chooser.isCompiled {
            if ext != "scpt" { url = url.deletingPathExtension().appendingPathExtension("scpt") }
            if let failure = Self.compileAppleScript(Self.asciiOnly(script), to: url) {
                let fallback = url.deletingPathExtension().appendingPathExtension("txt")
                do {
                    try script.write(to: fallback, atomically: true, encoding: .utf8)
                    statusMessage = "Compilazione non riuscita (\(failure)): ho salvato lo script come testo, \(fallback.lastPathComponent)."
                } catch {
                    statusMessage = "Esportazione non riuscita: \(error.localizedDescription)"
                }
            } else {
                statusMessage = "Script compilato salvato: \(url.lastPathComponent) (\(fogSummary))."
            }
            return
        }
        if ext == "scpt" { url = url.deletingPathExtension().appendingPathExtension("txt") }
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Script Fumo salvato: \(url.lastPathComponent) (\(fogSummary))."
        } catch {
            statusMessage = "Esportazione non riuscita: \(error.localizedDescription)"
        }
    }
}
