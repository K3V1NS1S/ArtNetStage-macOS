import Foundation
import SwiftUI

/// Stato condiviso della scena: dimensioni del palco, oggetti 3D e **selezione unica**
/// (`selectedEntityID`) usata sia dalle liste nella sidebar sia dalla vista 3D.
final class SceneModel: ObservableObject {

    @Published var stage = StageConfig() {
        didSet {
            let c = stage.clamped()
            if c != stage { stage = c }
            guard !isLoading else { return }
            scheduleSave()
            if !suppressStageHook { onStageEdited?(oldValue, stage) }
        }
    }

    @Published var objects: [StageObject] = [] {
        didSet {
            guard !isLoading else { return }
            scheduleSave()
        }
    }

    /// ID della fixture o dell'oggetto selezionato (nil = nessuna selezione).
    @Published var selectedEntityID: UUID?

    /// Luminosità degli elementi di scena (luce ambiente/di servizio, palco, americane, stativi, oggetti), 0...1.
    @Published var ambientLevel: Double = SceneModel.defaultAmbient {
        didSet {
            let c = min(max(ambientLevel, 0), 1)
            if c != ambientLevel { ambientLevel = c; return }
            guard !isLoading else { return }
            scheduleSave()
        }
    }

    /// Luminosità generale delle luci (moltiplicatore sui fasci), 0...2: 1 = valore nominale.
    @Published var beamMaster: Double = SceneModel.defaultBeamMaster {
        didSet {
            let c = min(max(beamMaster, 0), 2)
            if c != beamMaster { beamMaster = c; return }
            guard !isLoading else { return }
            scheduleSave()
        }
    }

    /// Intensità dello spot di servizio dall'alto (4.9, slider «Spot»), 0...1. Si spegne comunque con «Test» attivo.
    @Published var spotLevel: Double = SceneModel.defaultSpot {
        didSet {
            let c = min(max(spotLevel, 0), 1)
            if c != spotLevel { spotLevel = c; return }
            guard !isLoading else { return }
            scheduleSave()
        }
    }

    static let defaultAmbient = 0.15
    static let defaultSpot = 0.15
    static let defaultBeamMaster = 1.0

    /// Chiamato quando l'utente modifica il palco (non quando si carica una scena salvata):
    /// serve a riancorare le luci appese alle americane.
    var onStageEdited: ((StageConfig, StageConfig) -> Void)?

    private var isLoading = true
    private var suppressStageHook = false
    private var saveWork: DispatchWorkItem?

    private struct Persisted: Codable {
        var stage: StageConfig
        var objects: [StageObject]
        var ambientLevel: Double?
        var beamMaster: Double?
        var spotLevel: Double?
    }

    init() {
        load()
    }

    // MARK: - Palco

    /// Ripristina i tre livelli di luminosità ai valori predefiniti.
    func resetBrightness() {
        ambientLevel = Self.defaultAmbient
        beamMaster = Self.defaultBeamMaster
        spotLevel = Self.defaultSpot
    }

    /// Imposta il palco senza spostare le luci (usato quando si carica una scena salvata,
    /// dove le posizioni delle luci sono già coerenti con il palco salvato).
    func setStageWithoutReanchor(_ s: StageConfig) {
        suppressStageHook = true
        stage = s
        suppressStageHook = false
    }

    // MARK: - Oggetti

    @discardableResult
    func addObject(_ kind: StageObjectKind) -> UUID {
        let n = objects.filter { $0.kind == kind }.count
        let x = Double(n % 4) * 1.4 - 2.1
        let z = stage.depth / 2 - 1.5 - Double(n / 4) * 1.2
        let obj: StageObject
        switch kind {
        case .box:
            obj = StageObject(name: "Parallelepipedo \(n + 1)", kind: .box, x: x, z: z,
                              width: 1, height: 1, depth: 1, colorHex: "#8F8F8F")
        case .mannequin:
            obj = StageObject(name: "Manichino \(n + 1)", kind: .mannequin, x: x, z: z,
                              width: 0.6, height: 1.75, depth: 0.3, colorHex: "#D6D6D6")
        case .kevin:
            let k = StageObject.kevinSize
            obj = StageObject(name: "Kevin \(n + 1)", kind: .kevin, x: x, z: z,
                              width: k.x, height: k.y, depth: k.z, colorHex: "#FFFFFF")
        case .standSingle:
            obj = StageObject(name: "Stativo singolo \(n + 1)", kind: .standSingle, x: x, z: z,
                              width: 0.4, height: 2.0, depth: 0.8, colorHex: "#2B2B2E")
        case .standDouble:
            obj = StageObject(name: "Stativo T-Bar 2 posti \(n + 1)", kind: .standDouble, x: x, z: z,
                              width: 1.2, height: 2.0, depth: 0.9, colorHex: "#2B2B2E")
        case .standQuad:
            obj = StageObject(name: "Stativo T-Bar 4 posti \(n + 1)", kind: .standQuad, x: x, z: z,
                              width: 2.4, height: 2.0, depth: 1.0, colorHex: "#2B2B2E")
        }
        objects.append(obj)
        selectedEntityID = obj.id
        return obj.id
    }

    @discardableResult
    func duplicateObject(_ id: UUID) -> UUID? {
        guard var o = objects.first(where: { $0.id == id }) else { return nil }
        o.id = UUID()
        o.name += " (copia)"
        o.x += 0.6
        objects.append(o)
        selectedEntityID = o.id
        return o.id
    }

    func removeObject(_ id: UUID) {
        objects.removeAll { $0.id == id }
        if selectedEntityID == id { selectedEntityID = nil }
    }

    func objectBinding(_ id: UUID) -> Binding<StageObject>? {
        guard let fallback = objects.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.objects.first(where: { $0.id == id }) ?? fallback },
            set: { newValue in
                if let i = self.objects.firstIndex(where: { $0.id == id }) { self.objects[i] = newValue }
            }
        )
    }

    // MARK: - Persistenza

    private var fileURL: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArtNetStage", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("scene.json")
    }

    private func load() {
        isLoading = true
        if let d = try? Data(contentsOf: fileURL),
           let p = try? JSONDecoder().decode(Persisted.self, from: d) {
            stage = p.stage.clamped()
            objects = p.objects
            ambientLevel = min(max(p.ambientLevel ?? Self.defaultAmbient, 0), 1)
            beamMaster = min(max(p.beamMaster ?? Self.defaultBeamMaster, 0), 2)
            spotLevel = min(max(p.spotLevel ?? p.ambientLevel ?? Self.defaultSpot, 0), 1)   // file vecchi: lo spot seguiva «Elementi scena»
        }
        isLoading = false
    }

    private func scheduleSave() {
        guard !isLoading else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Coda seriale a bassa priorità per scrivere `scene.json` (4.22): la codifica non gira sul thread principale.
    private static let saveQueue = DispatchQueue(label: "ArtNetStage.SceneModel.save", qos: .utility)

    /// 4.22: l'istantanea si prende subito (valori), la codifica in JSON compatto e la scrittura avvengono in background.
    private func saveNow() {
        let snapshot = Persisted(stage: stage, objects: objects, ambientLevel: ambientLevel, beamMaster: beamMaster, spotLevel: spotLevel)
        let url = fileURL
        Self.saveQueue.async {
            if let d = try? JSONEncoder().encode(snapshot) {
                try? d.write(to: url, options: .atomic)
            }
        }
    }
}
