import Foundation

// MARK: - Strobo per sezione (v4.41)

/// Strobo di UNA luce in UNA sezione (da un marker al successivo). Assente nel dizionario = spento.
struct QLabSectionStrobe: Codable, Equatable {
    var active: Bool = false
    /// Valore DMX scelto quando è attivo (resta memorizzato anche quando si spegne).
    var value: Int = 0

    init(active: Bool = false, value: Int = 0) {
        self.active = active
        self.value = value
    }

    private enum CodingKeys: String, CodingKey { case active, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
        value = min(max((try? c.decodeIfPresent(Int.self, forKey: .value)) ?? 0, 0), 255)
    }
}

extension QLabDMX {
    /// Valori DMX che fanno davvero lampeggiare: l'intervallo «Strobo attivo», senza la parte coperta da «Spento»
    /// (che ha la precedenza, come nella simulazione 3D).
    static func strobeActiveRange(_ p: FixtureProfile) -> ClosedRange<Int> {
        var lo = p.strobeActiveFrom
        let hi = max(p.strobeActiveTo, lo)
        if lo >= p.strobeOffFrom && lo <= p.strobeOffTo && p.strobeOffTo < hi { lo = p.strobeOffTo + 1 }
        return lo...hi
    }

    static func clampStrobe(_ value: Int, _ p: FixtureProfile) -> Int {
        let r = strobeActiveRange(p)
        return min(max(value, r.lowerBound), r.upperBound)
    }
}

extension QLabSyncModel {

    /// I marker del brano in ordine cronologico: ognuno apre una sezione.
    var strobeSectionMarkers: [QLabMarker] { markers.sorted { $0.time < $1.time } }

    func sectionStrobe(_ fixtureID: UUID, _ markerID: UUID) -> QLabSectionStrobe {
        config(for: fixtureID).strobeSections[markerID.uuidString] ?? QLabSectionStrobe()
    }

    /// Valore proposto alla prima accensione: 1/8 sul BPM del brano, altrimenti il centro dell'intervallo attivo.
    private func defaultStrobeValue(_ p: FixtureProfile) -> Int {
        if let bpm, bpm > 0 { return QLabDMX.clampStrobe(QLabDMX.strobe(p, bpm: bpm, multiplier: 2).dmx, p) }
        let r = QLabDMX.strobeActiveRange(p)
        return QLabDMX.mid(r.lowerBound, r.upperBound)
    }

    private func writeStrobe(_ fixtureID: UUID, _ change: (inout QLabLightConfig) -> Void) {
        var c = config(for: fixtureID)
        change(&c)
        c.strobePresent = false      // la vecchia impostazione globale (≤ 4.40) non vale più
        setConfig(c, for: fixtureID)
    }

    func setSectionStrobeActive(_ active: Bool, fixture f: PatchedFixture, marker: UUID) {
        var s = sectionStrobe(f.id, marker)
        guard s.active != active else { return }
        s.active = active
        if active && s.value == 0 { s.value = defaultStrobeValue(f.profile) }
        if active { s.value = QLabDMX.clampStrobe(s.value, f.profile) }
        writeStrobe(f.id) { $0.strobeSections[marker.uuidString] = s }
    }

    func setSectionStrobeValue(_ value: Int, fixture f: PatchedFixture, marker: UUID) {
        var s = sectionStrobe(f.id, marker)
        guard s.active else { return }
        s.value = QLabDMX.clampStrobe(value, f.profile)
        writeStrobe(f.id) { $0.strobeSections[marker.uuidString] = s }
    }

    /// Copia l'impostazione di una sezione su tutte le sezioni della stessa luce.
    func applyStrobeToAllSections(fixture f: PatchedFixture, from marker: UUID) {
        let s = sectionStrobe(f.id, marker)
        let ids = strobeSectionMarkers.map { $0.id.uuidString }
        writeStrobe(f.id) { c in
            for id in ids { c.strobeSections[id] = s }
        }
    }

    func turnOffAllStrobe(fixture f: PatchedFixture) {
        writeStrobe(f.id) { c in
            for key in Array(c.strobeSections.keys) { c.strobeSections[key]?.active = false }
        }
    }

    /// Per i progetti ≤ 4.40 con strobo «Presente»: lo accende su tutte le sezioni con la vecchia suddivisione musicale.
    func restoreLegacyStrobe(fixture f: PatchedFixture) {
        let division = config(for: f.id).strobeDivision
        var value = defaultStrobeValue(f.profile)
        if let bpm, bpm > 0, let mult = division.multiplier {
            value = QLabDMX.clampStrobe(QLabDMX.strobe(f.profile, bpm: bpm, multiplier: mult).dmx, f.profile)
        }
        let ids = strobeSectionMarkers.map { $0.id.uuidString }
        writeStrobe(f.id) { c in
            for id in ids { c.strobeSections[id] = QLabSectionStrobe(active: true, value: value) }
        }
    }

    /// Stato all'istante 0 (per la cue di setup dell'esempio nel pacchetto).
    func strobeValueAtStart(fixture f: PatchedFixture) -> Int {
        if let m = strobeSectionMarkers.last(where: { $0.time < 0.005 }) {
            let s = sectionStrobe(f.id, m.id)
            if s.active { return QLabDMX.clampStrobe(s.value, f.profile) }
        }
        return QLabDMX.strobeOpen(f.profile)
    }

    /// Blocco «Strobo (per sezione)» del pacchetto per l'IA. `param` è il nome del parametro QLab già formattato.
    func strobeSequenceText(for f: PatchedFixture, param: String) -> String {
        let p = f.profile
        let open = QLabDMX.strobeOpen(p)
        let list = strobeSectionMarkers
        var out = "- **Strobo (per sezione)** su \(param): valore «Open» = `\(open)` (intervallo \(p.strobeOffFrom)–\(p.strobeOffTo), shutter aperto). "
        out += "Ogni riga vale dal suo tempo fino al marker successivo.\n"
        if list.isEmpty {
            out += "  Nessun marker: **SPENTO** per tutto il brano (\(param) = `\(open)`).\n"
            return out
        }
        if let first = list.first, first.time >= 0.005 {
            out += "  - Dall'inizio fino a `\(QLabTime.format(first.time))` → **SPENTO**: tieni \(param) rigorosamente a `\(open)`.\n"
        }
        for (i, m) in list.enumerated() {
            let label = m.label.isEmpty ? "—" : m.label
            let until: String = i + 1 < list.count
                ? "fino a `\(QLabTime.format(list[i + 1].time)) = \(QLabTime.seconds(list[i + 1].time)) s`"
                : "fino a fine brano"
            out += "  \(i + 1). «\(label)» (`\(QLabTime.format(m.time)) = \(QLabTime.seconds(m.time)) s`, \(until)) → "
            let s = sectionStrobe(f.id, m.id)
            if s.active {
                let v = QLabDMX.clampStrobe(s.value, p)
                out += "**ATTIVO**: attiva \(param) = `\(v)` (Strobo attivo)\n"
            } else {
                out += "**SPENTO**: tieni \(param) rigorosamente a `\(open)`\n"
            }
        }
        return out
    }
}
