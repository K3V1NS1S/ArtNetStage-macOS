import Foundation
import Darwin

/// Bridge virtuale Art-Net (v4.13): `feth0` ⇄ `feth1` (coppia di interfacce virtuali) più `bridge1` con `feth0` come
/// membro e un indirizzo IPv4 statico (es. `2.0.0.1` / `255.0.0.0` oppure `10.0.0.1` / `255.0.0.0`).
///
/// Un solo clic: l'attivazione parte SEMPRE da una pulizia (`bridge1`, `feth0` e `feth1` vengono distrutti se esistono),
/// quindi funziona anche se un tentativo precedente ha lasciato interfacce bloccate (`File exists`, `Resource busy`) e
/// non richiede che `bridge1` sia stato creato a mano nelle Impostazioni di Sistema. Lo stesso script è installato in
/// un `LaunchDaemon` che lo riesegue all'avvio, dopo lo standby e ogni 20 s, ma ricostruisce SOLO se qualcosa manca o
/// è spento: con tutto in regola non tocca nulla (nessuna interruzione del traffico Art-Net).
///
/// Tutto passa da `NSAppleScript` con `do shell script … with administrator privileges`: il prompt nativo di macOS
/// (password o Touch ID) compare da solo. Lo script di sistema viaggia codificato in base64 dentro il comando.
enum PermanentBridgeTool {
    static let label = "com.artnetstage.bridge1"
    static let plistPath = "/Library/LaunchDaemons/com.artnetstage.bridge1.plist"
    static let scriptPath = "/usr/local/libexec/artnetstage-bridge1.sh"

    static let defaultIP = "2.0.0.1"
    static let defaultMask = "255.0.0.0"
    /// Indirizzo Art-Net proposto dal menu «Preset».
    struct Preset: Identifiable {
        let ip: String
        let mask: String
        var id: String { ip }
    }

    static let presets: [Preset] = [Preset(ip: "2.0.0.1", mask: "255.0.0.0"), Preset(ip: "10.0.0.1", mask: "255.0.0.0")]

    // MARK: Validazione

    static func isValidIP(_ s: String) -> Bool { IPAliasTool.isValidIPv4(s) }

    /// Netmask valida: IPv4 con i bit a 1 tutti contigui a sinistra (es. 255.0.0.0), diversa da 0.0.0.0.
    static func isValidNetmask(_ s: String) -> Bool {
        guard IPAliasTool.isValidIPv4(s), let b = ipv4Bytes(s) else { return false }
        let v = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        let inverted = ~v
        return v != 0 && (inverted & (inverted &+ 1)) == 0
    }

    // MARK: Stato in tempo reale

    struct Status: Equatable {
        var feth0 = false
        var feth1 = false
        var bridge1 = false
        var feth0Up = false
        var feth1Up = false
        var bridge1Up = false
        var daemonInstalled = false
        /// «Attivo» solo se `bridge1` e `feth0` esistono E sono UP.
        var active: Bool { bridge1 && feth0 && bridge1Up && feth0Up }
        /// Attivo e mantenuto da un LaunchDaemon (sopravvive a riavvio e standby).
        var permanent: Bool { active && daemonInstalled }
        /// Esiste almeno un pezzo (anche spento o incompleto).
        var anyPresent: Bool { feth0 || feth1 || bridge1 }
    }

    /// Letture leggere (`if_nametoindex`, `getifaddrs`, esistenza del file): si possono ripetere ogni pochi secondi.
    static func currentStatus() -> Status {
        Status(feth0: BridgeTool.exists("feth0"),
               feth1: BridgeTool.exists("feth1"),
               bridge1: BridgeTool.exists("bridge1"),
               feth0Up: BridgeTool.isUp("feth0"),
               feth1Up: BridgeTool.isUp("feth1"),
               bridge1Up: BridgeTool.isUp("bridge1"),
               daemonInstalled: FileManager.default.fileExists(atPath: plistPath))
    }

    // MARK: Script di sistema

    /// Script del bridge, idempotente. Senza argomenti ricostruisce solo se serve; con `force` ricostruisce sempre.
    /// `ip` e `mask` sono già validati da chi chiama (solo cifre e punti).
    static func bridgeScript(ip: String, mask: String) -> String {
        """
        #!/bin/sh
        # ArtNet Stage 4.13 - bridge virtuale feth0 / feth1 / bridge1.
        # Senza argomenti: ricostruisce solo se qualcosa manca o e spento. Con "force": ricostruisce sempre.
        IFC=/sbin/ifconfig
        IP=\(ip)
        MASK=\(mask)
        healthy() {
            $IFC bridge1 2>/dev/null | head -1 | grep -q '<UP' || return 1
            $IFC feth0 2>/dev/null | head -1 | grep -q '<UP' || return 1
            $IFC feth1 >/dev/null 2>&1 || return 1
            $IFC bridge1 2>/dev/null | grep -q 'member: feth0 ' || return 1
            $IFC bridge1 2>/dev/null | grep -q "inet $IP " || return 1
            return 0
        }
        rebuild() {
            # 1) pulizia preventiva: toglie le interfacce rimaste bloccate da tentativi precedenti
            $IFC bridge1 destroy 2>/dev/null || true
            $IFC feth0 destroy 2>/dev/null || true
            $IFC feth1 destroy 2>/dev/null || true
            # 2) creazione completa e attivazione
            $IFC feth0 create && $IFC feth1 create && $IFC feth0 peer feth1 && $IFC bridge1 create && $IFC bridge1 addm feth0 && $IFC bridge1 up && $IFC feth0 up && $IFC feth1 up && $IFC bridge1 inet $IP netmask $MASK
        }
        if [ "$1" = "force" ] || ! healthy; then
            rebuild || exit 1
        fi
        if ! healthy; then
            echo "Verifica finale non riuscita: bridge1 e feth0 devono esistere ed essere UP, con l'IP $IP." >&2
            exit 1
        fi
        exit 0

        """
    }

    static var daemonPlist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>/bin/sh</string>
                <string>\(scriptPath)</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>StartInterval</key><integer>20</integer>
            <key>StandardErrorPath</key><string>/var/log/artnetstage-bridge1.log</string>
            <key>StandardOutPath</key><string>/var/log/artnetstage-bridge1.log</string>
        </dict>
        </plist>

        """
    }

    /// Installa lo script, ricostruisce subito il bridge da zero e solo se riesce installa e carica il LaunchDaemon.
    static func installScript(ip: String, mask: String) -> String {
        """
        #!/bin/sh
        /bin/mkdir -p /usr/local/libexec || exit 1
        /bin/cat > \(scriptPath) <<'ANS_BRIDGE_SCRIPT'
        \(bridgeScript(ip: ip, mask: mask))ANS_BRIDGE_SCRIPT
        /usr/sbin/chown root:wheel \(scriptPath)
        /bin/chmod 755 \(scriptPath)
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1
        /bin/sh \(scriptPath) force || exit 1
        /bin/cat > \(plistPath) <<'ANS_BRIDGE_PLIST'
        \(daemonPlist)ANS_BRIDGE_PLIST
        /usr/sbin/chown root:wheel \(plistPath)
        /bin/chmod 644 \(plistPath)
        BOOT_OK=1
        /bin/launchctl bootstrap system \(plistPath) >/dev/null 2>&1 || BOOT_OK=0
        /bin/launchctl enable system/\(label) >/dev/null 2>&1
        if [ "$BOOT_OK" = "0" ]; then
            echo "Bridge attivo, ma launchctl non ha caricato il LaunchDaemon: sara permanente dal prossimo riavvio del Mac." >&2
            exit 1
        fi
        exit 0

        """
    }

    /// Scarica e rimuove il LaunchDaemon, poi distrugge bridge1, feth0 e feth1 (nessuna eccezione).
    static var uninstallScript: String {
        """
        #!/bin/sh
        IFC=/sbin/ifconfig
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1
        /bin/launchctl remove \(label) >/dev/null 2>&1
        /bin/rm -f \(plistPath) \(scriptPath)
        $IFC bridge1 destroy >/dev/null 2>&1
        $IFC feth0 destroy >/dev/null 2>&1
        $IFC feth1 destroy >/dev/null 2>&1
        LEFT=""
        for N in bridge1 feth0 feth1; do
            if $IFC $N >/dev/null 2>&1; then LEFT="$LEFT $N"; fi
        done
        if [ -n "$LEFT" ]; then
            echo "Non sono state rimosse:$LEFT" >&2
            exit 1
        fi
        exit 0

        """
    }

    // MARK: Esecuzione con privilegi

    /// Va chiamata dal thread principale (NSAppleScript non è thread-safe): il prompt di sistema compare da solo.
    static func install(ip: String, mask: String, completion: @escaping (BridgeTool.Outcome) -> Void) {
        guard isValidIP(ip) else { completion(.failure("Indirizzo IP non valido: \(ip)")); return }
        guard isValidNetmask(mask) else { completion(.failure("Netmask non valida: \(mask)")); return }
        runPrivileged(installScript(ip: ip, mask: mask), completion: completion)
    }

    static func uninstall(completion: @escaping (BridgeTool.Outcome) -> Void) {
        runPrivileged(uninstallScript, completion: completion)
    }

    private static func runPrivileged(_ shell: String, completion: @escaping (BridgeTool.Outcome) -> Void) {
        let payload = Data(shell.utf8).base64EncodedString()
        // File temporaneo creato da root in /tmp (0600, nome casuale), eseguito e cancellato subito.
        let command = "T=$(/usr/bin/mktemp /tmp/artnetstage.XXXXXX) && echo '\(payload)' | /usr/bin/base64 -D > \"$T\" && /bin/sh \"$T\"; RC=$?; /bin/rm -f \"$T\"; exit $RC"
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else {
            completion(.failure("Impossibile preparare lo script di sistema."))
            return
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        if let info = errorInfo {
            let number = (info["NSAppleScriptErrorNumber"] as? Int) ?? 0
            let raw = (info["NSAppleScriptErrorMessage"] as? String) ?? ""
            if number == -128 {
                completion(.failure("Operazione annullata: password non inserita."))
            } else {
                completion(.failure(raw.isEmpty ? "Operazione non riuscita (codice \(number))." : raw))
            }
        } else {
            completion(.success)
        }
    }
}
