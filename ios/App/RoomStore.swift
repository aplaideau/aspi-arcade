import ARKit
import AspiCore

/// Les pièces enregistrées, dans le téléphone : le plan (plan.json) et la carte visuelle d'ARKit qui sert à les reconnaître.
final class RoomStore {
    private let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pieces", isDirectory: true)
    private func folder(_ p: RoomPlan) -> URL { dir.appendingPathComponent(p.id, isDirectory: true) }

    func list() -> [RoomPlan] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { u in (try? Data(contentsOf: u.appendingPathComponent("plan.json"))).flatMap { try? JSONDecoder().decode(RoomPlan.self, from: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// `map` nil : on garde la carte déjà enregistrée.
    func save(_ p: RoomPlan, map: ARWorldMap?) throws {
        let d = folder(p)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        if let m = map { try NSKeyedArchiver.archivedData(withRootObject: m, requiringSecureCoding: true).write(to: d.appendingPathComponent("carte.arworldmap"), options: .atomic) }
        try JSONEncoder().encode(p).write(to: d.appendingPathComponent("plan.json"), options: .atomic)
    }
    func map(_ p: RoomPlan) -> ARWorldMap? {
        guard let data = try? Data(contentsOf: folder(p).appendingPathComponent("carte.arworldmap")) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }
    func delete(_ p: RoomPlan) { try? FileManager.default.removeItem(at: folder(p)) }
}
