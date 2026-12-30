import Foundation

// MARK: - Spostamenti del testo e controlli sugli intervalli (v4.30)

/// Dalla 4.30 il testo è **un solo Text Cue** per tutta la canzone (come fino alla 4.27): niente pagine, niente Fade Cue di
/// «parcheggio» o di posizionamento a durata 0. Questo file contiene solo
/// - la sequenza lineare dei Fade Cue di scorrimento, `steps(for:)`, la stessa che pilota l'anteprima (`QLabTelePlan.row(at:)`);
/// - il controllo che gli intervalli di stile coprano esattamente la stringa di `set text`.
enum QLabScrollSteps {

    /// Uno spostamento del testo (ingresso, scorrimento di una regione cantata, riallineamento).
    struct Step: Equatable {
        var title: String
        var comment: String
        var begin: Double
        var duration: Double
        /// Posizione di scorrimento (in righe) a fine spostamento.
        var toRow: Double
    }

    private static func fixed(_ value: Double, _ decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", value)
    }

    /// Gli spostamenti nell'ordine in cui avvengono:
    /// 1. **ingresso** (se c'è tempo): dalla posizione iniziale alla prima riga cantata sulla riga di lettura;
    /// 2. **un Fade Cue per ogni regione cantata**, a velocità costante, dalla prima all'ultima riga del suo blocco;
    /// 3. **riallineamento** (breve) solo se la regione successiva riparte da una riga diversa.
    /// Nelle parti strumentali e nelle pause non c'è nessun Fade Cue: il testo resta fermo dove è arrivato.
    static func steps(for plan: QLabTelePlan) -> [Step] {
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

    /// Gli intervalli di stile coprono esattamente `total` unità UTF-16: il primo parte da 1, ognuno inizia dove finisce il
    /// precedente, nessuna lunghezza nulla o negativa e la somma è la lunghezza della stringa impostata con `set text`. Nessun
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
}
