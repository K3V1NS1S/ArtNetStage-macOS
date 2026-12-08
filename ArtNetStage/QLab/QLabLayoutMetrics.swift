import Foundation

// MARK: - Modello geometrico condiviso (v4.29)

/// **Unico modello geometrico** del Teleprompter: lo usano sia l'anteprima SwiftUI (`QLabTelePreview`) sia il generatore dello
/// script AppleScript (`QLabTextCues`). Ogni numero che finisce a schermo (altezza di riga, posizione di una riga, centro di
/// una pagina, larghezza e margini del box, riga di lettura, posizione iniziale) nasce qui, a partire da `QLabTelePlan`, che a
/// sua volta usa le altezze di riga reali di AppKit (`QLabFonts.lineHeight`).
///
/// **Sistema di coordinate.** Come QLab 5: origine `{0, 0}` = centro dello stage, X positivo a destra, **Y positivo verso l'alto**,
/// pixel dello stage (1920 × 1080 ecc.). «Unità» = altezza di una riga di testo (`unitPx`). La posizione di scorrimento `r` è
/// quella di `QLabTelePlan.row(at:)`: il punto del blocco a `r + 0,5` unità dall'alto sta sulla riga di lettura (`readY`).
struct TeleprompterLayoutMetrics: Equatable {
    var stageWidth: Double = 1920
    var stageHeight: Double = 1080
    /// `fixed width` del Text Cue del testo: con gli accordi riga più larga + margine, altrimenti la larghezza utile.
    var textBoxWidth: Double = 1843
    /// `fixed width` delle annotazioni: la larghezza utile (a-capo).
    var annotationBoxWidth: Double = 1843
    /// Pixel di una unità (una riga di testo).
    var unitPx: Double = 72
    /// Altezza della riga di lettura sopra il centro dello stage.
    var readY: Double = 130
    /// Posizione di scorrimento a t = 0 (il testo parte sotto la riga di lettura se c'è l'ingresso).
    var startRow: Double = 0

    /// Per ogni riga: inizio dall'alto del blocco, altezza e centro, in pixel (4.29).
    var rowTopPx: [Double] = []
    var rowHeightPx: [Double] = []
    var rowCentrePx: [Double] = []
    var totalHeightPx: Double = 0
    var pages: [QLabTextPaging.Page] = []

    init() {}

    init(plan: QLabTelePlan) {
        stageWidth = plan.geometry.width
        stageHeight = plan.geometry.height
        annotationBoxWidth = plan.geometry.qlabFixedWidth
        textBoxWidth = plan.chordMode ? plan.chordBoxWidth : plan.geometry.qlabFixedWidth
        unitPx = max(plan.unitPx, 1)
        readY = plan.geometry.readY
        startRow = plan.startRow
        let count = plan.rows.count
        if count > 0, plan.rowTops.count == count + 1, plan.rowInfos.count == count {
            for i in 0..<count {
                let top = plan.rowTops[i] * unitPx
                let height = plan.rowInfos[i].height * unitPx
                rowTopPx.append(top)
                rowHeightPx.append(height)
                rowCentrePx.append(top + height / 2)
            }
            totalHeightPx = plan.rowTops[count] * unitPx
        }
        pages = QLabTextPaging.splitPages(plan, unitPx: unitPx, stageHeight: stageHeight)
    }

    /// Y (verso l'alto, dal centro dello stage) del punto del blocco a `unit` unità dall'alto, con scorrimento `scroll`.
    func yUp(unit: Double, scroll: Double) -> Double {
        readY + (scroll + 0.5 - unit) * unitPx
    }

    /// `translation y` di una pagina (il suo centro) con scorrimento `scroll`.
    func pageTranslationY(_ page: QLabTextPaging.Page, scroll: Double) -> Double {
        yUp(unit: page.centre, scroll: scroll)
    }

    /// Altezza in pixel di una pagina e distanza del suo centro dall'inizio del testo.
    func pageHeightPx(_ page: QLabTextPaging.Page) -> Double { page.height * unitPx }
    func pageCentreOffsetPx(_ page: QLabTextPaging.Page) -> Double { page.centre * unitPx }

    /// Ascissa (px dal bordo sinistro dello stage) e ancora di una riga con l'allineamento dato, dentro un box centrato di
    /// larghezza `boxWidth`. Stessa regola per l'anteprima e per QLab (`text alignment` + `fixed width`).
    func xAnchor(alignment: RichAlignment, boxWidth: Double) -> (x: Double, anchor: Int) {
        let left = (stageWidth - boxWidth) / 2
        switch alignment {
        case .left: return (left, -1)
        case .right: return (left + boxWidth, 1)
        case .center: return (stageWidth / 2, 0)
        }
    }
}
