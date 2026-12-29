import SwiftUI
import AppKit

// MARK: - Stato del Teleprompter, separato da QLabSyncModel (4.20)

/// Tutto lo stato del Teleprompter: testo unico, annotazioni pre-testo, Video Stage, corpo del font, anticipo, colore, formato
/// schermo, modalità Stage e il piano di scorrimento calcolato (`plan`).
///
/// Stava in `QLabSyncModel` come `@Published`: ogni modifica ridisegnava `QLabSyncView` e quindi anche forma d'onda, elenco
/// luci e struttura. Qui sta in un oggetto a parte (`QLabSyncModel.teleprompter`) che osservano solo il box del Teleprompter e
/// la sua anteprima: scrivere nel testo o nelle annotazioni aggiorna soltanto loro.
///
/// **Piano in background.** Il piano (`QLabTelePlan`: a capo con misura dei font, blocchi, velocità per regione) non si calcola
/// più dentro `body` a ogni modifica: `requestPlanUpdate()` lo costruisce in un `Task.detached` con priorità `.userInitiated`
/// (annullando quello precedente se arriva un nuovo ingresso) e `plan` viene pubblicato sul thread principale solo al termine.
/// `ensurePlanUpToDate()` è la via sincrona, usata solo quando serve davvero il piano esatto: copia dello script Text Cue e
/// salvataggio.
///
/// Come gli altri modelli dell'app va usato solo dal thread principale (le proprietà `@Published` sono lette e scritte da
/// viste SwiftUI): non è annotato `@MainActor` perché `QLabSyncModel` e `AppViewModel`, che lo possiedono e lo leggono da
/// codice non isolato, non lo sono.
///
/// **Colori e allineamenti (4.24).** Il testo resta la `String` di sempre: piano, script e pacchetto per l'IA la leggono così.
/// I colori delle singole parti e gli allineamenti dei paragrafi stanno a parte (`textFormat`, `annotationsFormat`) e non
/// entrano nel piano: cambiarli non ricalcola nulla. Le righe a schermo con i loro colori (`styledText`, `styledAnnotations`)
/// si ricavano dal piano già pronto e si tengono in memoria finché testo, formato o piano non cambiano.
///
/// **Testo + Accordi (4.25).** Il testo mostrato a schermo e inviato a QLab (`text` + `textFormat`) è il **risultato**: lo
/// genera `regenerate()` unendo riga per riga le due caselle sorgente (`lyricsText`, `chordsText`) nell'ordine
/// Accordi 1, Testo 1, Accordi 2, Testo 2…, e lo si può modificare a mano. `resultEdited` dice che c'è una modifica a mano: la
/// rigenerazione scatta solo quando l'utente cambia una casella sorgente (`setLyrics` / `setChords`) o preme «Rigenera»; il
/// risultato sostituito resta in `overwrittenResult` per «Ripristina». Aprire un progetto non rigenera mai nulla.
/// Famiglia e corpo del testo e degli accordi, colore degli accordi e interlinea sono ingressi del piano (`QLabPlanLayout`).
final class QLabTeleprompterStore: ObservableObject {

    /// Testo unico della canzone (v4.14).
    @Published var text: String = "" {
        didSet {
            guard text != oldValue else { return }
            styledTextCache = nil
            // Il testo è cambiato da fuori senza il suo formato: i colori oltre la fine nuova non valgono più.
            let length = text.utf16.count
            if textFormat.maxEnd > length { textFormat = textFormat.clamped(toUTF16Length: length) }
            requestPlanUpdate()
        }
    }
    /// Annotazioni Pre-Testo (v4.15).
    @Published var annotations: String = "" {
        didSet {
            guard annotations != oldValue else { return }
            styledAnnotationsCache = nil
            let length = annotations.utf16.count
            if annotationsFormat.maxEnd > length { annotationsFormat = annotationsFormat.clamped(toUTF16Length: length) }
            requestPlanUpdate()
        }
    }
    /// Colori parziali, allineamenti e tipo di riga del testo unico e delle annotazioni. I colori e gli allineamenti non
    /// entrano nel piano (4.24); il tipo di riga sì (4.25: le righe di accordi hanno altezza e a-capo diversi).
    @Published var textFormat: RichTextFormat = .empty {
        didSet {
            guard textFormat != oldValue else { return }
            styledTextCache = nil
            if Self.normalizedKinds(textFormat.kinds) != Self.normalizedKinds(oldValue.kinds) { requestPlanUpdate() }
        }
    }
    @Published var annotationsFormat: RichTextFormat = .empty {
        didSet { if annotationsFormat != oldValue { styledAnnotationsCache = nil } }
    }
    /// Nome del Video Stage di QLab per i Text Cue (vuoto = stage predefinito).
    @Published var stage: String = ""
    /// Corpo del font (pt = pixel dello stage). Il valore effettivo è `effectiveFont` (12…300, intero).
    @Published var fontSize: Double = 60 {
        didSet { if fontSize != oldValue { realignResult(); requestPlanUpdate() } }
    }
    /// Anticipo in secondi (0…5, passo 0,5).
    @Published var lead: Double = 0 {
        didSet { if lead != oldValue { requestPlanUpdate() } }
    }
    /// Colore del testo della canzone (dal 4.25 predefinito bianco).
    @Published var color: QLabRGB = .pureWhite

    /// Sfondo del testo (4.26): nessuno (trasparente) di partenza. Non entra nel piano.
    @Published var textBackground: QLabTextBackground = QLabTextBackground.clear
    /// 4.27: con `true` l'ultimo blocco di testo resta fermo e visibile fino a fine canzone (anteprima e durata del Text Cue
    /// nello script); con `false` il testo sparisce 1 s dopo l'ultima regione cantata, come nelle versioni precedenti.
    @Published var holdLastText: Bool = false

    // MARK: Testo + Accordi (4.25)

    /// Casella «Testo della canzone» (sorgente).
    @Published var lyricsText: String = ""
    /// Casella «Accordi» (sorgente).
    @Published var chordsText: String = ""
    /// Famiglia di font del testo e degli accordi.
    @Published var lyricsFamily: String = QLabFonts.defaultFamily {
        didSet { if lyricsFamily != oldValue { styledTextCache = nil; realignResult(); requestPlanUpdate() } }
    }
    @Published var chordsFamily: String = QLabFonts.defaultFamily {
        didSet { if chordsFamily != oldValue { styledTextCache = nil; realignResult(); requestPlanUpdate() } }
    }
    /// Corpo degli accordi (pt = pixel dello stage). Il valore effettivo è `effectiveChordsSize` (12…300, intero).
    @Published var chordsSize: Double = 60 {
        didSet { if chordsSize != oldValue { realignResult(); requestPlanUpdate() } }
    }
    /// Colore degli accordi (predefinito verde acqua).
    @Published var chordsColor: QLabRGB = .chordTeal
    /// Spazio tra una coppia Accordi + Testo e la successiva, in righe del testo (0…3).
    @Published var pairSpacing: Double = 0 {
        didSet { if pairSpacing != oldValue { requestPlanUpdate() } }
    }
    /// Il risultato contiene modifiche fatte a mano: le caselle sorgente non lo toccano finché non le si cambia o si preme
    /// «Rigenera».
    @Published var resultEdited: Bool = false
    /// Il risultato che l'ultima rigenerazione ha sostituito (solo se aveva modifiche a mano): serve a «Ripristina».
    @Published private(set) var overwrittenResult: RichContent?
    /// Formato schermo (preset di proporzioni o pixel manuali) e modalità Stage Fill / Fit (v4.15).
    @Published var screen = QLabScreenFormat() {
        didSet { if screen != oldValue { requestPlanUpdate() } }
    }
    @Published var stageMode: QLabStageMode = .fill {
        didSet { if stageMode != oldValue { requestPlanUpdate() } }
    }
    /// Copia delle regioni della struttura (le tiene allineate `QLabSyncModel`): il piano le percorre in ordine.
    @Published private(set) var regions: [QLabRegion] = []
    /// Piano di scorrimento: l'ultimo calcolato in background (può essere indietro di un istante rispetto al testo).
    @Published private(set) var plan = QLabTelePlan() {
        didSet {
            styledTextCache = nil
            styledAnnotationsCache = nil
        }
    }

    /// Ingressi del piano pubblicato e task in corso.
    private var planKey: QLabPlanKey?
    private var planTask: Task<Void, Never>?
    private var planGeneration = 0
    /// Dentro `performBatch` i singoli cambi non avviano il ricalcolo: ne parte uno solo alla fine.
    private var batching = false
    /// Righe a schermo con i colori (4.24): calcolate al primo uso dopo ogni cambio di testo, formato o piano.
    private var styledTextCache: QLabStyledRows?
    private var styledAnnotationsCache: QLabStyledRows?

    deinit { planTask?.cancel() }

    // MARK: Valori derivati

    /// Corpo del font effettivo (12…300, intero).
    var effectiveFont: Double {
        min(max(fontSize, 12), 300).rounded()
    }

    /// Corpo degli accordi effettivo (12…300, intero).
    var effectiveChordsSize: Double {
        min(max(chordsSize, 12), 300).rounded()
    }

    /// Interlinea effettiva (0…3, passo 0,25).
    var effectiveSpacing: Double {
        (min(max(pairSpacing, 0), 3) * 4).rounded() / 4
    }

    /// Stili di base dei due tipi di riga, come li usano anteprima e script.
    var lyricsStyle: QLabLineStyle {
        QLabLineStyle(family: lyricsFamily, size: effectiveFont, color: color)
    }
    var chordsStyle: QLabLineStyle {
        QLabLineStyle(family: chordsFamily, size: effectiveChordsSize, color: chordsColor)
    }

    /// Tipi di riga senza i `-` finali (due formati che differiscono solo per questo sono lo stesso piano).
    static func normalizedKinds(_ kinds: String) -> String {
        var chars = Array(kinds)
        while chars.last == "-" { chars.removeLast() }
        return String(chars)
    }

    /// Geometria dello stage corrente (formato schermo + Fill / Fit).
    var geometry: QLabTeleGeometry {
        QLabTeleGeometry(format: screen, mode: stageMode)
    }

    /// Regione Annotazioni (al massimo una).
    var annotationRegion: QLabRegion? {
        regions.first { $0.annotation }
    }

    // MARK: Testo con colori e allineamenti (4.24)

    /// Testo unico e suo formato, come li legge e li scrive l'editor.
    var richText: RichContent { RichContent(text: text, format: textFormat) }
    var richAnnotations: RichContent { RichContent(text: annotations, format: annotationsFormat) }

    /// Scrive testo e formato insieme (il formato per primo: il testo, cambiando, controlla che i colori stiano dentro).
    func setRichText(_ value: RichContent) {
        if textFormat != value.format { textFormat = value.format }
        if text != value.text { text = value.text }
    }

    func setRichAnnotations(_ value: RichContent) {
        if annotationsFormat != value.format { annotationsFormat = value.format }
        if annotations != value.text { annotations = value.text }
    }

    /// Righe del testo unico a schermo, con i colori scelti dall'utente e l'allineamento del Text Cue.
    var styledText: QLabStyledRows {
        if let cached = styledTextCache { return cached }
        let automatic: RichAlignment = plan.chordMode ? RichAlignment.left : RichAlignment.automatic
        let value = QLabRichRows.style(text: text, format: textFormat, rows: plan.rows, skipSeparators: true,
                                       automatic: automatic)
        // Un piano ancora indietro rispetto al testo non corrisponde: non si tiene in memoria quel risultato provvisorio.
        if !(value.colorsUnmapped && !planIsCurrent) { styledTextCache = value }
        return value
    }

    /// Righe delle annotazioni a schermo, con colori e allineamento.
    var styledAnnotations: QLabStyledRows {
        if let cached = styledAnnotationsCache { return cached }
        let rows: [String] = plan.annotation?.rows ?? []
        let value = QLabRichRows.style(text: annotations, format: annotationsFormat, rows: rows, skipSeparators: false)
        if !(value.colorsUnmapped && !planIsCurrent) { styledAnnotationsCache = value }
        return value
    }

    /// Il piano pubblicato è quello degli ingressi attuali (nessun calcolo in corso o in attesa).
    var planIsCurrent: Bool { planKey == makeKey() }

    // MARK: Testo + Accordi: sorgenti e risultato (4.25)

    /// Font e corpi con cui si allineano gli accordi (4.32): quelli dell'anteprima e dello script.
    var chordLayout: QLabChordLayout {
        QLabChordLayout(lyricsFamily: lyricsFamily, lyricsSize: effectiveFont,
                        chordsFamily: chordsFamily, chordsSize: effectiveChordsSize)
    }

    /// Fusione delle due caselle sorgente, com'è oggi. 4.32: le righe di accordi sono già allineate in pixel al testo che hanno
    /// sotto; questo è l'**unico** testo finale, lo stesso per anteprima e script.
    var generatedResult: RichContent {
        QLabChordMerge.merge(lyrics: lyricsText, chords: chordsText, layout: chordLayout)
    }

    /// 4.32: gli spazi degli accordi dipendono da famiglia e corpo di testo e accordi. Se il risultato non ha modifiche a mano lo
    /// si rifà con le misure nuove; fuori dai blocchi di caricamento (aprire un progetto non cambia nulla).
    private func realignResult() {
        guard !batching, !resultEdited, !chordsText.isEmpty else { return }
        let merged = generatedResult
        guard richText != merged else { return }
        performBatch { setRichText(merged) }
    }

    /// L'utente ha cambiato la casella Testo: aggiorna la sorgente e rigenera il risultato.
    func setLyrics(_ value: String) {
        guard lyricsText != value else { return }
        lyricsText = value
        regenerate()
    }

    /// L'utente ha cambiato la casella Accordi.
    func setChords(_ value: String) {
        guard chordsText != value else { return }
        chordsText = value
        regenerate()
    }

    /// Riscrive il risultato dalle due caselle sorgente. Se il risultato aveva modifiche a mano, le conserva in
    /// `overwrittenResult` (per «Ripristina»).
    func regenerate() {
        let merged = generatedResult
        if resultEdited {
            overwrittenResult = richText
        } else if richText != merged {
            // Nessuna modifica a mano da proteggere, ma un precedente «Ripristina» non ha più senso.
            overwrittenResult = nil
        }
        performBatch {
            setRichText(merged)
            resultEdited = false
        }
    }

    /// Rimette il risultato che l'ultima rigenerazione aveva sostituito.
    func restoreOverwrittenResult() {
        guard let previous = overwrittenResult else { return }
        performBatch {
            setRichText(previous)
            resultEdited = true
        }
        overwrittenResult = nil
    }

    /// L'utente ha scritto nel risultato: lo si tiene com'è e lo si segna come modificato a mano, a meno che coincida con ciò
    /// che le caselle sorgente generano (nessun colore, nessun allineamento, stesso testo e stessi tipi di riga).
    func editResult(_ value: RichContent) {
        guard value != richText else { return }
        setRichText(value)
        let generated = generatedResult
        let sameKinds = Self.normalizedKinds(value.format.kinds) == Self.normalizedKinds(generated.format.kinds)
        let plainAlignments = value.format.alignments.allSatisfy { $0 == "-" }
        let matches = value.text == generated.text && sameKinds && !value.format.hasColors && plainAlignments
        resultEdited = !matches
        if resultEdited { overwrittenResult = nil }
    }

    // MARK: File del progetto (4.25)

    /// Le caselle sorgente e i loro stili come vanno nel file; nil se non c'è nulla di diverso dal predefinito.
    var chordSheet: QLabChordSheet? {
        let isDefault = lyricsText.isEmpty && chordsText.isEmpty && !resultEdited
            && lyricsFamily == QLabFonts.defaultFamily && chordsFamily == QLabFonts.defaultFamily
            && effectiveChordsSize == 60 && chordsColor.isClose(to: .chordTeal) && effectiveSpacing == 0
        if isDefault { return nil }
        return QLabChordSheet(lyrics: lyricsText, chords: chordsText, lyricsFont: lyricsFamily, chordsFont: chordsFamily,
                              chordsSize: effectiveChordsSize, chordsColor: chordsColor, pairSpacing: effectiveSpacing,
                              resultEdited: resultEdited)
    }

    /// Apre le caselle sorgente da un progetto (da chiamare dentro `performBatch`, dopo aver impostato testo e formato).
    /// Non rigenera nulla: il risultato resta quello del file. Un file ≤ 4.24 (o senza questo campo) ha il suo testo nella
    /// casella Testo e nessun accordo; se quel testo aveva colori o allineamenti scelti a mano, vale come risultato modificato a
    /// mano e le caselle non lo sovrascrivono finché non le si cambia.
    func applyChordSheet(_ sheet: QLabChordSheet?, fallbackLyrics: String) {
        overwrittenResult = nil
        if let sheet {
            lyricsText = sheet.lyrics
            chordsText = sheet.chords
            lyricsFamily = sheet.lyricsFont
            chordsFamily = sheet.chordsFont
            chordsSize = min(max(sheet.chordsSize, 12), 300).rounded()
            chordsColor = sheet.chordsColor
            pairSpacing = (min(max(sheet.pairSpacing, 0), 3) * 4).rounded() / 4
            // Il testo del file non è quello che le caselle generano (file modificato da una versione precedente): è un testo a mano.
            // 4.32: «generato» vale sia con gli spazi come digitati (file ≤ 4.31) sia con quelli allineati in pixel; nel primo caso,
            // e solo se non c'è nessuna modifica a mano, il risultato passa alla versione allineata (stesso testo, accordi spostati).
            let plain = QLabChordMerge.merge(lyrics: sheet.lyrics, chords: sheet.chords)
            let aligned = QLabChordMerge.merge(lyrics: sheet.lyrics, chords: sheet.chords, layout: chordLayout)
            let pristine = !sheet.resultEdited && (plain.text == text || aligned.text == text)
            resultEdited = !pristine
            if pristine && aligned.text != text { setRichText(aligned) }
        } else {
            lyricsText = fallbackLyrics
            chordsText = ""
            lyricsFamily = QLabFonts.defaultFamily
            chordsFamily = QLabFonts.defaultFamily
            chordsSize = 60
            chordsColor = .chordTeal
            pairSpacing = 0
            let plainAlignments = textFormat.alignments.allSatisfy { $0 == "-" }
            resultEdited = textFormat.hasColors || !plainAlignments
        }
    }

    // MARK: Modifiche

    /// Imposta il testo solo se cambia davvero.
    func setText(_ value: String) {
        if text != value { text = value }
    }

    func setAnnotations(_ value: String) {
        if annotations != value { annotations = value }
    }

    /// Imposta il colore del testo attivo solo se cambia davvero (il ColorPicker emette molti valori quasi uguali).
    func setColor(_ value: QLabRGB) {
        if !color.isClose(to: value) { color = value }
    }

    /// Colore degli accordi, solo se cambia davvero.
    func setChordsColor(_ value: QLabRGB) {
        if !chordsColor.isClose(to: value) { chordsColor = value }
    }

    func setChordsSize(_ value: Double) {
        let clamped = min(max(value.rounded(), 12), 300)
        if chordsSize != clamped { chordsSize = clamped }
    }

    func setPairSpacing(_ value: Double) {
        let snapped = (min(max(value, 0), 3) * 4).rounded() / 4
        if pairSpacing != snapped { pairSpacing = snapped }
    }

    /// Corpo del font (12…300): lo stesso valore finisce nel progetto, nell'anteprima e nello script.
    func setFontSize(_ value: Double) {
        let clamped = min(max(value.rounded(), 12), 300)
        if fontSize != clamped { fontSize = clamped }
    }

    func nudgeFont(by delta: Double) {
        setFontSize(effectiveFont + delta)
    }

    func setScreen(_ format: QLabScreenFormat) {
        if screen != format { screen = format }
    }

    func setStageMode(_ mode: QLabStageMode) {
        if stageMode != mode { stageMode = mode }
    }

    /// Le regioni cambiano (lo chiama `QLabSyncModel` a ogni modifica di `regions`).
    func setRegions(_ value: [QLabRegion]) {
        guard regions != value else { return }
        regions = value
        requestPlanUpdate()
    }

    // MARK: Piano

    private func makeKey() -> QLabPlanKey {
        let layout = QLabPlanLayout(kinds: Self.normalizedKinds(textFormat.kinds),
                                    lyricsFamily: lyricsFamily, chordsFamily: chordsFamily,
                                    chordsSize: effectiveChordsSize, spacing: effectiveSpacing)
        return QLabPlanKey(regions: regions, text: text, annotation: annotations,
                           lead: min(max(lead, 0), 5), font: effectiveFont, geometry: geometry, layout: layout)
    }

    /// Ricalcola il piano in background. Una nuova richiesta annulla quella in corso; una brevissima attesa (8 ms) accorpa le
    /// modifiche arrivate nello stesso istante senza affamare i trascinamenti (cursore del font, regioni sulla forma d'onda:
    /// con 8 ms + qualche ms di calcolo il piano segue anche un evento ogni 16 ms). `plan` cambia sul thread principale
    /// solo a calcolo finito.
    func requestPlanUpdate() {
        if batching { return }
        let key = makeKey()
        planTask?.cancel()
        planTask = nil
        planGeneration &+= 1                    // un calcolo ancora in corso con ingressi vecchi non verrà più pubblicato
        if key == planKey { return }            // il piano pubblicato è già quello giusto
        let generation = planGeneration
        planTask = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000)
            guard !Task.isCancelled else { return }
            let built = QLabTelePlan.build(key: key)
            guard !Task.isCancelled else { return }
            await self?.finishPlan(built, key: key, generation: generation)
        }
    }

    /// Raggruppa più modifiche (apertura di un progetto, Annulla / Ripristina della cronologia) in un solo ricalcolo del piano.
    /// - Parameter resetPlan: se `true` il piano precedente viene scartato subito (un altro progetto non deve mostrare per
    ///   qualche istante le righe del vecchio).
    func performBatch(resetPlan: Bool = false, _ body: () -> Void) {
        let wasBatching = batching
        batching = true
        body()
        batching = wasBatching
        if wasBatching { return }
        if resetPlan {
            planTask?.cancel()
            planTask = nil
            planKey = nil
            planGeneration &+= 1
            plan = QLabTelePlan()
        }
        requestPlanUpdate()
    }

    /// Pubblica il piano costruito in background: sempre sul thread principale, e solo se non è arrivato un ingresso più recente.
    @MainActor
    private func finishPlan(_ built: QLabTelePlan, key: QLabPlanKey, generation: Int) {
        guard generation == planGeneration else { return }       // nel frattempo è arrivato un ingresso più recente
        planTask = nil
        planKey = key
        plan = built
    }

    /// Via sincrona: porta `plan` allineato agli ingressi attuali costruendolo subito, sul thread chiamante. Serve solo per la
    /// copia dello script Text Cue e per il salvataggio, dove il piano deve essere esatto; il resto dell'interfaccia legge
    /// `plan` così com'è, senza mai aspettarlo.
    func ensurePlanUpToDate() {
        let key = makeKey()
        if key == planKey { return }
        planTask?.cancel()
        planTask = nil
        planGeneration &+= 1
        let built = QLabTelePlan.build(key: key)
        planKey = key
        plan = built
    }
}
