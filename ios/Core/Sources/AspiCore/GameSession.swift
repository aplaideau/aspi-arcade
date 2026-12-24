import Foundation

/// Hasard reproductible (pour les tests).
public struct Dice {
    private var s: UInt64
    public init(_ seed: UInt64) { s = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> Double {
        s &+= 0x9E3779B97F4A7C15; var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    public mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}


/// Une partie d'Aspi Arcade : pièces d'or à faire passer au vert, combo, pièce géante, monstre de poussière, boss final.
/// Tout est dans le repère de la pièce. Une case compte comme « verte » quand elle a été assez aspirée.
public struct GameSession {
    public struct Item {
        public enum Kind: Equatable { case coin, giant, monster, boss }
        public let id: Int, kind: Kind, x: Double, z: Double, radius: Double, value: Int, life: Double
        public internal(set) var age = 0.0, progress = 0.0
        public var fading: Bool { life - age < 3 }
    }
    public enum Event: Equatable {
        case coin(points: Int, value: Int), giant(points: Int), spawnGiant, monster, monsterDown(points: Int), escaped
        case bossStart, bossWin(total: Int), bossFail, multUp(Int), comboLost, timeBonus(points: Int, saved: Double), end
    }
    public static let maxMult = 8, comboStep = 6.0, idleLimit = 3.0, fastLimit = 1.0, bossTime = 30.0, maxCoins = 6

    /// nil : jusqu'à ce que la pièce soit faite (au plus 15 min, ou deux fois le temps de référence).
    public let duration: Double?
    /// Découverte : première fois dans la pièce, sans chrono ni boss ; c'est le joueur qui dit quand elle est finie.
    public let discover: Bool
    /// Temps mis la première fois (ou record) pour faire toute la pièce : le battre rapporte un bonus.
    public let refTime: Double?
    public static let bonusPerSecond = 20
    public private(set) var elapsed = 0.0, score = 0, coins = 0, mult = 1, combo = 0.0
    public private(set) var items: [Item] = []
    public private(set) var bossDone = false, bossWon = false, over = false
    private var dice: Dice, nextId = 0, lastDone = 0, idle = 0.0, fast = 0.0, nextSpecial = 25.0, specialNo = 0, nextCoin = 0.0
    public private(set) var bonus = 0
    public init(duration: Double?, discover: Bool = false, refTime: Double? = nil, seed: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)) {
        self.duration = discover ? nil : duration; self.discover = discover; self.refTime = refTime; dice = Dice(seed)
    }
    /// Pièce entière jusqu'à 100 % : temps maximum.
    var cap: Double { discover ? 3600 : max(900, (refTime ?? 0) * 2) }
    public var left: Double? { duration.map { max(0, $0 - elapsed) } }
    public var boss: Item? { items.first { $0.kind == .boss } }

    static func green(_ i: Int, _ trail: Trail, _ days: [Int32], _ today: Int32) -> Bool {
        trail.cells[i] >= Trail.enough || (days.count == trail.cells.count && days[i] >= today)
    }
    /// Part verte d'un disque du sol.
    static func fraction(_ x: Double, _ z: Double, _ r: Double, _ trail: Trail, _ days: [Int32], _ today: Int32) -> Double {
        let c = Trail.cell, n = Int((r / c).rounded(.up)); var all = 0, ok = 0
        for j in -n...n { for i in -n...n {
            let px = x + Double(i) * c, pz = z + Double(j) * c
            guard hypot(px - x, pz - z) <= r, let k = Trail.index(px, pz) else { continue }
            all += 1; if green(k, trail, days, today) { ok += 1 }
        } }
        return all == 0 ? 0 : Double(ok) / Double(all)
    }
    /// Zone à refaire : oubliée depuis longtemps, ou passée une seule fois.
    static func neglected(_ i: Int, _ days: [Int32], _ today: Int32) -> Bool {
        guard days.count > i, days[i] != 0 else { return false }
        return days[i] == RoomPlan.onceOnly || today - days[i] >= RoomPlan.forgetAfter
    }

    /// Cherche une place libre et pas encore verte, de préférence sur une zone à refaire.
    mutating func spot(near n: V3, radius: Double, from a: Double, to b: Double, neglectedFirst: Bool, trail: Trail, days: [Int32], today: Int32, yellow: Bool = false) -> (Double, Double, Bool)? {
        var best: (Double, Double, Bool)?, bestScore = -1.0
        for _ in 0..<40 {
            let ang = dice.range(0, 2 * .pi), d = dice.range(a, b), x = n.x + cos(ang) * d, z = n.z + sin(ang) * d
            guard let k = Trail.index(x, z), !Self.green(k, trail, days, today) else { continue }
            guard Self.fraction(x, z, radius, trail, days, today) < 0.3 else { continue }
            guard items.allSatisfy({ hypot($0.x - x, $0.z - z) > $0.radius + radius + 0.1 }) else { continue }
            let neg = Self.neglected(k, days, today), yel = trail.cells[k] == 1
            let s = dice.next() + (neglectedFirst && neg ? 2 : 0) + (yellow && yel ? 3 : 0)
            if s > bestScore { bestScore = s; best = (x, z, neg) }
        }
        return best
    }
    mutating func add(_ kind: Item.Kind, _ x: Double, _ z: Double, radius: Double, value: Int, life: Double) {
        nextId += 1; items.append(Item(id: nextId, kind: kind, x: x, z: z, radius: radius, value: value, life: life))
    }

    /// À chaque image. `nozzle` : position de l'embout dans le repère de la pièce. `paused` : position perdue, le temps s'arrête.
    /// `percent` : part du sol connu déjà verte aujourd'hui (pour le mode « jusqu'à 100 % »).
    public mutating func frame(dt: Double, trail: Trail, days: [Int32], today: Int32, nozzle: V3?, tooFast: Bool, paused: Bool, percent: Int = 0) -> [Event] {
        guard !over, !paused, dt > 0, let n = nozzle else { return [] }
        var ev: [Event] = []
        elapsed += dt

        // Points pour chaque case qui passe au vert, et combo
        let fresh = max(0, trail.done - lastDone); lastDone = trail.done
        score += fresh * mult
        if fresh > 0 { idle = 0 } else { idle += dt }
        if idle < 1.5 { combo += dt }                    // le combo monte tant qu'il continue à faire du vert
        fast = tooFast ? fast + dt : 0
        if mult > 1, idle > Self.idleLimit || fast > Self.fastLimit { mult = 1; combo = 0; ev.append(.comboLost) }
        if idle > Self.idleLimit || fast > Self.fastLimit { combo = 0 }
        if combo >= Self.comboStep, mult < Self.maxMult { mult += 1; combo = 0; ev.append(.multUp(mult)) }

        // Objets : gagnés quand leur sol est vert, sinon ils finissent par partir
        var keep: [Item] = []
        for var it in items {
            it.age += dt
            it.progress = Self.fraction(it.x, it.z, it.radius, trail, days, today)
            let need = it.kind == .coin || it.kind == .giant ? 0.8 : 0.85
            if it.progress >= need {
                switch it.kind {
                case .coin: let p = it.value * 10 * mult; score += p; coins += it.value; ev.append(.coin(points: p, value: it.value))
                case .giant: let p = it.value * 10 * mult; score += p; coins += it.value; ev.append(.giant(points: p))
                case .monster: let p = 200 * mult; score += p; coins += 5; ev.append(.monsterDown(points: p))
                case .boss: score += 500 * mult; score *= 2; bossWon = true; ev.append(.bossWin(total: score))
                }
                continue
            }
            if it.age >= it.life {
                if it.kind == .monster || it.kind == .giant { ev.append(.escaped) }
                if it.kind == .boss { ev.append(.bossFail) }
                continue
            }
            keep.append(it)
        }
        items = keep

        // Nouvelles pièces
        nextCoin -= dt
        let bossOn = boss != nil
        if nextCoin <= 0, !bossOn, items.filter({ $0.kind == .coin }).count < Self.maxCoins {
            nextCoin = 0.6
            if let s = spot(near: n, radius: 0.07, from: 0.35, to: 1.6, neglectedFirst: true, trail: trail, days: days, today: today) {
                add(.coin, s.0, s.1, radius: 0.07, value: s.2 ? 3 : 1, life: 25)
            }
        }
        // Surprises : pièce géante et monstre, en alternance
        let room = discover || (duration.map { $0 - elapsed > Self.bossTime + 20 } ?? (percent < 80))
        if elapsed >= nextSpecial, !bossOn, room, !items.contains(where: { $0.kind == .giant || $0.kind == .monster }) {
            specialNo += 1; nextSpecial = elapsed + 35
            if specialNo % 2 == 1, let s = spot(near: n, radius: 0.12, from: 0.6, to: 1.8, neglectedFirst: true, trail: trail, days: days, today: today) {
                add(.giant, s.0, s.1, radius: 0.12, value: 15, life: 20); ev.append(.spawnGiant)
            } else if let s = spot(near: n, radius: 0.25, from: 0.4, to: 1.5, neglectedFirst: true, trail: trail, days: days, today: today, yellow: true) {
                add(.monster, s.0, s.1, radius: 0.25, value: 0, life: 25); ev.append(.monster)
            }
        }
        // Boss : les 30 dernières secondes, ou à 85 % de la pièce
        let bossTime = duration.map { $0 - elapsed <= Self.bossTime } ?? (percent >= 85)
        if !discover, !bossDone, bossTime {
            let before = items
            items.removeAll { $0.kind == .coin }
            if let s = spot(near: n, radius: 0.45, from: 0.6, to: 1.4, neglectedFirst: true, trail: trail, days: days, today: today) {
                bossDone = true
                add(.boss, s.0, s.1, radius: 0.45, value: 0, life: duration == nil ? 60 : Self.bossTime + 5); ev.append(.bossStart)
            } else { items = before }
        }

        // Fin
        let timeUp = duration.map { elapsed >= $0 } ?? ((!discover && percent >= 100) || elapsed >= cap)
        let bossPending = duration == nil && boss != nil
        if timeUp || (!discover && duration == nil && bossDone && !bossPending && percent >= 85 && elapsed > 5) {
            // Pièce finie plus vite que le temps de référence : bonus
            if !discover, duration == nil, percent >= 100, let ref = refTime, elapsed < ref {
                bonus = Int((ref - elapsed).rounded()) * Self.bonusPerSecond * mult; score += bonus; ev.append(.timeBonus(points: bonus, saved: ref - elapsed))
            }
            if let b = boss, b.progress < 0.85 { ev.append(.bossFail) }
            items = []; over = true; ev.append(.end)
        }
        return ev
    }
}

/// Une partie terminée, pour le classement.
public struct GameRecord: Codable, Equatable {
    /// Identifiant unique, pour partager les scores entre téléphones sans doublon.
    public var id: String?
    public var who: String, room: String, score: Int, coins: Int, date: Double, duration: Double, boss: Bool
    public init(id: String? = UUID().uuidString, who: String, room: String, score: Int, coins: Int, date: Double, duration: Double, boss: Bool) {
        self.id = id; self.who = who; self.room = room; self.score = score; self.coins = coins; self.date = date; self.duration = duration; self.boss = boss
    }
}
