import Foundation

/// Un essai complet : calage de l'embout, trace, interruptions et bilan. Sans ARKit, pour pouvoir être testé.
public struct CleaningRun {
    public enum Pause: Equatable {
        case tracking(String), nozzle, jump
        public var text: String {
            switch self {
            case .tracking(let why): return "position perdue (\(why))"
            case .nozzle: return "embout perdu trop longtemps"
            case .jump: return "saut de position"
            }
        }
    }
    public struct Event { public let at: Double; public let pause: Pause; public var duration: Double; public var recovered: Bool }
    public struct Nozzle { public var at: V3; public var dx, dz: Double }

    /// Embout perdu de vue : on le suppose au même endroit par rapport au téléphone (support fixe) pendant au plus `estimateLimit` s.
    public static let maxSpeed = 4.0, estimateLimit = 15.0
    public private(set) var trail = Trail()
    public private(set) var nozzle: Nozzle?
    public private(set) var width = 0.0
    public private(set) var running = false
    public private(set) var time = 0.0, distance = 0.0, seen = 0.0, paused = 0.0, estimated = 0.0
    /// Vitesse au-delà de laquelle l'aspiration ne compte plus (m/s), et temps d'aspiration pour qu'une zone soit verte (s).
    public var speedLimit = 1.0, needed = 2
    /// Vitesse actuelle de l'embout (m/s, lissée) et temps passé trop vite.
    public private(set) var speed = 0.0, tooFast = 0.0
    public var isTooFast: Bool { running && speed > speedLimit }
    /// Part du temps d'aspiration qui compte à une vitesse donnée : tout jusqu'à 70 % de la limite, puis de moins en moins, rien au-delà.
    public func credit(_ v: Double) -> Double { v <= speedLimit * 0.7 ? 1 : max(0, (speedLimit - v) / (speedLimit * 0.3)) }
    public private(set) var events: [Event] = []
    public private(set) var heights: (Double, Double)?
    public private(set) var pause: Pause?
    public private(set) var tracked = false
    private var tracker: NozzleTracker?
    /// Après un saut de l'embout, on attend qu'il reste stable avant de peindre (s).
    public static let settleTime = 0.3
    private var settle = 0.0
    private var half = Pt(0, 0), scale = 1.0, unseen = 0.0, previous: V3?, last: Double?, smooth: Pt?
    public init() {}

    public enum Calibration: Equatable { case ok(width: Double), wrongSize(width: Double), notFloor, unreadable }

    /// Les deux bouts de l'embout touchés à l'écran.
    public mutating func calibrate(_ a: Pt, _ b: Pt, image: SmallImage, pose: Pose, lens: Lens, floorY: Double) -> Calibration {
        guard let p = lens.floorHit(a, pose, floorY: floorY), let q = lens.floorHit(b, pose, floorY: floorY) else { return .notFloor }
        let w = p.flat(to: q)
        guard w > 0.10, w < 0.60 else { return .wrongSize(width: w) }
        let mid = Pt((a.u + b.u) / 2, (a.v + b.v) / 2); half = Pt((b.u - a.u) / 2, (b.v - a.v) / 2)
        guard let t = NozzleTracker(image: image, center: mid, half: half) else { return .unreadable }
        tracker = t; width = w; scale = 1; unseen = 0; smooth = mid; tracked = true; previous = nil
        locate(pose, lens, floorY)
        return .ok(width: w)
    }
    public mutating func clearNozzle() { tracker = nil; nozzle = nil; smooth = nil; tracked = false }
    /// Apparence de l'embout calé, à garder pour la prochaine partie.
    public var memory: NozzleMemory? { tracker?.memory(half: half, width: width) }
    /// Cherche dans l'image un embout déjà connu et le cale tout seul. nil si rien de sûr.
    public mutating func find(_ m: NozzleMemory, image: SmallImage, pose: Pose, lens: Lens, floorY: Double) -> Calibration? {
        guard let hit = NozzleTracker.find(m, in: image) else { return nil }
        let h = Pt(m.hu * hit.scale, m.hv * hit.scale), c = hit.center
        let r = calibrate(Pt(c.u - h.u, c.v - h.v), Pt(c.u + h.u, c.v + h.v), image: image, pose: pose, lens: lens, floorY: floorY)
        guard case .ok(let w) = r, abs(w - m.width) < 0.06 else { clearNozzle(); return nil }
        return r
    }

    public mutating func start() {
        trail = Trail(needed: needed); settle = 0; time = 0; distance = 0; seen = 0; paused = 0; estimated = 0; speed = 0; tooFast = 0; events = []; heights = nil; previous = nil; pause = nil; running = true
    }
    public mutating func stop() { running = false }
    /// Pause en cours de partie (pour recaler l'embout), sans effacer la trace.
    public mutating func hold() { running = false; previous = nil; pause = nil }
    public mutating func resume() { running = true; previous = nil; last = nil }

    /// L'embout est toujours ramené au sol : lever ou incliner le téléphone ne coupe plus la trace.
    private mutating func locate(_ pose: Pose, _ lens: Lens, _ floorY: Double) {
        guard let t = tracker, let c = smooth, let at = lens.floorHit(c, pose, floorY: floorY) else { return }
        let k = cos(t.angle) * scale, s = sin(t.angle) * scale, h = Pt(half.u * k - half.v * s, half.u * s + half.v * k)
        guard let a = lens.floorHit(Pt(c.u - h.u, c.v - h.v), pose, floorY: floorY), let b = lens.floorHit(Pt(c.u + h.u, c.v + h.v), pose, floorY: floorY) else { return }
        let w = max(0.01, a.flat(to: b))
        if tracked { scale = min(2.5, max(0.4, scale * (1 + 0.2 * (width / w - 1)))) }
        nozzle = Nozzle(at: at, dx: (b.x - a.x) / w, dz: (b.z - a.z) / w)
    }

    /// À chaque image. `image` peut manquer quand on saute une image sur deux ; `trouble` : raison donnée par ARKit, nil si tout va bien.
    /// `origin`, `yaw` : repère de la pièce (le plan y est dessiné), qu'ARKit peut affiner en cours de route.
    public mutating func frame(now: Double, pose: Pose, lens: Lens, floorY: Double, origin: V3, yaw: Double = 0, image: SmallImage?, trouble: String?) {
        let dt = last.map { min(0.25, max(0, now - $0)) } ?? 0; last = now
        if let im = image, tracker != nil {
            tracker!.update(im, scale: scale); tracked = tracker!.ok
            if tracker!.rescale != 1 { scale = min(2.5, max(0.4, scale * tracker!.rescale)); tracker!.rescale = 1 }
            if tracked {
                let c = tracker!.center
                if let s = smooth, s.distance(to: c) < 4 { smooth = Pt(s.u + (c.u - s.u) * 0.6, s.v + (c.v - s.v) * 0.6) } else { smooth = c }
            }
        }
        unseen = tracked ? 0 : unseen + dt
        if trouble == nil { locate(pose, lens, floorY) }
        guard running, let n = nozzle else { return }
        time += dt; if tracked { seen += dt } else if unseen <= Self.estimateLimit, trouble == nil { estimated += dt }
        let height = pose.p.y - floorY
        if trouble == nil { heights = heights.map { (min($0.0, height), max($0.1, height)) } ?? (height, height) }

        let here = n.at.inRoom(origin: origin, yaw: yaw), c = cos(yaw), sn = sin(yaw), dx = n.dx * c - n.dz * sn, dz = n.dx * sn + n.dz * c
        var why: Pause?
        if let t = trouble { why = .tracking(t) }
        else if unseen > Self.estimateLimit { why = .nozzle }
        else if let p = previous, dt > 0, p.flat(to: here) > 0.15, p.flat(to: here) / dt > Self.maxSpeed { why = .jump }

        if let w = why {
            paused += dt
            if pause == w, !events.isEmpty { events[events.count - 1].duration += dt }
            else { events.append(Event(at: time, pause: w, duration: dt, recovered: false)) }
            previous = w == .jump ? here : nil
            if w == .jump { settle = Self.settleTime }
        } else {
            if pause != nil, !events.isEmpty { events[events.count - 1].recovered = true }
            // Juste après un saut, l'embout peut encore sauter entre deux endroits : on ne peint pas tant qu'il n'est pas stable
            if settle > 0 { settle -= dt; previous = here; pause = nil; return }
            let from = previous ?? here
            let step = from.flat(to: here)
            if dt > 0 { speed += (step / dt - speed) * min(1, dt * 6) }
            if speed > speedLimit { tooFast += dt }
            trail.paint(from: from, to: here, dx: dx, dz: dz, width: width, time: time, counts: speed <= speedLimit); distance += step; previous = here
        }
        pause = why
    }

    public struct Report { public let rows: [(String, String)]; public let pauses: [String]
        public func adding(_ more: [(String, String)]) -> Report { Report(rows: more + rows, pauses: pauses) }
        public func text(verdict: String, device: String) -> String {
            (["Aspi Arcade, essai de l'appli iPhone"] + rows.map { "\($0.0) : \($0.1)" } + pauses + ["Trace collée au sol : \(verdict)", device]).joined(separator: "\n")
        }
    }
    /// `back` : l'aspirateur a été remis contre le repère de départ, situé en `origin`.
    public func report(back: Bool, origin: V3) -> Report {
        func f(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v).replacingOccurrences(of: ".", with: ",") }
        func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
        let t = max(0.1, time), valid = back && pause == nil && tracked
        let gap = valid ? nozzle.map { $0.at.flat(to: origin) * 100 } : nil
        let rows = [("Durée", clock(time)), ("Surface aspirée", f(trail.area, 1) + " m²"), ("Distance parcourue", f(distance, 0) + " m"),
            ("Écart au retour sur le repère", gap.map { f($0, 0) + " cm" } ?? (back ? "non mesuré, embout ou position perdus" : "non mesuré")),
            ("Trace interrompue", f(paused / t * 100, 0) + " % du temps"), ("Embout bien suivi", f(seen / t * 100, 0) + " %"), ("Embout estimé (non vu)", f(estimated, 0) + " s"),
            ("Assez aspiré (vert)", f(trail.doneArea, 1) + " m² sur " + f(trail.area, 1)),
            ("Trop vite", f(tooFast / t * 100, 0) + " % du temps (limite \(f(speedLimit, 1)) m/s)"), ("Vitesse moyenne", f(distance / t, 2) + " m/s"),
            ("Largeur de l'embout", f(width * 100, 0) + " cm"), ("Hauteur du téléphone", heights.map { "\(f($0.0 * 100, 0)) à \(f($0.1 * 100, 0)) cm" } ?? "inconnue")]
        var list = events.prefix(10).enumerated().map { i, e in "Arrêt \(i + 1) à \(clock(e.at)) : \(e.pause.text), " + (e.recovered ? "repris après \(f(e.duration, 1)) s" : "sans reprise") }
        if events.count > 10 { list.append("Et \(events.count - 10) autres arrêts") }
        if trail.overflow { list.append("Zone trop grande : seuls les 16 m autour du repère sont retenus") }
        return Report(rows: rows, pauses: list)
    }
}
