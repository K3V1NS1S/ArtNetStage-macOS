import Foundation
import UniformTypeIdentifiers

// MARK: - Versione

enum AppInfo {
    /// Versione mostrata nell'interfaccia (deve coincidere con CFBundleShortVersionString / MARKETING_VERSION).
    static let version = "4.41"
    static let build = "4.41"
    static let name = "ArtNet Stage"
}

// MARK: - Tipo di file

/// Estensione e tipo di documento delle scene salvate su disco.
enum ProjectFileType {
    static let fileExtension = "artnetstage"
    static let identifier = "local.artnetstage.project"

    /// Il tipo dichiarato in Info.plist; se l'app gira senza (per esempio da Xcode senza la dichiarazione)
    /// si ricade su un tipo dinamico legato all'estensione, che i pannelli di macOS gestiscono comunque.
    static var utType: UTType {
        UTType(identifier)
            ?? UTType(filenameExtension: fileExtension, conformingTo: .json)
            ?? .json
    }
}

// MARK: - Contenuto del file

enum ProjectFileError: LocalizedError {
    case newerFormat(Int)

    var errorDescription: String? {
        switch self {
        case .newerFormat(let v):
            return "Il file è stato creato da una versione più recente di ArtNet Stage (formato \(v)). Aggiorna l'app per aprirlo."
        }
    }
}

/// Stato completo del progetto, salvato come JSON in un file `.artnetstage`:
/// palco e americane (dimensioni e colore), fixture patchate con indirizzi e canali DMX (profilo incluso:
/// modalità colore, strobo in Hz, prisma e **maschere gobo incorporate come PNG in base64**),
/// libreria fixture, oggetti 3D, parametri del nodo Art-Net e inquadratura della camera.
///
/// Formato 1 = ArtNet Stage 1.1 (si apre ancora: i campi nuovi hanno valori predefiniti).
/// Formato 2 = ArtNet Stage 1.2 (gobo e prisma; la 1.1 lo rifiuta con un messaggio chiaro).
/// Formato 3 = ArtNet Stage 1.3 (dimensioni fixture, forma PAR, barre multi-pixel motorizzate, stativi,
/// macchina del fumo, posizioni/rotazioni dal Gumball, luminosità di scena e luci). Le versioni precedenti
/// non aprono i file di formato 3; la 1.3 apre ancora i formati 1 e 2.
/// La 1.4 resta nel formato 3: aggiunge solo campi facoltativi (tre intervalli DMX del prisma, colore e luminosità
/// del piano del palco); i file 1.3 si aprono con i valori convertiti/predefiniti.
/// La 2.1 aggiungeva `showCrowd` (folla) alla configurazione del palco; la 2.2 la rimuove e ignora la chiave nei file 2.1: formato 3.
/// La 4.41 non cambia il numero di formato (resta 3): in `qlab.lightConfigs[uuidLuce]` aggiunge `strobeSections` = `{ uuidMarker: { active, value } }`. `strobePresent` / `strobeDivision` si leggono ancora dai file ≤ 4.40. Una 4.40 apre un file 4.41 ignorando il campo (e lo perde se risalva).
/// La 4.40 non cambia il numero di formato (resta 3): aggiunge in `qlab` il campo facoltativo `fog` = `{ markers: [{ id, time, label, duration, relay }], defaultDuration, defaultRelay }`. I file 4.39 e precedenti si aprono senza marker fumo; una 4.39 apre un file 4.40 ignorando il campo (e lo perde se risalva).
/// La 4.39 non cambia il formato (resta 3): le regioni create col trascinamento o con «Nuova regione qui» usano gli stessi campi. I file 4.37 e precedenti si aprono senza conversioni.
/// La 4.37 non cambia il formato (resta 3): in `qlab.midi.setup` la libreria diventa `kemperRigs` (`{ id, name, prg }`, MIDI PRG # 1…128) e `cqScenes` (`{ id, name, scene }`, 1…128), nei marker `kemperRigID` / `cqSceneID` (facoltativi, più `legacyKemper` / `legacyCQ` per le azioni non convertibili). `kemperChannel` non c'è più (Kemper sempre canale 2, CQ-20B canale 1). I file 4.33–4.36 (`kemper` / `cq` nei marker, `kemperPresets` / `cqPresets`) si convertono in apertura (`QLabMidiMigration`); una 4.36 apre un file 4.37 ma non ne vede Rig e Scene.
/// La 4.36 non cambia il formato (resta 3) né i dati: i file 4.35 si aprono identici; cambiano solo i messaggi generati per lo Slot rapido del Kemper (CC#50…54: 127 poi 0).
/// La 4.35 non cambia il formato (resta 3) né i dati: cambiano solo i messaggi generati per Performance + Slot del Kemper.
/// La 4.34 non cambia il formato (resta 3): dentro `qlab.midi` aggiunge `setup.kemperPresets` / `setup.cqPresets` (Libreria Suoni: `{ id, name, action }`) e nei marker `kemperPresetID` / `cqPresetID`, tutti facoltativi (i file 4.33 si aprono con libreria vuota e azioni personalizzate).
/// La 4.33 non cambia il formato (resta 3): in `qlab` aggiunge solo il campo opzionale `midi` (`{ setup: { kemperPatch, kemperChannel, cqPatch }, markers: [{ id, time, label, kemper?, cq? }] }`),
/// scritto solo quando c'è almeno un marker MIDI o una scelta diversa dal predefinito; i file ≤ 4.32 si aprono con la configurazione predefinita e nessun marker, una 4.32 ignora il campo.
/// La 4.32 non cambia il formato né i campi: gli accordi del risultato hanno gli spazi ricalcolati in pixel (un file ≤ 4.31 con il
/// risultato non modificato a mano passa da solo alla versione allineata all'apertura) e lo script QLab ha intervalli NFC, a-capo separati.
/// La 4.31 non cambia il formato né i campi: solo lo script QLab (misure, calibrazione a runtime, margine X).
/// La 4.30 non cambia il formato né i campi: solo lo script QLab (di nuovo un solo Text Cue per il testo).
/// La 4.29 non cambia il formato né i campi: correzioni solo allo script QLab (chiave `backgroundRgbaColor`, ripiego, pagine misurate).
/// La 4.28 non cambia il formato né i campi: cambia solo lo script QLab (testo a pagine), che non viene salvato nel progetto.
/// La 4.27 non cambia né il formato (resta 3) né i campi esistenti: in `qlab` aggiunge solo il campo opzionale `teleprompterHoldLast` (booleano, «mantieni ultimo testo fino a fine canzone»), scritto solo quando è acceso; i file ≤ 4.26 si aprono con l'opzione spenta e una 4.26 ignora il campo.
/// La 4.26 non cambia né il formato (resta 3) né i campi esistenti: in `qlab` aggiunge solo il campo opzionale `teleprompterBackground` (`{ color: {r,g,b}, alpha }`, sfondo del testo), scritto solo quando lo sfondo non è trasparente; i file ≤ 4.25 si aprono senza sfondo e una 4.25 ignora il campo.
/// La 4.25 non cambia né il formato (resta 3) né i campi esistenti: in `qlab` aggiunge solo il campo opzionale `chordSheet` (Testo + Accordi: le due caselle sorgente `lyrics` e `chords`, `lyricsFont`, `chordsFont`, `chordsSize`, `chordsColor`, `pairSpacing` e `resultEdited`), scritto solo quando c'è del testo di accordi o un'impostazione diversa da quella di partenza, e in `teleprompterRich.kinds` una lettera per paragrafo (`a` = riga di accordi, `-` = testo), omessa quando vuota. Il **risultato** della fusione Accordi / Testo resta sempre in `teleprompterText` (e `teleprompterRich`), che le versioni ≤ 4.24 e lo script QLab leggono come prima: una 4.24 che apre un file 4.25 vede il testo già unito, senza i colori per tipo di riga. I file ≤ 4.24 si aprono con il loro testo nella casella Testo, nessun accordo e il risultato com'era (se aveva colori o allineamenti scelti a mano vale come risultato modificato a mano e le caselle non lo sovrascrivono). Il colore del testo predefinito, per i progetti nuovi, è il bianco.
/// La 4.24 non cambia né il formato (resta 3) né i campi esistenti: in `qlab` aggiunge solo i campi opzionali `teleprompterRich` e `annotationRich` (testo del Teleprompter e delle Annotazioni Pre-Testo con colori parziali e allineamento: tratti `{ text, hex }` in ordine più `alignments`, una lettera per paragrafo — `l`, `c`, `r` oppure `-` per automatico), scritti solo quando c'è almeno un colore o un allineamento e **sempre accanto** al testo semplice `teleprompterText` / `annotationText`, che resta quello letto dalle versioni ≤ 4.23 e dallo script QLab; alla riapertura la 4.24 usa i tratti solo se il loro testo coincide con il testo semplice, altrimenti vale il testo semplice. I file ≤ 4.23 si aprono come prima (nessun colore, allineamento automatico = centro). Le note delle luci restano testo semplice.
/// La 4.23 non cambia né il formato (resta 3) né i campi: riguarda solo l'interfaccia (Password AutoFill di macOS spento su tutti i campi di testo, sezioni di focus, elenchi pigri).
/// La 4.22 non cambia né il formato (resta 3) né i campi: riguarda solo prestazioni (campi numerici con bozza, righe Equatable, salvataggio e cronologia in background, aggiornamento del 3D con debounce); i file delle versioni precedenti si aprono come prima.
/// La 4.21 non cambia né il formato (resta 3): aggiunge solo campi opzionali, omessi quando hanno il valore di partenza, quindi i file delle versioni precedenti si aprono come prima e un file senza le nuove funzioni resta identico: `scale` (dimensione delle copie di ogni livello del prisma) e `centerScale` (punto centrale) nel `PrismLayout`; `slotIDs` (colori coinvolti) e `ccw` (zona antioraria) nel `colorScroll` della ruota colori; `goboIDs` (gobo coinvolti) e `curve` (lineare, esponenziale, logaritmica, a S) in ogni intervallo di `goboShakes`.
/// La 4.20 non cambia né il formato (resta 3) né i campi: riguarda solo editor di testo e calcolo del Teleprompter; i file delle versioni precedenti si aprono come prima.
/// La 4.19 non cambia né il formato (resta 3) né i campi: cambia solo il modo di scrivere il file, in background e in JSON compatto (senza `.prettyPrinted`); i file delle versioni precedenti, anche con rientri, si aprono come prima.
/// La 4.18 non cambia la versione del formato: aggiunge solo campi opzionali ai profili fixture, `dimmerRanges` (intervalli DMX del canale Intensità: Spenta `offFrom`/`offTo` e Aumenta 0 → 100 % `rampFrom`/`rampTo`), `goboShakes` (intervalli di oscillazione del gobo: `from`, `to`, `direction`, `minHz`, `maxHz`), `goboShakeAmplitude` (gradi) e `goboScroll` (alternanza gobo automatica: `enabled`, `from`, `to`, `maxHz`, `smooth`, `points`); se mancano (file ≤ 4.17) il Dimmer resta 0–255 lineare e non ci sono oscillazione né alternanza. L'anteprima live di un canale (scheda Luci) non viene salvata. /// La 4.17 non cambia la versione del formato: aggiunge solo campi opzionali ai profili fixture, `prismStaticLayout` e `prismRotLayout` (geometria del prisma a cerchi concentrici: da 1 a 4 livelli di 1…24 copie con sfalsamento angolare, più il punto centrale); se mancano (file ≤ 4.16) il prisma resta un solo livello di `prismFacets` sotto-fasci, e un profilo 4.17 aperto da una versione precedente mostra quel livello singolo. I comandi file ⌘O / ⌘S / ⇧⌘S non toccano il formato. Rifinitura 4.17 della Ruota Colori: ogni slot ha anche `colors` (lista di colori: 1 = colore pieno, 2 = mezzo colore, 3 o più = spicchi) accanto a `colorHex` (il primo colore, letto dalle versioni precedenti), e il canale Color Wheel ha il campo opzionale `colorScroll` (cambio colori automatico: `enabled`, `from`, `to`, `maxHz`, `smooth`, `points` della curva DMX → velocità %); i file ≤ 4.16 si aprono con slot a un solo colore e senza Color Scroll. /// La 4.16 non cambia la versione del formato: nelle regioni di `qlab` aggiunge solo il campo opzionale `speed` (moltiplicatore di velocità di scorrimento 0,25×–3,0×, predefinito 1,0×); la cronologia annulla / ripristina della finestra QLab non viene salvata nel file. I file ≤ 4.15 si aprono come prima. La 4.15 non cambia la versione del formato: in `qlab` aggiunge solo campi opzionali, `screenFormat` (formato schermo: preset di proporzioni o pixel manuali), `stageMode` (Fill / Fit) e `annotationText` (Annotazioni Pre-Testo), e nelle regioni `annotation` (regione Annotazioni); i file ≤ 4.14 si aprono come prima (16:9, Fill, nessuna annotazione). La 4.14 non cambia la versione del formato: in `qlab` aggiunge solo campi opzionali, `teleprompterText` (testo unico della canzone) e `teleprompterColor` (colore del testo attivo), e nelle regioni `instrumental`; i file 4.12 / 4.13 si aprono come prima e i blocchi di testo delle regioni (o i testi per marker della 4.9) vengono uniti nel testo unico alla prima apertura; il campo `teleprompterMode` viene ignorato. La 4.13 non cambia il formato (solo interfaccia e prompt: schede Luci / Testo in QLab, bridge virtuale, Group Cue nel Pacchetto per l'IA). La 4.12 aggiunge solo campi opzionali: `qlabPrefix` nei profili fixture (prefisso del Parametro QLab) e, in `qlab`, `textMarkers` (inizio delle frasi), `regions` (struttura del brano, con il blocco di testo di ciascuna), `teleprompterMode` e `teleprompterLead` (anticipo in secondi): i file ≤ 4.11 si aprono come prima. La 4.11 non cambia il formato (solo interfaccia: righello QLab e animazione Luminosità). La 4.10 non cambia il formato (solo interfaccia e controlli audio di QLab). La 4.9 aggiunge campi opzionali: `spotLevel` (slider «Spot») e, in `qlab`, `lyrics` / `teleprompterStage` / `teleprompterFontSize` (testo per marker): i file precedenti si aprono come prima. La 4.8 non cambia il formato (solo avvio più sicuro: finestre, spot di servizio e progetti recenti). La 4.7 aggiunge alle fixture il campo opzionale `smokePower` (potenza del getto della macchina del fumo; direzione in `staticPan` / `staticTilt`): i file precedenti si aprono come prima. La 4.6 non cambia il formato (QLab in finestra indipendente, fumo dalla macchina: solo interfaccia e rendering). La 4.5 non cambia il formato (pulsante «Test» con macchina del fumo: solo rendering). La 4.4 non cambia il formato del file (solo correzioni all'avvio dell'app). La 4.3 aggiunge `lightConfigs` (colori, strobo, gobo, prisma e pixel scelti per ogni luce in QLab; opzionale: i file 4.2 e precedenti si aprono come prima). La 4.2 aggiunge ai marker il tipo (automatico / personalizzato) e salva genere musicale e importazione automatica (tutti opzionali: i file 4.0 / 4.1 si aprono come prima). La 4.1 toglie dal file gli script incollati (il simulatore interno non esiste più; un campo `scripts` nei file 4.0 viene ignorato): restano marker, luci coinvolte, posizioni e suggerimenti. Formato 3.
/// La 4.0 aggiunge il campo opzionale `qlabParam` ai canali e la sezione opzionale `qlab` (marker, suggerimenti, script): i file ≤ 3.1 si aprono come prima. Formato 3.
/// La 3.1 rende dinamica la mappatura dei canali: ogni canale ha UUID, funzione (anche Pixel R/G/B/W, Prisma rotazione, Macro, Reset) e nome; l'offset DMX deriva dalla posizione. I file ≤ 3.0 si migrano da soli (vecchio ruolo «Multi-Pixel» → Pixel R/G/B/W): formato 3.
/// La 3.0 non cambia i dati salvati (campi numerici, cancellazione con ⌫, lucchetto proporzioni e ombre sono solo interfaccia/rendering): formato 3.
/// La 2.6 aggiunge il tipo di oggetto «Kevin» (campo `kind` = "Kevin"): i file precedenti si aprono senza problemi; i file con Kevin richiedono la 2.6. Formato 3.
/// La 2.5 non cambia i dati salvati (Gumball sottile e «Test Luci» sono solo interfaccia/rendering): formato 3.
/// La 2.4 aggiunge alla configurazione del palco solo campi facoltativi (tipologia ambiente aperto/chiuso, dimensioni della sala,
/// altezza soffitto, colore e luminosità delle pareti): i file delle versioni precedenti si aprono come palco aperto. Formato 3.
/// La 2.3 non cambia i dati salvati (Orto, snap con Shift e stato del file sono solo interfaccia): formato 3.
/// La 2.2 aggiunge solo la cronologia annulla/ripristina (non salvata nei file): formato 3.
/// La 2.0 cambia solo l'interfaccia: il formato resta il 3.
/// Anche la 1.5 resta nel formato 3: aggiunge solo i due intervalli DMX dello strobo (predefiniti 0–9 / 10–255).
struct ProjectFile: Codable {
    static let currentFormat = 3

    var format: Int
    var appVersion: String
    var savedAt: Date
    var nodeName: String?
    var net: Int
    var subNet: Int
    var stage: StageConfig
    var fixtures: [PatchedFixture]
    var library: [FixtureProfile]?
    var objects: [StageObject]
    var camera: CameraSnapshot?
    /// Luminosità elementi di scena (0...1) e master luci (0...2). Nil nei file delle versioni precedenti.
    var ambientLevel: Double?
    var beamMaster: Double?
    /// Intensità dello spot di servizio (4.9, 0...1). Nil nei file precedenti: allora segue `ambientLevel`.
    var spotLevel: Double?
    /// QLab (v4.0): marker, fixture scelte, suggerimenti e script. Nil nei file delle versioni precedenti.
    var qlab: QLabProjectData?

    func encoded() throws -> Data {
        let enc = JSONEncoder()
        // 4.19: formato compatto (niente `.prettyPrinted`): con gobo e dati QLab incorporati è molto più veloce da produrre e da
        // scrivere; le chiavi restano ordinate, quindi il file è deterministico. Il decoder legge entrambe le forme.
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(self)
    }

    static func decode(from data: Data) throws -> ProjectFile {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file = try dec.decode(ProjectFile.self, from: data)
        if file.format > currentFormat { throw ProjectFileError.newerFormat(file.format) }
        return file
    }
}
