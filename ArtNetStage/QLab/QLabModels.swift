import Foundation

// MARK: - Tempo (MM:SS.cc)

/// Formato e lettura dei timestamp della scheda QLab.
enum QLabTime {
    /// `MM:SS.cc` (minuti, secondi, centesimi). Oltre l'ora i minuti continuano a crescere (es. `75:03.20`).
    static func format(_ t: Double) -> String {
        let cs = Int((max(t, 0) * 100).rounded())
        return String(format: "%02d:%02d.%02d", cs / 6000, (cs / 100) % 60, cs % 100)
    }

    /// Secondi con due decimali, es. `72.35`.
    static func seconds(_ t: Double) -> String { String(format: "%.2f", max(t, 0)) }

    /// Legge `12.5`, `12,5`, `12.5s`, `1:02.30` o `1:02:03.5`. Nil se non è un tempo.
    static func parse(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        for suffix in ["seconds", "second", "secs", "sec", "s"] where s.lowercased().hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard !s.isEmpty else { return nil }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0.0
        for p in parts {
            guard let v = Double(p), v >= 0 else { return nil }
            total = total * 60 + v
        }
        return total
    }
}

/// Posizione della luce rispetto al soggetto.
enum QLabPosition: String, Codable, CaseIterable, Identifiable {
    case sinistra = "Sinistra"
    case centro = "Centro"
    case destra = "Destra"
    var id: String { rawValue }
}

// MARK: - Dati del progetto QLab

/// Marker sulla traccia: rilevato dall'analisi (sezione o picco) oppure aggiunto a mano. Dalla 4.2 sono tutti
/// modificabili allo stesso modo (etichetta, tempo, trascinamento, eliminazione); cambia solo il colore.
struct QLabMarker: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case manual, section, peak
        var isAutomatic: Bool { self != .manual }
        var title: String {
            switch self {
            case .manual: return "Marker personalizzato"
            case .section: return "Cambio sezione (automatico)"
            case .peak: return "Picco energetico (automatico)"
            }
        }
    }

    var id = UUID()
    var time: Double
    var label: String
    var kind: Kind = .manual

    init(id: UUID = UUID(), time: Double, label: String, kind: Kind = .manual) {
        self.id = id
        self.time = time
        self.label = label
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey { case id, time, label, kind }

    /// Tollerante: i file ≤ 4.1 non hanno `kind` (erano tutti manuali).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try c.decode(Double.self, forKey: .time)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .manual
    }
}

/// Genere musicale del brano: orienta l'AI su velocità dei movimenti, cambi colore, stacchi e strobo.
enum QLabGenre: String, Codable, CaseIterable, Identifiable {
    case popDance = "Pop / Dance"
    case rock = "Rock / Hard Rock"
    case funk = "Funk / Nu-Jazz"
    case blues = "Blues / Soul"
    case electronic = "Elettronica / House / Techno"
    case ballad = "Ballad / Acustico"
    case latin = "Reggaeton / Latin"
    case custom = "Altro / Personalizzato"

    var id: String { rawValue }

    /// Indicazioni di stile per l'AI.
    var style: String {
        switch self {
        case .popDance: return "movimenti fluidi e ampi, cambi colore a ogni sezione e sul beat dei ritornelli, colori saturi e vivaci, strobo breve solo sui drop e sui picchi"
        case .rock: return "movimenti rapidi e decisi, colpi secchi sui tempi forti, colori caldi e intensi (rosso, ambra, bianco), strobo frequente e aggressivo su ritornelli e assoli, stacchi netti con blackout"
        case .funk: return "movimenti ritmici sincopati e morbidi a tempo di groove, cambi colore eleganti e frequenti, palette calde e brillanti, strobo quasi assente, accenti sui colpi di fiati e batteria"
        case .blues: return "movimenti lenti e ampi, dissolvenze lunghe, colori caldi e profondi (ambra, blu, magenta tenue), dimmer morbido, nessuno strobo, crescendo graduali sulle parti intense"
        case .electronic: return "movimenti precisi e ripetitivi sincronizzati al beat, cambi colore a scatto sui quarti, build-up con dimmer e velocità crescenti, drop con strobo fortissimo, blackout e silenzi netti prima dei drop"
        case .ballad: return "movimenti molto lenti e lunghi, dissolvenze di diversi secondi, colori morbidi e pochi, dimmer basso e intimo, nessuno strobo, un solo crescendo sul climax finale"
        case .latin: return "movimenti ritmici e festosi sul dembow/clave, cambi colore frequenti e caldi (magenta, arancio, ciano, giallo), accenti sul beat, strobo breve sui break e sui drop"
        case .custom: return "segui le indicazioni sul genere scritte dall'utente"
        }
    }
}

/// Parte di QLab salvata nel file `.artnetstage` (campo opzionale: i file ≤ 3.1 non lo contengono).
struct QLabProjectData: Codable, Equatable {
    var audioPath: String?
    var markers: [QLabMarker] = []
    /// Fixture selezionate (UUID delle luci in Catena).
    var selected: [UUID] = []
    /// Suggerimenti e posizione scelta a mano per fixture, con l'UUID in forma di stringa come chiave.
    var hints: [String: String] = [:]
    var positions: [String: String] = [:]
    /// Genere musicale (v4.2) ed eventuale testo libero per «Altro / Personalizzato».
    var genre: QLabGenre? = nil
    var customGenre: String = ""
    /// Vero dopo la prima importazione dei marker automatici: non vengono ricreati se l'utente li cancella.
    var autoImported: Bool = false
    /// Scelte per luce (colori, strobo, gobo, prisma, pixel), con l'UUID della luce in forma di stringa (v4.3).
    var lightConfigs: [String: QLabLightConfig] = [:]
    /// Testo per marker (v4.9, chiave = UUID del marker), Video Stage e dimensione del font dei Text Cue.
    var lyrics: [String: String] = [:]
    var teleprompterStage: String = ""
    var teleprompterFontSize: Double = 60
    /// Struttura del brano e Teleprompter (v4.12): marker di testo, regioni e anticipo in secondi (0…5).
    /// Tutti opzionali: i file ≤ 4.11 si aprono come prima. Un campo `teleprompterMode` dei file 4.12 / 4.13 viene ignorato.
    var textMarkers: [QLabTextMarker] = []
    var regions: [QLabRegion] = []
    var teleprompterLead: Double = 0
    /// Testo unico della canzone e colore del testo attivo (v4.14). `nil` = file ≤ 4.13: il testo, se c'è, si ricava
    /// dai blocchi delle regioni (4.12 / 4.13) o dai testi per marker (4.9) al momento dell'apertura.
    var teleprompterText: String? = nil
    var teleprompterColor: QLabRGB? = nil
    /// Formato schermo, modalità Stage Fill / Fit e Annotazioni Pre-Testo (v4.15). `nil` = file ≤ 4.14: 16:9 (1920 × 1080),
    /// Fill, nessuna annotazione. Il corpo del font resta in `teleprompterFontSize`.
    var screenFormat: QLabScreenFormat? = nil
    var stageMode: QLabStageMode? = nil
    var annotationText: String? = nil
    /// Colori parziali e allineamenti del testo unico e delle annotazioni (v4.24): tratti `{ text, hex }` più allineamento per
    /// paragrafo, **accanto** al testo semplice (`teleprompterText`, `annotationText`, che restano sempre scritti: le versioni
    /// ≤ 4.23 e lo script QLab leggono quello). `nil` = nessuna formattazione (file ≤ 4.23, o testo tutto del colore base).
    var teleprompterRich: RichTextDocument? = nil
    var annotationRich: RichTextDocument? = nil
    /// Testo + Accordi (v4.25): le due caselle sorgente, i loro stili e l'interlinea. Il risultato (modificabile a mano) resta in
    /// `teleprompterText` / `teleprompterRich`, che le versioni ≤ 4.24 leggono come sempre. `nil` = file ≤ 4.24 o testo senza
    /// accordi né impostazioni: il testo vale come casella Testo.
    var chordSheet: QLabChordSheet? = nil
    /// Sfondo del testo (v4.26). `nil` = file ≤ 4.25: nessuno sfondo (trasparente).
    var teleprompterBackground: QLabTextBackground? = nil
    /// Mantieni l'ultimo testo fermo fino a fine canzone (v4.27). `nil` = file ≤ 4.26: opzione spenta.
    var teleprompterHoldLast: Bool? = nil
    /// Cambi suono MIDI (v4.33): configurazione di Kemper / CQ-20B e marker con le loro azioni. `nil` = file ≤ 4.32, oppure nessun
    /// marker e configurazione predefinita (il file resta identico a quello della 4.32); una 4.32 ignora il campo.
    var midi: QLabMidiProjectData? = nil
    /// Macchina del fumo (v4.40). `nil` = file ≤ 4.39 oppure nessun marker e valori predefiniti.
    var fog: QLabFogData? = nil

    init(audioPath: String? = nil, markers: [QLabMarker] = [], selected: [UUID] = [], hints: [String: String] = [:],
         positions: [String: String] = [:], genre: QLabGenre? = nil, customGenre: String = "", autoImported: Bool = false,
         lightConfigs: [String: QLabLightConfig] = [:],
         lyrics: [String: String] = [:], teleprompterStage: String = "", teleprompterFontSize: Double = 60,
         textMarkers: [QLabTextMarker] = [], regions: [QLabRegion] = [],
         teleprompterLead: Double = 0, teleprompterText: String? = nil, teleprompterColor: QLabRGB? = nil,
         screenFormat: QLabScreenFormat? = nil, stageMode: QLabStageMode? = nil, annotationText: String? = nil,
         teleprompterRich: RichTextDocument? = nil, annotationRich: RichTextDocument? = nil,
         chordSheet: QLabChordSheet? = nil, teleprompterBackground: QLabTextBackground? = nil,
         teleprompterHoldLast: Bool? = nil, midi: QLabMidiProjectData? = nil, fog: QLabFogData? = nil) {
        self.midi = midi
        self.fog = fog
        self.teleprompterHoldLast = teleprompterHoldLast
        self.teleprompterBackground = teleprompterBackground
        self.chordSheet = chordSheet
        self.teleprompterRich = teleprompterRich
        self.annotationRich = annotationRich
        self.screenFormat = screenFormat
        self.stageMode = stageMode
        self.annotationText = annotationText
        self.textMarkers = textMarkers
        self.regions = regions
        self.teleprompterLead = teleprompterLead
        self.teleprompterText = teleprompterText
        self.teleprompterColor = teleprompterColor
        self.lyrics = lyrics
        self.teleprompterStage = teleprompterStage
        self.teleprompterFontSize = teleprompterFontSize
        self.lightConfigs = lightConfigs
        self.audioPath = audioPath
        self.markers = markers
        self.selected = selected
        self.hints = hints
        self.positions = positions
        self.genre = genre
        self.customGenre = customGenre
        self.autoImported = autoImported
    }

    private enum CodingKeys: String, CodingKey {
        case audioPath, markers, selected, hints, positions, genre, customGenre, autoImported, lightConfigs, lyrics, teleprompterStage, teleprompterFontSize
        case textMarkers, regions, teleprompterLead, teleprompterText, teleprompterColor
        case screenFormat, stageMode, annotationText
        case teleprompterRich, annotationRich, chordSheet, teleprompterBackground, teleprompterHoldLast
        case midi, fog
    }

    /// Tollerante: ogni campo è opzionale (file 4.0 / 4.1 senza i campi nuovi).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audioPath = try c.decodeIfPresent(String.self, forKey: .audioPath)
        markers = try c.decodeIfPresent([QLabMarker].self, forKey: .markers) ?? []
        selected = try c.decodeIfPresent([UUID].self, forKey: .selected) ?? []
        hints = try c.decodeIfPresent([String: String].self, forKey: .hints) ?? [:]
        positions = try c.decodeIfPresent([String: String].self, forKey: .positions) ?? [:]
        genre = try c.decodeIfPresent(QLabGenre.self, forKey: .genre)
        customGenre = try c.decodeIfPresent(String.self, forKey: .customGenre) ?? ""
        autoImported = try c.decodeIfPresent(Bool.self, forKey: .autoImported) ?? false
        lightConfigs = try c.decodeIfPresent([String: QLabLightConfig].self, forKey: .lightConfigs) ?? [:]
        lyrics = try c.decodeIfPresent([String: String].self, forKey: .lyrics) ?? [:]
        teleprompterStage = try c.decodeIfPresent(String.self, forKey: .teleprompterStage) ?? ""
        teleprompterFontSize = try c.decodeIfPresent(Double.self, forKey: .teleprompterFontSize) ?? 60
        textMarkers = try c.decodeIfPresent([QLabTextMarker].self, forKey: .textMarkers) ?? []
        regions = try c.decodeIfPresent([QLabRegion].self, forKey: .regions) ?? []
        teleprompterLead = try c.decodeIfPresent(Double.self, forKey: .teleprompterLead) ?? 0
        teleprompterText = try c.decodeIfPresent(String.self, forKey: .teleprompterText)
        teleprompterColor = try c.decodeIfPresent(QLabRGB.self, forKey: .teleprompterColor)
        screenFormat = try c.decodeIfPresent(QLabScreenFormat.self, forKey: .screenFormat)
        let modeName: String? = try c.decodeIfPresent(String.self, forKey: .stageMode)
        stageMode = modeName.flatMap { QLabStageMode(rawValue: $0) }
        annotationText = try c.decodeIfPresent(String.self, forKey: .annotationText)
        // 4.24: un campo formattato illeggibile non deve far fallire l'apertura del progetto: vale il testo semplice.
        teleprompterRich = try? c.decodeIfPresent(RichTextDocument.self, forKey: .teleprompterRich)
        annotationRich = try? c.decodeIfPresent(RichTextDocument.self, forKey: .annotationRich)
        // 4.25: come sopra, un campo illeggibile non deve impedire di aprire il progetto.
        chordSheet = try? c.decodeIfPresent(QLabChordSheet.self, forKey: .chordSheet)
        // 4.26: sfondo del testo, stessa tolleranza.
        teleprompterBackground = try? c.decodeIfPresent(QLabTextBackground.self, forKey: .teleprompterBackground)
        // 4.27: mantieni l'ultimo testo; assente = spento.
        teleprompterHoldLast = try? c.decodeIfPresent(Bool.self, forKey: .teleprompterHoldLast)
        // 4.33: cambi suono MIDI; un campo illeggibile non deve impedire di aprire il progetto.
        midi = try? c.decodeIfPresent(QLabMidiProjectData.self, forKey: .midi)
        fog = try? c.decodeIfPresent(QLabFogData.self, forKey: .fog)
    }
}
