import SwiftUI

/// Finestra principale (Stage 3D e controllo DMX). Dalla 4.6 contiene solo le 5 schede core, sempre affiancate alla viewport 3D;
/// QLab ha una finestra indipendente (`QLabWindowView`), che si apre dal pulsante «QLab» in alto.
///
/// Finestra unificata (v2.1): un unico sfondo continuo a tutta finestra, tinto dalla sezione attiva (o nero con
/// «Blackout UI»). Il pannello dei controlli poggia direttamente sullo sfondo, senza riquadro; la scena 3D
/// (sfondo trasparente) occupa l'area a destra della sottile barra verticale trascinabile, e il palco risulta
/// quindi sempre centrato nello spazio visibile.
struct ContentView: View {
    @EnvironmentObject var vm: AppViewModel
    @EnvironmentObject var scene: SceneModel
    @Environment(\.openWindow) private var openWindow
    /// «Luminosità» (4.7): chiusa all'avvio, si apre al passaggio del mouse e si richiude all'uscita del puntatore.
    /// Finestrella «Luminosità» aperta (al passaggio del mouse). Si anima solo il pannello SwiftUI, mai la SCNView.
    @State private var isBrightnessExpanded = false

    @AppStorage("panelWidth") private var storedPanelWidth: Double = 480
    @AppStorage("blackoutUI") private var blackout = false
    @State private var panelWidth: CGFloat = 480

    // Vista in prima persona dal manichino
    @State private var povActive = false
    @State private var povID: UUID?
    @State private var fov: Double = 75

    private static let minPanelWidth: CGFloat = 420      // mai sotto: i testi delle card non vengono troncati
    private static let handleWidth: CGFloat = 12          // larghezza di `PanelResizeHandle`
    private static let minViewportWidth: CGFloat = 700

    /// 4.19: nessuna cache pigra. Tutte e 5 le schede sono costruite e montate fin dall'apertura della finestra e restano in
    /// memoria: cambiare scheda cambia solo opacità, hit-test e ordine (nessuna vista viene creata o distrutta).
    private var theme: SectionTheme { vm.section.theme }
    /// Figure con vista POV: manichini e Kevin.
    private var mannequins: [StageObject] { scene.objects.filter { $0.kind.isFigure } }

    var body: some View {
        GeometryReader { geo in
            let maxWidth = max(Self.minPanelWidth, geo.size.width - Self.minViewportWidth)
            // 4.6: colonna delle 5 schede + viewport 3D, sempre affiancate. La SCNView non viene mai nascosta né
            // ridimensionata dal cambio scheda: cambia solo se l'utente trascina la maniglia o ridimensiona la finestra.
            let panelColumn = min(max(panelWidth, Self.minPanelWidth), maxWidth)
            let viewportWidth = max(geo.size.width - panelColumn - Self.handleWidth, 1)
            ZStack(alignment: .topLeading) {
                WindowBackdrop(section: vm.section, blackout: blackout)

                viewport(width: viewportWidth)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                HStack(spacing: 0) {
                    sidebar(width: panelColumn)
                        .frame(width: panelColumn)
                    PanelResizeHandle(width: $panelWidth, range: Self.minPanelWidth...maxWidth)
                }
            }
        }
        .ignoresSafeArea()
        // 4.7: schermata di avvio sopra la finestra di lavoro (a tutta finestra, con dissolvenza leggera).
        .overlay {
            if vm.showLauncher {
                LauncherView(recents: vm.recents)
                    .environmentObject(vm)              // 4.8: iniezione esplicita, anche se già ereditata dalla scena
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: vm.showLauncher)
        .navigationTitle(vm.windowTitle)
        .background(WindowCloseGuard(viewModel: vm, hasUnsavedChanges: vm.hasUnsavedChanges))
        .onChange(of: vm.showLauncher) { visible in
            if !visible { scheduleQLabPrewarm() }       // progetto scelto: la finestra QLab si prepara in silenzio
        }
        .onAppear {
            AppDelegate.viewModel = vm
            if !vm.showLauncher { scheduleQLabPrewarm() }
            vm.installDeleteKeyMonitor()
            panelWidth = CGFloat(storedPanelWidth)
            // 4.4: il nodo Art-Net parte solo dopo che l'interfaccia è comparsa (mai da init()).
            vm.startServicesWhenReady()
        }
        .onDisappear { vm.removeDeleteKeyMonitor() }
        .onChange(of: panelWidth) { storedPanelWidth = Double($0) }
        .onChange(of: mannequins.map { $0.id }) { ids in
            guard povActive else { return }
            if ids.isEmpty {
                vm.stage.exitPOV()
                povActive = false
            } else if let id = povID, !ids.contains(id) {
                povID = ids[0]
                vm.stage.enterPOV(objectID: ids[0], fov: fov)
            }
        }
    }

    // MARK: - Pannello laterale

    private func sidebar(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            header
            // Barra delle 5 schede core, a tutta larghezza della colonna, sotto il titolo.
            SectionTabBar(selection: $vm.section)
                .padding(.horizontal, 12)
                .frame(width: width, alignment: .leading)
                .padding(.bottom, 10)
                .boundedFocus()                          // 4.23: barra delle schede = sezione di focus a sé

            hairline

            // Tutte le schede restano montate (v4.1, dalla 4.19 fin dall'apertura): cambiare scheda cambia solo opacità,
            // hit-test e ordine, senza distruggere né ricostruire le viste (stato, scorrimento ed editor restano com'erano),
            // quindi il passaggio è istantaneo.
            // 4.4: nessun wrapper personalizzato (niente EquatableView, niente compositingGroup): solo una leggera
            // dissolvenza di opacità sul contenuto della scheda.
            ZStack {
                ForEach(PanelSection.mainTabs) { s in
                    let active = vm.section == s
                    panel(for: s)
                        .sectionStyled(s)
                        .boundedFocus()                      // 4.23: ogni scheda è una sezione di focus a sé
                        .environment(\.panelActive, active)
                        .frame(width: width)                 // ogni scheda ha esattamente la larghezza della colonna
                        .frame(maxHeight: .infinity)
                        .transaction { $0.animation = nil }  // nessuna animazione su dimensioni / frame
                        .opacity(active ? 1 : 0)
                        .animation(.easeOut(duration: 0.14), value: active)   // solo l'opacità
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                        .zIndex(active ? 1 : 0)
                }
            }
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipped()                                   // il contenuto non esce mai dalla colonna
            .onChange(of: vm.section) { _ in
                // Il campo di testo di una scheda ormai nascosta non deve restare in primo piano.
                if NSApp.keyWindow?.firstResponder is NSText { NSApp.keyWindow?.makeFirstResponder(nil) }
            }

            hairline
            footer
        }
        .frame(width: width, alignment: .leading)
    }

    @ViewBuilder
    private func panel(for section: PanelSection) -> some View {
        switch section {
        case .network: NetworkPanelView()
        case .patch: PatchView()
        case .fixtures: FixtureBuilderView()
        case .stage: StagePanelView()
        case .monitor: DMXMonitorView()
        case .qlab: EmptyView()          // QLab non è più una scheda: vive nella finestra indipendente (4.6)
        }
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
    }

    /// Intestazione: spazio per i semafori della finestra, titolo e comandi file. È anche l'area di trascinamento finestra.
    private var header: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 62, height: 1)          // semafori della finestra
            Text(AppInfo.name)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
            // 4.6: apre (o porta in primo piano) la finestra indipendente «ArtNet Stage — QLab».
            Button { openQLabWindow() } label: {
                Label("QLab", systemImage: "music.note.list")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .help("Apri la finestra QLab (audio, waveform, marker e pacchetto per l'IA) accanto allo Stage 3D")
            // 4.17: stessi comandi, titoli e scorciatoie del menu File (⌘O, ⌘S, ⇧⌘S): vedi `FileCommand`.
            ForEach(FileCommand.barCommands) { command in
                Button { vm.perform(command) } label: { Image(systemName: command.symbol) }
                    .help(command.help)
                    .accessibilityLabel(command.title)
            }
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
        .environment(\.sectionTheme, theme)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(WindowDragArea())
        .boundedFocus()                                  // 4.23: barra del titolo / comandi file = sezione di focus a sé
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc")
            Text(vm.fileDisplayName)
                .lineLimit(1)
                .truncationMode(.middle)
            statusBadge
            if vm.isSaving {
                ProgressView().controlSize(.mini)
                Text("Salvataggio…")
            }
            Spacer()
            Text("\(AppInfo.name) \(AppInfo.version)")
                .monospacedDigit()
        }
        .font(.system(.caption2, design: .rounded))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// Stato del file, sempre scritto in testo accanto al nome: «Modificato» se `hasUnsavedChanges == true`,
    /// «Salvato» altrimenti (anche per «Senza titolo» ancora intatto).
    private var statusBadge: some View {
        badge(vm.hasUnsavedChanges ? "Modificato" : "Salvato",
              color: vm.hasUnsavedChanges ? Color(rgb: 0xFFB74D) : Color(rgb: 0x4CE08A))
    }

    /// Etichetta testuale (non un pallino): la parola è sempre scritta per intero e non viene mai compressa.
    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(color.opacity(0.18)))
            .overlay(Capsule(style: .continuous).strokeBorder(color.opacity(0.35), lineWidth: 0.75))
            .layoutPriority(2)
            .animation(.easeInOut(duration: 0.2), value: text)
    }

    // MARK: - Viewport 3D

    /// Viewport sempre visibile e sempre montata (4.6): nessuna scheda la nasconde, la mette in pausa o la ridimensiona.
    private func viewport(width: CGFloat) -> some View {
        ZStack {
            StageSceneView(controller: vm.stage)
            viewportOverlay
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .transaction { $0.animation = nil }           // la SCNView non anima mai dimensioni o frame
        .clipped()
    }

    private var viewportOverlay: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    statusHUD
                    Spacer(minLength: 8)
                    viewControls
                }
                VStack(alignment: .trailing, spacing: 8) {
                    HStack { statusHUD; Spacer(minLength: 0) }
                    viewControls
                }
            }
            Spacer(minLength: 0)
            // «Test» resta ancorato in basso a destra con la sua larghezza naturale: la riga dei suggerimenti
            // sta sotto, separata, e non può più spingerlo fuori dal bordo.
            HStack(alignment: .bottom, spacing: 10) {
                brightnessPanel
                Spacer(minLength: 0)
                lightTestButton
                    .fixedSize()
            }
            Text("Trascina: orbita (POV: guarda intorno) · tasto destro o ⌥ + trascina: pan · rotellina / pizzico: zoom · click: seleziona · Gumball: sposta / ruota (Shift = a passi)")
                .font(.system(.caption2, design: .rounded))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(cornerRadius: 14)
        }
        .padding(.top, 14)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Tre slider indipendenti: elementi di scena (ambiente), master dei fasci e spot di servizio. Lo sfondo resta nero.
    private var brightnessPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Luminosità", systemImage: "sun.max.fill")
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(theme.accent)
                if isBrightnessExpanded { Spacer() }
            }
            if isBrightnessExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    brightnessRow(
                        "Elementi scena",
                        value: $scene.ambientLevel, range: 0...1,
                        display: "\(Int((scene.ambientLevel * 100).rounded()))%",
                        help: "Solo luce ambiente / di riempimento su palco, americane, stativi, manichini e oggetti; 0 % = nessun riempimento. Lo spot ha il suo slider."
                    )
                    brightnessRow(
                        "Luci (master)",
                        value: $scene.beamMaster, range: 0...2,
                        display: "\(Int((scene.beamMaster * 100).rounded()))%",
                        help: "Moltiplicatore globale su intensità delle luci reali e luminosità dei coni. Non cambia la luce ambiente."
                    )
                    brightnessRow(
                        "Spot",
                        value: $scene.spotLevel, range: 0...1,
                        display: "\(Int((scene.spotLevel * 100).rounded()))%",
                        help: "Spot di servizio dall'alto, fuori campo, con ombre reali. 0 % = spento. Si spegne da solo quando «Test» è attivo."
                    )
                    Button("Ripristina") { scene.resetBrightness() }
                        .buttonStyle(GlassButtonStyle())
                        .controlSize(.small)
                        .disabled(scene.ambientLevel == SceneModel.defaultAmbient && scene.beamMaster == SceneModel.defaultBeamMaster
                                  && scene.spotLevel == SceneModel.defaultSpot)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
            }
        }
        .environment(\.sectionTheme, theme)
        .tint(theme.accent)
        .padding(isBrightnessExpanded ? 12 : 9)
        .frame(width: isBrightnessExpanded ? 290 : nil, alignment: .leading)
        .glassSurface(cornerRadius: 16, tint: theme)
        .contentShape(Rectangle())
        // Apertura / chiusura automatica: finché il puntatore resta sull'area (slider inclusi) la card resta aperta.
        .onHover { hovering in isBrightnessExpanded = hovering }
        // 4.11: molla veloce ancorata in basso a sinistra. Il contenitore della viewport azzera le animazioni ereditate
        // (`.transaction`), quindi l'animazione è dichiarata qui, sul solo pannello: la SCNView non ne è coinvolta.
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isBrightnessExpanded)
    }

    private func brightnessRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                               display: String, help: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 94, alignment: .leading)
            Slider(value: value, in: range)
            Text(display)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 42, alignment: .trailing)
        }
        .help(help)
    }

    private var statusHUD: some View { ArtNetStatusHUD() }

    /// Pillola delle viste + Blackout UI (+ controlli POV quando la vista manichino è attiva).
    private var viewControls: some View {
        VStack(alignment: .trailing, spacing: 8) {
            // Riga 1: pillola delle viste + Blackout UI (larghezza naturale, mai compressa).
            HStack(spacing: 8) {
                cameraButtons
                blackoutButton
            }
            .fixedSize(horizontal: true, vertical: false)
            // Riga 2: controlli secondari della vista Manichino (selettore e slider FOV).
            if povActive { povControls }
        }
    }

    /// Pillola delle viste: la camera si sposta con un'animazione (SCNTransaction).
    private var cameraButtons: some View {
        HStack(spacing: 4) {
            viewButton("Frontale", "rectangle.portrait") { goPreset(.front) }
            viewButton("Laterale", "sidebar.right") { goPreset(.side) }
            viewButton("Superiore", "arrow.down.to.line") { goPreset(.top) }
            viewButton("3/4", "cube") { goPreset(.threeQuarter) }
            Button { togglePOV() } label: {
                Label("Manichino", systemImage: "eye")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(GlassButtonStyle(prominent: povActive))
            .disabled(mannequins.isEmpty)
            .help(mannequins.isEmpty
                  ? "Vista Manichino / Kevin (POV): aggiungi un manichino o Kevin dalla scheda Palco"
                  : "Vista Manichino / Kevin (POV): guarda dagli occhi del manichino o di Kevin")
            Rectangle()                                              // divisore verticale sottile
                .fill(Color.white.opacity(0.18))
                .frame(width: 1, height: 18)
                .padding(.horizontal, 3)
            Button {
                vm.isOrthographic.toggle()
            } label: {
                Text("Orto")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(GlassButtonStyle(prominent: vm.isOrthographic))
            .fixedSize(horizontal: true, vertical: false)
            .help(vm.isOrthographic
                  ? "Orto attivo: Frontale, Laterale e Superiore in proiezione ortogonale (zoom con rotellina / pizzico)"
                  : "Orto: usa la proiezione ortogonale nelle viste Frontale, Laterale e Superiore")
        }
        .fixedSize(horizontal: true, vertical: false)       // i pulsanti non vengono mai compressi né vanno a capo
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
        .environment(\.sectionTheme, theme)
        .padding(5)
        .glassSurface(cornerRadius: 16)
    }

    /// Pulsante della pillola delle viste: sempre a una riga e alla sua larghezza naturale.
    private func viewButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// «Test»: accende tutte le fixture con colori casuali e movimenti fluidi e attiva la macchina del fumo, senza
    /// toccare DMX, Annulla o file.
    private var lightTestButton: some View {
        Button { vm.isTestActive.toggle() } label: {
            Label("Test", systemImage: "wand.and.rays")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(GlassButtonStyle(prominent: vm.isTestActive))
        .fixedSize(horizontal: true, vertical: false)
        .controlSize(.small)
        .environment(\.sectionTheme, theme)
        .padding(5)
        .glassSurface(cornerRadius: 16)
        .help(vm.isTestActive
              ? "Test attivo: clic per spegnere il fumo e tornare ai valori reali del segnale Art-Net / DMX"
              : "Test: accende tutte le luci con colori casuali e movimenti fluidi e attiva la macchina del fumo (non altera DMX né Annulla)")
    }

    /// «Blackout UI»: sfondo nero puro dietro pannello e viewport; pannelli e card in vetro restano invariati.
    private var blackoutButton: some View {
        Button { withAnimation(.easeInOut(duration: 0.3)) { blackout.toggle() } } label: {
            Image(systemName: blackout ? "moon.fill" : "moon")
        }
        .buttonStyle(GlassButtonStyle(prominent: blackout))
        .controlSize(.small)
        .environment(\.sectionTheme, theme)
        .padding(5)
        .glassSurface(cornerRadius: 16)
        .help(blackout ? "Blackout UI attivo: torna allo sfondo colorato" : "Blackout UI: sfondo nero puro")
    }

    /// Selettore del manichino (se ce n'è più di uno) e slider del campo visivo.
    private var povControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Vista Manichino (POV)", systemImage: "eye.fill")
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .foregroundStyle(theme.accent)
                Spacer(minLength: 6)
                if mannequins.count > 1 {
                    Picker("Manichino", selection: Binding<UUID>(
                        get: { povID ?? mannequins[0].id },
                        set: { id in
                            povID = id
                            vm.stage.enterPOV(objectID: id, fov: fov)
                        }
                    )) {
                        ForEach(mannequins) { m in Text(m.name).tag(m.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 170)
                } else if let m = mannequins.first {
                    Text(m.name)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            HStack(spacing: 8) {
                Text("Campo visivo")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                Text("35°")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                Slider(value: $fov, in: StageController.povMinFOV...StageController.povMaxFOV)
                    .onChange(of: fov) { vm.stage.setPOVFieldOfView($0) }
                Text("110°")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                Text("\(Int(fov.rounded()))°")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, alignment: .trailing)
            }
            Text("Trascina nella vista per guardarti intorno. Il manichino si sposta e ruota con il Gumball.")
                .font(.system(.caption2, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.sectionTheme, theme)
        .tint(theme.accent)
        .padding(12)
        .frame(width: 360)
        .glassSurface(cornerRadius: 16, tint: theme)
    }

    /// Apre la finestra QLab oppure, se è già aperta (anche ridotta nel Dock), la porta in primo piano (4.8).
    /// 4.19: se la finestra QLab è già in memoria (pre-inizializzata, o nascosta con la X) la rimostra all'istante; altrimenti la crea.
    private func openQLabWindow() {
        vm.showQLabWindow { openWindow(id: QLabWindow.id) }
    }

    /// Un istante dopo l'apertura del progetto la finestra QLab viene creata e nascosta, così il pulsante «QLab» è immediato.
    private func scheduleQLabPrewarm() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard !vm.showLauncher else { return }
            vm.prewarmQLabWindow { openWindow(id: QLabWindow.id) }
        }
    }

    private func goPreset(_ preset: CameraPreset) {
        povActive = false
        vm.stage.setPreset(preset)
    }

    private func togglePOV() {
        if povActive {
            vm.stage.exitPOV()
            povActive = false
            return
        }
        let list = mannequins
        guard !list.isEmpty else { return }
        let selected = scene.selectedEntityID.flatMap { id in list.first(where: { $0.id == id })?.id }
        let id = selected ?? povID.flatMap { p in list.first(where: { $0.id == p })?.id } ?? list[0].id
        povID = id
        povActive = true
        vm.stage.enterPOV(objectID: id, fov: fov)
    }
}


/// Stato della ricezione Art-Net. Osserva da solo il server (aggiornato 2 volte al secondo): così i pacchetti in
/// arrivo ridisegnano questa pillola e non l'intera finestra o le altre schede.
struct ArtNetStatusHUD: View {
    @EnvironmentObject var server: ArtNetServer
    @EnvironmentObject var stats: ArtNetStats

    var body: some View {
        let receiving = stats.totalHz > 0.5
        let color: Color = receiving ? .green : (server.isRunning ? .orange : .red)
        let text: String = receiving
            ? String(format: "Art-Net in ricezione · %.0f Hz", stats.totalHz)
            : (server.isRunning ? "In attesa di dati Art-Net…" : "Nodo fermo")
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.8), radius: 4)
            Text(text)
                .monospacedDigit()
        }
        .font(.system(.caption, design: .rounded).weight(.medium))
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassSurface(cornerRadius: 14)
    }
}
