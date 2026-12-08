import Foundation
import SwiftUI

// MARK: - Pagine del Text Cue del testo (v4.28)

/// Dalla 4.28 il testo non è più un unico Text Cue alto quanto tutta la canzone.
///
/// **Perché.** Fino alla 4.27 tutto il testo stava in un solo Text Cue, centrato sullo stage con `translation y = 0`, e lo
/// scorrimento animava `translation y` fino a ±(altezza del blocco ÷ 2). Con una canzone lunga, soprattutto con gli accordi e
/// l'interlinea, il blocco supera 10 000 px e `translation y` iniziale arriva a valori come −6492. Un Text Cue è una texture
/// della scheda grafica: oltre i limiti della GPU (nei forum QLab si parla di ~15 000 px) il testo esce bianco, tagliato o
/// spostato, e anche un piccolo scarto tra l'altezza di riga reale e quella stimata si somma su centinaia di righe.
///
/// **Cosa fa.** Il testo viene diviso in «pagine» consecutive di al massimo `pageHeightFraction` × altezza dello stage. Ogni
/// pagina è un Text Cue con le sue righe; le posizioni sono quelle di sempre (unità = altezza di una riga, `QLabTelePlan`),
/// ma ogni pagina ha il suo centro (`Page.centre`) invece di quello dell'intero blocco. I Fade Cue di scorrimento vengono
/// creati per ogni pagina solo mentre la pagina è (quasi) a schermo, con un posizionamento istantaneo quando entra in gioco.
/// Anteprima e script restano 1:1: la posizione di una riga sullo schermo è la stessa formula, cambia solo l'origine.
enum QLabTextPaging {

    /// Altezza massima di una pagina, in frazioni dell'altezza dello stage.
    /// 4.29: pagine più capienti (fino a 2 altezze di stage, 2160 px su 1080): meno cue, meno giunzioni, ben sotto il limite di
    /// texture di QLab 5.
    static let pageHeightFraction = 2.0

    /// Righe `first..<end` del piano, con inizio e fine in unità.
    struct Page: Equatable {
        var first: Int
        var end: Int
        var top: Double
        var bottom: Double
        var centre: Double { (top + bottom) / 2 }
        var height: Double { bottom - top }
    }

    /// Uno spostamento del testo (ingresso, scorrimento di una regione, riallineamento).
    struct Step: Equatable {
        var title: String
        var comment: String
        var begin: Double
        var duration: Double
        var toRow: Double
    }

    /// Lo stesso spostamento visto da una pagina. `jumpFirst`: la pagina era ferma lontano dallo schermo, va portata prima
    /// alla posizione di partenza (`fromRow`) con un Fade Cue di durata 0.
    struct PageStep: Equatable {
        var step: Step
        var fromRow: Double
        var jumpFirst: Bool
    }

    struct Result: Equatable {
        var pages: [Page] = []
        /// Una lista per pagina, nello stesso ordine di `pages`.
        var steps: [[PageStep]] = []

        var textCueCount: Int { pages.count }
        var fadeCueCount: Int {
            var total = 0
            for list in steps {
                total += list.count
                for item in list where item.jumpFirst { total += 1 }
            }
            return total
        }
    }

    static func plan(for plan: QLabTelePlan) -> Result {
        let pages = plan.metrics.pages.isEmpty ? splitPages(plan) : plan.metrics.pages
        if pages.isEmpty { return Result() }
        let all = scrollSteps(plan)
        var result = Result()
        result.pages = pages
        for page in pages {
            result.steps.append(stepsFor(page: page, plan: plan, all: all))
        }
        return result
    }

    // MARK: Divisione in pagine

    /// Si può iniziare una pagina alla riga `j` se la riga prima non è vuota né una riga di accordi (che resterebbe
    /// separata dal suo testo).
    private static func canCut(_ plan: QLabTelePlan, before j: Int) -> Bool {
        guard j > 0, j <= plan.rows.count, j - 1 < plan.rowInfos.count else { return false }
        if plan.rows[j - 1].isEmpty { return false }
        return plan.rowInfos[j - 1].kind != .chords
    }

    static func splitPages(_ plan: QLabTelePlan) -> [Page] {
        splitPages(plan, unitPx: plan.unitPx, stageHeight: plan.geometry.height)
    }

    static func splitPages(_ plan: QLabTelePlan, unitPx: Double, stageHeight: Double) -> [Page] {
        let count = plan.rows.count
        guard count > 0, plan.rowTops.count == count + 1 else { return [] }
        let unit = max(unitPx, 1)
        let maxPixels = max(stageHeight * pageHeightFraction, unit * 6)
        let maxUnits = maxPixels / unit
        var pages: [Page] = []
        var start = 0
        var i = 0
        while i < count {
            let tooTall = plan.rowTops[i + 1] - plan.rowTops[start] > maxUnits
            if tooTall && i > start {
                var cut = i
                var j = i
                while j > start + 1 {
                    if canCut(plan, before: j) { cut = j; break }
                    j -= 1
                }
                pages.append(Page(first: start, end: cut, top: plan.rowTops[start], bottom: plan.rowTops[cut]))
                start = cut
                continue
            }
            i += 1
        }
        pages.append(Page(first: start, end: count, top: plan.rowTops[start], bottom: plan.rowTops[count]))
        return pages
    }

    // MARK: Spostamenti

    private static func fixed(_ value: Double, _ decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", value)
    }

    /// Gli spostamenti del testo nell'ordine in cui avvengono: stessi Fade Cue della 4.27 (ingresso, regioni, riallineamenti).
    static func scrollSteps(_ plan: QLabTelePlan) -> [Step] {
        var out: [Step] = []
        if let entry = plan.entry, let first = plan.segments.first {
            out.append(Step(title: "Scorrimento — ingresso",
                            comment: "\(QLabTime.format(entry.begin)) → \(QLabTime.format(entry.finish)) · ingresso: il testo sale dal basso fino alla riga di lettura",
                            begin: entry.begin, duration: entry.duration, toRow: first.fromRow))
        }
        for seg in plan.segments {
            let rate = fixed(seg.rowsPerSecond)
            let multiplier = fixed(seg.speed)
            let travel = fixed(seg.travelRows, 1)
            let comment = "\(seg.label) · regione \(QLabTime.format(seg.start)) → \(QLabTime.format(seg.end)) · "
                + "\(seg.rowCount) righe · velocità ×\(multiplier) · scorre \(travel) righe · \(rate) righe/s · parte a \(QLabTime.format(seg.begin))"
            out.append(Step(title: "Scorrimento — " + seg.label, comment: comment,
                            begin: seg.begin, duration: seg.duration, toRow: seg.endRow))
            if let cu = seg.catchUp {
                let catchComment = "riallineamento al blocco successivo dopo «\(seg.label)» (velocità ×\(multiplier)) · \(QLabTime.format(cu.begin)) → \(QLabTime.format(cu.finish))"
                out.append(Step(title: "Riallineamento — " + seg.label, comment: catchComment,
                                begin: cu.begin, duration: cu.duration, toRow: cu.toRow))
            }
        }
        return out
    }

    /// Intervallo di posizioni di scorrimento (in righe) in cui la pagina è a schermo o a mezza altezza di schermo da esso.
    static func visibleWindow(of page: Page, plan: QLabTelePlan) -> (low: Double, high: Double) {
        let unit = max(plan.unitPx, 1)
        let half = plan.geometry.height / 2
        let margin = plan.geometry.height * 0.5
        let readY = plan.geometry.readY
        // y(u) = readY + (r + 0.5 − u) · unit: la cima della pagina non deve stare sotto il bordo basso, il fondo sopra l'alto.
        let low = page.top - 0.5 - (readY + half + margin) / unit
        let high = page.bottom - 0.5 + (half + margin - readY) / unit
        return (low, high)
    }

    /// Vero se all'inizio del Text Cue (testo in basso, `plan.startRow`) la pagina è a schermo o vicina: allora parte dalla sua
    /// posizione vera; altrimenti resta «parcheggiata» sotto lo schermo (`parkedY`) finché il suo primo Fade Cue la richiama.
    static func startsVisible(_ page: Page, plan: QLabTelePlan) -> Bool {
        let window = visibleWindow(of: page, plan: plan)
        return plan.startRow >= window.low && plan.startRow <= window.high
    }

    /// `translation y` (verso l'alto positivo) di una pagina parcheggiata: appena sotto lo schermo, mai migliaia di pixel.
    static func parkedY(_ page: Page, plan: QLabTelePlan) -> Double {
        -(plan.geometry.height / 2 + page.height * max(plan.unitPx, 1) / 2 + plan.geometry.height * 0.5)
    }

    static func stepsFor(page: Page, plan: QLabTelePlan, all: [Step]) -> [PageStep] {
        let window = visibleWindow(of: page, plan: plan)
        var out: [PageStep] = []
        var current = plan.startRow
        var synced = startsVisible(page, plan: plan)
        for step in all {
            let from = current
            let to = step.toRow
            let lowest = min(from, to)
            let highest = max(from, to)
            if highest >= window.low && lowest <= window.high {
                out.append(PageStep(step: step, fromRow: from, jumpFirst: !synced))
                synced = true
            } else {
                synced = false
            }
            current = to
        }
        return out
    }

    // MARK: Stili

    /// Gli intervalli di stile coprono esattamente `total` unità UTF-16: il primo parte da 1, ognuno inizia dove finisce il
    /// precedente, nessuna lunghezza negativa e la somma è la lunghezza della stringa impostata con `set text`. Nessun
    /// intervallo (formato base per tutto il testo) è sempre valido.
    static func rangesCoverExactly(_ ranges: [QLabStyleRange], total: Int) -> Bool {
        if ranges.isEmpty { return true }
        var expected = 1
        for range in ranges {
            if range.length <= 0 || range.offset != expected { return false }
            expected += range.length
        }
        return expected - 1 == total
    }

    /// Le righe `first..<end` di un `QLabStyledRows` (colori a mano): vuoto se le righe non corrispondono al piano.
    static func slice(_ styled: QLabStyledRows, totalRows: Int, first: Int, end: Int) -> QLabStyledRows {
        var out = styled
        if styled.rows.count == totalRows, first >= 0, end <= totalRows, first <= end {
            out.rows = Array(styled.rows[first..<end])
        } else {
            out.rows = []
        }
        return out
    }
}
