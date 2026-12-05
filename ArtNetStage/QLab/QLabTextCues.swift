import Foundation
import AppKit

/// Teleprompter a scorrimento verticale (v4.14): generazione deterministica (nessuna IA) dello script AppleScript per
/// QLab 5.
///
/// Il testo è unico e continuo. Ogni blocco (separato da una riga vuota oppure da `---`) va, nell'ordine, a una regione
/// cantata della forma d'onda; le regioni strumentali non hanno testo e lo scorrimento resta fermo. Lo script crea un
/// Group Cue in modalità Timeline con:
/// - un **unico Text Cue** con tutto il testo (colore scelto, dimensione del font, Video Stage), posto all'inizio nella
///   parte bassa dello schermo;
/// - un **Fade Cue per ogni regione cantata** che anima `translation y` del Text Cue: `pre wait = max(0, inizio − anticipo)`,
///   `duration` = durata della regione (righe del blocco ÷ durata = velocità di quella regione);
/// - un Fade Cue iniziale di ingresso (dal basso alla riga di lettura) se prima della prima regione c'è abbastanza tempo.
///
/// Posizione e velocità sono calcolate da `QLabTelePlan`, la stessa che pilota l'anteprima nell'app.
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

    // MARK: Script

    /// Script completo, sempre identico a parità di regioni, testo e opzioni.
    func buildTextCueScript() -> String {
        let plan = teleprompterPlan
        guard plan.isPlayable else { return "" }

        let stage = Self.plainName(teleprompterStage)
        let fontPt = min(max(teleprompterFontSize, 12), 300).rounded()
        let size = Int(fontPt)
        let rowH = QLabTeleGeometry.rowHeight(fontSize: fontPt)
        let readY = QLabTeleGeometry.readFraction * QLabTeleGeometry.stageHeight
        let color = teleprompterColor
        let song: String = audioURL.map { $0.deletingPathExtension().lastPathComponent } ?? ""
        let groupName: String = song.isEmpty ? "Teleprompter" : "Teleprompter — " + song
        let songLabel: String = song.isEmpty ? "canzone" : song
        let groupNameLiteral = Self.asString(groupName)
        let textCueNameLiteral = Self.asString("Testo — " + songLabel)
        let bodyLiteral = Self.asString(plan.rows.joined(separator: "\n"))
        let leadText = String(format: "%.1f", plan.lead)
        let fadeCount = plan.segments.count + (plan.entry == nil ? 0 : 1)

        var s = "-- ArtNet Stage \(AppInfo.version) · Teleprompter a scorrimento verticale (QLab 5)\n"
        s += "-- Group Cue in modalità Timeline con 1 Text Cue unico e \(fadeCount) Fade Cue che ne animano translation y.\n"
        s += "-- Regioni: \(plan.sungRegionCount) cantate · \(plan.instrumentalCount) strumentali (scorrimento fermo) · "
        s += "\(plan.textRowCount) righe di testo · anticipo \(leadText) s · colore RGB(\(color.rgb255Text)) · font \(size) pt\n"
        s += "-- Ogni Fade Cue dura quanto la sua regione: pre wait = max(0, inizio − anticipo), tempi in secondi dall'inizio del brano.\n"
        s += "-- Il testo sale dal basso: la riga di lettura sta nella fascia centrale / alta dello schermo (readY).\n"
        s += "-- Il Text Cue è un unico blocco: tutto il testo ha il colore scelto (QLab non evidenzia da solo la riga attiva).\n"
        s += "-- Per una velocità perfettamente costante in ogni regione, imposta la curva dei Fade Cue su Lineare (Inspector).\n"
        s += "-- Calibrazione (solo se serve): rowHeight = altezza di una riga in pixel, readY = altezza della riga di lettura\n"
        s += "-- sopra il centro dello stage (\(Int(QLabTeleGeometry.stageHeight)) px di altezza), yDir = -1 se nel tuo QLab i valori positivi di\n"
        s += "-- translation y spostano il testo verso il basso.\n\n"

        s += "property rowHeight : \(Self.num(rowH))\n"
        s += "property readY : \(Self.num(readY))\n"
        s += "property yDir : 1\n"
        s += "property totalRows : \(plan.rows.count)\n\n"

        s += "-- translation y del blocco di testo quando la riga r (0 = prima, anche frazionaria) sta sulla riga di lettura.\n"
        s += "on yFor(r)\n"
        s += "    return yDir * (readY + (r + 0.5 - totalRows / 2) * rowHeight)\n"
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
        s += "    set grpID to uniqueID of grp\n\n"

        // Text Cue unico
        s += "    -- Text Cue unico: tutto il testo, in basso all'inizio\n"
        s += "    make type \"Text\"\n"
        s += "    set txt to last item of (selected as list)\n"
        s += "    set q name of txt to \(textCueNameLiteral)\n"
        s += "    set text of txt to \(bodyLiteral)\n"
        s += "    set pre wait of txt to 0\n"
        s += "    set translation y of txt to my yFor(\(Self.num(plan.startRow, 4)))\n"
        s += "    set textID to uniqueID of txt\n"
        s += "    move cue id textID to end of cue id grpID\n"

        let colorRecord = color.appleScriptRecord
        let formatFull = "set text format of cue id \"%ID%\" to {fontFamily:\"Helvetica Neue\", fontSize:\(size), rgbaColor:\(colorRecord)}"
        let formatMinimal = "set text format of cue id \"%ID%\" to {fontSize:\(size), rgbaColor:\(colorRecord)}"
        let alignCommand = "set text alignment of cue id \"%ID%\" to \"center\""
        let stageCommand = "set stage name of cue id \"%ID%\" to \"\(stage)\""
        let durationCommand = "set duration of cue id \"%ID%\" to \(Self.num(plan.endTime))"
        let idVarText = "textID"
        let formatFullCall = Self.qlTryCall(formatFull, idVar: idVarText)
        let formatMinimalCall = Self.qlTryCall(formatMinimal, idVar: idVarText)
        let alignCall = Self.qlTryCall(alignCommand, idVar: idVarText)
        let stageCall = Self.qlTryCall(stageCommand, idVar: idVarText)
        let durationCall = Self.qlTryCall(durationCommand, idVar: idVarText)
        s += "    if not (\(formatFullCall)) then\n"
        s += "        \(formatMinimalCall)\n"
        s += "    end if\n"
        s += "    \(alignCall)\n"
        if !stage.isEmpty { s += "    \(stageCall)\n" }
        s += "    \(durationCall)\n"

        // Fade Cue
        let modeCommand = "set video fade mode of cue id \"%ID%\" to absolute"
        let modeCall = Self.qlTryCall(modeCommand, idVar: "fadeID")
        func fadeCue(title cueName: String, comment: String, row: Double, pre: Double, duration: Double) {
            s += "\n    -- \(comment)\n"
            s += "    make type \"Fade\"\n"
            s += "    set f to last item of (selected as list)\n"
            s += "    set q name of f to \(Self.asString(cueName))\n"
            s += "    set cue target of f to cue id textID\n"
            s += "    set do translation of f to true\n"
            s += "    set translation x of f to 0\n"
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

        if let entry = plan.entry, let first = plan.segments.first {
            fadeCue(title: "Scorrimento — ingresso",
                    comment: "\(QLabTime.format(entry.begin)) → \(QLabTime.format(entry.finish)) · ingresso: il testo sale dal basso fino alla riga di lettura",
                    row: first.fromRow, pre: entry.begin, duration: entry.duration)
        }
        for seg in plan.segments {
            let speed = String(format: "%.2f", seg.rowsPerSecond)
            let comment = "\(seg.label) · regione \(QLabTime.format(seg.start)) → \(QLabTime.format(seg.end)) · "
                + "\(seg.rowCount) righe · \(speed) righe/s · parte a \(QLabTime.format(seg.begin))"
            fadeCue(title: "Scorrimento — " + seg.label, comment: comment,
                    row: seg.toRow, pre: seg.begin, duration: seg.duration)
        }
        s += "end tell\n"
        return s
    }

    func copyTextCueScript() {
        if let issue = teleprompterIssue {
            statusMessage = issue
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildTextCueScript(), forType: .string)
        let plan = teleprompterPlan
        let fades = plan.segments.count + (plan.entry == nil ? 0 : 1)
        let leadText = String(format: "%.1f", plan.lead)
        statusMessage = "Script Teleprompter QLab 5 copiato negli appunti: 1 Text Cue e \(fades) Fade Cue (anticipo \(leadText) s). Incollalo in Script Editor ed eseguilo con il workspace aperto."
    }
}
