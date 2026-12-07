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
    /// Colori parziali e allineamenti del testo unico e delle annotazioni (4.24). Non entrano nel piano.
    @Published var textFormat: RichTextFormat = .empty {
        didSet { if textFormat != oldValue { styledTextCache = nil } }
    }
    @Published var annotationsFormat: RichTextFormat = .empty {
        didSet { if annotationsFormat != oldValue { styledAnnotationsCache = nil } }
    }
    /// Nome del Video Stage di QLab per i Text Cue (vuoto = stage predefinito).
    @Published var stage: String = ""
    /// Corpo del font (pt = pixel dello stage). Il valore effettivo è `effectiveFont` (12…300, intero).
    @Published var fontSize: Double = 60 {
        didSet { if fontSize != oldValue { requestPlanUpdate() } }
    }
    /// Anticipo in secondi (0…5, passo 0,5).
    @Published var lead: Double = 0 {
        didSet { if lead != oldValue { requestPlanUpdate() } }
    }
    /// Colore del testo attivo.
    @Published var color: QLabRGB = .brightYellow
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
        let value = QLabRichRows.style(text: text, format: textFormat, rows: plan.rows, skipSeparators: true)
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
        QLabPlanKey(regions: regions, text: text, annotation: annotations,
                    lead: min(max(lead, 0), 5), font: effectiveFont, geometry: geometry)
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
