import SwiftUI

// MARK: - Anteprima live di un canale (4.18)

/// Riga «Anteprima» sotto ogni canale della scheda Luci: un pulsante (occhio) e uno slider rapido 0–255. Attivandola, le luci che
/// usano il profilo si comportano nella vista 3D come se quel canale ricevesse il valore dello slider, con tutti gli altri a
/// riposo (fascio bianco, aperto e centrato): niente pacchetti Art-Net e niente pulsante globale «Test». Una sola anteprima per
/// volta; disattivandola (o cambiando luce o scheda) le luci tornano subito al DMX reale.
struct ChannelPreviewControl: View {
    /// 4.19: l'anteprima vive nel suo sub-store (non in `AppViewModel`): muovere lo slider ridisegna solo questi controlli.
    @EnvironmentObject var store: ChannelPreviewStore
    @Environment(\.sectionTheme) private var theme

    let profileID: UUID
    let channelID: UUID
    let role: ChannelRole
    /// Valore con cui parte lo slider (255 per dimmer e colori diretti, 0 per gli altri canali).
    let startValue: Int

    @State private var value: Double = 0
    @State private var seeded = false

    private var isActive: Bool {
        guard let p = store.current else { return false }
        return p.profileID == profileID && p.channelID == channelID
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: isActive ? "eye.fill" : "eye")
                    Text("Anteprima")
                }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isActive ? theme.accent.opacity(0.85) : Color.white.opacity(0.08), in: Capsule())
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .overlay(Capsule().strokeBorder(Color.white.opacity(isActive ? 0.0 : 0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(isActive
                  ? "Ferma l'anteprima: le luci tornano al DMX reale"
                  : "Mostra nella vista 3D l'effetto di questo canale al valore dello slider (le luci che usano questo profilo)")

            Slider(value: $value, in: 0...255, step: 1)
                .controlSize(.small)
                .help("Valore DMX di prova (0–255) per questo canale")
            Text("\(Int(value))")
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 28, alignment: .trailing)
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
        }
        .padding(.leading, 2)
        .onAppear {
            if !seeded {
                seeded = true
                value = Double(startValue)
            }
        }
        .onChange(of: value) { newValue in
            if isActive { store.current = ChannelPreview(profileID: profileID, channelID: channelID, value: Int(newValue)) }
        }
    }

    private func toggle() {
        if isActive {
            store.current = nil
        } else {
            store.current = ChannelPreview(profileID: profileID, channelID: channelID, value: Int(value))
        }
    }
}
