import Foundation

/// Plan du sol aspiré : une grille de cases centrée sur le repère de la pièce.
/// Chaque case compte ses passages : jaune dès qu'elle est touchée, verte au nombre de passages voulu.
/// Rester sous la brosse compte aussi : chaque `stay` secondes sur place vaut un passage de plus.
public struct Trail {
    public static let cell = 0.05, size = 320          // 16 m x 16 m
    /// Profondeur de l'embout (m) : la bande de sol sous la brosse à chaque instant.
    public static let depth = 0.08
    /// Valeur de `cells` : 1 touchée (jaune), `enough` assez aspirée (verte).
    public static let enough: UInt8 = 2
    /// Temps sans brosse qui sépare deux passages, et temps sur place qui vaut un passage (s).
    public static let gap: Float = 0.35, stay: Float = 0.6
    /// Passages nécessaires pour qu'une case soit verte.
    public var needed = 2
    public private(set) var cells = [UInt8](repeating: 0, count: size * size)
    /// Passages comptés par case.
    public private(set) var passes = [UInt8](repeating: 0, count: size * size)
    private var last = [Float](repeating: -1e9, count: size * size), since = [Float](repeating: -1e9, count: size * size)
    private var stamp = [Int32](repeating: 0, count: size * size), tick: Int32 = 0
    /// Cases touchées, et assez aspirées.
    public private(set) var count = 0, done = 0
    /// Cases extrêmes peintes : x min, z min, x max, z max.
    public private(set) var box: (Int, Int, Int, Int)?
    public private(set) var overflow = false
    public init(needed: Int = 2) { self.needed = max(1, needed) }
    public var area: Double { Double(count) * Self.cell * Self.cell }
    public var doneArea: Double { Double(done) * Self.cell * Self.cell }
    public static func index(_ x: Double, _ z: Double) -> Int? {
        let ix = Int((x / cell).rounded(.down)) + size / 2, iz = Int((z / cell).rounded(.down)) + size / 2
        return ix >= 0 && iz >= 0 && ix < size && iz < size ? iz * size + ix : nil
    }

    /// L'embout est passé de `a` à `b` à l'instant `time` (s) : le sol balayé, plus celui sous la brosse en `b`, est aspiré.
    /// `counts` faux (trop vite) : le sol est touché (jaune) sans que le passage compte. Sans `time`, chaque appel est un passage.
    public mutating func paint(from a: V3, to b: V3, dx: Double, dz: Double, width: Double, time: Double? = nil, counts: Bool = true) {
        tick &+= 1
        let now = Float(time ?? Double(tick)), half = width / 2, fine = Self.cell * 0.5
        let steps = max(1, Int((a.flat(to: b) / fine).rounded(.up))), bars = max(1, Int((width / fine).rounded(.up)))
        let deep = max(1, Int((Self.depth / fine).rounded(.up))), fx = -dz, fz = dx       // vers l'avant de la brosse
        var greened: [Int] = []
        for i in 0...steps {
            let t = Double(i) / Double(steps), x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t
            for j in 0...bars { let o = -half + width * Double(j) / Double(bars); mark(x + dx * o, z + dz * o, now, counts, &greened) }
        }
        for k in 0...deep {
            let f = -Self.depth / 2 + Self.depth * Double(k) / Double(deep)
            for j in 0...bars { let o = -half + width * Double(j) / Double(bars); mark(b.x + dx * o + fx * f, b.z + dz * o + fz * f, now, counts, &greened) }
        }
        fillHoles(around: greened)
    }
    private mutating func mark(_ x: Double, _ z: Double, _ now: Float, _ counts: Bool, _ greened: inout [Int]) {
        guard let i = Self.index(x, z) else { overflow = true; return }
        guard stamp[i] != tick else { return }
        stamp[i] = tick
        if cells[i] == 0 { touch(i) }
        guard counts else { return }
        if now - last[i] > Self.gap { passes[i] = passes[i] &+ 1; since[i] = now }      // nouveau passage
        else if now - since[i] >= Self.stay { passes[i] = passes[i] &+ 1; since[i] = now } // resté sur place
        last[i] = now
        if cells[i] < Self.enough, Int(passes[i]) >= needed { green(i); greened.append(i) }
    }
    private mutating func touch(_ i: Int) {
        cells[i] = 1; count += 1
        let ix = i % Self.size, iz = i / Self.size
        if let b = box { box = (min(b.0, ix), min(b.1, iz), max(b.2, ix), max(b.3, iz)) } else { box = (ix, iz, ix, iz) }
    }
    private mutating func green(_ i: Int) { if cells[i] == 0 { touch(i) }; cells[i] = Self.enough; done += 1 }
    /// Petits trous entre deux bandes vertes (dus au découpage en cases) : une case jaune entourée de vert (6 voisines sur 8),
    /// ou une case vide entourée de vert (7 sur 8), passe au vert.
    private mutating func fillHoles(around list: [Int]) {
        var seen = Set<Int>()
        for i in list {
            let ix = i % Self.size, iz = i / Self.size
            for oz in -1...1 { for ox in -1...1 where ox != 0 || oz != 0 {
                let nx = ix + ox, nz = iz + oz
                guard nx > 0, nz > 0, nx < Self.size - 1, nz < Self.size - 1 else { continue }
                let n = nz * Self.size + nx
                guard cells[n] < Self.enough, seen.insert(n).inserted else { continue }
                var g = 0
                for qz in -1...1 { for qx in -1...1 where qx != 0 || qz != 0 { if cells[(nz + qz) * Self.size + nx + qx] >= Self.enough { g += 1 } } }
                if g >= (cells[n] == 1 ? 6 : 7) { green(n) }
            } }
        }
    }
}
