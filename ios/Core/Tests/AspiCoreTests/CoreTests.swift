import XCTest
@testable import AspiCore

/// Scène calculée : sol veiné, embout noir posé dessus, téléphone tenu à la main. Positions exactes connues.
struct Scene {
    static let W = 160, H = 120
    let lens = Lens(fx: 120, fy: 120, cx: 80, cy: 60)
    /// Luminance de l'embout : 32 = noir sur sol clair, ~125 = presque comme le sol.
    var noz = 32.0
    static func hash(_ x: Int, _ y: Int) -> Double { var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263); h = (h ^ (h >> 13)) &* 1274126177; return Double((h ^ (h >> 16)) & 1023) / 1023 }
    static func noise(_ x: Double, _ y: Double) -> Double {
        let i = Int(floor(x)), j = Int(floor(y)), a = x - floor(x), b = y - floor(y)
        return (hash(i, j) * (1 - a) + hash(i + 1, j) * a) * (1 - b) + (hash(i, j + 1) * (1 - a) + hash(i + 1, j + 1) * a) * b
    }
    static func pose(yaw: Double, pitch: Double, roll: Double, at p: V3) -> Pose {
        let cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch), cr = cos(roll), sr = sin(roll)
        let r = V3(cy, 0, -sy), f = V3(-sy * cp, -sp, -cy * cp), u = V3(-sy * sp, cp, -cy * sp)
        return Pose(right: r * cr + u * sr, up: u * cr - r * sr, back: f * -1, p: p)
    }
    /// Embout de 25 x 9 cm centré en n, orienté selon yaw.
    func render(_ c: Pose, nozzle n: V3, yaw: Double, gain: Double, hidden: Bool, frame: Int) -> SmallImage {
        var px = [UInt8](repeating: 0, count: Self.W * Self.H * 3)
        for y in 0..<Self.H { for x in 0..<Self.W {
            var s = (0.0, 0.0, 0.0)
            for k in 0..<4 {
                let q = Pt(Double(x) + (k & 1 == 0 ? -0.25 : 0.25), Double(y) + (k < 2 ? -0.25 : 0.25))
                guard let h = lens.floorHit(q, c, floorY: 0) else { s.0 += 90; s.1 += 128; s.2 += 128; continue }
                let dx = h.x - n.x, dz = h.z - n.z, a = dx * cos(yaw) - dz * sin(yaw), b = dx * sin(yaw) + dz * cos(yaw)
                if !hidden, abs(a) < 0.125, abs(b) < 0.045 { s.0 += abs(b + 0.01) < 0.008 ? min(255, noz + (noz < 80 ? 88 : 18)) : noz; s.1 += 127; s.2 += 130 }
                else if !hidden, abs(a) < 0.018, b > 0, b < 0.5 { s.0 += noz + 13; s.1 += 130; s.2 += 129 }
                else { s.0 += 150 + 70 * (Self.noise(h.x * 14 + h.z * 9, h.z * 45) - 0.5) + 40 * (Self.noise(h.x * 70, h.z * 70) - 0.5); s.1 += 118; s.2 += 136 }
            }
            let i = (y * Self.W + x) * 3, g = (Self.hash(x &+ frame &* 977, y &+ frame &* 131) - 0.5) * 14
            px[i] = UInt8(max(0, min(255, s.0 / 4 * gain + g))); px[i + 1] = UInt8(s.1 / 4); px[i + 2] = UInt8(s.2 / 4)
        } }
        return SmallImage(w: Self.W, h: Self.H, px: px)
    }
    struct Step { var n: V3; var yaw: Double; var pose: Pose; var hidden = false }
    /// `hand` : 0 = téléphone fixé, 1 = tenu à la main (glisse, tourne, monte et descend).
    static func step(_ t: Double, hand h: Double) -> Step {
        let n = V3(0.25 * sin(t * 0.35), 0, -0.35 * sin(t * 1.9)), yaw = 0.25 * sin(t * 0.5)
        let dx = h * 0.06 * sin(t * 0.8), up = 0.95 + h * 0.2 * sin(t * 0.55), back = 0.42
        let p = V3(n.x + cos(yaw) * dx + sin(yaw) * back, up, n.z - sin(yaw) * dx + cos(yaw) * back)
        return Step(n: n, yaw: yaw, pose: pose(yaw: yaw + h * 0.12 * sin(t * 0.45), pitch: 1.1 + h * 0.08 * sin(t * 0.6), roll: h * 0.25 * sin(t * 0.4), at: p))
    }
}

final class CoreTests: XCTestCase {
    func run(hand: Double, seconds: Double, hidden: ClosedRange<Double>? = nil, trouble: ClosedRange<Double>? = nil, still: ClosedRange<Double>? = nil, yaw: Double = 0, noz: Double = 32, limit: Double = 0.5) -> (CleaningRun, [Double], [Double], V3) {
        var sc = Scene(); sc.noz = noz; var r = CleaningRun(), errors: [Double] = [], angles: [Double] = []
        let s0 = Scene.step(0, hand: hand), e = V3(cos(s0.yaw) * 0.125, 0, -sin(s0.yaw) * 0.125)
        let im = sc.render(s0.pose, nozzle: s0.n, yaw: s0.yaw, gain: 1, hidden: false, frame: 0)
        let c = r.calibrate(sc.lens.project(s0.n - e, s0.pose)!, sc.lens.project(s0.n + e, s0.pose)!, image: im, pose: s0.pose, lens: sc.lens, floorY: 0)
        XCTAssertEqual(c, .ok(width: r.width)); XCTAssertEqual(r.width, 0.25, accuracy: 0.001)
        r.speedLimit = limit; r.start(); let origin = s0.n
        for i in 1...Int(seconds * 30) {
            let t = Double(i) / 30; var s = Scene.step(t, hand: hand)
            if let q = still, t > q.lowerBound { s.n = Scene.step(q.lowerBound, hand: hand).n; s.yaw = Scene.step(q.lowerBound, hand: hand).yaw      // aspirateur immobile, téléphone qui bouge
                let a = t - q.lowerBound; s.pose = Scene.step(q.lowerBound, hand: 0).pose; s.pose.p = s.pose.p + V3(0.1 * sin(a * 2), 0.1 * sin(a), 0.1 * sin(a * 1.5)) }
            let im = sc.render(s.pose, nozzle: s.n, yaw: s.yaw, gain: 1 + 0.12 * sin(t * 0.9), hidden: hidden?.contains(t) ?? false, frame: i)
            r.frame(now: t, pose: s.pose, lens: sc.lens, floorY: 0, origin: origin, yaw: yaw, image: im, trouble: trouble?.contains(t) ?? false ? "trop sombre" : nil)
            if !(hidden?.contains(t) ?? false) { errors.append(r.nozzle!.at.flat(to: s.n) * 100); angles.append(abs(r.nozzle!.dx * -sin(s.yaw) - r.nozzle!.dz * cos(s.yaw))) }
        }
        return (r, errors.sorted(), angles.sorted(), origin)
    }
    func show(_ name: String, _ r: CleaningRun, _ e: [Double], _ a: [Double]) {
        print(String(format: "MESURE %@ : erreur médiane %.1f cm, 95%% %.1f, max %.1f ; angle 95%% %.0f° ; suivi %.0f%% ; surface %.2f m² ; arrêts %d", name, e[e.count / 2], e[e.count * 95 / 100], e.last!, asin(min(1, a[a.count * 95 / 100])) * 57.3, r.seen / r.time * 100, r.trail.area, r.events.count))
    }
    func testFixedPhone() { let (r, e, a, _) = run(hand: 0, seconds: 14); show("téléphone fixé", r, e, a); XCTAssertLessThan(e[e.count * 95 / 100], 2); XCTAssertGreaterThan(r.seen / r.time, 0.95); XCTAssertEqual(r.events.count, 0) }
    func testHandHeld() { let (r, e, a, _) = run(hand: 1, seconds: 18); show("à la main", r, e, a); XCTAssertLessThan(e[e.count * 95 / 100], 4); XCTAssertGreaterThan(r.seen / r.time, 0.9); XCTAssertEqual(r.events.count, 0) }
    /// Le défaut de la version web : aspirateur immobile et téléphone qui bouge ne doit pas couper le suivi.
    func testStillNozzleMovingPhone() { let (r, e, a, _) = run(hand: 0, seconds: 12, still: 4...12); show("aspirateur immobile", r, e, a); XCTAssertLessThan(e[e.count * 95 / 100], 3); XCTAssertGreaterThan(r.seen / r.time, 0.95) }
    /// Embout caché 3,5 s : la trace continue à sa dernière place connue, sans arrêt, puis le suivi reprend.
    func testHiddenNozzleIsEstimated() {
        let (r, e, a, _) = run(hand: 0, seconds: 14, hidden: 5...8.5); show("embout caché", r, e, a)
        XCTAssertEqual(r.events.count, 0); XCTAssertEqual(r.estimated, 3.5, accuracy: 0.6); XCTAssertTrue(r.tracked)
    }
    /// Tenu à la main, embout caché 4 s : il est retrouvé ensuite.
    func testHandHeldReacquire() {
        let (r, e, a, _) = run(hand: 1, seconds: 16, hidden: 5...9); show("caché, à la main", r, e, a)
        XCTAssertTrue(r.tracked); XCTAssertLessThan(e[e.count * 95 / 100], 8)
    }
    /// Embout gris sur sol clair veiné : peu de contraste.
    func testLowContrast() {
        let (r, e, a, _) = run(hand: 0.5, seconds: 14, noz: 118); show("sol peu contrasté", r, e, a)
        XCTAssertEqual(r.events.count, 0); XCTAssertLessThan(e[e.count * 95 / 100], 8)
    }
    /// L'embout gardé d'une partie à l'autre est retrouvé sans toucher l'écran, ailleurs dans l'image.
    func testNozzleMemory() {
        let sc = Scene(); var r = CleaningRun()
        let s0 = Scene.step(0, hand: 0), e = V3(cos(s0.yaw) * 0.125, 0, -sin(s0.yaw) * 0.125)
        _ = r.calibrate(sc.lens.project(s0.n - e, s0.pose)!, sc.lens.project(s0.n + e, s0.pose)!, image: sc.render(s0.pose, nozzle: s0.n, yaw: s0.yaw, gain: 1, hidden: false, frame: 0), pose: s0.pose, lens: sc.lens, floorY: 0)
        let m = r.memory!
        var s1 = Scene.step(3, hand: 0); s1.pose.p = s1.pose.p + V3(0.08, 0.15, 0.05)   // téléphone un peu plus haut et décalé
        var q = CleaningRun()
        let found = q.find(m, image: sc.render(s1.pose, nozzle: s1.n, yaw: s1.yaw, gain: 1.1, hidden: false, frame: 9), pose: s1.pose, lens: sc.lens, floorY: 0)
        XCTAssertNotNil(found); XCTAssertEqual(q.nozzle?.at.flat(to: s1.n) ?? 9, 0, accuracy: 0.04); XCTAssertEqual(q.width, 0.25, accuracy: 0.03)
        print(String(format: "MESURE embout retrouvé : écart %.1f cm, largeur %.0f cm", (q.nozzle?.at.flat(to: s1.n) ?? 9) * 100, q.width * 100))
        var z = CleaningRun()
        XCTAssertNil(z.find(m, image: sc.render(s1.pose, nozzle: s1.n, yaw: s1.yaw, gain: 1, hidden: true, frame: 9), pose: s1.pose, lens: sc.lens, floorY: 0))
    }
    func testPasses() {
        var t = Trail(needed: 2); let go = { (tt: inout Trail, time: Double, ok: Bool) in tt.paint(from: V3(0.01, 0, 0.01), to: V3(0.01, 0, 1.0), dx: 1, dz: 0, width: 0.25, time: time, counts: ok) }
        go(&t, 0, true); XCTAssertEqual(t.done, 0); XCTAssertGreaterThan(t.count, 0)
        go(&t, 0.2, true); XCTAssertEqual(t.done, 0)                             // collé au précédent : même passage
        go(&t, 1, false); XCTAssertEqual(t.done, 0)                              // passer trop vite ne compte pas
        go(&t, 2, true); XCTAssertEqual(t.done, t.count); XCTAssertEqual(t.doneArea, t.area, accuracy: 1e-9)
        // Embout immobile : la zone sous la brosse finit verte
        var s = Trail(needed: 2); for k in 0..<60 { s.paint(from: V3(0.3, 0, 0.3), to: V3(0.3, 0, 0.3), dx: 1, dz: 0, width: 0.25, time: Double(k) / 60) }
        XCTAssertGreaterThan(s.done, 0); XCTAssertEqual(s.done, s.count)
        print("MESURE brosse immobile : \(s.count) cases vertes")
    }
    /// Deux bandes côte à côte décalées d'une demi-case : pas de trous jaunes entre elles.
    func testNoSpeckles() {
        var t = Trail(needed: 2)
        for k in 0..<2 { for (n, x) in [0.0, 0.2125].enumerated() { t.paint(from: V3(x, 0, 0.0), to: V3(x, 0, 1.5), dx: 1, dz: 0, width: 0.23, time: Double(k * 10 + n * 3)) } }
        var holes = 0
        for iz in (Trail.size / 2 + 2)..<(Trail.size / 2 + 28) { for ix in (Trail.size / 2 - 1)...(Trail.size / 2 + 5) { if t.cells[iz * Trail.size + ix] == 1 { holes += 1 } } }
        print("MESURE trous jaunes entre deux bandes : \(holes)")
        XCTAssertEqual(holes, 0)
    }
    /// Même partie, limite de vitesse basse : moins de sol vert, et du temps « trop vite ».
    func testSpeedLimit() {
        let (a, _, _, _) = run(hand: 0, seconds: 10, limit: 2.0), (b, _, _, _) = run(hand: 0, seconds: 10, limit: 0.25)
        print(String(format: "MESURE vitesse : moyenne %.2f m/s ; vert %.2f m² sans limite, %.2f m² limite 0,25 m/s ; trop vite %.0f %%", a.distance / a.time, a.trail.doneArea, b.trail.doneArea, b.tooFast / b.time * 100))
        XCTAssertGreaterThan(a.trail.doneArea, b.trail.doneArea * 1.3); XCTAssertGreaterThan(b.tooFast, 1); XCTAssertEqual(a.tooFast, 0)
        XCTAssertEqual(a.trail.area, b.trail.area, accuracy: a.trail.area * 0.05)
        
    }
    func testTrailArea() { var t = Trail(); t.paint(from: V3(0.01, 0, 0.01), to: V3(0.01, 0, 1.99), dx: 1, dz: 0, width: 0.25); XCTAssertEqual(t.area, 0.5, accuracy: 0.12); let a = t.count; t.paint(from: V3(0.01, 0, 1.99), to: V3(0.01, 0, 0.01), dx: 1, dz: 0, width: 0.25); XCTAssertEqual(Double(t.count), Double(a), accuracy: 12); XCTAssertFalse(t.overflow); t.paint(from: V3(20, 0, 0), to: V3(20, 0, 0), dx: 1, dz: 0, width: 0.2); XCTAssertTrue(t.overflow) }
    func testWrongTaps() {
        let sc = Scene(), s = Scene.step(0, hand: 0), im = sc.render(s.pose, nozzle: s.n, yaw: 0, gain: 1, hidden: false, frame: 0); var r = CleaningRun()
        let p = sc.lens.project(s.n, s.pose)!
        if case .wrongSize = r.calibrate(p, Pt(p.u + 1, p.v), image: im, pose: s.pose, lens: sc.lens, floorY: 0) {} else { XCTFail() }
        let sky = Scene.pose(yaw: 0, pitch: -0.5, roll: 0, at: V3(0, 1, 0)); XCTAssertEqual(r.calibrate(Pt(20, 20), Pt(60, 20), image: im, pose: sky, lens: sc.lens, floorY: 0), .notFloor)
    }
    func testSpeed() { let sc = Scene(), s = Scene.step(0, hand: 0), im = sc.render(s.pose, nozzle: s.n, yaw: 0, gain: 1, hidden: false, frame: 0); var t = NozzleTracker(image: im, center: sc.lens.project(s.n, s.pose)!, half: Pt(18, 0))!
        let a = Date(); for _ in 0..<50 { t.update(im, scale: 1) }; print(String(format: "MESURE temps par image : %.1f ms", Date().timeIntervalSince(a) * 20)) }
}

final class RoomTests: XCTestCase {
    func strip(_ x0: Double, _ x1: Double, passes: Int = 2) -> Trail {
        var t = Trail(); for k in 0..<passes { t.paint(from: V3(x0, 0, 0.01), to: V3(x1, 0, 0.01), dx: 0, dz: 1, width: 0.3) }; return t
    }
    /// Un seul passage : jaune pendant la partie, puis à refaire (rouge) les jours suivants.
    func testSinglePass() {
        let c = RoomPlan.classify(days: [], trail: strip(0.01, 1, passes: 1), today: 50)
        XCTAssertEqual(c.summary.today, 0); XCTAssertEqual(c.summary.once, c.summary.known); XCTAssertEqual(c.summary.percent, 0)
        var p = RoomPlan(name: "Couloir", created: 0, startDir: 0); p.merge(strip(0.01, 1, passes: 1), day: 50)
        let d = RoomPlan.classify(days: p.dense(), trail: nil, today: 51)
        XCTAssertEqual(d.summary.forgotten, d.summary.known); XCTAssertGreaterThan(d.summary.known, 0)
        XCTAssertEqual(p.lastDay, 50)
    }
    func testMergeClassifyAndForget() {
        var p = RoomPlan(name: "Salon", created: 0, startDir: 0.3)
        p.merge(strip(0.01, 1.99), day: 100)                 // il y a 10 jours : 2 m
        p.merge(strip(2.01, 2.99), day: 108)                 // il y a 2 jours : 1 m
        XCTAssertEqual(p.sessions, 2); XCTAssertEqual(p.lastDay, 108)
        let a = RoomPlan.classify(days: p.dense(), trail: strip(0.01, 0.99), today: 110)   // aujourd'hui : 1 m, sur une zone oubliée
        let one = a.summary.known / 3
        XCTAssertEqual(Double(a.summary.today), Double(one), accuracy: Double(one) * 0.15)
        XCTAssertEqual(Double(a.summary.recent), Double(one), accuracy: Double(one) * 0.15)
        XCTAssertEqual(Double(a.summary.forgotten), Double(one), accuracy: Double(one) * 0.15)
        XCTAssertEqual(Double(a.summary.percent), 33, accuracy: 4)
        // Rien de neuf aujourd'hui : 0 %, et la zone d'il y a 10 jours compte comme oubliée
        let b = RoomPlan.classify(days: p.dense(), trail: nil, today: 110)
        XCTAssertEqual(b.summary.today, 0); XCTAssertEqual(Double(b.summary.forgotten), 2 * Double(one), accuracy: Double(one) * 0.3)
        XCTAssertNotNil(b.box)
        // Une partie déjà enregistrée aujourd'hui reste « faite » à la partie suivante
        p.merge(strip(0.01, 0.99), day: 110)
        XCTAssertEqual(Double(RoomPlan.classify(days: p.dense(), trail: nil, today: 110).summary.percent), 33, accuracy: 4)
        print("MESURE pièce : \(a.summary)")
    }
    func testSaveAndLoad() throws {
        var p = RoomPlan(name: "Cuisine", created: 12, startDir: -1.2); p.merge(strip(0.01, 1.5), day: 300)
        let q = try JSONDecoder().decode(RoomPlan.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(p, q); XCTAssertEqual(q.dense(), p.dense())
        XCTAssertEqual(RoomPlan.classify(days: [], trail: nil, today: 1).summary.known, 0)
    }
    /// Une pièce retrouvée tournée d'un quart de tour : le même passage doit retomber sur les mêmes cases du plan.
    func testRoomFrame() {
        let o = V3(1, 0, 2), yaw = Double.pi / 2
        let w = V3(1, 0, 2 + 0.8)                              // 80 cm devant, en z dans la pièce
        let r = w.inRoom(origin: o, yaw: yaw)
        XCTAssertEqual(r.x, -0.8, accuracy: 1e-9); XCTAssertEqual(r.z, 0, accuracy: 1e-9)
        // Aller-retour avec la convention SceneKit : x = x' cos + z' sin, z = -x' sin + z' cos
        let back = V3(o.x + r.x * cos(yaw) + r.z * sin(yaw), 0, o.z - r.x * sin(yaw) + r.z * cos(yaw))
        XCTAssertEqual(back.x, w.x, accuracy: 1e-9); XCTAssertEqual(back.z, w.z, accuracy: 1e-9)
    }
}

final class GameTests: XCTestCase {
    /// Rend un disque vert (deux passages).
    func green(_ t: inout Trail, _ x: Double, _ z: Double, _ r: Double) {
        for k in 0..<2 { var zz = z - r; while zz <= z + r { t.paint(from: V3(x - r, 0, zz), to: V3(x + r, 0, zz), dx: 0, dz: 1, width: 0.06); zz += 0.04 } }
    }
    let here = V3(0, 0, 0)
    func testCoinCollected() {
        var g = GameSession(duration: 120, seed: 1), t = Trail()
        _ = g.frame(dt: 0.1, trail: t, days: [], today: 10, nozzle: here, tooFast: false, paused: false)
        let c = g.items.first { $0.kind == .coin }!
        XCTAssertGreaterThan(hypot(c.x, c.z), 0.3)
        green(&t, c.x, c.z, c.radius + 0.03)
        let before = g.score, ev = g.frame(dt: 0.1, trail: t, days: [], today: 10, nozzle: here, tooFast: false, paused: false)
        XCTAssertTrue(ev.contains(.coin(points: 10, value: 1))); XCTAssertEqual(g.coins, 1)
        XCTAssertEqual(g.score, before + t.done + 10)                    // une case verte = 1 point, plus la pièce
        XCTAssertFalse(g.items.contains { $0.id == c.id })
    }
    func testComboUpAndLost() {
        var g = GameSession(duration: 300, seed: 2), t = Trail(), x = 0.0, ev: [GameSession.Event] = []
        for _ in 0..<(30 * 13) { x += 0.01; t.paint(from: V3(x, 0, 2), to: V3(x + 0.01, 0, 2), dx: 0, dz: 1, width: 0.2); t.paint(from: V3(x, 0, 2), to: V3(x + 0.01, 0, 2), dx: 0, dz: 1, width: 0.2)
            ev += g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: V3(x, 0, 2), tooFast: false, paused: false) }
        XCTAssertEqual(g.mult, 3); XCTAssertTrue(ev.contains(.multUp(2)))
        for _ in 0..<(30 * 4) { ev += g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: V3(x, 0, 2), tooFast: false, paused: false) }
        XCTAssertEqual(g.mult, 1); XCTAssertTrue(ev.contains(.comboLost))
    }
    func testTooFastBreaksCombo() {
        var g = GameSession(duration: 300, seed: 3), t = Trail(), x = 0.0
        for i in 0..<(30 * 9) { x += 0.01; t.paint(from: V3(x, 0, 2), to: V3(x + 0.01, 0, 2), dx: 0, dz: 1, width: 0.2); t.paint(from: V3(x, 0, 2), to: V3(x + 0.01, 0, 2), dx: 0, dz: 1, width: 0.2)
            _ = g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: V3(x, 0, 2), tooFast: i > 30 * 7, paused: false) }
        XCTAssertEqual(g.mult, 1)
    }
    func testBossDoublesScore() {
        var g = GameSession(duration: 40, seed: 4), t = Trail(), ev: [GameSession.Event] = []
        for _ in 0..<(30 * 11) { ev += g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: here, tooFast: false, paused: false) }
        XCTAssertTrue(ev.contains(.bossStart)); let b = g.boss!; XCTAssertFalse(g.items.contains { $0.kind == .coin })
        green(&t, b.x, b.z, b.radius + 0.03)
        let ev2 = g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: here, tooFast: false, paused: false)
        guard case .bossWin(let total)? = ev2.first(where: { if case .bossWin = $0 { return true }; return false }) else { return XCTFail() }
        XCTAssertTrue(g.bossWon); XCTAssertEqual(total, g.score); XCTAssertGreaterThan(g.score, 1000)
        for _ in 0..<(30 * 30) { ev += g.frame(dt: 1.0 / 30, trail: t, days: [], today: 10, nozzle: here, tooFast: false, paused: false) }
        XCTAssertTrue(g.over); XCTAssertTrue(ev.contains(.end))
    }
    func testPausedStopsTime() {
        var g = GameSession(duration: 60, seed: 5)
        _ = g.frame(dt: 5, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: true)
        XCTAssertEqual(g.elapsed, 0); XCTAssertEqual(g.left, 60)
    }
    /// Les pièces vont d'abord sur les zones à refaire, et y valent plus.
    func testCoinsPreferNeglected() {
        var days = [Int32](repeating: 0, count: Trail.size * Trail.size)
        for i in days.indices where i % Trail.size >= Trail.size / 2 { days[i] = RoomPlan.onceOnly }   // tout le côté x > 0
        var g = GameSession(duration: 300, seed: 6)
        for _ in 0..<40 { _ = g.frame(dt: 0.2, trail: Trail(), days: days, today: 100, nozzle: here, tooFast: false, paused: false) }
        let coins = g.items.filter { $0.kind == .coin }
        print("MESURE pièces sur zones à refaire : \(coins.filter { $0.value == 3 }.count) sur \(coins.count)")
        XCTAssertEqual(coins.count, GameSession.maxCoins); XCTAssertGreaterThanOrEqual(coins.filter { $0.value == 3 && $0.x > 0 }.count, 4)
    }
    func testUntilDoneEndsAtFullRoom() {
        var g = GameSession(duration: nil, seed: 7)
        var ev = g.frame(dt: 1, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: false, percent: 40)
        XCTAssertFalse(g.over)
        ev = g.frame(dt: 1, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: false, percent: 100)
        XCTAssertTrue(g.over); XCTAssertTrue(ev.contains(.end))
    }

    /// Découverte : pas de boss, pas de fin automatique même à 100 %.
    func testDiscoverHasNoBossNorEnd() {
        var g = GameSession(duration: 300, discover: true, seed: 6); let here = V3(0, 0, 0); var ev: [GameSession.Event] = []
        for _ in 0..<400 { ev += g.frame(dt: 1, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: false, percent: 100) }
        XCTAssertNil(g.duration); XCTAssertFalse(g.over); XCTAssertFalse(ev.contains(.bossStart)); XCTAssertNil(g.boss)
    }
    /// Pièce finie plus vite que le temps de référence : bonus.
    func testTimeBonus() {
        var g = GameSession(duration: nil, refTime: 120, seed: 7); let here = V3(0, 0, 0)
        _ = g.frame(dt: 60, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: false, percent: 50)
        let ev = g.frame(dt: 1, trail: Trail(), days: [], today: 10, nozzle: here, tooFast: false, paused: false, percent: 100)
        XCTAssertTrue(g.over); XCTAssertTrue(ev.contains { if case .timeBonus = $0 { return true }; return false }); XCTAssertEqual(g.bonus, 59 * GameSession.bonusPerSecond)
    }

    /// Deux téléphones ont joué dans la même pièce : les plans s'additionnent, case par case.
    func testMergePlans() {
        var t1 = Trail(), t2 = Trail()
        for _ in 0..<2 { t1.paint(from: V3(0, 0, 0), to: V3(0, 0, 1), dx: 1, dz: 0, width: 0.25); t2.paint(from: V3(1, 0, 0), to: V3(1, 0, 1), dx: 1, dz: 0, width: 0.25) }
        var a = RoomPlan(id: "R", name: "Salon", created: 10, startDir: 0.3); a.merge(t1, day: 100); a.refTime = 300; a.bestTime = 280; a.updated = 1
        var b = RoomPlan(id: "R", name: "Séjour", created: 20, startDir: 1.0); b.merge(t2, day: 101); b.refTime = 200; b.bestTime = 250; b.updated = 2
        let m = a.merged(with: b), n = b.merged(with: a)
        XCTAssertEqual(m.cells.count, a.cells.count + b.cells.count); XCTAssertEqual(m.cells, n.cells); XCTAssertEqual(m.days, n.days)
        XCTAssertEqual(m.name, "Séjour"); XCTAssertEqual(m.created, 10); XCTAssertEqual(m.startDir, 0.3)
        XCTAssertEqual(m.refTime, 300); XCTAssertEqual(m.bestTime, 250)
        XCTAssertEqual(Set(m.days), [100, 101])
    }

    /// SHA-256 maison : valeurs connues.
    func testSHA256() {
        let hex = { (s: String) in SHA256.digest(Array(s.utf8)).map { String(format: "%02x", $0) }.joined() }
        XCTAssertEqual(hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(String(repeating: "a", count: 1000)), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }
    /// Cagnotte : validation des parties, demande de récompense, refus, solde.
    func testWallet() throws {
        var w = Wallet(); w.setValidate(true); w.setPin("1234")
        XCTAssertTrue(w.checkPin("1234")); XCTAssertFalse(w.checkPin("0000"))
        let g = w.earn(who: "ANT", coins: 60, room: "R", label: "Salon", score: 900, percent: 100, duration: 300)!
        XCTAssertEqual(w.balance("ANT"), 0); XCTAssertEqual(w.waiting("ANT"), 60)            // en attente du parent
        XCTAssertThrowsError(try w.ask(w.settings.rewards[0].id, who: "ANT"))
        w.decide(g.id, ok: true); XCTAssertEqual(w.balance("ANT"), 60); XCTAssertEqual(w.waiting("ANT"), 0)
        let r = try w.ask(w.settings.rewards[0].id, who: "ANT")                                   // 50 pièces réservées
        XCTAssertEqual(w.balance("ANT"), 10)
        XCTAssertThrowsError(try w.ask(w.settings.rewards[0].id, who: "ANT")) { XCTAssertEqual($0 as? Wallet.Refusal, .notEnough) }
        w.decide(r.id, ok: false); XCTAssertEqual(w.balance("ANT"), 60)                          // refusée : pièces rendues
        // Sans validation : crédité tout de suite, et ce qui attendait est crédité
        _ = w.earn(who: "ACH", coins: 20, room: "R", label: "Salon", score: 300, percent: 40, duration: 120)
        w.setValidate(false); XCTAssertEqual(w.balance("ACH"), 20)
        _ = w.earn(who: "ACH", coins: 5, room: "R", label: "Salon", score: 50, percent: 10, duration: 60); XCTAssertEqual(w.balance("ACH"), 25)
        XCTAssertEqual(w.players, ["ACH", "ANT"])
    }
    /// Deux téléphones : les opérations s'additionnent, la décision la plus récente l'emporte.
    func testWalletMerge() {
        var a = Wallet(); a.setValidate(true, now: 1); let g = a.earn(who: "ANT", coins: 30, room: "R", label: "Salon", score: 1, percent: 1, duration: 1)!
        var b = Wallet(); XCTAssertTrue(b.merge(entries: a.entries, settings: a.settings)); XCTAssertEqual(b.waiting("ANT"), 30)
        b.decide(g.id, ok: true); b.setPin("4321", now: 99)
        XCTAssertTrue(a.merge(entries: b.entries, settings: b.settings))
        XCTAssertEqual(a.balance("ANT"), 30); XCTAssertTrue(a.checkPin("4321"))
        XCTAssertFalse(a.merge(entries: b.entries, settings: b.settings))
    }

    /// Sans parent : crédit immédiat, échange immédiat, et l'appli refuse les parties pas sérieuses.
    func testWalletAuto() throws {
        var w = Wallet(); XCTAssertFalse(w.settings.validateGames)
        _ = w.earn(who: "ANT", coins: 70, room: "R", label: "Salon", score: 1, percent: 1, duration: 300); XCTAssertEqual(w.balance("ANT"), 70)
        try w.redeem(w.settings.rewards[0].id, who: "ANT"); XCTAssertEqual(w.balance("ANT"), 20)
        XCTAssertThrowsError(try w.redeem(w.settings.rewards[0].id, who: "ANT"))
        XCTAssertNil(Wallet.check(duration: 300, green: 6.8, tracked: 0.87, tooFast: 0.1))
        XCTAssertNotNil(Wallet.check(duration: 30, green: 2, tracked: 1, tooFast: 0))
        XCTAssertNotNil(Wallet.check(duration: 300, green: 0.5, tracked: 1, tooFast: 0))
        XCTAssertNotNil(Wallet.check(duration: 300, green: 5, tracked: 0.3, tooFast: 0))
        XCTAssertNotNil(Wallet.check(duration: 300, green: 5, tracked: 0.9, tooFast: 0.6))
    }
}
