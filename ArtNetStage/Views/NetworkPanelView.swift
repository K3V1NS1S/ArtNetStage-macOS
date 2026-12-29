import SwiftUI
import AppKit
import Combine

struct NetworkPanelView: View {
    @Environment(\.sectionTheme) private var theme
    @EnvironmentObject var server: ArtNetServer

    @State private var aliasIP = "2.0.0.2"
    @State private var aliasMask = "255.0.0.0"
    @State private var aliasMessage: String?
    @State private var aliasIsError = false
    @State private var aliasBusy = false

    // Bridge virtuale feth0 / feth1 / bridge1 (4.13): IP e netmask Art-Net del bridge, stato in tempo reale, operazioni.
    @AppStorage("bridgeIP") private var bridgeIP = PermanentBridgeTool.defaultIP
    @AppStorage("bridgeMask") private var bridgeMask = PermanentBridgeTool.defaultMask
    @State private var bridgeStatus = PermanentBridgeTool.currentStatus()
    @State private var bridgeBusy = false
    @State private var bridgeMessage: String?
    @State private var bridgeIsError = false
    private let bridgeTick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                bridgeBox.boundedFocus()                 // 4.23: sezioni con campi di testo = sezioni di focus a sé
                statusBox
                interfacesBox
                artNetBox.boundedFocus()
                aliasBox.boundedFocus()
            }
            .frame(maxWidth: .infinity, alignment: .leading)     // le card seguono sempre la larghezza della colonna
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { refreshBridgeStatus() }
        .onReceive(server.$interfaces) { _ in refreshBridgeStatus() }
        .onReceive(bridgeTick) { _ in refreshBridgeStatus() }
    }

    // MARK: - Bridge virtuale Art-Net (bridge1 / feth0 / feth1)

    private var bridgeBox: some View {
        GroupBox(label: Label("Bridge Virtuale Art-Net (bridge1 / feth)", systemImage: "point.3.connected.trianglepath.dotted")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(bridgeDotColor)
                        .frame(width: 10, height: 10)
                    Text(bridgeTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer()
                }
                HStack(spacing: 14) {
                    bridgeChip("bridge1", exists: bridgeStatus.bridge1, up: bridgeStatus.bridge1Up)
                    bridgeChip("feth0", exists: bridgeStatus.feth0, up: bridgeStatus.feth0Up)
                    bridgeChip("feth1", exists: bridgeStatus.feth1, up: bridgeStatus.feth1Up)
                    bridgeChip("LaunchDaemon", exists: bridgeStatus.daemonInstalled, up: bridgeStatus.daemonInstalled)
                    Spacer(minLength: 0)
                }
                Text(bridgeDetail)
                    .font(.caption)
                    .foregroundStyle(bridgeStatus.active ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)

                bridgeAddressRow

                HStack(spacing: 8) {
                    Button {
                        runBridge(activate: true)
                    } label: {
                        Label("Attiva Bridge1 Permanente", systemImage: "bolt.horizontal.circle.fill")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(GlassButtonStyle(prominent: true))
                    .disabled(bridgeBusy || !bridgeAddressValid)
                    Button {
                        runBridge(activate: false)
                    } label: {
                        Label("Disattiva / Rimuovi Bridge1", systemImage: "xmark.circle")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(bridgeBusy || !(bridgeStatus.anyPresent || bridgeStatus.daemonInstalled))
                    if bridgeBusy { ProgressView().controlSize(.small) }
                    Spacer()
                }

                if let m = bridgeMessage {
                    Text(m)
                        .font(.caption)
                        .foregroundStyle(bridgeIsError ? Color.red : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text("Un clic: macOS chiede password o Touch ID, poi lo script elimina prima bridge1, feth0 e feth1 se esistono (anche se bloccate da tentativi precedenti, e anche se bridge1 era stato creato nelle Impostazioni di Sistema: viene ricreato), crea feth0 ⇄ feth1, crea bridge1 con feth0 come membro, accende tutto e assegna l'IP Art-Net a bridge1. Installa anche il LaunchDaemon /Library/LaunchDaemons/com.artnetstage.bridge1.plist che ricostruisce il bridge solo se manca o è spento (riavvio, standby), senza toccarlo quando è in regola. «Disattiva / Rimuovi» scarica e cancella il LaunchDaemon e distrugge bridge1, feth0 e feth1.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    private var bridgeAddressRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("IP Art-Net di bridge1").font(.caption)
                FastBufferedTextField("IP", text: $bridgeIP)
                    .textFieldStyle(.glass)
                    .frame(maxWidth: 150)
                Text("Netmask").font(.caption)
                FastBufferedTextField("Netmask", text: $bridgeMask)
                    .textFieldStyle(.glass)
                    .frame(maxWidth: 150)
                Menu {
                    ForEach(PermanentBridgeTool.presets) { preset in
                        Button("\(preset.ip) / \(preset.mask)") {
                            bridgeIP = preset.ip
                            bridgeMask = preset.mask
                        }
                    }
                } label: {
                    Label("Preset", systemImage: "list.bullet")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                Spacer(minLength: 0)
            }
            if !bridgeAddressValid {
                Text("IP o netmask non validi (esempio: 2.0.0.1 e 255.0.0.0).")
                    .font(.caption2)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private var bridgeAddressValid: Bool {
        PermanentBridgeTool.isValidIP(bridgeIP) && PermanentBridgeTool.isValidNetmask(bridgeMask)
    }

    /// Verde solo con bridge1 E feth0 esistenti e UP; giallo se qualcosa esiste ma non basta; arancione se non c'è nulla.
    private var bridgeDotColor: Color {
        if bridgeStatus.active { return Color.green }
        return bridgeStatus.anyPresent ? Color.yellow : Color.orange
    }

    private var bridgeTitle: String {
        if bridgeStatus.active {
            return bridgeStatus.daemonInstalled ? "Attivo · permanente" : "Attivo (non permanente)"
        }
        return bridgeStatus.anyPresent ? "Non attivo: incompleto o spento" : "Inattivo"
    }

    private var bridgeDetail: String {
        if bridgeStatus.active {
            return "bridge1 e feth0 esistono e sono UP."
        }
        var problems: [String] = []
        if !bridgeStatus.bridge1 { problems.append("bridge1 non esiste") } else if !bridgeStatus.bridge1Up { problems.append("bridge1 è DOWN") }
        if !bridgeStatus.feth0 { problems.append("feth0 non esiste") } else if !bridgeStatus.feth0Up { problems.append("feth0 è DOWN") }
        return problems.joined(separator: " · ") + ". Il pallino diventa verde quando bridge1 e feth0 esistono e sono UP."
    }

    private func bridgeChip(_ title: String, exists: Bool, up: Bool) -> some View {
        let state = !exists ? "—" : (up ? "UP" : "DOWN")
        let color: Color = !exists ? Color.secondary.opacity(0.5) : (up ? Color.green : Color.orange)
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title == "LaunchDaemon" ? (exists ? "LaunchDaemon" : "LaunchDaemon —") : "\(title) \(state)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(exists ? Color.primary : Color.secondary)
        }
    }

    private func refreshBridgeStatus() {
        let now = PermanentBridgeTool.currentStatus()
        if now != bridgeStatus { bridgeStatus = now }
    }

    private func runBridge(activate: Bool) {
        TextBufferHub.shared.flushAll()          // 4.19: IP e netmask appena digitati entrano subito
        bridgeBusy = true
        bridgeMessage = nil
        let ip = bridgeIP.trimmingCharacters(in: .whitespaces)
        let mask = bridgeMask.trimmingCharacters(in: .whitespaces)
        // Un istante per mostrare lo stato «in corso» prima che compaia il prompt di sistema.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let finish: (BridgeTool.Outcome) -> Void = { outcome in
                bridgeBusy = false
                server.refreshInterfaces()
                refreshBridgeStatus()
                switch outcome {
                case .success:
                    bridgeIsError = false
                    bridgeMessage = activate
                        ? "Bridge attivo: feth0 ⇄ feth1 create, bridge1 con feth0 e IP \(ip) / \(mask), LaunchDaemon installato. Ora puoi scegliere bridge1 in «Interfaccia e IP di ascolto»."
                        : "Bridge rimosso: LaunchDaemon eliminato, bridge1, feth0 e feth1 distrutti."
                case .failure(let text):
                    bridgeIsError = true
                    bridgeMessage = text
                }
            }
            if activate {
                PermanentBridgeTool.install(ip: ip, mask: mask, completion: finish)
            } else {
                PermanentBridgeTool.uninstall(completion: finish)
            }
        }
    }

    // MARK: - Stato

    private var statusBox: some View {
        GroupBox(label: Label("Stato del nodo", systemImage: "antenna.radiowaves.left.and.right")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle()
                        .fill(server.isRunning ? Color.green : Color.red)
                        .frame(width: 10, height: 10)
                    Text(server.isRunning ? "In ascolto su UDP 6454" : "Nodo fermo")
                        .font(.headline)
                    Spacer()
                    Button(server.isRunning ? "Ferma" : "Avvia") {
                        if server.isRunning { server.stop() } else { server.start() }
                    }
                }
                if let e = server.lastError {
                    Text(e)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if server.isRunning {
                    Text(server.listenOnAllInterfaces
                         ? "Ascolto su 0.0.0.0 (unicast e broadcast su tutte le interfacce). Identità Art-Net: \(server.selectedIP)."
                         : "Ascolto solo su \(server.selectedIP) (e relativo broadcast).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Interfacce

    private var interfacesBox: some View {
        GroupBox(label: Label("Interfaccia e IP di ascolto", systemImage: "network")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(server.interfaces) { itf in
                    interfaceRow(itf)
                }

                if let itf = server.selectedInterface {
                    if itf.ipv4.isEmpty {
                        Text("Nessun indirizzo IPv4 su \(itf.name): aggiungi un alias qui sotto.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Picker("IP di ascolto", selection: $server.selectedIP) {
                            ForEach(itf.ipv4, id: \.ip) { a in
                                Text("\(a.ip)  /  \(a.netmask)").tag(a.ip)
                            }
                        }
                        if let b = server.selectedAddress?.broadcast {
                            Text("Broadcast: \(b)  ·  MAC: \(itf.macString)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Toggle("Ascolta su tutte le interfacce (0.0.0.0) — consigliato", isOn: $server.listenOnAllInterfaces)
                    .font(.callout)

                HStack {
                    Button("127.0.0.1 (Loopback)") {
                        server.select(interface: "lo0", ip: "127.0.0.1")
                    }
                    Button("Aggiorna elenco") { server.refreshInterfaces() }
                }
                .controlSize(.small)
            }
            .padding(6)
        }
    }

    private func interfaceRow(_ itf: NetInterface) -> some View {
        let selected = itf.name == server.selectedInterfaceName
        let ips = itf.ipv4.isEmpty ? "nessun IPv4" : itf.ipv4.map { $0.ip }.joined(separator: ", ")
        let linkColor: Color = (itf.isLoopback || itf.hasLink) ? .green : .orange
        return Button {
            server.select(interface: itf.name)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(itf.name) — \(itf.displayName)")
                        .font(.system(.body, design: .default).weight(.semibold))
                    HStack(spacing: 6) {
                        Circle().fill(linkColor).frame(width: 7, height: 7)
                        Text("\(itf.kind) · \(itf.linkText)")
                    }
                    .font(.caption)
                    Text("IP: \(ips)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? theme.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Art-Net

    private var artNetBox: some View {
        GroupBox(label: Label("Nodo Art-Net", systemImage: "square.stack.3d.up")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Nome nodo")
                    FastBufferedTextField("Nome", text: $server.shortName)
                        .textFieldStyle(.glass)
                }
                HStack(spacing: 16) {
                    Stepper(value: $server.net, in: 0...127) {
                        Text("Net \(server.net)").monospacedDigit()
                    }
                    Stepper(value: $server.subNet, in: 0...15) {
                        Text("SubNet \(server.subNet)").monospacedDigit()
                    }
                }
                Text("Gli universi 0–15 della catena vengono letti come Net:SubNet:Universe (Port-Address a 15 bit). Il nodo dichiara in ArtPollReply gli universi usati dalla catena.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    // MARK: - Alias IP

    private var aliasBox: some View {
        GroupBox(label: Label("Alias IP rapido", systemImage: "plus.rectangle.on.rectangle")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Aggiunge un IP (es. 2.0.0.2) all'interfaccia selezionata (\(server.selectedInterfaceName)) anche senza cavo collegato a uno switch. L'alias sparisce al riavvio del Mac. Per un risultato indipendente dal cavo, scegli lo0 (Loopback).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    FastBufferedTextField("IP alias", text: $aliasIP).textFieldStyle(.glass)
                    FastBufferedTextField("Netmask", text: $aliasMask).textFieldStyle(.glass)
                }

                Text(IPAliasTool.command(add: true, interface: server.selectedInterfaceName, ip: aliasIP, mask: aliasMask))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack {
                    Button("Aggiungi alias…") { runAlias(add: true) }
                        .disabled(aliasBusy)
                    Button("Rimuovi alias…") { runAlias(add: false) }
                        .disabled(aliasBusy)
                    Button("Copia comando") {
                        TextBufferHub.shared.flushAll()
                        let cmd = IPAliasTool.command(add: true, interface: server.selectedInterfaceName, ip: aliasIP, mask: aliasMask)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                    }
                    if aliasBusy { ProgressView().controlSize(.small) }
                }

                if let m = aliasMessage {
                    Text(m)
                        .font(.caption)
                        .foregroundStyle(aliasIsError ? Color.red : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
        }
    }

    private func runAlias(add: Bool) {
        TextBufferHub.shared.flushAll()          // 4.19: IP e netmask appena digitati entrano subito
        aliasBusy = true
        aliasMessage = nil
        let iface = server.selectedInterfaceName
        let ip = aliasIP
        IPAliasTool.run(add: add, interface: iface, ip: ip, mask: aliasMask) { result in
            aliasBusy = false
            switch result {
            case .success:
                aliasIsError = false
                aliasMessage = add ? "Alias \(ip) aggiunto su \(iface)." : "Alias \(ip) rimosso da \(iface)."
                server.refreshInterfaces()
                if add { server.select(interface: iface, ip: ip) }
            case .failure(let error):
                aliasIsError = true
                aliasMessage = error.localizedDescription
            }
        }
    }
}
