import Foundation

/// Petite image couleur, 3 octets par pixel.
public struct SmallImage {
    public let w, h: Int
    public var px: [UInt8]
    public init(w: Int, h: Int, px: [UInt8]) { self.w = w; self.h = h; self.px = px }
}

/// Retrouve l'embout d'une image à l'autre, autour de sa dernière position.
/// Les points qui changent tout le temps (le sol qui défile) comptent peu, ceux qui restent pareils (l'embout) comptent beaucoup.
public struct NozzleTracker {
    struct Sample { var a, b: Double; var c0: (Double, Double, Double); var c: (Double, Double, Double); var v = 12.0; var w = 1.0 / 18 }
    var pts: [Sample] = []
    var gu = 0, gv = 0, base = 5.0, sep = 4
    var candidate: (Int, Int)?
    public private(set) var center: Pt
    /// Rotation de l'embout à l'image depuis le calage (téléphone qui tourne dans la main).
    public private(set) var angle = 0.0
    public private(set) var ok = true
    public private(set) var misses = 0

    /// `half` : du milieu de l'embout vers un de ses bouts, en pixels.
    public init?(image: SmallImage, center: Pt, half: Pt) {
        self.center = center
        let len = hypot(half.u, half.v); guard len > 3 else { return nil }
        let hw = min(60, max(8, len * 1.3)), hh = min(24, max(7, hw * 0.4)), ux = half.u / len, uy = half.v / len
        gu = Int(center.u.rounded()); gv = Int(center.v.rounded()); sep = max(4, Int(hh * 0.5))
        let su = max(1, hw / 11), sv = max(1, hh / 7)
        for v in stride(from: -hh, through: hh, by: sv) { for u in stride(from: -hw, through: hw, by: su) {
            let a = u * ux - v * uy, b = u * uy + v * ux
            let x = gu + Int(a.rounded()), y = gv + Int(b.rounded())
            guard x >= 0, y >= 0, x < image.w, y < image.h else { continue }
            let i = (y * image.w + x) * 3, c = (Double(image.px[i]), Double(image.px[i + 1]), Double(image.px[i + 2]))
            pts.append(Sample(a: a, b: b, c0: c, c: c))
        } }
        guard pts.count > 60 else { return nil }
    }

    /// `scale` : taille attendue de l'embout à l'image par rapport au calage (téléphone plus haut ou plus bas).
    public mutating func update(_ im: SmallImage, scale: Double) {
        let all = pts.reduce(0) { $0 + $1.w }
        func shape(_ ang: Double) -> [(Int, Int)] {
            let c = cos(ang) * scale, s = sin(ang) * scale
            return pts.map { (Int(($0.a * c - $0.b * s).rounded()), Int(($0.a * s + $0.b * c).rounded())) }
        }
        let pts = self.pts, W = im.w, H = im.h
        let result: (best: (u: Int, v: Int, c: Double), second: Double, angle: Double, shape: [(Int, Int)], sub: (Double, Double)) = im.px.withUnsafeBufferPointer { px in
            pts.withUnsafeBufferPointer { ps in
                func cost(_ u: Int, _ v: Int, _ sh: UnsafeBufferPointer<(Int, Int)>) -> Double {
                    var sw = 0.0, m = 0.0
                    for k in 0..<ps.count {
                        let x = u + sh[k].0, y = v + sh[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
                        let i = (y * W + x) * 3, p = ps[k]; sw += p.w; m += p.w * (Double(px[i]) - p.c.0)
                    }
                    if sw < all * 0.55 { return 1000 }
                    m = m / sw * 0.6                          // tolère un changement d'éclairage (luminance seule)
                    var s = 0.0
                    for k in 0..<ps.count {
                        let x = u + sh[k].0, y = v + sh[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
                        let i = (y * W + x) * 3, p = ps[k]
                        s += p.w * (abs(Double(px[i]) - p.c.0 - m) + abs(Double(px[i + 1]) - p.c.1) + abs(Double(px[i + 2]) - p.c.2))
                    }
                    return s / sw / 3
                }
                let sh0 = shape(angle)
                return sh0.withUnsafeBufferPointer { sh in
                    let lost = misses > 8, S = lost ? 30 : 13, st = lost ? 2 : 1
                    var all: [(Int, Int, Double)] = [], best = (u: gu, v: gv, c: 1e9), bestS = 1e9
                    for dv in stride(from: -S, through: S, by: st) { for du in stride(from: -S, through: S, by: st) {
                        let c = cost(gu + du, gv + dv, sh); all.append((gu + du, gv + dv, c))
                        let q = c + hypot(Double(du), Double(dv)) * 0.03; if q < bestS { bestS = q; best = (gu + du, gv + dv, c) }
                    } }
                    var second = 1e9
                    for q in all where max(abs(q.0 - best.u), abs(q.1 - best.v)) >= sep { second = min(second, q.2) }
                    // Le téléphone a-t-il un peu tourné ?
                    var ang = angle, shp = sh0
                    for d in [-0.06, 0.06, -0.025, 0.025] {
                        let t = shape(angle + d), c = t.withUnsafeBufferPointer { cost(best.u, best.v, $0) }
                        if c < best.c * 0.97 { best.c = c; ang = angle + d; shp = t }
                    }
                    func sub(_ a: Double, _ b: Double, _ c: Double) -> Double {
                        let q = a - 2 * b + c; return q > 1e-6 && a < 999 && c < 999 ? max(-0.5, min(0.5, (a - c) / (2 * q))) : 0
                    }
                    let off = shp.withUnsafeBufferPointer { s in
                        (sub(cost(best.u - 1, best.v, s), best.c, cost(best.u + 1, best.v, s)), sub(cost(best.u, best.v - 1, s), best.c, cost(best.u, best.v + 1, s)))
                    }
                    return (best, second, ang, shp, off)
                }
            }
        }
        let best = result.best
        var good = best.c < max(14, base * 2.2) && result.second - best.c > max(1.0, best.c * 0.1)
        if good, hypot(Double(best.u - gu), Double(best.v - gv)) > 10 {      // grand saut : on attend une confirmation
            if let c = candidate, hypot(Double(c.0 - best.u), Double(c.1 - best.v)) <= 5 {} else { good = false }
            candidate = (best.u, best.v)
        } else if good { candidate = nil }
        ok = good
        guard good else { misses += 1; return }
        misses = 0; base += (best.c - base) * 0.05; angle = result.angle; gu = best.u; gv = best.v
        center = Pt(Double(gu) + result.sub.0, Double(gv) + result.sub.1)
        for k in self.pts.indices {
            let x = gu + result.shape[k].0, y = gv + result.shape[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
            let i = (y * W + x) * 3, q = (Double(im.px[i]), Double(im.px[i + 1]), Double(im.px[i + 2]))
            var p = self.pts[k]
            p.v += ((abs(q.0 - p.c.0) + abs(q.1 - p.c.1) + abs(q.2 - p.c.2)) / 3 - p.v) * 0.04; p.w = 1 / (6 + p.v)
            // S'adapte lentement, mais reste ancré à l'apparence du départ
            p.c.0 += (0.5 * p.c0.0 + 0.5 * q.0 - p.c.0) * 0.03; p.c.1 += (0.5 * p.c0.1 + 0.5 * q.1 - p.c.1) * 0.03; p.c.2 += (0.5 * p.c0.2 + 0.5 * q.2 - p.c.2) * 0.03
            self.pts[k] = p
        }
    }
}
