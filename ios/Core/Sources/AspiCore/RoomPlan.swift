import Foundation

/// Une pièce enregistrée : pour chaque case du sol, le jour où elle a été aspirée pour la dernière fois.
/// Le plan est dans le repère de la pièce, celui de la toute première partie.
public struct RoomPlan: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var created: Double
    /// Sens de l'embout au départ de la toute première partie, dans le repère de la pièce (pour se recaler à la main).
    public var startDir: Double
    public var sessions = 0
    /// Dernier jour où la pièce a été jouée, même sans zone assez aspirée.
    public var lastPlayed: Int32?
    /// Temps de la première partie complète (Découverte), puis meilleur temps pour faire toute la pièce (s).
    public var refTime: Double?, bestTime: Double?
    /// Dernière modification (s depuis 1970), pour savoir quel nom garder quand deux téléphones fusionnent leurs plans.
    public var updated: Double?
    public private(set) var cells: [Int32] = []
    public private(set) var days: [Int32] = []

    public static let forgetAfter: Int32 = 7
    public init(id: String = UUID().uuidString, name: String, created: Double, startDir: Double) {
        self.id = id; self.name = name; self.created = created; self.startDir = startDir
    }
    /// Numéro du jour, à l'heure locale.
    public static func day(_ date: Date, zone: TimeZone = .current) -> Int32 {
        Int32(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86400).rounded(.down))
    }
    public var lastDay: Int32? { lastPlayed ?? days.filter { $0 != Self.onceOnly }.max() }

    /// Une valeur par case de la grille, 0 si jamais aspirée.
    public func dense() -> [Int32] {
        var d = [Int32](repeating: 0, count: Trail.size * Trail.size)
        for (k, i) in cells.enumerated() where i >= 0 && Int(i) < d.count { d[Int(i)] = days[k] }
        return d
    }
    /// Jour fictif très ancien : sol connu mais passé une seule fois, donc à refaire.
    public static let onceOnly: Int32 = 1
    /// Ajoute une partie au plan. Une case n'est datée que si elle a eu assez de passages.
    public mutating func merge(_ trail: Trail, day: Int32) {
        var d = dense()
        for i in 0..<d.count where trail.cells[i] != 0 {
            if trail.cells[i] >= Trail.enough { d[i] = day } else if d[i] == 0 { d[i] = Self.onceOnly }
        }
        cells = []; days = []
        for i in 0..<d.count where d[i] != 0 { cells.append(Int32(i)); days.append(d[i]) }
        sessions += 1; lastPlayed = max(lastPlayed ?? day, day)
    }

    /// Fusion avec le plan de la même pièce venu d'un autre téléphone : pour chaque case, la date la plus récente.
    /// Le temps de référence de la toute première découverte reste ; le meilleur temps est le plus court. (Même logique que le serveur.)
    public func merged(with o: RoomPlan) -> RoomPlan {
        var d = dense(); let e = o.dense()
        for i in 0..<d.count where e[i] > d[i] { d[i] = e[i] }
        var p = (o.updated ?? 0) >= (updated ?? 0) ? o : self
        p.id = id
        p.created = min(created, o.created); p.startDir = created <= o.created ? startDir : o.startDir
        p.sessions = max(sessions, o.sessions)
        p.lastPlayed = [lastPlayed, o.lastPlayed].compactMap { $0 }.max()
        p.refTime = refTime ?? o.refTime
        p.bestTime = [bestTime, o.bestTime].compactMap { $0 }.min()
        p.updated = [updated, o.updated].compactMap { $0 }.max()
        p.cells = []; p.days = []
        for i in 0..<d.count where d[i] != 0 { p.cells.append(Int32(i)); p.days.append(d[i]) }
        return p
    }

    public enum Mark: UInt8 { case none = 0, today, recent, forgotten, once }
    public struct Summary: Equatable {
        public let known, today, recent, forgotten: Int
        /// Passé une seule fois aujourd'hui : à repasser.
        public var once = 0
        /// Part du sol déjà connu qui a été aspirée aujourd'hui.
        public var percent: Int { known == 0 ? 0 : Int((Double(today) / Double(known) * 100).rounded()) }
        public static func area(_ cells: Int) -> Double { Double(cells) * Trail.cell * Trail.cell }
    }
    /// État de chaque case, en mêlant le plan enregistré (`days`, de `dense()`) et la partie en cours.
    public static func classify(days: [Int32], trail: Trail?, today: Int32) -> (grid: [UInt8], summary: Summary, box: (Int, Int, Int, Int)?) {
        let n = Trail.size * Trail.size, has = days.count == n
        var grid = [UInt8](repeating: 0, count: n), k = 0, t = 0, r = 0, f = 0, o = 0
        var x0 = Int.max, z0 = Int.max, x1 = -1, z1 = -1
        for i in 0..<n {
            let d = has ? days[i] : 0, n = trail?.cells[i] ?? 0
            let m: Mark = n >= Trail.enough || (d != 0 && d >= today) ? .today : n > 0 ? .once : d == 0 ? .none : today - d >= forgetAfter ? .forgotten : .recent
            guard m != .none else { continue }
            grid[i] = m.rawValue; k += 1
            switch m { case .today: t += 1; case .recent: r += 1; case .once: o += 1; default: f += 1 }
            let x = i % Trail.size, z = i / Trail.size
            x0 = min(x0, x); x1 = max(x1, x); z0 = min(z0, z); z1 = max(z1, z)
        }
        var sm = Summary(known: k, today: t, recent: r, forgotten: f); sm.once = o
        return (grid, sm, x1 < 0 ? nil : (x0, z0, x1, z1))
    }
}
