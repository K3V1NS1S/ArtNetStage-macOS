import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct FixtureBuilderView: View {
    @EnvironmentObject var patch: PatchManager
    @EnvironmentObject var vm: AppViewModel
    @State private var selectedProfileID: UUID?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(10)
                .boundedFocus()                          // 4.23: barra dei profili = sezione di focus a sé
            Divider()
            if let id = selectedProfileID, let binding = patch.profileBinding(id) {
                ProfileEditor(profile: binding)
            } else {
                Text("Seleziona o crea un profilo luce.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if selectedProfileID == nil { selectedProfileID = patch.library.first?.id }
        }
        // 4.18: l'anteprima di un canale vale solo per la luce e la scheda in cui è stata attivata.
        .onChange(of: selectedProfileID) { _ in vm.previewStore.current = nil }
        .onChange(of: vm.section) { section in
            if section != .fixtures { vm.previewStore.current = nil }
        }
        .onDisappear { vm.previewStore.current = nil }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Profilo", selection: $selectedProfileID) {
                    ForEach(patch.library) { p in
                        Text("\(p.modelName) — \(p.channelCount) ch").tag(p.id as UUID?)
                    }
                }
                Button { selectedProfileID = patch.newProfile() } label: { Image(systemName: "plus") }
                    .help("Nuovo profilo")
                Button {
                    if let id = selectedProfileID, let n = patch.duplicateProfile(id) { selectedProfileID = n }
                } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplica profilo")
                Button(role: .destructive) {
                    if let id = selectedProfileID {
                        patch.deleteProfile(id)
                        selectedProfileID = patch.library.first?.id
                    }
                } label: { Image(systemName: "trash") }
                    .help("Elimina profilo dalla libreria (le luci già in catena restano)")
            }
            HStack {
                Button("Importa JSON…") { importJSON() }
                Button("Esporta JSON…") { exportJSON() }
                Button("Ripristina preset") { patch.restorePresets() }
                Spacer()
            }
            .controlSize(.small)
            if let m = message {
                Text(m).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func exportJSON() {
        guard let id = selectedProfileID, let p = patch.library.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(p.modelName).json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try patch.exportProfile(p, to: url)
                message = nil
            } catch {
                message = "Esportazione non riuscita: \(error.localizedDescription)"
            }
        }
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                if let id = try patch.importProfiles(from: url) { selectedProfileID = id }
                message = nil
            } catch {
                message = "Importazione non riuscita: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Editor del profilo

struct ProfileEditor: View {
    @EnvironmentObject var patch: PatchManager
    @EnvironmentObject var vm: AppViewModel
    @Binding var profile: FixtureProfile
    @State private var mapperSelection: Int?
    @State private var dropTarget: UUID?
    @State private var dropAtEnd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                generalBox
                if profile.type == .ledBar || profile.pixelConfig != nil { pixelBox }
                if profile.type == .smokeMachine { smokeBox }
                if profile.hasChannel(.dimmer) { DimmerBox(profile: $profile) }
                if profile.type != .ledBar && profile.type != .smokeMachine { ColorModeBox(profile: $profile) }
                if profile.hasChannel(.strobe) { StrobeBox(profile: $profile) }
                if profile.hasChannel(.gobo) { GoboBox(profile: $profile).boundedFocus() }
                if profile.hasChannel(.prism) { PrismBox(profile: $profile) }
                channelsBox.boundedFocus()               // 4.23: elenco canali = sezione di focus a sé
            }
            .frame(maxWidth: .infinity, alignment: .leading)     // le card seguono sempre la larghezza della colonna
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: profile.channels.map { $0.id }) { ids in
            // 4.18: un canale eliminato non può restare in anteprima.
            if let preview = vm.previewStore.current, preview.profileID == profile.id, !ids.contains(preview.channelID) {
                vm.previewStore.current = nil
            }
        }
    }

    /// Valore da cui parte lo slider dell'anteprima di un canale: luce piena per dimmer e colori diretti, 0 per gli altri.
    private static func previewStart(for role: ChannelRole) -> Int {
        switch role {
        case .dimmer, .red, .green, .blue, .white, .pixelRed, .pixelGreen, .pixelBlue, .pixelWhite: return 255
        default: return 0
        }
    }

    // MARK: Generale

    private var generalBox: some View {
        GroupBox(label: Label("Generale", systemImage: "info.circle")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Modello").frame(width: 70, alignment: .leading)
                    FastBufferedTextField("Nome modello", text: $profile.modelName).textFieldStyle(.glass)
                }
                Picker("Tipologia", selection: $profile.type) {
                    ForEach(FixtureType.allCases) { Text($0.rawValue).tag($0) }
                }
                Stepper(value: Binding(
                    get: { profile.channels.count },
                    set: { n in applyChange { $0.setChannelCount(n); $0.syncPixelConfig() } }
                ), in: 1...512) {
                    Text("Numero totale di canali: \(profile.channels.count)").monospacedDigit()
                }
                if profile.type.isMover {
                    Stepper(value: $profile.panRange, in: 90...1080, step: 10) {
                        Text("Escursione Pan massima: \(Int(profile.panRange))°").monospacedDigit()
                    }
                }
                if profile.hasTilt {
                    Stepper(value: $profile.tiltRange, in: 45...540, step: 5) {
                        Text("Escursione Tilt massima: \(Int(profile.tiltRange))°").monospacedDigit()
                    }
                }
                if profile.type.isWash {
                    Picker("Forma del corpo", selection: $profile.bodyShape) {
                        ForEach(BodyShape.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Tondo = corpo cilindrico, Rettangolare = cassa. Le dimensioni 3D si regolano per ogni luce in «Catena».")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if profile.type == .ledBar {
                    Picker("Tipo di barra", selection: Binding(
                        get: { profile.barMotorized },
                        set: { profile.setBarMotorized($0) }
                    )) {
                        Text("Non motorizzata (fissa)").tag(false)
                        Text("Motorizzata (canale Tilt)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(profile.barMotorized
                         ? "Il canale Tilt (primo canale) inclina l'intera barra attorno al proprio asse longitudinale."
                         : "La barra resta ferma: nessun canale di movimento.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if profile.type.emitsLight {
                    HStack {
                        Text("Apertura fascio: \(Int(profile.beamAngle))°").monospacedDigit()
                            .frame(width: 150, alignment: .leading)
                        Slider(value: $profile.beamAngle, in: 1...70)
                    }
                }
            }
            .padding(6)
        }
    }

    // MARK: Pixel

    private var pixelBinding: Binding<PixelConfig> {
        Binding(
            get: { profile.pixelConfig ?? PixelConfig() },
            set: { profile.pixelConfig = $0 }
        )
    }

    /// Quantità di LED proposte nel menu rapido.
    private static let ledCounts = [4, 8, 10, 12, 16, 20, 24, 32]

    private var pixelBox: some View {
        GroupBox(label: Label("Multi-Pixel RGB / RGBW", systemImage: "rectangle.split.3x1")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Abilita pixel indipendenti", isOn: Binding(
                    get: { profile.pixelConfig != nil },
                    set: { on in
                        profile.pixelConfig = on ? PixelConfig() : nil
                        if on { profile.regeneratePixelChannels() }
                    }
                ))
                if let pc = profile.pixelConfig {
                    let white = pc.components.contains(.w)

                    HStack {
                        Picker("Numero di LED", selection: Binding(
                            get: { pc.count },
                            set: { profile.setPixelCount($0) }
                        )) {
                            ForEach(Array(Set(Self.ledCounts + [pc.count])).sorted(), id: \.self) { n in
                                Text("\(n) LED").tag(n)
                            }
                        }
                        .frame(maxWidth: 220)
                        Stepper("", value: Binding(
                            get: { pc.count },
                            set: { profile.setPixelCount($0) }
                        ), in: 1...170)
                        .labelsHidden()
                        Text("\(pc.count)").monospacedDigit().foregroundStyle(.secondary)
                    }

                    Picker("Modalità colore LED", selection: Binding(
                        get: { white },
                        set: { profile.setPixelWhite($0) }
                    )) {
                        Text("RGB (3 canali per LED)").tag(false)
                        Text("RGBW (4 canali per LED)").tag(true)
                    }
                    .pickerStyle(.segmented)

                    let orders = PixelConfig.orderPresets.filter { $0.contains(.w) == white }
                    Picker("Ordine canali per pixel", selection: Binding(
                        get: { orders.firstIndex(of: pc.components) ?? 0 },
                        set: { var c = pixelBinding.wrappedValue; c.components = orders[$0]; pixelBinding.wrappedValue = c; profile.regeneratePixelChannels() }
                    )) {
                        ForEach(orders.indices, id: \.self) { i in
                            Text(PixelConfig.orderLabel(orders[i])).tag(i)
                        }
                    }
                    Stepper(value: Binding(
                        get: { pixelBinding.wrappedValue.firstChannel + 1 },
                        set: { var c = pixelBinding.wrappedValue; c.firstChannel = max(0, $0 - 1); pixelBinding.wrappedValue = c; profile.regeneratePixelChannels() }
                    ), in: 1...512) {
                        Text("Primo canale pixel: CH \(pc.firstChannel + 1)").monospacedDigit()
                    }
                    Button("Genera / aggiorna canali pixel") { profile.regeneratePixelChannels() }
                    Text("Imposta il ruolo «Multi-Pixel» e i nomi sui canali occupati dai pixel, ampliando il numero di canali se serve.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider()
                    Text("Mappa dei LED sulla barra")
                        .font(.caption.bold())
                    PixelMapperView(profile: profile, selected: $mapperSelection)
                }
            }
            .padding(6)
        }
    }

    // MARK: Macchina del fumo

    private var smokeBox: some View {
        GroupBox(label: Label("Macchina del Fumo", systemImage: "cloud.fill")) {
            VStack(alignment: .leading, spacing: 8) {
                if let i = profile.channels.firstIndex(where: { $0.role == .smoke }) {
                    Text("Canale di attivazione / intensità: CH \(i + 1) (0 = spenta, 255 = emissione massima).")
                        .font(.callout)
                } else {
                    Text("Nessun canale ha il ruolo «Fumo»: la macchina non emette.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Assegna Fumo al primo canale") {
                        if profile.channels.isEmpty { profile.setChannelCount(1) }
                        profile.channels[0].role = .smoke
                        profile.channels[0].name = "Fumo"
                    }
                    .controlSize(.small)
                }
                Text("Nel 3D il fumo è un sistema di particelle molto leggero (sprite sfumati), senza calcoli volumetrici.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    // MARK: Canali

    /// Modifica discreta dei canali = un passo di annulla/ripristina: chiude il passo precedente, applica la modifica
    /// e chiude subito il nuovo passo (dopo che il profilo è stato propagato a Catena e visualizzatore).
    private func applyChange(_ change: (inout FixtureProfile) -> Void) {
        vm.history.commitNow()
        var copy = profile
        change(&copy)
        profile = copy
        DispatchQueue.main.async { vm.history.commitNow() }
    }

    /// Bozza del prefisso (4.12): entra nel profilo solo con «Applica prefisso a tutti i canali» o con Invio.
    @State private var prefixDraft = ""

    /// «Prefisso Parametro QLab» + «Applica prefisso a tutti i canali» (in cima alla tabella dei canali).
    private var qlabPrefixRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text("Prefisso Parametro QLab")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FastBufferedTextField("es. Beam12CH. oppure WashLED_", text: $prefixDraft, debounce: nil)
                    .textFieldStyle(.glass)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: 240)
                    .onSubmit { applyPrefixDraft() }
                Button("Applica prefisso a tutti i canali") { applyPrefixDraft() }
                .controlSize(.small)
                .help("Mette il prefisso, senza spazi, davanti al parametro QLab di ogni canale. I canali aggiunti dopo lo ricevono da soli.")
                Spacer(minLength: 0)
            }
            Text("Esempio: prefisso «Beam12CH.» + parametro «1pan» = «Beam12CH.1pan». Un canale senza parametro riceve prefisso + numero + funzione.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
        .onAppear { prefixDraft = profile.qlabPrefix ?? "" }
        .onChange(of: profile.id) { _ in prefixDraft = profile.qlabPrefix ?? "" }
    }

    private func applyPrefixDraft() {
        let draft = prefixDraft
        applyChange { $0.applyQLabPrefix(draft) }
        prefixDraft = profile.qlabPrefix ?? ""
    }

    /// Luci in Catena che usano questo profilo (per indirizzi assoluti e conflitti).
    private var patchedInstances: [PatchedFixture] { patch.patched.filter { $0.profile.id == profile.id } }

    /// Messaggi di conflitto: sovrapposizioni con altre luci o canali oltre il 512.
    private var conflictMessages: [String] {
        var out: [String] = []
        for f in patchedInstances where patch.conflicts.contains(f.id) {
            if f.endAddress > 512 {
                out.append("\(f.label): occupa fino al canale \(f.endAddress), oltre il limite di 512 dell'universo.")
            }
            for o in patch.patched where o.id != f.id && o.universe == f.universe
                && f.startAddress <= o.endAddress && o.startAddress <= f.endAddress {
                out.append("\(f.label) (\(f.startAddress)–\(f.endAddress)) invade \(o.label) (\(o.startAddress)–\(o.endAddress)) nell'universo \(f.universe).")
            }
        }
        return Array(Set(out)).sorted()
    }

    private func pixelNumber(at index: Int) -> Int? {
        let role = profile.channels[index].role
        guard role.isPixelRole, role != .pixel else { return nil }
        return profile.channels[..<index].filter { $0.role == role }.count + 1
    }

    private var channelsBox: some View {
        GroupBox(label: HStack {
            Label("Mappatura canali", systemImage: "slider.vertical.3")
            Spacer()
            Text("\(profile.channels.count) canali")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            addMenu
        }) {
            // 4.23: `LazyVStack` — le righe canale (ognuna con campo nome, menu funzione, anteprima e pulsanti) fuori dalla
            // zona visibile non vengono create: meno NSView vive nella finestra. Lo stato locale delle righe (`hovering`)
            // è irrilevante; le bozze dei campi si confermano alla scomparsa (`TextBufferHub`).
            LazyVStack(alignment: .leading, spacing: 4) {
                if let first = patchedInstances.first {
                    Text("Indirizzo assoluto calcolato su \(first.label): DMX \(first.startAddress) + offset − 1. Trascina la maniglia per riordinare i canali.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Trascina la maniglia per riordinare i canali. Gli indirizzi assoluti compaiono quando la luce è in «Catena».")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                qlabPrefixRow

                let messages = conflictMessages
                if !messages.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(messages, id: \.self) { m in
                            Label(m, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                let count = profile.channels.count
                ForEach($profile.channels) { $ch in
                    let index = profile.channels.firstIndex(where: { $0.id == ch.id }) ?? 0
                    ChannelRowView(
                        index: index,
                        channel: $ch,
                        absoluteAddress: patchedInstances.first.map { $0.startAddress + index },
                        pixelNumber: index < profile.channels.count ? pixelNumber(at: index) : nil,
                        canMoveUp: index > 0,
                        canMoveDown: index < count - 1,
                        canDelete: count > 1,
                        isDropTarget: dropTarget == ch.id,
                        previewProfileID: profile.id,
                        previewStart: Self.previewStart(for: ch.role),
                        onRole: { role in applyChange { $0.setRole(id: ch.id, to: role) } },
                        onMove: { step in applyChange { $0.nudgeChannel(id: ch.id, by: step) } },
                        onDelete: { applyChange { $0.removeChannel(id: ch.id) } }
                    )
                    .equatable()          // 4.22: una riga invariata non rivaluta il suo body (menu funzione, anteprima, campi)
                    .dropDestination(for: String.self) { items, _ in
                        dropTarget = nil
                        guard let raw = items.first, let moving = UUID(uuidString: raw) else { return false }
                        applyChange { $0.moveChannel(id: moving, before: ch.id) }
                        return true
                    } isTargeted: { inside in
                        if inside { dropTarget = ch.id } else if dropTarget == ch.id { dropTarget = nil }
                    }
                }

                // Zona di rilascio in fondo: sposta il canale come ultimo.
                RoundedRectangle(cornerRadius: 3)
                    .fill(dropAtEnd ? Color.accentColor : Color.clear)
                    .frame(height: 4)
                    .padding(.horizontal, 4)
                    .dropDestination(for: String.self) { items, _ in
                        dropAtEnd = false
                        guard let raw = items.first, let moving = UUID(uuidString: raw) else { return false }
                        applyChange { $0.moveChannel(id: moving, before: nil) }
                        return true
                    } isTargeted: { dropAtEnd = $0 }

                HStack {
                    Button {
                        applyChange { $0.addChannels(1, role: .custom) }
                    } label: {
                        Label("Aggiungi Canale", systemImage: "plus.circle.fill")
                    }
                    .disabled(profile.channels.count >= 512)
                    addMenu
                    Spacer()
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
            .padding(6)
        }
    }

    /// Opzioni rapide: duplica l'ultimo canale, aggiungi più canali o LED completi (barre multi-pixel).
    private var addMenu: some View {
        Menu {
            Button("+ Aggiungi Canale") { applyChange { $0.addChannels(1, role: .custom) } }
            Button("Duplica ultimo canale") { applyChange { $0.duplicateLastChannel() } }
            Divider()
            Button("Aggiungi 2 canali") { applyChange { $0.addChannels(2) } }
            Button("Aggiungi 4 canali") { applyChange { $0.addChannels(4) } }
            Button("Aggiungi 8 canali") { applyChange { $0.addChannels(8) } }
            Divider()
            Button("Aggiungi LED RGB (3 canali pixel)") { applyChange { $0.addPixelLED(white: false) } }
            Button("Aggiungi LED RGBW (4 canali pixel)") { applyChange { $0.addPixelLED(white: true) } }
        } label: {
            Label("Altro", systemImage: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

/// Riga canale: maniglia di trascinamento, badge CH, indirizzo assoluto, nome, funzione, frecce su/giù, elimina.
///
/// 4.22: `Equatable` (con `.equatable()` nell'elenco). Il confronto riguarda solo i dati che la riga disegna (posizione,
/// canale, indirizzo, frecce, bersaglio di rilascio, anteprima); i blocchi `onRole` / `onMove` / `onDelete` non entrano, perché
/// agiscono sul profilo attuale tramite l'identificativo del canale. Modificare un intervallo DMX o un'opzione di un'altra
/// sezione non ricostruisce più il menu a tendina «funzione» di ogni canale.
struct ChannelRowView: View, Equatable {
    static func == (lhs: ChannelRowView, rhs: ChannelRowView) -> Bool {
        lhs.index == rhs.index
            && lhs.channel == rhs.channel
            && lhs.absoluteAddress == rhs.absoluteAddress
            && lhs.pixelNumber == rhs.pixelNumber
            && lhs.canMoveUp == rhs.canMoveUp
            && lhs.canMoveDown == rhs.canMoveDown
            && lhs.canDelete == rhs.canDelete
            && lhs.isDropTarget == rhs.isDropTarget
            && lhs.previewProfileID == rhs.previewProfileID
            && lhs.previewStart == rhs.previewStart
    }

    @Environment(\.sectionTheme) private var theme
    let index: Int
    @Binding var channel: ChannelDefinition
    var absoluteAddress: Int? = nil
    var pixelNumber: Int? = nil
    var canMoveUp = true
    var canMoveDown = true
    var canDelete = true
    var isDropTarget = false
    /// Profilo a cui appartiene il canale: abilita la riga «Anteprima» (4.18). Nil = nessuna anteprima.
    var previewProfileID: UUID? = nil
    /// Valore con cui parte lo slider dell'anteprima.
    var previewStart = 0
    var onRole: (ChannelRole) -> Void = { _ in }
    var onMove: (Int) -> Void = { _ in }
    var onDelete: () -> Void = {}

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 24)
                    .contentShape(Rectangle())
                    .draggable(channel.id.uuidString) {
                        Text("CH \(index + 1) · \(channel.name)")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.accent.opacity(0.35), in: Capsule())
                    }
                    .help("Trascina per riordinare il canale")

                Text("CH \(index + 1)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.accent.opacity(0.22), in: Capsule())
                    .frame(width: 58)

                if let a = absoluteAddress {
                    Text("DMX \(a)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(a > 512 ? Color.red : Color.secondary)
                        .frame(width: 58, alignment: .leading)
                }

                FastBufferedTextField("Nome canale", text: $channel.name)
                    .textFieldStyle(.glass)

                Picker("", selection: Binding(get: { channel.role }, set: { onRole($0) })) {
                    if channel.role == .pixel { Text(ChannelRole.pixel.label).tag(ChannelRole.pixel) }
                    ForEach(ChannelRole.selectable) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 190)

                VStack(spacing: 0) {
                    Button { onMove(-1) } label: { Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)) }
                        .disabled(!canMoveUp)
                        .help("Sposta su di una posizione")
                    Button { onMove(1) } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                        .disabled(!canMoveDown)
                        .help("Sposta giù di una posizione")
                }
                .buttonStyle(.borderless)
                .frame(width: 16)

                Button(action: onDelete) {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(canDelete ? Color.red.opacity(hovering ? 0.95 : 0.55) : Color.secondary.opacity(0.3))
                }
                .buttonStyle(.borderless)
                .disabled(!canDelete)
                .help(canDelete ? "Elimina il canale (i successivi scalano di una posizione)" : "Una fixture deve avere almeno 1 canale")
            }
            // Parametro QLab (v4.0): nome del parametro nella luce QLab, usato dalla scheda QLab.
            HStack(spacing: 6) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accent)
                    .frame(width: 18)
                Text("Parametro QLab")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                // 4.12: bozza locale, scrittura nel modello solo con Invio o perdita del focus (`debounce: nil`).
                // Prima ogni pausa di 0.35 s durante la digitazione ricalcolava catena, mappa DMX e storia di Annulla.
                FastBufferedTextField(qlabPlaceholder, text: Binding(
                    get: { channel.qlabParam ?? "" },
                    set: { channel.qlabParam = $0.isEmpty ? nil : $0 }
                ), debounce: nil)
                .textFieldStyle(.glass)
                .font(.system(.caption, design: .monospaced))
                .help("Nome del parametro in QLab per questo canale (opzionale), es. \(qlabPlaceholder)")
            }
            .padding(.leading, 2)
            if let profileID = previewProfileID, hasPreview {
                ChannelPreviewControl(profileID: profileID, channelID: channel.id, role: channel.role, startValue: previewStart)
            }
            if let hint = sectionHint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            }
            Divider()
        }
        .padding(.vertical, 1)
        .background(isDropTarget ? theme.accent.opacity(0.10) : Color.clear)
        .overlay(alignment: .top) {
            if isDropTarget {
                Capsule().fill(theme.accent).frame(height: 3).offset(y: -2)
            }
        }
        .onHover { hovering = $0 }
    }

    /// Macro, reset e canali generici non hanno effetto nella vista 3D: niente anteprima.
    private var hasPreview: Bool {
        switch channel.role {
        case .macro, .reset, .custom, .pixel: return false
        default: return true
        }
    }

    /// Suggerimento di nome parametro QLab in base alla funzione del canale.
    private var qlabPlaceholder: String {
        switch channel.role {
        case .dimmer: return "Beam.dimmer"
        case .pan: return "Beam.pan"
        case .tilt: return "Beam.tilt"
        case .colorWheel: return "Beam.color"
        case .red: return "Beam.red"
        case .green: return "Beam.green"
        case .blue: return "Beam.blue"
        case .white: return "Beam.white"
        case .strobe: return "Beam.strobe"
        case .gobo: return "Beam.gobo"
        case .prism: return "Beam.prism"
        case .prismRotation: return "Beam.prismrot"
        case .pixelRed: return "Bar.red\(pixelNumber ?? 1)"
        case .pixelGreen: return "Bar.green\(pixelNumber ?? 1)"
        case .pixelBlue: return "Bar.blue\(pixelNumber ?? 1)"
        case .pixelWhite: return "Bar.white\(pixelNumber ?? 1)"
        default: return "Beam.param"
        }
    }

    /// Le funzioni ottiche si configurano nelle sezioni dedicate sopra la mappatura.
    private var sectionHint: String? {
        switch channel.role {
        case .colorWheel: return "Slot e colori: sezione «Colore del fascio» (modalità Ruota Colori)."
        case .dimmer: return "Intervalli DMX Spenta / Aumenta 0 % → 100 %: sezione «Intensità (Dimmer)»."
        case .strobe: return "Intervalli DMX (spento / attivo) e frequenza massima: sezione «Strobo»."
        case .gobo: return "Intervalli DMX, maschere, oscillazione e alternanza automatica: sezione «Gobo»."
        case .prism: return "Livelli concentrici e copie del gobo, 3 intervalli DMX (Spento / Fisso / Rotazione) e velocità: sezione «Prisma radiale»."
        case .prismRotation: return "Velocità di rotazione del prisma: 0 = ferma, 1–255 = dalla velocità minima alla massima («Prisma radiale»)."
        case .macro, .reset: return "Canale di controllo: viene riservato nel footprint ma non ha effetto nel visualizzatore 3D."
        case .pixelRed, .pixelGreen, .pixelBlue, .pixelWhite:
            if let n = pixelNumber { return "LED \(n) della barra: l'ordine dei canali nell'elenco decide l'ordine dei pixel." }
            return nil
        case .smoke: return "Attivazione / intensità del fumo: 0 = spenta, 255 = massima."
        default: return nil
        }
    }
}

struct ColorWheelEditor: View {
    @Binding var slots: [ColorWheelSlot]

    /// Colori proposti, in quest'ordine, quando si aggiunge un colore a uno slot (il primo non ancora usato dallo slot).
    fileprivate static let extraColors: [ColorHex] = [
        "#FF0000", "#00B7FF", "#FF8FC7", "#FFE600", "#00D84A", "#8A2BE2", "#FF7A00", "#FFFFFF"
    ]

    /// Ordine fisico degli slot lungo la ruota = valore DMX crescente.
    private var ordered: [ColorWheelSlot] { slots.sorted { $0.from < $1.from } }

    private var hasOverlap: Bool {
        let s = ordered
        guard s.count > 1 else { return false }
        for i in 1..<s.count where s[i].from <= s[i - 1].to { return true }
        return false
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {      // 4.23: righe slot create solo quando servono
            Text("Intervalli DMX (0–255) → colore. L'ordine sulla ruota segue i valori DMX crescenti: passando a uno slot non adiacente la luce attraversa e mostra brevemente i colori intermedi, come una ruota fisica. Con i pulsanti + e − ogni slot può avere più colori: 1 = colore pieno, 2 = mezzo colore (fascio diviso a metà), 3 o più = fascio diviso in spicchi.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !slots.isEmpty {
                HStack(spacing: 4) {
                    ForEach(ordered) { s in
                        VStack(spacing: 1) {
                            ColorSlotSwatch(colors: s.colors, diameter: 20)
                            Text("\(s.from)")
                                .font(.system(size: 8))
                                .foregroundStyle(.secondary)
                        }
                        .help("\(s.name) · \(s.kindText)")
                    }
                }
                .help("Ordine degli slot lungo la ruota")
            }
            ForEach($slots) { $slot in
                ColorWheelSlotRowView(slot: $slot, onDelete: { id in slots.removeAll { $0.id == id } })
                    .equatable()          // 4.22: solo lo slot modificato rivaluta il suo body (colori, intervallo, nome)
            }
            HStack {
                Button("Aggiungi range") {
                    let start = (slots.map { $0.to }.max() ?? -1) + 1
                    slots.append(ColorWheelSlot(from: min(start, 255), to: min(start + 9, 255), name: "Colore", colorHex: "#FFFFFF"))
                }
                Button("Ruota standard") { slots = FixturePresets.standardWheel() }
                Button("Svuota") { slots = [] }
            }
            .controlSize(.small)
            if hasOverlap {
                Text("Alcuni intervalli si sovrappongono: vale il primo che contiene il valore DMX.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - Riga di uno slot della ruota colori (4.17, vista Equatable dal 4.22)

/// Anteprima circolare dello slot a sinistra; a destra intervallo, nome, elenco colori con + / −.
///
/// 4.22: struct a sé, `Equatable` (si confronta solo lo slot). Il blocco `onDelete` non entra nel confronto: elimina per
/// identificativo dal profilo attuale.
struct ColorWheelSlotRowView: View, Equatable {
    @Binding var slot: ColorWheelSlot
    let onDelete: (UUID) -> Void

    static func == (lhs: ColorWheelSlotRowView, rhs: ColorWheelSlotRowView) -> Bool {
        lhs.slot == rhs.slot
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ColorSlotSwatch(colors: slot.colors, diameter: 34)
                .padding(.top, 2)
                .help("\(slot.kindText): \(slot.colors.joined(separator: " · "))")
            VStack(alignment: .leading, spacing: 4) {
                rangeLine
                colorsLine
            }
        }
        .padding(.vertical, 2)
        .textFieldStyle(.glass)
    }

    private var rangeLine: some View {
        HStack(spacing: 6) {
            IntTextField(value: Binding<Int>(
                get: { slot.from },
                set: {
                    slot.from = min(max($0, 0), 255)
                    if slot.to < slot.from { slot.to = slot.from }
                }
            ))
                .frame(width: 44)
            Text("–")
            IntTextField(value: Binding<Int>(
                get: { slot.to },
                set: { slot.to = min(max($0, slot.from), 255) }
            ))
                .frame(width: 44)
            FastBufferedTextField("Nome", text: $slot.name)
            Button(role: .destructive) {
                onDelete(slot.id)
            } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .help("Elimina lo slot")
        }
    }

    private var colorsLine: some View {
        let count = slot.colors.count
        return HStack(spacing: 6) {
            Text(slot.kindText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            ForEach(0..<count, id: \.self) { i in
                ColorPicker("", selection: colorBinding(i))
                    .labelsHidden()
                    .help("Colore \(i + 1) di \(count)")
            }
            Button {
                removeColor()
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless)
            .disabled(count <= 1)
            .help("Toglie l'ultimo colore (ne resta sempre almeno uno)")
            Button {
                addColor()
            } label: { Image(systemName: "plus.circle") }
            .buttonStyle(.borderless)
            .disabled(count >= ColorWheelSlot.maxColors)
            .help("Aggiunge un colore: con 2 colori lo slot è a mezzo colore, con 3 o più il fascio è diviso in spicchi")
            Spacer(minLength: 0)
        }
    }

    /// Colore `i` dello slot, con controllo degli indici (togliendo un colore una riga può sparire a metà aggiornamento).
    private func colorBinding(_ i: Int) -> Binding<Color> {
        Binding<Color>(
            get: {
                let list = slot.colors
                return Color(hex: i < list.count ? list[i] : "#FFFFFF")
            },
            set: { newValue in
                guard i < slot.colors.count else { return }
                slot.colors[i] = newValue.hexString
            }
        )
    }

    private func addColor() {
        let used = Set(slot.colors.map { $0.uppercased() })
        guard slot.colors.count < ColorWheelSlot.maxColors else { return }
        let next = ColorWheelEditor.extraColors.first { !used.contains($0.uppercased()) } ?? "#FFFFFF"
        slot.colors.append(next)
    }

    private func removeColor() {
        guard slot.colors.count > 1 else { return }
        slot.colors.removeLast()
    }
}
