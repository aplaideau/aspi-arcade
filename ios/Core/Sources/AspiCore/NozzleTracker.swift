import Foundation

/// Petite image couleur, 3 octets par pixel : luminance, puis deux canaux de couleur.
public struct SmallImage {
    public let w, h: Int
    public var px: [UInt8]
    public init(w: Int, h: Int, px: [UInt8]) { self.w = w; self.h = h; self.px = px }
}

/// Apparence de l'embout, gardée d'une partie à l'autre pour le retrouver sans le toucher à l'écran.
public struct NozzleMemory: Codable, Equatable {
    public var a, b, l, c1, c2: [Double]
    /// Du milieu de l'embout vers un bout, en pixels de la petite image, et sa largeur réelle (m).
    public var hu, hv, width: Double
}

/// Retrouve l'embout d'une image à l'autre, autour de sa dernière position, ou dans toute l'image s'il est perdu.
/// Les points qui changent tout le temps (le sol qui défile) comptent peu, ceux qui restent pareils (l'embout) comptent beaucoup.
/// Sur un sol peu contrasté, les écarts de luminance sont amplifiés pour garder un embout reconnaissable.
public struct NozzleTracker {
    struct Sample { var a, b: Double; var c0: (Double, Double, Double); var c: (Double, Double, Double); var v = 12.0; var w = 1.0 / 18 }
    var pts: [Sample] = []
    var gu = 0, gv = 0, base = 5.0, sep = 4, gain = 1.0
    var candidate: (Int, Int)?, candidateAge = 0
    public private(set) var center: Pt
    /// Rotation de l'embout à l'image depuis le calage (téléphone qui tourne dans la main).
    public private(set) var angle = 0.0
    public private(set) var ok = true
    public private(set) var misses = 0
    /// Changement de taille trouvé en retrouvant l'embout perdu, à reporter par l'appelant.
    public var rescale = 1.0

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
        gain = Self.contrastGain(pts.map { $0.c0.0 })
    }
    init(memory m: NozzleMemory, at c: Pt, scale: Double) {
        center = c; gu = Int(c.u.rounded()); gv = Int(c.v.rounded())
        pts = m.a.indices.map { i in Sample(a: m.a[i] * scale, b: m.b[i] * scale, c0: (m.l[i], m.c1[i], m.c2[i]), c: (m.l[i], m.c1[i], m.c2[i])) }
        gain = Self.contrastGain(m.l); sep = max(4, Int(hypot(m.hu, m.hv) * scale * 0.25))
    }
    /// Contraste de l'embout faible : on amplifie les écarts de luminance (jusqu'à x3).
    static func contrastGain(_ l: [Double]) -> Double {
        let m = l.reduce(0, +) / Double(max(1, l.count)), sd = sqrt(l.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(max(1, l.count)))
        return min(3, max(1, 24 / max(1, sd)))
    }
    public func memory(half: Pt, width: Double) -> NozzleMemory {
        NozzleMemory(a: pts.map { $0.a }, b: pts.map { $0.b }, l: pts.map { $0.c0.0 }, c1: pts.map { $0.c0.1 }, c2: pts.map { $0.c0.2 }, hu: half.u, hv: half.v, width: width)
    }

    /// Écart entre l'apparence attendue et l'image en (u, v). 1000 si l'embout sort trop de l'image.
    static func cost(_ px: UnsafeBufferPointer<UInt8>, _ W: Int, _ H: Int, _ ps: UnsafeBufferPointer<Sample>, _ sh: UnsafeBufferPointer<(Int, Int)>, _ u: Int, _ v: Int, all: Double, gain: Double) -> Double {
        var sw = 0.0, m = 0.0
        for k in 0..<ps.count {
            let x = u + sh[k].0, y = v + sh[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
            let i = (y * W + x) * 3, p = ps[k]; sw += p.w; m += p.w * (Double(px[i]) - p.c.0)
        }
        if sw < all * 0.55 { return 1000 }
        m = m / sw * 0.6                                  // tolère un changement d'éclairage (luminance seule)
        var s = 0.0
        for k in 0..<ps.count {
            let x = u + sh[k].0, y = v + sh[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
            let i = (y * W + x) * 3, p = ps[k]
            s += p.w * (gain * abs(Double(px[i]) - p.c.0 - m) + abs(Double(px[i + 1]) - p.c.1) + abs(Double(px[i + 2]) - p.c.2))
        }
        return s / sw / 3
    }
    func shape(_ ang: Double, _ scale: Double) -> [(Int, Int)] {
        let c = cos(ang) * scale, s = sin(ang) * scale
        return pts.map { (Int(($0.a * c - $0.b * s).rounded()), Int(($0.a * s + $0.b * c).rounded())) }
    }
    /// Meilleure position dans une zone, et meilleur score à l'écart de celle-ci (pour vérifier qu'elle est unique).
    func scan(_ im: SmallImage, _ sh: [(Int, Int)], us: StrideThrough<Int>, vs: StrideThrough<Int>, near: (Int, Int)?) -> (u: Int, v: Int, c: Double, second: Double) {
        let all = pts.reduce(0) { $0 + $1.w }, W = im.w, H = im.h, g = gain, sp = sep
        return im.px.withUnsafeBufferPointer { px in pts.withUnsafeBufferPointer { ps in sh.withUnsafeBufferPointer { s in
            var list: [(Int, Int, Double)] = [], best = (u: 0, v: 0, c: 1e9), bestS = 1e9
            for v in vs { for u in us {
                let c = Self.cost(px, W, H, ps, s, u, v, all: all, gain: g); list.append((u, v, c))
                let q = c + (near.map { hypot(Double(u - $0.0), Double(v - $0.1)) * 0.03 } ?? 0)
                if q < bestS { bestS = q; best = (u, v, c) }
            } }
            var second = 1e9
            for q in list where max(abs(q.0 - best.u), abs(q.1 - best.v)) >= sp { second = min(second, q.2) }
            return (best.u, best.v, best.c, second)
        } } }
    }
    func costAt(_ im: SmallImage, _ sh: [(Int, Int)], _ u: Int, _ v: Int) -> Double {
        let all = pts.reduce(0) { $0 + $1.w }, W = im.w, H = im.h
        return im.px.withUnsafeBufferPointer { px in pts.withUnsafeBufferPointer { ps in sh.withUnsafeBufferPointer { Self.cost(px, W, H, ps, $0, u, v, all: all, gain: gain) } } }
    }

    /// `scale` : taille attendue de l'embout à l'image par rapport au calage (téléphone plus haut ou plus bas).
    public mutating func update(_ im: SmallImage, scale: Double) {
        let W = im.w, H = im.h
        var sh0 = shape(angle, scale), angle0 = angle, sc0 = 1.0
        let lost = misses > 8, S = lost ? 30 : 13, st = lost ? 2 : 1
        var r = scan(im, sh0, us: stride(from: gu - S, through: gu + S, by: st), vs: stride(from: gv - S, through: gv + S, by: st), near: (gu, gv))
        // Perdu : le téléphone a pu tourner ou monter entre-temps, on essaie d'autres angles et d'autres tailles
        if lost {
            for dA in [-0.24, -0.12, 0, 0.12, 0.24] { for sc in [0.85, 1.0, 1.18] where !(dA == 0 && sc == 1) {
                let sh = shape(angle + dA, scale * sc)
                let k = scan(im, sh, us: stride(from: gu - S, through: gu + S, by: 3), vs: stride(from: gv - S, through: gv + S, by: 3), near: (gu, gv))
                if k.c < r.c * 0.95 {
                    let f = scan(im, sh, us: stride(from: k.u - 2, through: k.u + 2, by: 1), vs: stride(from: k.v - 2, through: k.v + 2, by: 1), near: nil)
                    r = (f.u, f.v, f.c, min(k.second, f.second)); sh0 = sh; angle0 = angle + dA; sc0 = sc
                }
            } }
        }
        // Un candidat lointain attend confirmation : on regarde aussi autour de lui
        if let c = candidate {
            candidateAge += 1
            if candidateAge > 6 { candidate = nil }
            else {
                let k = scan(im, sh0, us: stride(from: c.0 - 8, through: c.0 + 8, by: 1), vs: stride(from: c.1 - 8, through: c.1 + 8, by: 1), near: c)
                if k.c < r.c { r = (k.u, k.v, k.c, min(k.second, r.second)) }
            }
        }
        // Perdu depuis un moment : on cherche dans toute l'image, une fois sur deux pour ménager le téléphone
        if misses > 12, misses % 2 == 0 {
            let g = scan(im, sh0, us: stride(from: 0, through: W - 1, by: 3), vs: stride(from: 0, through: H - 1, by: 3), near: nil)
            if g.c < r.c {
                let f = scan(im, sh0, us: stride(from: g.u - 2, through: g.u + 2, by: 1), vs: stride(from: g.v - 2, through: g.v + 2, by: 1), near: nil)
                r = (f.u, f.v, f.c, min(g.second, f.second))
            }
        }
        // Le téléphone a-t-il un peu tourné ?
        var best = (u: r.u, v: r.v, c: r.c), ang = angle0, shp = sh0
        for d in [-0.06, 0.06, -0.025, 0.025] {
            let t = shape(angle0 + d, scale * sc0), c = costAt(im, t, best.u, best.v)
            if c < best.c * 0.97 { best.c = c; ang = angle0 + d; shp = t }
        }
        var good = best.c < max(14, base * 2.2) && r.second - best.c > max(1.0, best.c * 0.1)
        if good, hypot(Double(best.u - gu), Double(best.v - gv)) > 10 {      // grand saut : on attend une confirmation
            if let c = candidate, hypot(Double(c.0 - best.u), Double(c.1 - best.v)) <= 8 {} else { good = false; candidateAge = 0 }
            candidate = (best.u, best.v)
        } else if good { candidate = nil }
        ok = good
        guard good else { misses += 1; return }
        func sub(_ a: Double, _ b: Double, _ c: Double) -> Double {
            let q = a - 2 * b + c; return q > 1e-6 && a < 999 && c < 999 ? max(-0.5, min(0.5, (a - c) / (2 * q))) : 0
        }
        let du = sub(costAt(im, shp, best.u - 1, best.v), best.c, costAt(im, shp, best.u + 1, best.v))
        let dv = sub(costAt(im, shp, best.u, best.v - 1), best.c, costAt(im, shp, best.u, best.v + 1))
        misses = 0; base += (best.c - base) * 0.05; angle = ang; gu = best.u; gv = best.v; rescale = sc0
        center = Pt(Double(gu) + du, Double(gv) + dv)
        for k in pts.indices {
            let x = gu + shp[k].0, y = gv + shp[k].1; if x < 0 || y < 0 || x >= W || y >= H { continue }
            let i = (y * W + x) * 3, q = (Double(im.px[i]), Double(im.px[i + 1]), Double(im.px[i + 2]))
            var p = pts[k]
            p.v += ((abs(q.0 - p.c.0) + abs(q.1 - p.c.1) + abs(q.2 - p.c.2)) / 3 - p.v) * 0.04; p.w = 1 / (6 + p.v)
            // S'adapte lentement, mais reste ancré à l'apparence du départ
            p.c.0 += (0.5 * p.c0.0 + 0.5 * q.0 - p.c.0) * 0.03; p.c.1 += (0.5 * p.c0.1 + 0.5 * q.1 - p.c.1) * 0.03; p.c.2 += (0.5 * p.c0.2 + 0.5 * q.2 - p.c.2) * 0.03
            pts[k] = p
        }
    }

    /// Cherche dans toute l'image un embout déjà connu, à plusieurs tailles. nil si rien de sûr.
    public static func find(_ m: NozzleMemory, in im: SmallImage) -> (center: Pt, scale: Double)? {
        var best: (Int, Int, Double, Double, Double)?               // u, v, coût, second, échelle
        for s in [0.7, 0.85, 1.0, 1.2, 1.4] {
            let t = NozzleTracker(memory: m, at: Pt(0, 0), scale: s), sh = t.shape(0, 1)
            let g = t.scan(im, sh, us: stride(from: 0, through: im.w - 1, by: 2), vs: stride(from: 0, through: im.h - 1, by: 2), near: nil)
            let f = t.scan(im, sh, us: stride(from: g.u - 2, through: g.u + 2, by: 1), vs: stride(from: g.v - 2, through: g.v + 2, by: 1), near: nil)
            if f.c < (best?.2 ?? 1e9) { best = (f.u, f.v, f.c, g.second, s) }
        }
        guard let b = best, b.2 < 15, b.3 - b.2 > max(2.5, b.2 * 0.25) else { return nil }
        return (Pt(Double(b.0), Double(b.1)), b.4)
    }
}
