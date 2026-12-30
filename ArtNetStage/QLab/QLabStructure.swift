import Foundation

// MARK: - Modalità e tipi (v4.12)

/// Scheda attiva della finestra QLab e, insieme, modalità dei marker sulla forma d'onda (v4.12, scheda in alto dalla 4.13).
/// Solo interfaccia: non viene salvata nel progetto.
/// `luci` = programmazione luci (genere, luci coinvolte, pacchetto IA) e solo i marker luci sull'onda;
/// `testo` = teleprompter e testi sincronizzati, con sull'onda solo marker di testo e regioni della struttura del brano;
/// `midi` (4.33) = cambi suono sincronizzati per Kemper Profiler Head e Allen & Heath CQ-20B, con sull'onda solo i marker MIDI.
enum QLabWaveformMode: String, CaseIterable, Identifiable {
    case luci = "Luci"
    case testo = "Testo"
    case midi = "MIDI"
    case fumo = "Fumo"
    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .luci: return "lightbulb.led.fill"
        case .testo: return "text.alignleft"
        case .midi: return "pianokeys"
        case .fumo: return "smoke.fill"
        }
    }

    var tooltip: String {
        switch self {
        case .luci: return "Luci: genere musicale, luci coinvolte, Pacchetto per l'IA; sulla forma d'onda solo i marker luci"
        case .testo: return "Testo: Teleprompter e Text Cue; sulla forma d'onda solo marker di testo (inizio frasi) e regioni della struttura (Strofa, Ritornello, Bridge, Assolo…)"
        case .midi: return "MIDI: cambi suono sincronizzati per Kemper Profiler Head e Allen & Heath CQ-20B; sulla forma d'onda solo i marker MIDI. Nessun BPM, MIDI Clock o Tap Tempo"
        case .fumo: return "Fumo: getti della macchina del fumo (relè USB) sincronizzati con la traccia; sulla forma d'onda solo i marker fumo"
        }
    }
}

/// Marker di testo (v4.12): il punto esatto in cui inizia una frase cantata / vocale.
/// Dentro una regione, i marker di testo corrispondono in ordine alle righe del blocco di testo della regione
/// (dalla 4.14 il blocco viene dal testo unico del Teleprompter: vedi `QLabTelePlan`). Non influenzano lo script QLab,
/// che scorre per regioni: servono come riferimento visivo sulla forma d'onda.
struct QLabTextMarker: Codable, Identifiable, Hashable {
    var id = UUID()
    var time: Double

    init(id: UUID = UUID(), time: Double) {
        self.id = id
        self.time = time
    }

    private enum CodingKeys: String, CodingKey { case id, time }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try c.decode(Double.self, forKey: .time)
    }
}

/// Regione della struttura del brano (v4.12): Strofa 1, Ritornello, Bridge, Assolo…
/// Le regioni non si sovrappongono (il modello le tiene sempre ordinate e distanziate).
/// Dalla 4.14 il testo non sta più nella regione ma nel testo unico del Teleprompter: la regione dice solo se è
/// cantata (riceve il blocco di testo successivo) o strumentale (lo scorrimento resta fermo).
/// Dalla 4.15 una sola regione può essere la regione **Annotazioni** (`annotation`): ambra, non riceve blocchi di testo e
/// mostra a schermo le Annotazioni Pre-Testo prima che il testo della canzone cominci a scorrere.
/// Dalla 4.16 ogni regione cantata ha una propria **velocità di scorrimento** (`speed`, moltiplicatore 0,25×…3,0×,
/// predefinito 1,0×): lo spostamento verticale base del suo blocco di testo viene moltiplicato per questo valore.
struct QLabRegion: Codable, Identifiable, Hashable {
    var id = UUID()
    var start: Double
    var end: Double
    var label: String
    /// Indice nella tavolozza dei colori semitrasparenti (si riparte da capo dopo l'ultimo).
    var colorIndex: Int = 0
    /// Solo per i file 4.12 / 4.13: blocco di testo della regione. Alla prima apertura in 4.14 viene spostato nel testo
    /// unico del Teleprompter e svuotato; non è più usato.
    var text: String = ""
    /// Regione strumentale (Intro, Assolo, Finale…): nessun blocco di testo, scorrimento fermo (v4.14).
    var instrumental: Bool = false
    /// Regione delle Annotazioni Pre-Testo (v4.15): al massimo una per brano, di solito all'inizio.
    var annotation: Bool = false
    /// Velocità di scorrimento della regione (v4.16): moltiplicatore dello spostamento base del suo blocco di testo.
    var speed: Double = 1.0

    static let paletteCount = 6
    /// Intervallo ammesso per `speed` e passo dei controlli.
    static let speedRange: ClosedRange<Double> = 0.25...3.0
    static let speedStep = 0.05

    /// Moltiplicatore valido (0,25…3,0, arrotondato al centesimo). Valori non numerici diventano 1,0.
    static func clampSpeed(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        let limited = min(max(value, speedRange.lowerBound), speedRange.upperBound)
        return (limited * 100).rounded() / 100
    }

    var length: Double { end - start }

    init(id: UUID = UUID(), start: Double, end: Double, label: String, colorIndex: Int = 0, text: String = "",
         instrumental: Bool = false, annotation: Bool = false, speed: Double = 1.0) {
        self.id = id
        self.start = start
        self.end = end
        self.label = label
        self.colorIndex = colorIndex
        self.text = text
        self.instrumental = instrumental
        self.annotation = annotation
        self.speed = Self.clampSpeed(speed)
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, label, colorIndex, text, instrumental, annotation, speed }

    /// Tollerante: ogni campo tranne l'intervallo è opzionale. Nei file ≤ 4.13 «strumentale» = blocco di testo vuoto.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        let legacyEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        instrumental = try c.decodeIfPresent(Bool.self, forKey: .instrumental) ?? legacyEmpty
        annotation = try c.decodeIfPresent(Bool.self, forKey: .annotation) ?? false
        let storedSpeed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        speed = Self.clampSpeed(storedSpeed)
    }
}

// MARK: - Operazioni sul modello

extension QLabSyncModel {

    /// Lunghezza minima di una regione, in secondi.
    static let minRegionLength = 0.2

    /// Etichette suggerite dal menu delle regioni (si possono sempre scrivere a mano).
    static let regionLabelPresets = ["Intro", "Strofa 1", "Strofa 2", "Pre-ritornello", "Ritornello", "Bridge", "Assolo", "Finale"]

    /// Cosa si sta trascinando di una regione.
    enum RegionEdit { case move, start, end }

    private var timeCeiling: Double { duration > 0 ? duration : Double.greatestFiniteMagnitude }

    private func clampTime(_ t: Double) -> Double { min(max(t, 0), timeCeiling) }

    // MARK: Selezione (esclusiva tra regione e marker di testo)

    func selectRegion(_ id: UUID?) {
        if selectedRegionID != id { selectedRegionID = id }
        if id != nil, selectedTextMarkerID != nil { selectedTextMarkerID = nil }
    }

    func selectTextMarker(_ id: UUID?) {
        if selectedTextMarkerID != id { selectedTextMarkerID = id }
        if id != nil, selectedRegionID != nil { selectedRegionID = nil }
    }

    // MARK: Marker di testo

    @discardableResult
    func addTextMarker(at time: Double) -> UUID {
        let m = QLabTextMarker(time: clampTime(time))
        textMarkers.append(m)
        textMarkers.sort { $0.time < $1.time }
        selectTextMarker(m.id)
        return m.id
    }

    func removeTextMarker(_ id: UUID) {
        textMarkers.removeAll { $0.id == id }
        if selectedTextMarkerID == id { selectedTextMarkerID = nil }
    }

    func setTextMarkerTime(_ id: UUID, _ time: Double) {
        guard let i = textMarkers.firstIndex(where: { $0.id == id }) else { return }
        let t = clampTime(time)
        guard textMarkers[i].time != t else { return }
        textMarkers[i].time = t
        textMarkers.sort { $0.time < $1.time }
    }

    // MARK: Regioni

    func region(_ id: UUID) -> QLabRegion? { regions.first { $0.id == id } }

    /// Regione che contiene l'istante `t` (inizio incluso, fine esclusa).
    func region(at t: Double) -> QLabRegion? {
        regions.first { t >= $0.start - 0.0005 && t < $0.end }
    }

    /// Spazio libero attorno a `t`: nil se `t` cade dentro un'altra regione.
    func freeBounds(around t: Double, excluding id: UUID? = nil) -> (lo: Double, hi: Double)? {
        var lo = 0.0
        var hi = timeCeiling
        for r in regions where r.id != id {
            if t > r.start && t < r.end { return nil }
            if r.end <= t { lo = max(lo, r.end) }
            if r.start >= t { hi = min(hi, r.start) }
        }
        return (lo, hi)
    }

    /// Anteprima del trascinamento che crea una regione: parte dal punto del click e si ferma contro le regioni vicine.
    func regionDraft(anchor: Double, current: Double) -> (start: Double, end: Double)? {
        guard let b = freeBounds(around: clampTime(anchor)) else { return nil }
        let a = min(max(clampTime(anchor), b.lo), b.hi)
        let c = min(max(clampTime(current), b.lo), b.hi)
        let s = min(a, c), e = max(a, c)
        if e - s > 0.01 { return (start: s, end: e) }
        return nil
    }

    /// Crea una regione (se c'è spazio libero a sufficienza), la seleziona e ne restituisce l'id.
    @discardableResult
    func addRegion(start: Double, end: Double, label: String? = nil) -> UUID? {
        guard let d = regionDraft(anchor: start, current: end), d.end - d.start >= Self.minRegionLength else {
            statusMessage = "Qui non c'è spazio libero per una regione (minimo \(String(format: "%.1f", Self.minRegionLength)) s, senza sovrapporsi alle altre)."
            return nil
        }
        let color = ((regions.map { $0.colorIndex }.max() ?? -1) + 1) % QLabRegion.paletteCount
        let r = QLabRegion(start: d.start, end: d.end, label: label ?? "Regione \(regions.count + 1)", colorIndex: color)
        regions.append(r)
        regions.sort { $0.start < $1.start }
        selectRegion(r.id)
        return r.id
    }

    /// 4.39 «Nuova regione qui»: inizia alla testina e dura 4 s, ma si ferma alla fine del brano o all'inizio della regione
    /// successiva. La seleziona e chiede l'editor con l'etichetta pronta da scrivere.
    @discardableResult
    func addRegionAtPlayhead() -> UUID? {
        let t = clampTime(clock.time)
        guard let b = freeBounds(around: t) else {
            statusMessage = "La testina è dentro una regione esistente: spostala in uno spazio libero per crearne una nuova."
            return nil
        }
        let end = min(t + 4.0, b.hi, timeCeiling)
        guard let id = addRegion(start: t, end: end) else { return nil }
        regionEditRequest = id
        return id
    }

    func removeRegion(_ id: UUID) {
        regions.removeAll { $0.id == id }
        if selectedRegionID == id { selectedRegionID = nil }
    }

    /// Spazio disponibile per `r` tra la regione che la precede e quella che la segue.
    private func neighbours(of r: QLabRegion) -> (lo: Double, hi: Double) {
        var lo = 0.0
        var hi = timeCeiling
        for o in regions where o.id != r.id {
            if o.start < r.start { lo = max(lo, o.end) } else { hi = min(hi, o.start) }
        }
        return (min(lo, r.start), max(hi, r.end))
    }

    /// Intervallo risultante da un trascinamento di `delta` secondi, già limitato alle regioni vicine, ai bordi della
    /// traccia e alla lunghezza minima. Non modifica nulla: serve per l'anteprima durante il gesto.
    func previewRegion(_ id: UUID, edit: RegionEdit, origStart: Double, origEnd: Double, delta: Double) -> (start: Double, end: Double)? {
        guard let r = region(id) else { return nil }
        let nb = neighbours(of: r)
        switch edit {
        case .move:
            let len = origEnd - origStart
            let s = min(max(origStart + delta, nb.lo), max(nb.hi - len, nb.lo))
            return (start: s, end: s + len)
        case .start:
            let s = min(max(origStart + delta, nb.lo), origEnd - Self.minRegionLength)
            return (start: s, end: origEnd)
        case .end:
            let e = max(min(origEnd + delta, nb.hi), origStart + Self.minRegionLength)
            return (start: origStart, end: e)
        }
    }

    func setRegionRange(_ id: UUID, start: Double, end: Double) {
        guard let i = regions.firstIndex(where: { $0.id == id }) else { return }
        guard regions[i].start != start || regions[i].end != end else { return }
        regions[i].start = start
        regions[i].end = end
        regions.sort { $0.start < $1.start }
    }

    func setRegionStart(_ id: UUID, _ t: Double) {
        guard let r = region(id),
              let p = previewRegion(id, edit: .start, origStart: r.start, origEnd: r.end, delta: clampTime(t) - r.start) else { return }
        setRegionRange(id, start: p.start, end: p.end)
    }

    func setRegionEnd(_ id: UUID, _ t: Double) {
        guard let r = region(id),
              let p = previewRegion(id, edit: .end, origStart: r.start, origEnd: r.end, delta: clampTime(t) - r.end) else { return }
        setRegionRange(id, start: p.start, end: p.end)
    }

    func setRegionLabel(_ id: UUID, _ label: String) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].label != label else { return }
        regions[i].label = label
        // 4.14: etichette note (Intro, Assolo, Finale… / Strofa, Ritornello…) impostano da sole il flag «strumentale».
        if !regions[i].annotation, let hint = Self.instrumentalHint(for: label), regions[i].instrumental != hint {
            regions[i].instrumental = hint
        }
    }

    /// Vero / falso se l'etichetta è una parte tipicamente strumentale / cantata; nil se non la riconosco.
    /// «Strofa 2», «assolo 1» e simili vengono riconosciuti ignorando maiuscole e numeri.
    static func instrumentalHint(for label: String) -> Bool? {
        let key = label.lowercased()
            .filter { !$0.isNumber }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let instrumentalKeys: Set<String> = ["intro", "assolo", "finale", "outro", "strumentale", "interludio", "break", "solo", "ponte strumentale"]
        let sungKeys: Set<String> = ["strofa", "ritornello", "pre-ritornello", "pre ritornello", "bridge", "coro", "verso", "chorus", "verse"]
        if instrumentalKeys.contains(key) { return true }
        if sungKeys.contains(key) { return false }
        return nil
    }

    func setRegionInstrumental(_ id: UUID, _ value: Bool) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].instrumental != value else { return }
        regions[i].instrumental = value
    }

    // MARK: Regione Annotazioni (v4.15)

    /// La regione Annotazioni del brano, se c'è.
    var annotationRegion: QLabRegion? { regions.first { $0.annotation } }

    /// Durata di una regione Annotazioni appena creata, in secondi (poi si ridimensiona come le altre).
    static let defaultAnnotationLength = 8.0

    /// Crea la regione Annotazioni nel primo spazio libero della forma d'onda a partire dall'inizio (di norma prima della
    /// prima strofa), la seleziona e la restituisce. Se esiste già la seleziona soltanto.
    @discardableResult
    func addAnnotationRegion() -> UUID? {
        if let existing = annotationRegion {
            selectRegion(existing.id)
            statusMessage = "La regione Annotazioni esiste già: trascinala o ridimensionala sulla forma d'onda."
            return existing.id
        }
        let ordered: [QLabRegion] = regions.sorted { $0.start < $1.start }
        var cursor = 0.0
        var gap: (lo: Double, hi: Double)?
        for r in ordered {
            if r.start - cursor >= Self.minRegionLength {
                gap = (cursor, r.start)
                break
            }
            cursor = max(cursor, r.end)
        }
        if gap == nil, timeCeiling - cursor >= Self.minRegionLength {
            gap = (cursor, timeCeiling)
        }
        guard let free = gap else {
            statusMessage = "Non c'è spazio libero per la regione Annotazioni: riduci o sposta una regione."
            return nil
        }
        let end = min(free.hi, free.lo + Self.defaultAnnotationLength)
        let r = QLabRegion(start: free.lo, end: end, label: "Annotazioni", colorIndex: 0, instrumental: true, annotation: true)
        regions.append(r)
        regions.sort { $0.start < $1.start }
        selectRegion(r.id)
        return r.id
    }

    /// Segna / toglie il ruolo «Annotazioni» a una regione. Ce n'è al massimo una: la seconda viene rifiutata.
    func setRegionAnnotation(_ id: UUID, _ value: Bool) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].annotation != value else { return }
        if value, let other = annotationRegion, other.id != id {
            statusMessage = "Esiste già una regione Annotazioni (\(QLabTime.format(other.start)) → \(QLabTime.format(other.end))): ce ne può essere una sola."
            return
        }
        regions[i].annotation = value
        if value {
            regions[i].instrumental = true
        } else if regions[i].label.trimmingCharacters(in: .whitespaces).lowercased() == "annotazioni" {
            regions[i].label = "Regione \(i + 1)"
        }
    }

    /// Velocità di scorrimento della regione (v4.16): moltiplicatore 0,25×…3,0×. Vale solo per le regioni cantate.
    func setRegionSpeed(_ id: UUID, _ value: Double) {
        let clamped = QLabRegion.clampSpeed(value)
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].speed != clamped else { return }
        regions[i].speed = clamped
    }

    func setRegionColor(_ id: UUID, _ index: Int) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].colorIndex != index else { return }
        regions[i].colorIndex = index
    }

    // MARK: Collegamento marker di testo ⇄ righe del blocco

    /// Marker di testo che cadono dentro la regione, in ordine di tempo.
    func textMarkers(in region: QLabRegion) -> [QLabTextMarker] {
        textMarkers
            .filter { $0.time >= region.start - 0.0005 && $0.time < region.end }
            .sorted { $0.time < $1.time }
    }

    /// Riga del blocco di testo a cui corrisponde il marker (l'N-esimo marker della regione = la N-esima riga del blocco
    /// che il testo unico assegna a quella regione).
    func phrase(for marker: QLabTextMarker) -> String? {
        guard let r = region(at: marker.time) else { return nil }
        guard let index = textMarkers(in: r).firstIndex(where: { $0.id == marker.id }) else { return nil }
        let lines = teleprompterBlockLines(for: r)
        return index < lines.count ? lines[index] : nil
    }
}
