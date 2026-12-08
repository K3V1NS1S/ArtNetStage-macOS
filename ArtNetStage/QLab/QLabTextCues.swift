import Foundation
import AppKit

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
/// **Pagine (4.28).** Il testo non è più un unico Text Cue alto quanto la canzone (la sua `translation y` iniziale arrivava a
/// valori come −6492 e oltre ~15 000 px QLab non lo disegna bene): è diviso in pagine consecutive alte al massimo come lo stage
/// (`QLabTextPaging`). Ogni pagina ha il suo centro, `yFor(r, c)`; i Fade Cue di una pagina esistono solo mentre è a schermo, con
/// un posizionamento istantaneo (durata 0) quando rientra in gioco. Origine {0, 0} = centro dello stage, Y positiva verso l'alto.
///
/// **4.29.** Chiave dello sfondo `backgroundRgbaColor` (nel dizionario di QLab 5; la `rgbaBackgroundColor` delle 4.26–4.28 non
/// esiste e faceva rifiutare ogni `set text format`). Catena di ripiego fino al minimo garantito `{fontFamily, fontSize,
/// rgbaColor, range}`; intervalli verificati contro la lunghezza UTF-16 del testo; altezze di riga e pagine dal modello
/// condiviso `TeleprompterLayoutMetrics` (misure AppKit), lo stesso dell'anteprima.
///
/// Il formato schermo (pixel dello stage) e il corpo del font decidono altezza delle righe, riga di lettura e a-capo:
/// `translation y` dei Fade Cue è ricalcolato di conseguenza. Posizione e velocità sono calcolate da `QLabTelePlan`, la
/// stessa che pilota l'anteprima nell'app.
extension QLabSyncModel {

    // MARK: Utilità AppleScript

    /// Testo AppleScript tra virgolette: `\` e `"` protetti, a capo resi con `linefeed`.
    private static func asString(_ s: String) -> String {
        let unified = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.components(separatedBy: "\n").map { line -> String in
            let escaped = line
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return lines.joined(separator: " & linefeed & ")
    }

    /// Per i comandi eseguiti con `run script` (testo dentro testo): nome senza apici né barre.
    private static func plainName(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Chiamata `my qlTry("…")` a un comando QLab eseguito in silenzio. `%ID%` nel comando diventa il valore della
    /// variabile AppleScript `idVar` (l'`uniqueID` del cue).
    private static func qlTryCall(_ command: String, idVar: String) -> String {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let spliced = escaped.replacingOccurrences(of: "%ID%", with: "\" & \(idVar) & \"")
        return "my qlTry(\"\(spliced)\")"
    }

    private static func num(_ v: Double, _ decimals: Int = 2) -> String {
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
        // 4.28: il testo è diviso in pagine (`QLabTextPaging`): un Text Cue per pagina e i Fade Cue solo mentre la pagina è a schermo.
        let paging = QLabTextPaging.plan(for: plan)
        let texts = paging.textCueCount + (plan.annotation == nil ? 0 : 1)
        return (texts, paging.fadeCueCount)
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
        s += "-- Il testo è diviso in \(QLabTextPaging.plan(for: plan).pages.count) pagine consecutive (Text Cue alti al massimo come lo stage, \(stageH) px): un blocco unico alto quanto la canzone supererebbe i limiti della scheda grafica. Le parti senza colore proprio hanno il colore scelto (QLab non evidenzia da solo la riga attiva).\n"
        s += "-- Stili per intervallo: font, corpo e colore di ogni riga e \(styledText.coloredRunCount) tratti colorati a mano nel testo, \(styledAnnotations.coloredRunCount) nelle annotazioni (text format con range, rangeOffset da 1 in unità UTF-16).\n"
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
        s += "property stageHeight : \(stageH)\n\n"
        // 4.29: misure reali dal modello geometrico condiviso con l'anteprima (altezze di riga di AppKit, in pixel dello stage).
        let metrics = plan.metrics
        s += "-- Misure (px): riga di testo \(Self.num(metrics.unitPx, 2)) (\(plan.lyricsFamily) \(Int(plan.fontSize)) pt)"
        if plan.chordMode {
            s += ", riga di accordi \(Self.num(QLabFonts.lineHeight(family: plan.chordsFamily, size: plan.chordsSize), 2)) (\(plan.chordsFamily) \(Int(plan.chordsSize)) pt)"
        }
        s += ", box del testo largo \(Int(metrics.textBoxWidth.rounded())), blocco intero alto \(Int(metrics.totalHeightPx.rounded())).\n"
        s += "-- Se in QLab tra una pagina e la successiva compare un vuoto o una sovrapposizione, l'altezza di riga di QLab differisce da quella di AppKit: correggi rowHeight (un solo numero, scala tutte le pagine insieme).\n"
        let startY = metrics.yUp(unit: 0, scroll: plan.startRow)
        s += "-- A t = 0 la prima riga sta a Y = \(Self.num(startY, 1)) px dal centro (Y positiva in alto); sulla riga di lettura (readY = \(Self.num(metrics.readY, 1)) px) durante lo scorrimento.\n"
        for (index, page) in metrics.pages.enumerated() {
            s += "-- Pagina \(index + 1)/\(metrics.pages.count): righe \(page.first + 1)–\(page.end), inizio \(Self.num(page.top * metrics.unitPx, 1)) px, altezza \(Self.num(metrics.pageHeightPx(page), 1)) px, centro a \(Self.num(metrics.pageCentreOffsetPx(page), 1)) px dall'inizio del testo.\n"
        }
        s += "\n"

        s += "-- translation y di una pagina di testo quando la posizione r (in righe di testo, 0 = inizio del testo, anche frazionaria) sta sulla\n"
        s += "-- riga di lettura; c = centro della pagina in righe dall'inizio del testo. Origine {0, 0} = centro dello stage, Y positiva verso l'alto.\n"
        s += "on yFor(r, c)\n"
        s += "    return yDir * (readY + (r + 0.5 - c) * rowHeight)\n"
        s += "end yFor\n\n"

        s += "-- Impostazioni facoltative: se la tua versione di QLab non le accetta vengono saltate senza interrompere lo script.\n"
        s += "on qlTry(cmd)\n"
        s += "    try\n"
        s += "        run script \"tell application id \\\"com.figure53.QLab.5\\\" to tell front workspace to \" & cmd\n"
        s += "        return true\n"
        s += "    on error\n"
        s += "        return false\n"
        s += "    end try\n"
        s += "end qlTry\n\n"

        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Group\"\n"
        s += "    set grp to last item of (selected as list)\n"
        s += "    set q name of grp to \(groupNameLiteral)\n"
        s += "    set mode of grp to timeline\n"
        s += "    set grpID to uniqueID of grp\n"

        // Comandi facoltativi comuni ai due Text Cue.
        let fillOffCommand = "set fill stage of cue id \"%ID%\" to false"
        let stageCommand = "set stage name of cue id \"%ID%\" to \"\(stage)\""

        // Text Cue (annotazioni e testo): stessa sequenza, cambiano contenuto, stile di base, tempi e posizione.
        func textCue(comment: String, varName: String, idVar: String, nameLiteral: String, bodyLiteral: String,
                     pre: Double, duration: Double, yExpression: String, base: QLabLineStyle,
                     ranges rawRanges: [QLabStyleRange], alignment: RichAlignment, widthPx: Int, expectedChars: Int,
                     utf16Length: Int) {
            let baseSize = Int(base.size.rounded())
            let colorRecord = base.color.appleScriptRecord
            // 4.29: la chiave dello sfondo nel dizionario di QLab 5 è `backgroundRgbaColor` (prima `rgbaBackgroundColor`, che non
            // esiste: QLab rifiutava ogni `set text format` e il testo restava piccolo e bianco). Con sfondo trasparente la chiave
            // non si scrive affatto.
            let backgroundRecord = textBackground.appleScriptRecord
            let withBackground = textBackground.isVisible

            // Gli intervalli devono coprire la stringa impostata senza buchi né sovrapposizioni: `rangeOffset` da 1, in unità
            // UTF-16, e la somma delle lunghezze uguale alla lunghezza del testo. Se non tornano si usa solo il formato base.
            let rangesOK = QLabTextPaging.rangesCoverExactly(rawRanges, total: utf16Length)
            let ranges: [QLabStyleRange] = rangesOK ? rawRanges : []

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
            /// Elenco di record: quello base (senza `range`, vale per tutto il testo) più uno per ogni tratto con stile proprio.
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
            // Catena di ripiego, dal più ricco al minimo garantito. Ogni gradino toglie solo chiavi facoltative:
            //   1 completo (fontStyle + sfondo se visibile) · 2 senza fontStyle · 3 senza sfondo:
            //   {fontFamily, fontSize, rgbaColor, range} · 4 solo il record base · 5 solo {fontSize, rgbaColor}.
            var tiers: [(label: String, list: String)] = []
            func addTier(_ label: String, _ value: String) {
                if !tiers.contains(where: { $0.list == value }) { tiers.append((label, value)) }
            }
            addTier("completo", list(style: true, background: withBackground))
            addTier("senza fontStyle", list(style: false, background: withBackground))
            addTier("senza sfondo (font, corpo, colore, intervalli)", list(style: false, background: false))
            let baseOnly = "{" + record(family: base.family, style: false, size: baseSize, color: colorRecord, background: false, range: nil) + "}"
            addTier("solo formato base", baseOnly)
            addTier("minimo", "{" + record(family: nil, style: false, size: baseSize, color: colorRecord, background: false, range: nil) + "}")
            let formatCalls: [String] = tiers.map {
                Self.qlTryCall("set text format of cue id \"%ID%\" to " + $0.list, idVar: idVar)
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
            if !rangesOK {
                s += "    -- ATTENZIONE: gli intervalli di stile non coprono esattamente il testo (\(utf16Length) unità UTF-16): uso solo il formato base.\n"
            }
            s += "    make type \"Text\"\n"
            s += "    set \(varName) to last item of (selected as list)\n"
            s += "    set q name of \(varName) to \(nameLiteral)\n"
            s += "    set text of \(varName) to \(bodyLiteral)\n"
            s += "    set \(idVar) to uniqueID of \(varName)\n"
            s += "    \(fillOffCall)\n"
            s += "    set pre wait of \(varName) to \(Self.num(pre))\n"
            s += "    set translation y of \(varName) to \(yExpression)\n"
            s += "    move cue id \(idVar) to end of cue id grpID\n"
            // Formato testo: si prova il gradino più ricco; se QLab lo rifiuta si scende al successivo, scrivendo nel Log quale.
            for (index, call) in formatCalls.enumerated() {
                let label = tiers[index].label
                if index == 0 {
                    s += "    if (\(call)) then\n"
                    s += "        log \"\(comment.prefix(24)): text format applicato (\(label)).\"\n"
                } else {
                    s += "    else if (\(call)) then\n"
                    s += "        log \"\(comment.prefix(24)): text format applicato in versione ridotta (\(label)).\"\n"
                }
            }
            s += "    else\n"
            s += "        log \"\(comment.prefix(24)): ATTENZIONE, QLab ha rifiutato ogni text format: testo con lo stile predefinito.\"\n"
            s += "    end if\n"
            s += "    \(alignCall)\n"
            if !stage.isEmpty { s += "    \(stageCall)\n" }
            s += "    \(widthCall)\n"
            s += "    \(durationCall)\n"
            // 4.26: controllo di coerenza. Gli spazi iniziali e consecutivi e le righe vuote devono arrivare a QLab senza
            // modifiche: se il numero di caratteri letto è diverso, o il font non è quello scelto, il Log lo dice.
            s += "    try\n"
            s += "        set gotChars to count of characters of (text of \(varName))\n"
            s += "        if gotChars is not \(expectedChars) then log \"\(comment.prefix(24)): QLab ha \" & gotChars & \" caratteri, attesi \(expectedChars): spazi o righe vuote alterati.\"\n"
            s += "        log \"\(comment.prefix(24)): formato letto da QLab = \" & ((text format of \(varName)) as text)\n"
            s += "    end try\n"
        }

        // Annotazioni Pre-Testo: centrate, ambra, solo per l'intervallo della regione Annotazioni.
        if let a = plan.annotation {
            let annotationStyle = QLabLineStyle(family: plan.lyricsFamily, size: fontPt, color: amber)
            let annotationRanges: [QLabStyleRange] = styledAnnotations.hasColors
                ? QLabRichRows.styleRanges(rows: a.rows, infos: [], styled: styledAnnotations,
                                           lyrics: annotationStyle, chords: annotationStyle)
                : []
            let comment = "Annotazioni Pre-Testo · \(QLabTime.format(a.begin)) → \(QLabTime.format(a.finish)) · \(a.rows.count) righe, allineamento \(styledAnnotations.alignment.qlabName); poi parte il testo"
            textCue(comment: comment, varName: "ann", idVar: "annID",
                    nameLiteral: Self.asString("Annotazioni — " + songLabel),
                    bodyLiteral: Self.asString(a.rows.joined(separator: "\n")),
                    pre: a.begin, duration: a.duration, yExpression: "0", base: annotationStyle,
                    ranges: annotationRanges, alignment: styledAnnotations.alignment, widthPx: Int(geo.qlabFixedWidth.rounded()),
                    expectedChars: a.rows.joined(separator: "\n").count,
                    utf16Length: a.rows.joined(separator: "\n").utf16.count)
        }

        // Text Cue del testo, a pagine (4.28). Ogni pagina ha le sue righe e il suo centro; le righe sono quelle del piano, le
        // posizioni la stessa formula dell'anteprima. Con accordi, spaziatori o colori a mano ogni riga ha il suo stile.
        let paging = QLabTextPaging.plan(for: plan)
        let pageCount = paging.pages.count
        for (k, page) in paging.pages.enumerated() {
            let pageRows: [String] = Array(plan.rows[page.first..<page.end])
            let pageInfos: [QLabRowInfo] = Array(plan.rowInfos[page.first..<page.end])
            let pageStyled = QLabTextPaging.slice(styledText, totalRows: plan.rows.count, first: page.first, end: page.end)
            let pageHasSpacers = pageInfos.contains { $0.isSpacer }
            let pageRanges: [QLabStyleRange] = (chordMode || pageHasSpacers || pageStyled.hasColors)
                ? QLabRichRows.styleRanges(rows: pageRows, infos: pageInfos, styled: pageStyled,
                                           lyrics: lyricsStyle, chords: chordsStyle)
                : []
            let tag: String = pageCount > 1 ? " (\(k + 1)/\(pageCount))" : ""
            let body = pageRows.joined(separator: "\n")
            let pageComment = "Text Cue del testo\(tag): righe \(page.first + 1)–\(page.end) di \(plan.rows.count), "
                + "altezza \(Self.num(page.height * rowH, 0)) px\(QLabTextPaging.startsVisible(page, plan: plan) ? "" : " (parcheggiata sotto lo schermo finché serve)"), centro a \(Self.num(page.centre, 3)) righe dall'inizio (parte a \(QLabTime.format(plan.mainStart))) · allineamento \(styledText.alignment.qlabName)"
            textCue(comment: pageComment, varName: "txt", idVar: "pageID\(k + 1)",
                    nameLiteral: Self.asString("Testo\(tag) — " + songLabel),
                    bodyLiteral: Self.asString(body),
                    pre: plan.mainStart, duration: textCueEnd - plan.mainStart,
                    yExpression: QLabTextPaging.startsVisible(page, plan: plan)
                        ? "my yFor(\(Self.num(plan.startRow, 4)), \(Self.num(page.centre, 4)))"
                        : "yDir * \(Self.num(QLabTextPaging.parkedY(page, plan: plan), 1))",
                    base: lyricsStyle,
                    ranges: pageRanges, alignment: styledText.alignment, widthPx: fixedWidth,
                    expectedChars: body.count, utf16Length: body.utf16.count)
        }

        // Fade Cue
        let modeCommand = "set video fade mode of cue id \"%ID%\" to absolute"
        let modeCall = Self.qlTryCall(modeCommand, idVar: "fadeID")
        func fadeCue(title cueName: String, comment: String, row: Double, centre: Double, targetVar: String,
                     pre: Double, duration: Double) {
            s += "\n    -- \(comment)\n"
            s += "    make type \"Fade\"\n"
            s += "    set f to last item of (selected as list)\n"
            s += "    set q name of f to \(Self.asString(cueName))\n"
            s += "    set cue target of f to cue id \(targetVar)\n"
            s += "    set do translation of f to true\n"
            s += "    set translation x of f to 0\n"
            s += "    set translation y of f to my yFor(\(Self.num(row, 4)), \(Self.num(centre, 4)))\n"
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
        for (k, page) in paging.pages.enumerated() {
            let tag: String = pageCount > 1 ? " (\(k + 1)/\(pageCount))" : ""
            let target = "pageID\(k + 1)"
            for item in paging.steps[k] {
                let step = item.step
                if item.jumpFirst {
                    // La pagina era ferma fuori dallo schermo: la porta (con durata 0, un attimo prima) alla posizione di partenza.
                    fadeCue(title: step.title + tag + " · posizionamento",
                            comment: "pagina \(k + 1)/\(pageCount) rientra a schermo: posizionamento istantaneo alla riga \(Self.num(item.fromRow, 2)) prima di \(QLabTime.format(step.begin))",
                            row: item.fromRow, centre: page.centre, targetVar: target,
                            pre: max(0, step.begin - 0.05), duration: 0)
                }
                fadeCue(title: step.title + tag, comment: step.comment + tag, row: step.toRow, centre: page.centre,
                        targetVar: target, pre: step.begin, duration: step.duration)
            }
        }
        s += "end tell\n"
        return s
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
        statusMessage = "Script Teleprompter QLab 5 copiato negli appunti: \(textWord) e \(counts.fades) Fade Cue (\(detail))\(richDetail). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }
}
