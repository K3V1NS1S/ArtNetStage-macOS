import Foundation
import AppKit

// MARK: - Misura tipografica reale dell'intero testo (v4.31)

/// Altezza reale di ogni riga a schermo, misurata come la misurerebbe un Text Cue: si costruisce l'`NSAttributedString` di tutto
/// il brano (ogni riga con il suo font e il suo corpo: testo, accordi, spaziatori; stesso a capo `\n` dello script), lo si
/// impagina con `NSTextStorage` + `NSLayoutManager` + `NSTextContainer` alla larghezza del box (`fixed width`) e si legge, per
/// ogni riga, l'altezza dei suoi *line fragment* (`enumerateLineFragments`), che include ascendente, discendente e `leading` del
/// font. Se una riga andasse a capo da sola nel box, conta tutte le righe visive che occupa.
///
/// Le altezze misurate sono quelle del piano (`QLabRowInfo.height`), quindi le usano insieme l'anteprima e lo script.
enum QLabTextMeasure {

    private struct Key: Equatable {
        var rows: [String]
        var sizes: [Double]
        var chords: [Bool]
        var lyricsFamily: String
        var chordsFamily: String
        var width: Double
    }

    private static let lock = NSLock()
    private static var lastKey: Key?
    private static var lastResult: [Double]?

    /// Altezza in pixel di ogni riga (`rows.count` valori; 0 dove la misura non è riuscita). `nil` se non c'è nulla da misurare.
    static func rowHeights(rows: [String], infos: [QLabRowInfo], lyricsFamily: String, chordsFamily: String,
                           width: Double) -> [Double]? {
        guard !rows.isEmpty, infos.count == rows.count, width > 1 else { return nil }
        let key = Key(rows: rows, sizes: infos.map { $0.size }, chords: infos.map { $0.kind == .chords },
                      lyricsFamily: lyricsFamily, chordsFamily: chordsFamily, width: width)
        lock.lock()
        defer { lock.unlock() }
        if let last = lastKey, last == key, let result = lastResult { return result }

        let text = NSMutableAttributedString()
        var starts: [Int] = []
        starts.reserveCapacity(rows.count)
        var position = 0
        for (index, row) in rows.enumerated() {
            let info = infos[index]
            let family: String = info.kind == .chords ? chordsFamily : lyricsFamily
            let font = QLabTextWrapper.measuringFont(family: family, size: info.size)
            let piece = index < rows.count - 1 ? row + "\n" : row
            starts.append(position)
            text.append(NSAttributedString(string: piece, attributes: [.font: font]))
            position += (piece as NSString).length
        }

        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: CGFloat(width), height: 10_000_000))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var heights = [Double](repeating: 0, count: rows.count)
        let glyphCount = manager.numberOfGlyphs
        if glyphCount > 0 {
            var rowIndex = 0
            manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: glyphCount)) { rect, _, _, glyphRange, _ in
                let characters = manager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                while rowIndex + 1 < starts.count, starts[rowIndex + 1] <= characters.location { rowIndex += 1 }
                heights[rowIndex] += Double(rect.height)
            }
        }
        // Riga finale vuota: non ha glifi, la sua altezza è quella dell'ultimo «line fragment» extra.
        if rows.count > 1, rows[rows.count - 1].isEmpty {
            let extra = manager.extraLineFragmentRect
            if extra.height > 0 { heights[rows.count - 1] += Double(extra.height) }
        }
        lastKey = key
        lastResult = heights
        return heights
    }
}
