import Foundation

/// Repères d'ARKit : mètres, y vers le haut, la caméra regarde vers -z. Image : u vers la droite, v vers le bas.
public struct V3: Equatable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func + (a: V3, b: V3) -> V3 { V3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: V3, b: V3) -> V3 { V3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: V3, k: Double) -> V3 { V3(a.x * k, a.y * k, a.z * k) }
    public func dot(_ b: V3) -> Double { x * b.x + y * b.y + z * b.z }
    /// Distance au sol, sans la hauteur.
    public func flat(to b: V3) -> Double { hypot(x - b.x, z - b.z) }
}

public struct Pt: Equatable {
    public var u, v: Double
    public init(_ u: Double, _ v: Double) { self.u = u; self.v = v }
    public func distance(to b: Pt) -> Double { hypot(u - b.u, v - b.v) }
}

/// Position et axes de la caméra dans la pièce.
public struct Pose {
    public var right, up, back, p: V3
    public init(right: V3, up: V3, back: V3, p: V3) { self.right = right; self.up = up; self.back = back; self.p = p }
}

/// Optique, en pixels de la petite image analysée.
public struct Lens {
    public var fx, fy, cx, cy: Double
    public init(fx: Double, fy: Double, cx: Double, cy: Double) { self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy }

    /// Point de l'image → point du sol. nil si on ne vise pas le sol, ou s'il est trop loin.
    public func floorHit(_ q: Pt, _ c: Pose, floorY: Double) -> V3? {
        let a = (q.u - cx) / fx, b = -(q.v - cy) / fy
        let d = c.right * a + c.up * b - c.back
        guard d.y < -0.05 else { return nil }
        let s = (floorY - c.p.y) / d.y
        guard s > 0, s < 8 else { return nil }
        let h = c.p + d * s
        return V3(h.x, floorY, h.z)
    }
    /// Point de la pièce → point de l'image. nil s'il est derrière la caméra.
    public func project(_ w: V3, _ c: Pose) -> Pt? {
        let r = w - c.p, depth = -r.dot(c.back)
        guard depth > 0.05 else { return nil }
        return Pt(cx + fx * r.dot(c.right) / depth, cy - fy * r.dot(c.up) / depth)
    }
}

extension V3 {
    /// Point de la pièce vu dans le repère d'une pièce enregistrée : origine et rotation autour de la verticale.
    /// Même convention que SceneKit (eulerAngles.y = yaw).
    public func inRoom(origin o: V3, yaw: Double) -> V3 {
        let d = self - o, c = cos(yaw), s = sin(yaw)
        return V3(d.x * c - d.z * s, d.y, d.x * s + d.z * c)
    }
}
