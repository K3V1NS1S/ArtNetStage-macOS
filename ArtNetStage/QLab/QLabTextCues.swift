import Foundation
import AppKit

/// Una variante degli intervalli di stile di un Text Cue (4.32): stessi stili, indici contati con le unità `units`;
/// `total` è la lunghezza del testo impostato nelle stesse unità.
private struct QLabRangeVariant {
    var units: QLabRangeUnits
    var ranges: [QLabStyleRange]
    var total: Int
}

/// Teleprompter a scorrimento verticale (v4.16): generazione deterministica (nessuna IA) dello script AppleScript per
/// QLab 5.
///
/// Il testo è unico e continuo. Ogni blocco (separato da una riga vuota oppure da `---`) va, nell'ordine, a una regione
/// cantata della forma d'onda; le regioni strumentali non hanno testo e lo scorrimento resta fermo. Lo script crea un
/// Group Cue in modalità Timeline con:
/// - se c'è la regione **Annotazioni** e il relativo testo, un **Text Cue «Annotazioni»** (ambra, centrato) che resta a
///   schermo per l'intervallo della regione (anticipo compreso) e finisce quando parte il testo della canzone;
/// - un **Text Cue del testo** con tutte le righe (colore scelto, dimensione del font, Video Stage, larghezza secondo
///   Fill / Fit), posto all'inizio nella parte bassa dello schermo; il suo `pre wait` è la fine delle annotazioni;
/// - un **Fade Cue per ogni regione cantata** che anima `translation y` del Text Cue: `pre wait = max(0, inizio − anticipo)`,
///   `duration` = durata della regione; il suo spostamento è quello base del blocco (righe del blocco) **moltiplicato per la
///   velocità della regione** (0,25×…3,0×, v4.16), quindi con 1,0× la velocità è righe del blocco ÷ durata;
/// - se la velocità di una regione non è 1,0× e dopo c'è un'altra regione cantata, un breve **Fade Cue di riallineamento**
///   (al massimo 1 s) che riporta il testo alla prima riga del blocco successivo;
/// - un Fade Cue iniziale di ingresso (dal basso alla riga di lettura) se tra l'inizio del Text Cue e la prima regione c'è
///   abbastanza tempo.
///
/// **Colori e allineamento (4.24).** Il testo resta quello semplice di sempre. Le parti colorate a mano nell'editor diventano
/// record `text format` con `range` (`rangeOffset` da 1, `rangeLength`) in un'unica lista accanto al formato base; se QLab non
/// li accetta lo script ripiega sul formato base (colore scelto in «Colore testo attivo») e lo scrive nel Log. L'allineamento è
/// una proprietà del Text Cue intero (`text alignment`): con paragrafi allineati in modo diverso vale quello prevalente.
///
/// **Testo + Accordi (4.25).** Il Text Cue del testo contiene il risultato della fusione Accordi 1 → Testo 1 → Accordi 2 → …
/// (con le righe-spaziatore dell'interlinea). Famiglia, corpo e colore di ogni riga sono record `text format` con `range`
/// (`rangeOffset` da 1, `rangeLength` in unità UTF-16) che coprono tutto il testo; il record base ha lo stile del testo della
/// canzone. Se QLab non li accetta lo script ripiega sul formato base e lo scrive nel Log. Con gli accordi le righe non vanno a
/// capo da sole (un a capo spezzerebbe l'allineamento con le sillabe), `fixed width` è 0 (larghezza automatica) e l'allineamento
/// predefinito è a sinistra. Le posizioni dei Fade Cue sono in «unità» = altezza di una riga di testo (`plan.unitPx`).
///
/// **Un solo Text Cue (4.30).** Come fino alla 4.27 (la parentesi delle pagine della 4.28–4.29 è chiusa): un Text Cue con l'intero
/// testo, centrato sullo stage (`translation y = 0` pone al centro il centro verticale dell'intero blocco) e animato da un unico
/// flusso lineare di Fade Cue. Una riga il cui centro dista `d` px dal bordo superiore sta sulla riga di lettura quando
/// `translation y = yDir × (readY − altezzaBlocco / 2 + d)`. Nessun Fade Cue di posizionamento a durata 0. Origine {0, 0} = centro
/// dello stage, Y positiva verso l'alto.
///
/// **4.32.** Un solo testo finale: righe (accordi già allineati in pixel da `QLabChordAligner`) normalizzate in NFC, scritte con
/// `character id` per ogni carattere non ASCII, e gli stessi intervalli calcolati su quella stringa. I caratteri visibili di
/// ogni riga e il suo a-capo sono intervalli separati (`rangeLength` di «F#m» = 3). `set text format` è un comando diretto nel
/// blocco `tell front workspace` (try / on error, dentro un handler per variante), non una stringa di `run script`. Le
/// varianti di conteggio (`QLabRangeUnits`) si provano a runtime e si tiene quella che dà il Text Cue più basso.
///
/// **4.31.** Altezze di riga misurate impaginando l'intero testo (`QLabTextMeasure`: NSTextStorage + NSLayoutManager + NSTextContainer,
/// line fragment di ogni riga). Lo script applica prima testo, formato, allineamento e `fixed width` (numero in pixel: nel
/// dizionario di QLab 5 non esistono `text width` né `width`), poi legge `text output size` ({larghezza, altezza}, sola lettura) e
/// solo dopo imposta `translation x / y`: `rowScale` = altezza reale / altezza attesa, `xFor(align, boxW, actualW)` tiene il
/// bordo del testo sul margine dello stage qualunque sia la larghezza reale. Se QLab non dà la misura restano quelle di AppKit.
///
/// **4.29.** Chiave dello sfondo `backgroundRgbaColor` (nel dizionario di QLab 5; la `rgbaBackgroundColor` delle 4.26–4.28 non
/// esiste e faceva rifiutare ogni `set text format`). Catena di ripiego fino al minimo garantito `{fontFamily, fontSize,
/// rgbaColor, range}`; intervalli verificati contro la lunghezza UTF-16 del testo; altezze di riga dal modello
/// condiviso `TeleprompterLayoutMetrics` (misure AppKit), lo stesso dell'anteprima.
///
/// Il formato schermo (pixel dello stage) e il corpo del font decidono altezza delle righe, riga di lettura e a-capo:
/// `translation y` dei Fade Cue è ricalcolato di conseguenza. Posizione e velocità sono calcolate da `QLabTelePlan`, la
/// stessa che pilota l'anteprima nell'app.
extension QLabSyncModel {

    // MARK: Utilità AppleScript

    /// Testo AppleScript (4.33: non più `private`, lo usa anche lo script MIDI): `\` e `"` protetti, a capo resi con `linefeed`. 4.32: il testo è NFC e ogni carattere fuori dall'ASCII
    /// stampabile (lettere accentate, ¿ ¡, trattini lunghi…) è scritto come `my ch(codice)` (`character id`): né la codifica del
    /// file o degli appunti né Script Editor possono scomporre una lettera accentata e spostare gli indici degli intervalli.
    static func asString(_ s: String) -> String {
        let unified = QLabText.nfc(s).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.components(separatedBy: "\n").map { line -> String in
            var parts: [String] = []
            var literal = ""
            func flush() {
                if !literal.isEmpty {
                    parts.append("\"" + literal + "\"")
                    literal = ""
                }
            }
            for scalar in line.unicodeScalars {
                switch scalar.value {
                case 0x5C:
                    literal += "\\\\"
                case 0x22:
                    literal += "\\\""
                case 0x20...0x7E:
                    literal.unicodeScalars.append(scalar)
                case 0x10000...0x10FFFF:
                    // Fuori dal piano base (emoji): resta com'è.
                    literal.unicodeScalars.append(scalar)
                default:
                    flush()
                    parts.append("my ch(\(scalar.value))")
                }
            }
            flush()
            return parts.isEmpty ? "\"\"" : parts.joined(separator: " & ")
        }
        return lines.joined(separator: " & linefeed & ")
    }

    /// Per i comandi eseguiti con `run script` (testo dentro testo): nome senza apici né barre.
    static func plainName(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Chiamata `my qlTry("…")` a un comando QLab eseguito in silenzio. `%ID%` nel comando diventa il valore della
    /// variabile AppleScript `idVar` (l'`uniqueID` del cue).
    static func qlTryCall(_ command: String, idVar: String) -> String {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let spliced = escaped.replacingOccurrences(of: "%ID%", with: "\" & \(idVar) & \"")
        return "my qlTry(\"\(spliced)\")"
    }

    static func num(_ v: Double, _ decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", v)
    }

    // MARK: Stato per l'interfaccia

    /// Perché lo script non si può ancora generare (nil = pronto).
    var teleprompterIssue: String? { teleprompterIssueMessage(for: teleprompterPlan) }

    func teleprompterIssueMessage(for plan: QLabTelePlan) -> String? {
        if regions.isEmpty {
            return "Crea almeno una regione sulla forma d'onda (trascina nella scheda Testo): lo scorrimento è guidato dalle regioni."
        }
        if plan.sungRegionCount == 0 {
            return "Tutte le regioni sono segnate come strumentali: segnane almeno una come cantata."
        }
        if plan.blockCount == 0 {
            return "Scrivi o incolla il testo della canzone."
        }
        return plan.isPlayable ? nil : "Nessuna regione cantata ha un blocco di testo."
    }

    /// Numero di Text Cue e di Fade Cue che lo script crea (scorrimenti, ingresso e riallineamenti).
    func teleprompterCueCounts(for plan: QLabTelePlan) -> (texts: Int, fades: Int) {
        // 4.30: un solo Text Cue per il testo (più le annotazioni) e un Fade Cue per ogni spostamento.
        let texts = plan.annotation == nil ? 1 : 2
        return (texts, QLabScrollSteps.steps(for: plan).count)
    }

    // MARK: Script

    /// Script completo, sempre identico a parità di regioni, testo e opzioni.
    ///
    /// 4.20: prima di generarlo scrive nel modello le bozze dei campi di testo (`TextBufferHub.shared.flushAll()`) e costruisce
    /// il piano in modo sincrono se quello pubblicato è indietro rispetto agli ingressi (`ensurePlanUpToDate()`): lo script
    /// non usa mai un piano vecchio.
    func buildTextCueScript() -> String {
        TextBufferHub.shared.flushAll()
        teleprompter.ensurePlanUpToDate()
        let plan = teleprompterPlan
        guard plan.isPlayable else { return "" }

        let geo = plan.geometry
        let stage = Self.plainName(teleprompterStage)
        let fontPt = plan.fontSize
        let size = Int(fontPt)
        // 4.25: l'unità verticale è l'altezza di una riga di testo (corpo × altezza di riga del font scelto).
        let rowH = plan.unitPx
        let readY = geo.readY
        let color = teleprompterColor
        let lyricsStyle = QLabLineStyle(family: plan.lyricsFamily, size: fontPt, color: color)
        let chordsStyle = QLabLineStyle(family: plan.chordsFamily, size: plan.chordsSize, color: teleprompter.chordsColor)
        let chordMode = plan.chordMode
        let amber = QLabRGB.annotationAmber
        let song: String = audioURL.map { $0.deletingPathExtension().lastPathComponent } ?? ""
        let groupName: String = song.isEmpty ? "Teleprompter" : "Teleprompter — " + song
        let songLabel: String = song.isEmpty ? "canzone" : song
        let groupNameLiteral = Self.asString(groupName)
        let leadText = String(format: "%.1f", plan.lead)
        let counts = teleprompterCueCounts(for: plan)
        let stageW = Int(geo.width.rounded())
        let stageH = Int(geo.height.rounded())
        // Con gli accordi la larghezza è automatica (0) e le righe non vanno a capo: il blocco resta della larghezza della riga più larga.
        // 4.26: larghezza sempre esplicita e uguale a quella che usa l'anteprima (accordi: riga più larga + margine; altrimenti la
        // larghezza utile dell'a-capo), così sinistra / centro / destra cadono dove le disegna l'anteprima.
        // 4.29: dal modello geometrico condiviso con l'anteprima (`plan.metrics`).
        let fixedWidth: Int = Int(plan.metrics.textBoxWidth.rounded())
        let textBackground = teleprompterBackground
        // 4.27: con «Mantieni ultimo testo» il Text Cue dura fino a fine canzone (mai meno della fine calcolata): nessuna
        // Stop Cue né spegnimento sui marker vuoti finali; con l'opzione spenta finisce 1 s dopo l'ultima regione come prima.
        let holdLast = teleprompter.holdLastText
        let textCueEnd: Double = holdLast ? max(plan.endTime, duration) : plan.endTime
        let wrapPx = Int(geo.wrapWidth.rounded())
        let modeName = geo.mode.title
        let formatText = teleprompterScreen.summary
        // 4.24: colori parziali e allineamento (le righe a schermo con i colori vengono dal piano già allineato agli ingressi).
        let styledText = teleprompter.styledText
        let styledAnnotations = teleprompter.styledAnnotations

        var s = "-- ArtNet Stage \(AppInfo.version) · Teleprompter a scorrimento verticale (QLab 5)\n"
        s += "-- Group Cue in modalità Timeline con \(counts.texts) Text Cue e \(counts.fades) Fade Cue che animano translation y del testo.\n"
        s += "-- Formato schermo: \(formatText) · modalità \(modeName) · font \(size) pt · colore RGB(\(color.rgb255Text)) · anticipo \(leadText) s\n"
        if chordMode {
            s += "-- Accordi: nessun a capo automatico (\(plan.overflowRows) righe più larghe di \(wrapPx) px su \(stageW)); fixed width del Text Cue = \(fixedWidth) px (riga più larga + margine), allineamento a sinistra salvo scelta diversa.\n"
            s += "-- Righe: testo \(plan.rowInfos.filter { $0.kind == .lyrics && !$0.isSpacer }.count) (\(plan.lyricsFamily) \(size) pt), accordi \(plan.rowInfos.filter { $0.kind == .chords }.count) (\(plan.chordsFamily) \(Int(plan.chordsSize)) pt, RGB(\(teleprompter.chordsColor.rgb255Text))), interlinea \(Self.num(teleprompter.effectiveSpacing)) righe.\n"
        } else if geo.mode == .fill {
            s += "-- Fill: il testo occupa la larghezza utile dello stage (a capo a \(wrapPx) px su \(stageW)); fixed width del Text Cue = \(fixedWidth) px.\n"
        } else {
            s += "-- Fit: il blocco resta contenuto nel frame con i margini (a capo a \(wrapPx) px su \(stageW)); fixed width = \(fixedWidth) px (= larghezza utile).\n"
        }
        s += holdLast
            ? "-- Mantieni ultimo testo: il Text Cue del testo dura fino a fine canzone (\(Self.num(textCueEnd)) s); nessuna Stop Cue sui marker vuoti finali.\n"
            : "-- Il Text Cue del testo finisce \(Self.num(plan.endTime)) s dall'inizio (ultima regione + 1 s).\n"
        s += "-- Sfondo del testo: \(textBackground.isVisible ? "backgroundRgbaColor RGB(\(textBackground.color.rgb255Text)), opacità \(Self.num(textBackground.alpha))" : "trasparente (alpha 0)").\n"
        s += "-- I Text Cue restano in Custom Geometry (fill stage = falso): è l'unica modalità in cui i Fade Cue possono animare translation y.\n"
        s += "-- Regioni: \(plan.sungRegionCount) cantate · \(plan.instrumentalCount) strumentali (scorrimento fermo) · "
        s += "\(plan.textRowCount) righe a schermo (\(plan.sourceLineCount) scritte)\n"
        if let a = plan.annotation {
            s += "-- Annotazioni Pre-Testo: a schermo da \(QLabTime.format(a.begin)) a \(QLabTime.format(a.finish)); il testo parte subito dopo.\n"
        }
        s += "-- Ogni Fade Cue dura quanto la sua regione: pre wait = max(0, inizio − anticipo), tempi in secondi dall'inizio del brano.\n"
        s += "-- Velocità per regione: lo spostamento verticale di ogni Fade Cue è quello base del blocco × il moltiplicatore della regione (1,00 = invariato).\n"
        if plan.catchUpCount > 0 {
            s += "-- Dove il moltiplicatore non è 1,00 un Fade Cue «Riallineamento» riporta il testo alla prima riga del blocco successivo (max 1 s).\n"
        }
        s += "-- Il testo sale dal basso: la riga di lettura sta nella fascia centrale / alta dello schermo (readY).\n"
        s += "-- Un solo Text Cue con tutto il testo: le parti senza colore proprio hanno il colore scelto (QLab non evidenzia da solo la riga attiva).\n"
        s += "-- Stili per intervallo: font, corpo e colore di ogni riga e \(styledText.coloredRunCount) tratti colorati a mano nel testo, \(styledAnnotations.coloredRunCount) nelle annotazioni (text format con range, rangeOffset da 1; testo NFC, a-capo in un intervallo a parte).\n"
        if styledText.colorsUnmapped || styledAnnotations.colorsUnmapped {
            s += "-- ATTENZIONE: i colori parziali non coincidono con le righe a schermo e sono stati omessi: il testo esce nel colore base.\n"
        }
        s += "-- Allineamento (text alignment, uno solo per Text Cue): testo \(styledText.alignment.qlabName), annotazioni \(styledAnnotations.alignment.qlabName).\n"
        if styledText.mixedAlignment || styledAnnotations.mixedAlignment {
            s += "-- ATTENZIONE: nell'editor ci sono paragrafi con allineamenti diversi; QLab 5 ne applica uno solo per Text Cue (il prevalente).\n"
        }
        s += "-- Per una velocità perfettamente costante in ogni regione, imposta la curva dei Fade Cue su Lineare (Inspector).\n"
        s += "-- Calibrazione (solo se serve): rowHeight = altezza di una riga in pixel, readY = altezza della riga di lettura\n"
        s += "-- sopra il centro dello stage (\(stageW) × \(stageH) px), yDir = -1 se nel tuo QLab i valori positivi di\n"
        s += "-- translation y spostano il testo verso il basso.\n\n"

        s += "property rowHeight : \(Self.num(rowH))\n"
        s += "property readY : \(Self.num(readY))\n"
        s += "property yDir : 1\n"
        s += "property totalUnits : \(Self.num(plan.totalUnits, 3))\n"
        s += "property stageWidth : \(stageW)\n"
        s += "-- Auto-calibrazione: legge da QLab la dimensione reale del Text Cue (text output size) e adatta le altezze; false = usa solo le misure di AppKit.\n"
        s += "property autoCalibrate : true\n"
        s += "-- Fattore di scala verticale calcolato a runtime (1 = misure di AppKit). Si riporta a 1 a ogni esecuzione.\n"
        s += "property rowScale : 1\n\n"
        // 4.30: misure reali dal modello geometrico condiviso con l'anteprima (altezze di riga di AppKit, in pixel dello stage).
        let metrics = plan.metrics
        s += "-- Misure (px): riga di testo \(Self.num(metrics.unitPx, 2)) (\(plan.lyricsFamily) \(Int(plan.fontSize)) pt)"
        if plan.chordMode {
            s += ", riga di accordi \(Self.num(QLabFonts.lineHeight(family: plan.chordsFamily, size: plan.chordsSize), 2)) (\(plan.chordsFamily) \(Int(plan.chordsSize)) pt)"
        }
        s += ", box del testo largo \(Int(metrics.textBoxWidth.rounded())), blocco intero alto \(Self.num(metrics.totalHeightPx, 1)) (= totalUnits × rowHeight).\n"
        if metrics.totalHeightPx > TeleprompterLayoutMetrics.textureWarningPx {
            s += "-- ATTENZIONE: il blocco è molto alto (> \(Int(TeleprompterLayoutMetrics.textureWarningPx)) px): oltre circa 15 000 px la texture di un Text Cue può superare i limiti della scheda grafica. Se il testo esce bianco o tagliato, riduci il corpo del font o dividi la canzone.\n"
        }
        s += "-- Altezze di riga misurate impaginando l'intero testo con NSLayoutManager (font e corpo di ogni riga, larghezza del box); prime righe:\n"
        for index in 0..<min(10, metrics.rowHeightPx.count) {
            let kind = plan.rowInfos[index].kind == .chords ? "accordi" : (plan.rowInfos[index].isSpacer ? "spaziatore" : "testo")
            s += "--   riga \(index + 1) (\(kind)): inizio \(Self.num(metrics.rowTopPx[index], 1)) px, altezza \(Self.num(metrics.rowHeightPx[index], 1)) px\n"
        }
        s += "-- Allo start lo script legge da QLab 5 la dimensione reale del Text Cue (text output size) e, se differisce da \(Self.num(metrics.totalHeightPx, 1)) px, scala le altezze (rowScale).\n"
        s += "-- Se QLab non la fornisce restano le misure di AppKit; in quel caso, se il testo non sta dove dice l'anteprima, correggi rowHeight (un solo numero).\n"
        s += "-- A t = 0 il testo sta a translation y = \(Self.num(metrics.translationY(scroll: plan.startRow), 1)) (prima riga a Y = \(Self.num(metrics.yUp(unit: 0, scroll: plan.startRow), 1)) px dal centro, Y positiva in alto); sulla riga di lettura readY = \(Self.num(metrics.readY, 1)) px durante lo scorrimento.\n\n"

        s += "-- translation y del Text Cue quando la posizione r (in righe di testo, 0 = inizio, anche frazionaria) sta sulla riga di lettura.\n"
        s += "-- Origine {0, 0} = centro dello stage, Y positiva in alto: yDir × (readY − altezzaBlocco / 2 + distanza del centro della riga dal bordo superiore).\n"
        s += "on yFor(r)\n"
        s += "    return yDir * (readY + (r + 0.5 - totalUnits / 2) * rowHeight * rowScale)\n"
        s += "end yFor\n\n"

        s += "-- translation x del Text Cue: il bordo del testo cade sul margine dello stage ((larghezza stage − larghezza box) / 2) qualunque sia la larghezza\n"
        s += "-- reale (actualW) del Text Cue. Origine {0, 0} = centro dello stage, X positiva a destra.\n"
        s += "on xFor(align, boxW, actualW)\n"
        s += "    set marginX to (stageWidth - boxW) / 2\n"
        s += "    if align is \"left\" then return (0 - stageWidth / 2 + marginX) + actualW / 2\n"
        s += "    if align is \"right\" then return (stageWidth / 2 - marginX) - actualW / 2\n"
        s += "    return 0\n"
        s += "end xFor\n\n"

        s += "-- 4.32: carattere dal suo codice Unicode. Le lettere accentate del testo sono scritte così (my ch(233) = é): il testo che arriva a QLab\n"
        s += "-- è esattamente quello contato per gli intervalli di stile, qualunque sia la codifica con cui il file è stato copiato o salvato.\n"
        s += "on ch(n)\n"
        s += "    return character id n\n"
        s += "end ch\n\n"

        s += "-- Impostazioni facoltative: se la tua versione di QLab non le accetta vengono saltate senza interrompere lo script.\n"
        s += "on qlTry(cmd)\n"
        s += "    try\n"
        s += "        run script \"tell application id \\\"com.figure53.QLab.5\\\" to tell front workspace to \" & cmd\n"
        s += "        return true\n"
        s += "    on error\n"
        s += "        return false\n"
        s += "    end try\n"
        s += "end qlTry\n\n"

        // 4.32: un handler per ogni variante degli intervalli di ogni Text Cue (`set text format` diretto, non `run script`).
        s += "%%FORMAT_HANDLERS%%"

        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Group\"\n"
        s += "    set grp to last item of (selected as list)\n"
        s += "    set q name of grp to \(groupNameLiteral)\n"
        s += "    set mode of grp to timeline\n"
        s += "    set grpID to uniqueID of grp\n"
        s += "    set my rowScale to 1\n"
        s += "    set txtX to 0\n"

        // Comandi facoltativi comuni ai due Text Cue.
        let fillOffCommand = "set fill stage of cue id \"%ID%\" to false"
        let stageCommand = "set stage name of cue id \"%ID%\" to \"\(stage)\""

        // Handler `set text format` generati dai Text Cue: vanno prima del blocco `tell` principale.
        var handlerBlock = ""

        // Text Cue (annotazioni e testo): stessa sequenza, cambiano contenuto, stile di base, tempi e posizione.
        func textCue(comment: String, varName: String, idVar: String, nameLiteral: String, bodyLiteral: String,
                     pre: Double, duration: Double, yExpression: String, base: QLabLineStyle,
                     variants rawVariants: [QLabRangeVariant], alignment: RichAlignment, widthPx: Int, expectedChars: Int,
                     expectedW: Double, expectedH: Double) {
            let baseSize = Int(base.size.rounded())
            let colorRecord = base.color.appleScriptRecord
            // 4.29: la chiave dello sfondo nel dizionario di QLab 5 è `backgroundRgbaColor` (prima `rgbaBackgroundColor`, che non
            // esiste: QLab rifiutava ogni `set text format` e il testo restava piccolo e bianco). Con sfondo trasparente la chiave
            // non si scrive affatto.
            let backgroundRecord = textBackground.appleScriptRecord
            let withBackground = textBackground.isVisible

            func record(family: String?, style: Bool, size: Int, color: String, background: Bool, range: QLabStyleRange?) -> String {
                var parts: [String] = []
                if let family = family { parts.append("fontFamily:\"\(Self.plainName(family))\"") }
                if style { parts.append("fontStyle:\"Regular\"") }
                parts.append("fontSize:\(size)")
                parts.append("rgbaColor:\(color)")
                if background { parts.append("backgroundRgbaColor:\(backgroundRecord)") }
                if let r = range { parts.append("range:{rangeOffset:\(r.offset), rangeLength:\(r.length)}") }
                return "{" + parts.joined(separator: ", ") + "}"
            }

            /// Catena di ripiego di una variante, dal più ricco al minimo garantito. Ogni gradino toglie solo chiavi facoltative:
            ///   1 completo (fontStyle + sfondo se visibile) · 2 senza fontStyle · 3 senza sfondo:
            ///   {fontFamily, fontSize, rgbaColor, range} · 4 solo il record base · 5 solo {fontSize, rgbaColor}.
            func tiers(for ranges: [QLabStyleRange]) -> [(label: String, list: String)] {
                /// Elenco di record: quello base (senza `range`, vale per tutto il testo) più uno per ogni tratto con stile proprio
                /// (i caratteri visibili di una riga e il suo a-capo sono record separati).
                func list(style: Bool, background: Bool) -> String {
                    var out = [record(family: base.family, style: style, size: baseSize, color: colorRecord, background: background, range: nil)]
                    for range in ranges where range.length > 0 {
                        let rangeSize = Int(range.size.rounded())
                        let sameAsBase = range.family == base.family && rangeSize == baseSize && range.color.isClose(to: base.color)
                        if sameAsBase { continue }
                        out.append(record(family: range.family, style: style, size: rangeSize, color: range.color.appleScriptRecord,
                                          background: background, range: range))
                    }
                    return "{" + out.joined(separator: ", ") + "}"
                }
                var result: [(label: String, list: String)] = []
                func addTier(_ label: String, _ value: String) {
                    if !result.contains(where: { $0.list == value }) { result.append((label, value)) }
                }
                addTier("completo", list(style: true, background: withBackground))
                addTier("senza fontStyle", list(style: false, background: withBackground))
                addTier("senza sfondo (font, corpo, colore, intervalli)", list(style: false, background: false))
                let baseOnly = "{" + record(family: base.family, style: false, size: baseSize, color: colorRecord, background: false, range: nil) + "}"
                addTier("solo formato base", baseOnly)
                addTier("minimo", "{" + record(family: nil, style: false, size: baseSize, color: colorRecord, background: false, range: nil) + "}")
                return result
            }

            // Gli intervalli di ogni variante devono coprire la stringa impostata senza buchi né sovrapposizioni (`rangeOffset` da
            // 1, nelle unità della variante, somma delle lunghezze = lunghezza del testo). Se non tornano quella variante usa solo
            // il formato base. Le varianti che danno lo stesso elenco si fondono in una.
            var built: [(units: QLabRangeUnits, tiers: [(label: String, list: String)], ok: Bool)] = []
            for variant in rawVariants {
                let ok = QLabScrollSteps.rangesCoverExactly(variant.ranges, total: variant.total)
                let found = tiers(for: ok ? variant.ranges : [])
                if built.contains(where: { $0.tiers.first?.list == found.first?.list }) { continue }
                built.append((variant.units, found, ok))
            }
            let tag = String(comment.prefix(24))
            let handlerPrefix = "apply\(varName.prefix(1).uppercased())\(varName.dropFirst())Format"

            /// `set text format` DIRETTO nel blocco `tell front workspace` (try / on error), un gradino dopo l'altro.
            for (index, variant) in built.enumerated() {
                let name = handlerPrefix + String(index + 1)
                handlerBlock += "-- 4.32: formato del Text Cue (\(varName)), intervalli contati come: \(variant.units.title). Restituisce il gradino applicato.\n"
                handlerBlock += "on \(name)(cid)\n"
                handlerBlock += "    tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
                for tier in variant.tiers {
                    handlerBlock += "        try\n"
                    handlerBlock += "            set text format of cue id cid to \(tier.list)\n"
                    handlerBlock += "            return \"\(tier.label)\"\n"
                    handlerBlock += "        on error errMsg\n"
                    handlerBlock += "            log \"\(name): text format (\(tier.label)) rifiutato: \" & errMsg\n"
                    handlerBlock += "        end try\n"
                }
                handlerBlock += "    end tell\n"
                handlerBlock += "    return \"nessuno\"\n"
                handlerBlock += "end \(name)\n\n"
            }

            let alignCommand = "set text alignment of cue id \"%ID%\" to \"\(alignment.qlabName)\""
            let widthCommand = "set fixed width of cue id \"%ID%\" to \(widthPx)"
            let durationCommand = "set duration of cue id \"%ID%\" to \(Self.num(duration))"
            let fillOffCall = Self.qlTryCall(fillOffCommand, idVar: idVar)
            let alignCall = Self.qlTryCall(alignCommand, idVar: idVar)
            let stageCall = Self.qlTryCall(stageCommand, idVar: idVar)
            let widthCall = Self.qlTryCall(widthCommand, idVar: idVar)
            let durationCall = Self.qlTryCall(durationCommand, idVar: idVar)
            s += "\n    -- \(comment)\n"
            if let first = built.first, !first.ok {
                s += "    -- ATTENZIONE: gli intervalli di stile non coprono esattamente il testo (\(rawVariants.first?.total ?? 0) unità, \(first.units.title)): uso solo il formato base.\n"
            }
            s += "    make type \"Text\"\n"
            s += "    set \(varName) to last item of (selected as list)\n"
            s += "    set q name of \(varName) to \(nameLiteral)\n"
            s += "    set text of \(varName) to \(bodyLiteral)\n"
            s += "    set \(idVar) to uniqueID of \(varName)\n"
            s += "    \(fillOffCall)\n"
            s += "    set pre wait of \(varName) to \(Self.num(pre))\n"
            s += "    move cue id \(idVar) to end of cue id grpID\n"
            // Formato testo: un handler per variante degli intervalli; ognuno prova il gradino più ricco e scende se QLab lo rifiuta.
            func applyCall(_ index: Int, resultVar: String) -> String {
                "set \(resultVar) to my \(handlerPrefix)\(index + 1)(\(idVar))"
            }
            let tierVar = "\(varName)Tier"
            if built.count <= 1 {
                s += "    \(applyCall(0, resultVar: tierVar))\n"
                s += "    log \"\(tag): text format applicato (\" & \(tierVar) & \").\"\n"
            } else {
                // Gli indici degli intervalli di QLab possono contare una lettera accentata come più di una unità (sul video reale
                // della 4.31 gli intervalli slittavano di una posizione per ogni accento). Si provano le varianti e si tiene quella che
                // dà il Text Cue più basso: con gli intervalli sbagliati l'a-capo di una riga di accordi resta nel corpo del testo e la riga si alza.
                let pickVar = "\(varName)Pick", bestVar = "\(varName)BestH", lastVar = "\(varName)Last"
                let tryVar = "\(varName)Try", heightVar = "\(varName)TryH"
                s += "    -- Varianti degli intervalli (\(built.count)): \(built.map { $0.units.title }.joined(separator: " · ")). Si tiene quella che dà il Text Cue più basso.\n"
                s += "    set \(pickVar) to 1\n"
                s += "    set \(bestVar) to 0\n"
                s += "    set \(lastVar) to 0\n"
                s += "    repeat with \(tryVar) from 1 to \(built.count)\n"
                for index in 0..<built.count {
                    s += "        \(index == 0 ? "if" : "else if") \(tryVar) is \(index + 1) then\n"
                    s += "            \(applyCall(index, resultVar: tierVar))\n"
                }
                s += "        end if\n"
                s += "        set \(lastVar) to \(tryVar)\n"
                s += "        delay 0.2\n"
                s += "        set \(heightVar) to 0\n"
                s += "        try\n"
                s += "            set \(heightVar) to item 2 of (text output size of \(varName))\n"
                s += "        end try\n"
                s += "        log \"\(tag): intervalli, variante \" & \(tryVar) & \" (\" & \(tierVar) & \"): altezza letta \" & \(heightVar)\n"
                s += "        if \(tryVar) is 1 then\n"
                s += "            set \(bestVar) to \(heightVar)\n"
                s += "        else if \(bestVar) > 1 and \(heightVar) > 1 and \(heightVar) < \(bestVar) - 1 then\n"
                s += "            set \(pickVar) to \(tryVar)\n"
                s += "            set \(bestVar) to \(heightVar)\n"
                s += "        end if\n"
                s += "    end repeat\n"
                s += "    if \(pickVar) is not \(lastVar) then\n"
                for index in 0..<built.count {
                    s += "        \(index == 0 ? "if" : "else if") \(pickVar) is \(index + 1) then\n"
                    s += "            \(applyCall(index, resultVar: tierVar))\n"
                }
                s += "        end if\n"
                s += "    end if\n"
                s += "    log \"\(tag): intervalli scelti: variante \" & \(pickVar) & \" (\" & \(tierVar) & \").\"\n"
            }
            s += "    \(alignCall)\n"
            if !stage.isEmpty { s += "    \(stageCall)\n" }
            s += "    \(widthCall)\n"
            s += "    \(durationCall)\n"
            // 4.26: controllo di coerenza. Gli spazi iniziali e consecutivi e le righe vuote devono arrivare a QLab senza
            // modifiche: se il numero di caratteri letto è diverso, o il font non è quello scelto, il Log lo dice.
            s += "    try\n"
            s += "        set gotChars to count of characters of (text of \(varName))\n"
            s += "        if gotChars is not \(expectedChars) then log \"\(tag): QLab ha \" & gotChars & \" caratteri, attesi \(expectedChars): spazi o righe vuote alterati.\"\n"
            s += "        log \"\(tag): formato letto da QLab = \" & ((text format of \(varName)) as text)\n"
            s += "    end try\n"
            // 4.31: solo ora, a testo, formato, allineamento e larghezza già applicati, si leggono le dimensioni reali del Text Cue
            // (`text output size`, sola lettura: lista {larghezza, altezza}) e si impostano le coordinate. Se QLab non le dà si usano
            // le misure di AppKit.
            s += "    set \(varName)W to \(Self.num(expectedW, 2))\n"
            s += "    set \(varName)H to \(Self.num(expectedH, 2))\n"
            s += "    try\n"
            s += "        set outSize to text output size of \(varName)\n"
            s += "        set outW to item 1 of outSize\n"
            s += "        set outH to item 2 of outSize\n"
            s += "        log \"\(tag): dimensione reale in QLab = \" & outW & \" × \" & outH & \" (AppKit: \(Self.num(expectedW, 1)) × \(Self.num(expectedH, 1)))\"\n"
            s += "        if outW > 1 then set \(varName)W to outW\n"
            s += "        if outH > 1 then set \(varName)H to outH\n"
            s += "    on error\n"
            s += "        log \"\(tag): text output size non disponibile, uso le misure di AppKit.\"\n"
            s += "    end try\n"
            if expectedH > 1 {
                s += "    if my autoCalibrate then\n"
                s += "        set calScale to \(varName)H / \(Self.num(expectedH, 2))\n"
                s += "        if calScale > 0.7 and calScale < 1.5 then\n"
                s += "            set my rowScale to calScale\n"
                s += "            log \"\(tag): scala verticale rowScale = \" & calScale\n"
                s += "        else\n"
                s += "            log \"\(tag): altezza letta fuori scala (\" & calScale & \"), ignorata.\"\n"
                s += "        end if\n"
                s += "    end if\n"
            }
            s += "    set \(varName)X to my xFor(\"\(alignment.qlabName)\", \(widthPx), \(varName)W)\n"
            s += "    set translation x of \(varName) to \(varName)X\n"
            s += "    set translation y of \(varName) to \(yExpression)\n"
            s += "    log \"\(tag): translation = {\" & \(varName)X & \", \" & (translation y of \(varName)) & \"}\"\n"
        }

        // Annotazioni Pre-Testo: centrate, ambra, solo per l'intervallo della regione Annotazioni.
        if let a = plan.annotation {
            let annotationStyle = QLabLineStyle(family: plan.lyricsFamily, size: fontPt, color: amber)
            let annotationRows: [String] = a.rows.map { QLabText.nfc($0) }
            let annotationBody: String = annotationRows.joined(separator: "\n")
            let annotationRanges: [QLabStyleRange] = styledAnnotations.hasColors
                ? QLabRichRows.styleRanges(rows: annotationRows, infos: [], styled: styledAnnotations,
                                           lyrics: annotationStyle, chords: annotationStyle)
                : []
            let annotationVariants: [QLabRangeVariant] = [
                QLabRangeVariant(units: QLabRangeUnits.utf16, ranges: annotationRanges, total: annotationBody.utf16.count)
            ]
            let comment = "Annotazioni Pre-Testo · \(QLabTime.format(a.begin)) → \(QLabTime.format(a.finish)) · \(a.rows.count) righe, allineamento \(styledAnnotations.alignment.qlabName); poi parte il testo"
            textCue(comment: comment, varName: "ann", idVar: "annID",
                    nameLiteral: Self.asString("Annotazioni — " + songLabel),
                    bodyLiteral: Self.asString(annotationBody),
                    pre: a.begin, duration: a.duration, yExpression: "0", base: annotationStyle,
                    variants: annotationVariants, alignment: styledAnnotations.alignment, widthPx: Int(geo.qlabFixedWidth.rounded()),
                    expectedChars: annotationBody.count,
                    expectedW: plan.metrics.annotationBoxWidth, expectedH: 0)
        }

        // Text Cue del testo (4.30): UNO solo, con tutte le righe del piano. Con accordi, spaziatori o colori a mano ogni riga ha il
        // suo stile (intervalli `range`, 1-based, UTF-16); altrimenti basta il record base.
        // 4.32: UN solo testo finale. Le righe sono quelle del piano (accordi già allineati in pixel dal merge, NFC per costruzione e
        // normalizzate di nuovo qui); `body` è la stringa che va in `set text of txt to …` e su di essa si contano gli intervalli.
        let hasSpacers = plan.rowInfos.contains { $0.isSpacer }
        let textRows: [String] = plan.rows.map { QLabText.nfc($0) }
        let body = textRows.joined(separator: "\n")
        let needsRanges = chordMode || hasSpacers || styledText.hasColors
        var textVariants: [QLabRangeVariant] = []
        for units in QLabRangeUnits.allCases {
            let ranges: [QLabStyleRange] = needsRanges
                ? QLabRichRows.styleRanges(rows: textRows, infos: plan.rowInfos, styled: styledText,
                                           lyrics: lyricsStyle, chords: chordsStyle, units: units)
                : []
            textVariants.append(QLabRangeVariant(units: units, ranges: ranges, total: units.length(of: body)))
        }
        let mainComment = "Text Cue del testo: tutte le \(plan.rows.count) righe (\(Self.num(metrics.totalHeightPx, 0)) px), centro del blocco al centro dello stage, "
            + "prima riga a Y = \(Self.num(metrics.yUp(unit: 0, scroll: plan.startRow), 1)) px a t = 0 (parte a \(QLabTime.format(plan.mainStart))) · allineamento \(styledText.alignment.qlabName)"
            + "\n    -- Testo finale NFC: \(body.utf16.count) unità UTF-16, \(QLabText.nonASCIICount(in: body)) caratteri non ASCII scritti con my ch(codice)"
            + (chordMode ? "; accordi allineati in pixel (testo \(Int(plan.fontSize)) pt, accordi \(Int(plan.chordsSize)) pt: spazi ricalcolati sulle larghezze reali, ±½ spazio)" : "")
        textCue(comment: mainComment, varName: "txt", idVar: "textID",
                nameLiteral: Self.asString("Testo — " + songLabel),
                bodyLiteral: Self.asString(body),
                pre: plan.mainStart, duration: textCueEnd - plan.mainStart,
                yExpression: "my yFor(\(Self.num(plan.startRow, 4)))", base: lyricsStyle,
                variants: textVariants, alignment: styledText.alignment, widthPx: fixedWidth,
                expectedChars: body.count,
                expectedW: metrics.textBoxWidth, expectedH: metrics.totalHeightPx)

        // Fade Cue: un solo flusso lineare, tutti sul Text Cue del testo. Nessun movimento nelle parti strumentali.
        let modeCommand = "set video fade mode of cue id \"%ID%\" to absolute"
        let modeCall = Self.qlTryCall(modeCommand, idVar: "fadeID")
        func fadeCue(title cueName: String, comment: String, row: Double, pre: Double, duration: Double) {
            s += "\n    -- \(comment)\n"
            s += "    make type \"Fade\"\n"
            s += "    set f to last item of (selected as list)\n"
            s += "    set q name of f to \(Self.asString(cueName))\n"
            s += "    set cue target of f to cue id textID\n"
            s += "    set do translation of f to true\n"
            s += "    set translation x of f to txtX\n"
            s += "    set translation y of f to my yFor(\(Self.num(row, 4)))\n"
            s += "    try\n"
            s += "        set do opacity of f to false\n"
            s += "        set do rotation of f to false\n"
            s += "        set do scale of f to false\n"
            s += "    end try\n"
            s += "    set pre wait of f to \(Self.num(pre))\n"
            s += "    set duration of f to \(Self.num(duration))\n"
            s += "    set fadeID to uniqueID of f\n"
            s += "    move cue id fadeID to end of cue id grpID\n"
            s += "    \(modeCall)\n"
        }
        for step in QLabScrollSteps.steps(for: plan) {
            fadeCue(title: step.title, comment: step.comment, row: step.toRow, pre: step.begin, duration: step.duration)
        }
        s += "end tell\n"
        return s.replacingOccurrences(of: "%%FORMAT_HANDLERS%%", with: handlerBlock)
    }

    func copyTextCueScript() {
        // 4.20: bozze nel modello e piano esatto prima di valutare e generare (unico punto, con il salvataggio, in cui il
        // piano si costruisce in modo sincrono).
        TextBufferHub.shared.flushAll()
        teleprompter.ensurePlanUpToDate()
        if let issue = teleprompterIssue {
            statusMessage = issue
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildTextCueScript(), forType: .string)
        let plan = teleprompterPlan
        let counts = teleprompterCueCounts(for: plan)
        let leadText = String(format: "%.1f", plan.lead)
        let textWord: String = counts.texts == 1 ? "1 Text Cue" : "\(counts.texts) Text Cue (testo a pagine e annotazioni)"
        let detail = "\(teleprompterScreen.summary) · \(plan.geometry.mode.title) · font \(Int(plan.fontSize)) pt · anticipo \(leadText) s"
        let styledText = teleprompter.styledText
        let styledAnnotations = teleprompter.styledAnnotations
        var richDetail = ""
        let coloredRuns = styledText.coloredRunCount + styledAnnotations.coloredRunCount
        if coloredRuns > 0 { richDetail += " · \(coloredRuns) tratti colorati" }
        if plan.chordMode { richDetail += " · testo + accordi (\(plan.rowInfos.filter { $0.kind == .chords }.count) righe di accordi)" }
        if styledText.mixedAlignment || styledAnnotations.mixedAlignment {
            richDetail += " · ⚠︎ allineamenti diversi nel testo: QLab ne usa uno solo per Text Cue"
        }
        if plan.metrics.totalHeightPx > TeleprompterLayoutMetrics.textureWarningPx {
            richDetail += " · ⚠︎ blocco di testo alto \(Int(plan.metrics.totalHeightPx.rounded())) px: oltre ~15 000 px QLab può non disegnarlo (riduci il corpo)"
        }
        statusMessage = "Script Teleprompter QLab 5 copiato negli appunti: \(textWord) e \(counts.fades) Fade Cue (\(detail))\(richDetail). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }
}
