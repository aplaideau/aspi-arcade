import Foundation

/// Cagnotte des joueurs : les pièces d'or gagnées en partie, et les récompenses qu'on échange contre elles.
/// Un parent valide les parties (si l'option est active) et les demandes de récompense.
/// Tout est une liste d'opérations avec un identifiant et une révision, pour être partagée entre téléphones sans conflit.
public struct Wallet: Codable, Equatable {
    public enum Kind: String, Codable { case earn, spend }
    public enum Status: String, Codable { case pending, ok, refused }
    public struct Entry: Codable, Equatable, Identifiable {
        public var id: String
        public var kind: Kind
        public var who: String
        public var coins: Int
        /// Partie : nom de la pièce. Récompense : nom de la récompense.
        public var label: String
        public var date: Double
        public var status: Status
        /// Augmente à chaque changement : entre deux copies, la plus haute l'emporte.
        public var rev: Int
        public var room: String?, score: Int?, percent: Int?, duration: Double?
        public init(id: String = UUID().uuidString, kind: Kind, who: String, coins: Int, label: String, date: Double = Date().timeIntervalSince1970,
                    status: Status, rev: Int = 1, room: String? = nil, score: Int? = nil, percent: Int? = nil, duration: Double? = nil) {
            self.id = id; self.kind = kind; self.who = who; self.coins = coins; self.label = label; self.date = date; self.status = status; self.rev = rev
            self.room = room; self.score = score; self.percent = percent; self.duration = duration
        }
    }
    public struct Reward: Codable, Equatable, Identifiable {
        public var id: String, name: String, cost: Int
        public init(id: String = UUID().uuidString, name: String, cost: Int) { self.id = id; self.name = name; self.cost = max(1, cost) }
    }
    /// Réglages choisis par un parent, partagés dans la maison.
    public struct Settings: Codable, Equatable {
        public var rewards: [Reward]
        /// Les pièces d'une partie n'arrivent dans la cagnotte qu'après validation d'un parent.
        public var validateGames: Bool
        /// Code parent : sel et empreinte (jamais le code lui-même).
        public var pinSalt: String?, pinHash: String?
        public var updated: Double
        public static let starter = Settings(rewards: [Reward(name: "30 min d'écran en plus", cost: 50), Reward(name: "Choisir le dessert", cost: 80), Reward(name: "2 €", cost: 150)],
                                             validateGames: false, pinSalt: nil, pinHash: nil, updated: 0)
    }

    public private(set) var entries: [Entry] = []
    public var settings = Settings.starter
    public init() {}

    // MARK: Comptes

    /// Pièces disponibles : parties validées moins récompenses accordées ou demandées.
    public func balance(_ who: String) -> Int {
        entries.filter { $0.who == who }.reduce(0) { sum, e in
            switch (e.kind, e.status) {
            case (.earn, .ok): return sum + e.coins
            case (.spend, .ok), (.spend, .pending): return sum - e.coins
            default: return sum
            }
        }
    }
    /// Pièces gagnées qui attendent la validation d'un parent.
    public func waiting(_ who: String) -> Int { entries.filter { $0.who == who && $0.kind == .earn && $0.status == .pending }.reduce(0) { $0 + $1.coins } }
    public var players: [String] { Array(Set(entries.map(\.who))).sorted() }
    public var toValidate: [Entry] { entries.filter { $0.status == .pending }.sorted { $0.date > $1.date } }
    public func history(_ who: String) -> [Entry] { entries.filter { $0.who == who }.sorted { $0.date > $1.date } }

    // MARK: Opérations

    /// Une partie est finie : ses pièces d'or vont dans la cagnotte (ou attendent la validation).
    @discardableResult public mutating func earn(who: String, coins: Int, room: String, label: String, score: Int, percent: Int, duration: Double, id: String = UUID().uuidString) -> Entry? {
        guard coins > 0 else { return nil }
        let e = Entry(id: id, kind: .earn, who: who, coins: coins, label: label, status: settings.validateGames ? .pending : .ok, room: room, score: score, percent: percent, duration: duration)
        entries.append(e); return e
    }
    public enum Refusal: Error, Equatable { case notEnough, unknownReward }
    /// Un joueur demande une récompense : les pièces sont réservées jusqu'à la réponse d'un parent.
    @discardableResult public mutating func ask(_ rewardId: String, who: String) throws -> Entry {
        guard let r = settings.rewards.first(where: { $0.id == rewardId }) else { throw Refusal.unknownReward }
        guard balance(who) >= r.cost else { throw Refusal.notEnough }
        let e = Entry(kind: .spend, who: who, coins: r.cost, label: r.name, status: .pending)
        entries.append(e); return e
    }
    /// Échanger tout de suite des pièces contre une récompense (sans parent : c'est l'appli qui vérifie le solde).
    @discardableResult public mutating func redeem(_ rewardId: String, who: String) throws -> Entry {
        guard let r = settings.rewards.first(where: { $0.id == rewardId }) else { throw Refusal.unknownReward }
        guard balance(who) >= r.cost else { throw Refusal.notEnough }
        let e = Entry(kind: .spend, who: who, coins: r.cost, label: r.name, status: .ok)
        entries.append(e); return e
    }
    /// La partie a été jouée pour de vrai ? Sinon, la raison pour laquelle ses pièces ne vont pas dans la cagnotte.
    /// - duration : durée (s) ; green : surface rendue verte (m²) ; tracked : part du temps où l'embout était suivi (0…1) ; tooFast : part du temps trop vite (0…1).
    public static func check(duration: Double, green: Double, tracked: Double, tooFast: Double) -> String? {
        if duration < 60 { return "Partie trop courte (moins d'une minute)" }
        if green < 1 { return "Moins d'1 m² aspiré correctement" }
        if tracked < 0.5 { return "L'embout n'a pas été assez suivi par la caméra" }
        if tooFast > 0.5 { return "Trop souvent trop vite : la moitié du temps au-dessus de la limite" }
        return nil
    }
    /// Après une partie : la pièce de la maison où elle a eu lieu, une fois connue (nouvelle pièce enregistrée).
    public mutating func attach(_ id: String, room: String, label: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].room = room; entries[i].label = label; entries[i].rev += 1
    }
    /// Réponse d'un parent à une partie ou une demande.
    public mutating func decide(_ id: String, ok: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].status == .pending else { return }
        entries[i].status = ok ? .ok : .refused; entries[i].rev += 1
    }
    /// Plus de validation : les parties en attente sont créditées.
    public mutating func setValidate(_ on: Bool, now: Double = Date().timeIntervalSince1970) {
        settings.validateGames = on; settings.updated = now
        if !on { for i in entries.indices where entries[i].kind == .earn && entries[i].status == .pending { entries[i].status = .ok; entries[i].rev += 1 } }
    }
    public mutating func setRewards(_ r: [Reward], now: Double = Date().timeIntervalSince1970) { settings.rewards = r; settings.updated = now }

    // MARK: Code parent

    public var hasPin: Bool { settings.pinHash != nil }
    public mutating func setPin(_ pin: String, now: Double = Date().timeIntervalSince1970) {
        let salt = UUID().uuidString
        settings.pinSalt = salt; settings.pinHash = Self.hash(pin, salt); settings.updated = now
    }
    public func checkPin(_ pin: String) -> Bool { settings.pinSalt.map { Self.hash(pin, $0) == settings.pinHash } ?? false }
    static func hash(_ pin: String, _ salt: String) -> String {
        // Empreinte répétée : ralentit un essai de tous les codes à partir de l'empreinte
        var h = Array((salt + ":" + pin).utf8)
        for _ in 0..<20_000 { h = SHA256.digest(h) }
        return h.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Partage

    /// Fusion avec la cagnotte d'un autre téléphone : par opération, la révision la plus haute ; pour les réglages, les plus récents.
    public mutating func merge(entries other: [Entry], settings s: Settings?) -> Bool {
        var changed = false
        var byId = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in other {
            if let i = byId[e.id] { if e.rev > entries[i].rev { entries[i] = e; changed = true } }
            else { entries.append(e); byId[e.id] = entries.count - 1; changed = true }
        }
        if let s, s.updated > settings.updated { settings = s; changed = true }
        return changed
    }
}

/// SHA-256 sans dépendance (le cœur du jeu reste testable hors iPhone).
enum SHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    static func digest(_ msg: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var m = msg; let bits = UInt64(msg.count) * 8
        m.append(0x80); while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8((bits >> (UInt64(i) * 8)) & 0xff)) }
        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        var w = [UInt32](repeating: 0, count: 64)
        for c in stride(from: 0, to: m.count, by: 64) {
            for i in 0..<16 { w[i] = UInt32(m[c + 4 * i]) << 24 | UInt32(m[c + 4 * i + 1]) << 16 | UInt32(m[c + 4 * i + 2]) << 8 | UInt32(m[c + 4 * i + 3]) }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3), s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], cc = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let t1 = hh &+ (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) &+ ((e & f) ^ (~e & g)) &+ k[i] &+ w[i]
                let t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) &+ ((a & b) ^ (a & cc) ^ (b & cc))
                hh = g; g = f; f = e; e = d &+ t1; d = cc; cc = b; b = a; a = t1 &+ t2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ cc; h[3] = h[3] &+ d; h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        return h.flatMap { v in (0..<4).map { UInt8((v >> (24 - 8 * UInt32($0))) & 0xff) } }
    }
}
