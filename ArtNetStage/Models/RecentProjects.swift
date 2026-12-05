import Foundation
import Combine

/// Voce dell'elenco dei progetti recenti (v4.7): percorso, segnalibro (per ritrovare il file se viene spostato) e i
/// metadati mostrati nella schermata di avvio.
///
/// 4.8 — a prova di crash: ogni lettura (UserDefaults, JSON, segnalibri, attributi del file) passa da `do / try / catch`;
/// se qualcosa è corrotto, spostato o illeggibile la voce o l'intero elenco vengono scartati in silenzio. Nessun
/// `try!`, nessun force-unwrap, nessun accesso al disco durante il disegno delle viste.
struct RecentProject: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    /// Segnalibro macOS; nil se non è stato possibile crearlo (si usa allora solo il percorso).
    var bookmark: Data?
    var name: String
    /// Data dell'ultimo salvataggio / apertura registrata, usata se il file non è più leggibile.
    var modified: Date
    /// Numero di luci in catena al momento dell'ultimo salvataggio / apertura.
    var lightCount: Int

    /// Opzioni di risoluzione provate in ordine. `.withoutUI` / `.withoutMounting`: all'avvio non deve mai comparire
    /// una finestra né essere montato un volume di rete. La seconda riga serve solo per i segnalibri creati dalla 4.7.
    private static let resolveOptions: [URL.BookmarkResolutionOptions] = [
        [.withoutUI, .withoutMounting],
        [.withSecurityScope, .withoutUI, .withoutMounting]
    ]

    /// URL attuale del file: prima il segnalibro (segue spostamenti e rinomine), altrimenti il percorso salvato.
    func resolvedURL() -> URL {
        if let bookmark, !bookmark.isEmpty {
            for options in Self.resolveOptions {
                do {
                    var stale = false
                    let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
                    return url
                } catch {
                    continue                      // segnalibro non valido / file spostato altrove: si prova la voce successiva
                }
            }
        }
        return URL(fileURLWithPath: path)
    }

    /// Voce «provvisoria»: nessun accesso al disco. Serve a disegnare subito l'elenco, prima del controllo reale.
    var provisionalEntry: RecentEntry {
        RecentEntry(item: self, url: URL(fileURLWithPath: path), exists: true, modified: modified)
    }

    /// Controllo reale del file (esistenza, percorso attuale, data di modifica). Da chiamare fuori dal thread principale.
    func resolve() -> RecentEntry {
        let url = resolvedURL()
        let exists = FileManager.default.fileExists(atPath: url.path)
        var date = modified
        if exists {
            do {
                let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
                if let d = values.contentModificationDate { date = d }
            } catch {
                // data non leggibile: resta quella registrata
            }
        }
        return RecentEntry(item: self, url: url, exists: exists, modified: date)
    }
}

/// Stato già calcolato di una voce recente: la vista lo legge soltanto, senza toccare il disco a ogni ridisegno.
struct RecentEntry: Identifiable, Hashable {
    let item: RecentProject
    let url: URL
    let exists: Bool
    let modified: Date
    var id: UUID { item.id }
}

/// Progetti recenti (v4.7), persistiti in `UserDefaults` come JSON. I più recenti stanno in cima; massimo 12 voci.
final class RecentProjectsStore: ObservableObject {
    @Published private(set) var items: [RecentProject]

    private static let key = "recentProjects.v1"
    private static let limit = 12
    /// Coda seriale per i controlli sui file: i risultati arrivano nello stesso ordine delle richieste.
    private static let resolveQueue = DispatchQueue(label: "artnetstage.recents.resolve", qos: .utility)

    init() {
        // Nessuna assegnazione `@Published` dopo la creazione: il valore iniziale è letto qui. Solo UserDefaults,
        // nessun accesso ai file (quelli si controllano più tardi, in background, quando compare il launcher).
        items = Self.read()
    }

    /// Legge l'elenco salvato. Dati assenti, di un altro tipo o non decodificabili = elenco vuoto, senza errori.
    private static func read() -> [RecentProject] {
        guard let data = UserDefaults.standard.data(forKey: key), !data.isEmpty else { return [] }
        do {
            let list = try JSONDecoder().decode([RecentProject].self, from: data)
            return Array(list.filter { !$0.path.isEmpty }.prefix(limit))
        } catch {
            UserDefaults.standard.removeObject(forKey: key)       // elenco corrotto: si riparte da zero, in silenzio
            return []
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(items)
            UserDefaults.standard.set(data, forKey: Self.key)
        } catch {
            // impossibile salvare l'elenco: nessuna conseguenza per il resto dell'app
        }
    }

    /// Segnalibro del file, o nil se non si può creare (il percorso resta comunque registrato).
    private static func makeBookmark(for url: URL) -> Data? {
        do {
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            return nil
        }
    }

    /// Registra (o riporta in cima) un file aperto o salvato.
    func register(url: URL, lightCount: Int) {
        let path = url.standardizedFileURL.path
        guard !path.isEmpty else { return }
        let name = url.deletingPathExtension().lastPathComponent
        var list = items
        let previousID = list.first(where: { $0.path == path })?.id
        list.removeAll { $0.path == path }
        var entry = RecentProject(path: path, bookmark: Self.makeBookmark(for: url), name: name, modified: Date(), lightCount: lightCount)
        if let previousID { entry.id = previousID }
        list.insert(entry, at: 0)
        items = Array(list.prefix(Self.limit))
        persist()
    }

    /// Toglie una voce dall'elenco (il file non viene toccato).
    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    /// Toglie le voci indicate (quelle il cui file risulta mancante nel controllo più recente).
    func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        persist()
    }

    /// Aggiorna il segnalibro di una voce se il file è stato ritrovato in un altro percorso.
    func refresh(_ item: RecentProject, at url: URL, lightCount: Int) {
        register(url: url, lightCount: lightCount)
    }

    /// Controlla i file su una coda secondaria e restituisce il risultato sul thread principale.
    static func resolve(_ items: [RecentProject], completion: @escaping ([RecentEntry]) -> Void) {
        resolveQueue.async {
            let entries = items.map { $0.resolve() }
            DispatchQueue.main.async { completion(entries) }
        }
    }
}
