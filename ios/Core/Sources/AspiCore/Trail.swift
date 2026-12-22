import Foundation

/// Plan du sol aspiré : une grille de cases centrée sur le repère de la pièce.
/// Chaque case accumule son temps d'aspiration : jaune dès qu'elle est touchée, verte quand elle a été aspirée assez longtemps.
public struct Trail {
    public static let cell = 0.05, size = 320          // 16 m x 16 m
    /// Profondeur de l'embout (m) : la bande de sol sous la brosse à chaque instant.
    public static let depth = 0.08
    /// Valeur de `cells` : 1 touchée (jaune), `enough` assez aspirée (verte).
    public static let enough: UInt8 = 2
    /// Temps d'aspiration nécessaire pour qu'une case soit verte (s).
    public var needed = 0.5
    public private(set) var cells = [UInt8](repeating: 0, count: size * size)
    /// Temps d'aspiration accumulé par case (s).
    public private(set) var dose = [Float](repeating: 0, count: size * size)
    private var stamp = [Int32](repeating: 0, count: size * size), tick: Int32 = 0
    /// Cases touchées, et assez aspirées.
    public private(set) var count = 0, done = 0
    /// Cases extrêmes peintes : x min, z min, x max, z max.
    public private(set) var box: (Int, Int, Int, Int)?
    public private(set) var overflow = false
    public init(needed: Double = 0.5) { self.needed = needed }
    public var area: Double { Double(count) * Self.cell * Self.cell }
    public var doneArea: Double { Double(done) * Self.cell * Self.cell }

    /// L'embout est passé de `a` à `b` : le sol balayé, plus celui sous la brosse en `b`, reçoit `dose` secondes d'aspiration
    /// (une fois par appel et par case). (dx, dz) : sens de l'embout, de longueur 1. Sans `dose` : la moitié du temps nécessaire.
    public mutating func paint(from a: V3, to b: V3, dx: Double, dz: Double, width: Double, dose d: Double? = nil) {
        tick &+= 1
        let add = Float(d ?? needed / 2), half = width / 2, fine = Self.cell * 0.5
        let steps = max(1, Int((a.flat(to: b) / fine).rounded(.up))), bars = max(1, Int((width / fine).rounded(.up)))
        let deep = max(1, Int((Self.depth / fine).rounded(.up))), fx = -dz, fz = dx       // vers l'avant de la brosse
        for i in 0...steps {
            let t = Double(i) / Double(steps), x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t
            for j in 0...bars { let o = -half + width * Double(j) / Double(bars); mark(x + dx * o, z + dz * o, add) }
        }
        for k in 0...deep {
            let f = -Self.depth / 2 + Self.depth * Double(k) / Double(deep)
            for j in 0...bars { let o = -half + width * Double(j) / Double(bars); mark(b.x + dx * o + fx * f, b.z + dz * o + fz * f, add) }
        }
    }
    private mutating func mark(_ x: Double, _ z: Double, _ add: Float) {
        let ix = Int((x / Self.cell).rounded(.down)) + Self.size / 2, iz = Int((z / Self.cell).rounded(.down)) + Self.size / 2
        guard ix >= 0, iz >= 0, ix < Self.size, iz < Self.size else { overflow = true; return }
        let i = iz * Self.size + ix
        guard stamp[i] != tick else { return }
        stamp[i] = tick
        if cells[i] == 0 {
            cells[i] = 1; count += 1
            if let b = box { box = (min(b.0, ix), min(b.1, iz), max(b.2, ix), max(b.3, iz)) } else { box = (ix, iz, ix, iz) }
        }
        dose[i] += add
        if cells[i] < Self.enough, Double(dose[i]) >= needed - 1e-6 { cells[i] = Self.enough; done += 1 }
    }
}
