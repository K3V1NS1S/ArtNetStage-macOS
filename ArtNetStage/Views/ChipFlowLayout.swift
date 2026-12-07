import SwiftUI

// MARK: - Chip selezionabili a capo automatico (4.21)

/// Dispone le viste in righe da sinistra a destra e va a capo quando non c'è più spazio: serve per le liste di chip con spunta
/// (colori coinvolti nel Color Scroll, gobo coinvolti nell'oscillazione), che non devono uscire dal pannello.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? CGFloat.infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            usedWidth = max(usedWidth, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Chip con casella di spunta: selezionato = evidenziato, con segno di spunta; accetta una vista iniziale (anteprima del colore,
/// miniatura del gobo…).
struct SelectableChip<Leading: View>: View {
    let title: String
    let isOn: Bool
    let help: String
    let action: () -> Void
    private let leading: Leading

    init(title: String, isOn: Bool, help: String = "", action: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
        self.title = title
        self.isOn = isOn
        self.help = help
        self.action = action
        self.leading = leading()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11))
                leading
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isOn ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.16), lineWidth: 1))
            .foregroundStyle(isOn ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "selezionato" : "non selezionato")
    }
}

extension SelectableChip where Leading == EmptyView {
    init(title: String, isOn: Bool, help: String = "", action: @escaping () -> Void) {
        self.init(title: title, isOn: isOn, help: help, action: action) { EmptyView() }
    }
}
