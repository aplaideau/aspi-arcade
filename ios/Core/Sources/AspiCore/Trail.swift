import Foundation

/// Plan du sol aspiré : une grille de cases centrée sur le repère de la pièce.
/// Chaque case compte ses passages : un passage de plus quand l'embout y revient après s'en être éloigné.
public struct Trail {
    public static let cell = 0.05, size = 320          // 16 m x 16 m
    /// Écart minimal entre deux passages sur la même case (s) : rester sur place ne compte pas.
    public static let passGap = 0.6
    /// Passages nécessaires pour qu'une zone soit vraiment aspirée.
    public static let enough: UInt8 = 2
    /// Nombre de passages par case, 0 si jamais aspirée.
    public private(set) var cells = [UInt8](repeating: 0, count: size * size)
    private var last = [Float](repeating: 0, count: size * size)
    /// Cases passées au moins une fois, et au moins `enough` fois.
    public private(set) var count = 0, done = 0
    /// Cases extrêmes peintes : x min, z min, x max, z max.
    public private(set) var box: (Int, Int, Int, Int)?
    public private(set) var overflow = false
    public init() {}
    public var area: Double { Double(count) * Self.cell * Self.cell }
    public var doneArea: Double { Double(done) * Self.cell * Self.cell }

    /// Balaie la largeur de l'embout entre deux positions. (dx, dz) : sens de l'embout, de longueur 1. `time` en secondes.
    public mutating func paint(from a: V3, to b: V3, dx: Double, dz: Double, width: Double, time: Double = 0) {
        let half = width / 2, fine = Self.cell * 0.5
        let steps = max(1, Int((a.flat(to: b) / fine).rounded(.up))), bars = max(1, Int((width / fine).rounded(.up)))
        for i in 0...steps {
            let t = Double(i) / Double(steps), x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t
            for j in 0...bars {
                let o = -half + width * Double(j) / Double(bars)
                mark(x + dx * o, z + dz * o, Float(time))
            }
        }
    }
    private mutating func mark(_ x: Double, _ z: Double, _ t: Float) {
        let ix = Int((x / Self.cell).rounded(.down)) + Self.size / 2, iz = Int((z / Self.cell).rounded(.down)) + Self.size / 2
        guard ix >= 0, iz >= 0, ix < Self.size, iz < Self.size else { overflow = true; return }
        let i = iz * Self.size + ix
        if cells[i] == 0 {
            cells[i] = 1; count += 1; last[i] = t
            if Self.enough <= 1 { done += 1 }
            if let b = box { box = (min(b.0, ix), min(b.1, iz), max(b.2, ix), max(b.3, iz)) } else { box = (ix, iz, ix, iz) }
        } else {
            if t - last[i] > Float(Self.passGap), cells[i] < 255 { cells[i] += 1; if cells[i] == Self.enough { done += 1 } }
            last[i] = t
        }
    }
}
