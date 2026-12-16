import ARKit
import AspiCore
import SceneKit
import SwiftUI

struct ARContainer: UIViewRepresentable {
    let ar: ARController
    func makeUIView(context: Context) -> ARSCNView { ar.view }
    func updateUIView(_ v: ARSCNView, context: Context) {}
}

/// Relie ARKit (position du téléphone, sol) à la logique d'AspiCore, et dessine la trace dans la pièce.
final class ARController: NSObject, ObservableObject, ARSessionDelegate {
    enum Stage { case intro, scan, aim, ready, run, finish, report }
    @Published var stage = Stage.intro
    @Published var status = ""
    @Published var clock = "0:00"
    @Published var hint = ""
    @Published var widthText = ""
    @Published var alert = false
    @Published var seen = false
    @Published var calibrated = false
    @Published var slowScan = false
    @Published var controlsOnTop = false
    @Published var map: UIImage?
    @Published var bigMap: UIImage?
    @Published var error: String?
    @Published var report: CleaningRun.Report?
    let view = ARSCNView()

    private let small = (w: 160, h: 120)
    private var run = CleaningRun()
    private var floorID: UUID?, floorY: Double?, mark: ARAnchor?, origin = V3(0, 0, 0)
    private var firstTap: Pt?, tapNode: SCNNode?, frameNo = 0, scanStart = 0.0, floorSince: Double?, painted = -1
    private let trailNode = SCNNode(), dots = SCNNode(), bar = SCNNode(), cross = SCNNode()
    private let cells = SCNMaterial()

    override init() {
        super.init()
        view.session.delegate = self
        view.automaticallyUpdatesLighting = false
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        buildNodes()
    }

    // MARK: Déroulement

    func begin() {
        error = nil
        guard ARWorldTrackingConfiguration.isSupported else { error = "Cet iPhone ne gère pas la réalité augmentée."; return }
        AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async {
            guard ok else { self.error = "La caméra est bloquée. Autorise-la dans Réglages > Aspi Arcade, puis réessaie."; return }
            self.run = CleaningRun(); self.floorID = nil; self.floorY = nil; self.mark = nil; self.floorSince = nil; self.scanStart = 0; self.painted = -1
            self.resetTaps(); self.map = nil; self.slowScan = false; self.controlsOnTop = false; self.cells.diffuse.contents = UIColor.clear
            for n in [self.trailNode, self.dots, self.bar, self.cross] { n.isHidden = true }
            let c = ARWorldTrackingConfiguration(); c.planeDetection = [.horizontal]; c.worldAlignment = .gravity; c.isLightEstimationEnabled = false
            self.view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
            UIApplication.shared.isIdleTimerDisabled = true
            self.status = "Je cherche le sol"; self.alert = false; self.stage = .scan
        } }
    }
    func cancel() { halt(); stage = .intro }
    private func halt() { view.session.pause(); UIApplication.shared.isIdleTimerDisabled = false; run.stop() }
    func accept() { controlsOnTop = false; stage = .ready }
    func start() {
        guard let n = run.nozzle, let y = floorY else { return }
        var t = matrix_identity_float4x4; t.columns.3 = SIMD4(Float(n.at.x), Float(y), Float(n.at.z), 1)
        let a = ARAnchor(name: "repere", transform: t); view.session.add(anchor: a); mark = a; origin = V3(n.at.x, y, n.at.z)
        run.start(); trailNode.isHidden = false; cross.isHidden = false; dots.isHidden = true; stage = .run
    }
    func finish(back: Bool) {
        report = run.report(back: back, origin: origin)
        bigMap = plan(700, scale: true); halt(); stage = .report
    }
    var deviceText: String { "iOS \(UIDevice.current.systemVersion), appli \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")" }

    private func resetTaps() { firstTap = nil; tapNode?.removeFromParentNode(); tapNode = nil; calibrated = false; seen = false; bar.isHidden = true; run.clearNozzle(); hint = "Pose l'aspirateur, puis touche un bout de l'embout à l'écran, et ensuite l'autre bout." }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard stage == .aim, let f = view.session.currentFrame, let y = floorY else { return }
        let p = g.location(in: view), size = view.bounds.size
        let n = CGPoint(x: p.x / size.width, y: p.y / size.height).applying(f.displayTransform(for: .portrait, viewportSize: size).inverted())
        let q = Pt(n.x * Double(small.w), n.y * Double(small.h)), lens = self.lens(f), pose = self.pose(f)
        controlsOnTop = p.y > size.height * 0.5
        guard let a = firstTap else {
            resetTaps()
            guard let h = lens.floorHit(q, pose, floorY: y) else { hint = "Ce point n'est pas sur le sol. Touche un bout de l'embout."; return }
            firstTap = q; hint = "Premier bout noté. Sans bouger le téléphone, touche l'autre bout."
            let s = SCNNode(geometry: SCNSphere(radius: 0.012)); s.geometry?.firstMaterial = flat(.systemYellow); s.position = SCNVector3(h.x, y, h.z); view.scene.rootNode.addChildNode(s); tapNode = s
            return
        }
        guard let im = shrink(f.capturedImage) else { return }
        // Le premier bout est repris à sa place dans la pièce, au cas où le téléphone a un peu bougé entre les deux
        let first = tapNode.flatMap { lens.project(V3(Double($0.position.x), y, Double($0.position.z)), pose) } ?? a
        let r = run.calibrate(first, q, image: im, pose: pose, lens: lens, floorY: y)
        firstTap = nil; tapNode?.removeFromParentNode(); tapNode = nil
        switch r {
        case .ok(let w): calibrated = true; seen = true; widthText = "\(Int((w * 100).rounded())) cm"
        case .wrongSize(let w): hint = "Ces deux points sont à \(Int((w * 100).rounded())) cm l'un de l'autre, ce n'est pas la taille d'un embout. Recommence par un bout."
        case .notFloor: hint = "Ce point n'est pas sur le sol. Recommence par un bout."
        case .unreadable: hint = "L'embout est trop près du bord de l'image. Cadre-le mieux, puis recommence."
        }
    }

    // MARK: À chaque image

    func session(_ session: ARSession, didUpdate f: ARFrame) {
        guard ![.intro, .report].contains(stage) else { return }
        let now = f.timestamp; frameNo += 1
        let trouble = Self.trouble(f.camera.trackingState)
        updateFloor(f)
        if let id = mark?.identifier, let a = f.anchors.first(where: { $0.identifier == id }) { let c = a.transform.columns.3; origin = V3(Double(c.x), Double(c.y), Double(c.z)) }

        if stage == .scan {
            if scanStart == 0 { scanStart = now }
            if floorY != nil, trouble == nil { floorSince = floorSince ?? now } else { floorSince = nil }
            set(\.status, trouble.map { "Je cherche le sol (\($0))" } ?? (floorY == nil ? "Je cherche le sol" : "Sol repéré"))
            if now - scanStart > 15, floorY == nil { set(\.slowScan, true) }
            if let s = floorSince, now - s > 1.5 { stage = .aim }
        }
        guard let y = floorY else { return }
        let image = run.nozzle != nil && frameNo % 2 == 0 ? shrink(f.capturedImage) : nil
        run.frame(now: now, pose: pose(f), lens: lens(f), floorY: y, origin: origin, image: image, trouble: trouble)
        show(y, trouble)
    }
    private func set<T: Equatable>(_ k: ReferenceWritableKeyPath<ARController, T>, _ v: T) { if self[keyPath: k] != v { self[keyPath: k] = v } }

    private func show(_ y: Double, _ trouble: String?) {
        if stage != .run, stage != .finish {
            dots.isHidden = false
            if let c = view.session.currentFrame?.camera.transform.columns.3 { dots.position = SCNVector3((c.x * 4).rounded() / 4, Float(y) + 0.001, (c.z * 4).rounded() / 4) }
        }
        if let n = run.nozzle {
            bar.isHidden = false; bar.position = SCNVector3(n.at.x, y + 0.01, n.at.z); bar.eulerAngles.y = Float(atan2(-n.dz, n.dx))
            (bar.geometry as? SCNBox)?.width = run.width; bar.opacity = run.tracked ? 1 : 0.35
        }
        if stage == .aim || stage == .ready { set(\.seen, run.tracked); set(\.status, trouble.map { "Position perdue (\($0))" } ?? "Sol repéré"); set(\.alert, trouble != nil) }
        guard stage == .run || stage == .finish else { return }
        trailNode.position = SCNVector3(origin.x, y + 0.003, origin.z); cross.position = SCNVector3(origin.x, y + 0.006, origin.z)
        let t = Int(run.time); set(\.clock, String(format: "%d:%02d", t / 60, t % 60)); set(\.alert, run.pause != nil)
        switch run.pause {
        case .tracking(let w)?: set(\.status, "Position perdue (\(w))")
        case .nozzle?: set(\.status, "Embout non vu")
        default: set(\.status, String(format: "%.1f m²", run.trail.area).replacingOccurrences(of: ".", with: ","))
        }
        if frameNo % 6 == 0, painted != run.trail.count { painted = run.trail.count; cells.diffuse.contents = trailImage() }
        if frameNo % 12 == 0 { map = plan(236, scale: false) }
    }

    private static func trouble(_ s: ARCamera.TrackingState) -> String? {
        switch s {
        case .normal, .limited(.excessiveMotion): return nil           // mouvement rapide : ARKit garde une position utilisable
        case .limited(.insufficientFeatures): return "sol trop sombre ou trop uni"
        case .limited(.initializing): return "démarrage"
        case .limited(.relocalizing): return "je me repère à nouveau"
        default: return "caméra indisponible"
        }
    }
    /// Le sol : le plan qu'ARKit reconnaît comme sol, sinon le plus bas des grands plans horizontaux.
    private func updateFloor(_ f: ARFrame) {
        let camY = f.camera.transform.columns.3.y
        func height(_ p: ARPlaneAnchor) -> Float { (p.transform * SIMD4(p.center, 1)).y }
        let planes = f.anchors.compactMap { $0 as? ARPlaneAnchor }.filter { $0.alignment == .horizontal && height($0) < camY - 0.25 && $0.planeExtent.width * $0.planeExtent.height > 0.15 }
        let known = planes.filter { $0.classification == .floor }
        guard let best = (known.isEmpty ? planes : known).min(by: { height($0) < height($1) }) else { return }
        // Une fois l'essai lancé, on ne change de plan que si l'ancien a disparu
        if run.running, let id = floorID, let p = planes.first(where: { $0.identifier == id }) { floorY = Double(height(p)); return }
        floorID = best.identifier; floorY = Double(height(best))
    }
    func session(_ s: ARSession, didFailWithError e: Error) { halt(); error = "La réalité augmentée s'est arrêtée : \(e.localizedDescription)"; stage = .intro }

    private func pose(_ f: ARFrame) -> Pose {
        let m = f.camera.transform; func v(_ c: SIMD4<Float>) -> V3 { V3(Double(c.x), Double(c.y), Double(c.z)) }
        return Pose(right: v(m.columns.0), up: v(m.columns.1), back: v(m.columns.2), p: v(m.columns.3))
    }
    private func lens(_ f: ARFrame) -> Lens {
        let k = f.camera.intrinsics, r = f.camera.imageResolution, sx = Double(small.w) / r.width, sy = Double(small.h) / r.height
        return Lens(fx: Double(k.columns.0.x) * sx, fy: Double(k.columns.1.y) * sy, cx: Double(k.columns.2.x) * sx, cy: Double(k.columns.2.y) * sy)
    }
    /// Réduit l'image de la caméra (luminance + couleur) à 160 x 120.
    private func shrink(_ b: CVPixelBuffer) -> SmallImage? {
        guard CVPixelBufferGetPlaneCount(b) == 2 else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let yb = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self), let cb = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), ys = CVPixelBufferGetBytesPerRowOfPlane(b, 0), cs = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        let dx = W / small.w, dy = H / small.h, w = small.w, h = small.h
        guard dx > 0, dy > 0 else { return nil }
        let px = [UInt8](unsafeUninitializedCapacity: w * h * 3) { out, n in
            for y in 0..<h { for x in 0..<w {
                let X = x * W / w, Y = y * H / h; var s = 0
                for j in 0..<4 { for i in 0..<4 { s += Int(yb[(Y + j * dy / 4) * ys + X + i * dx / 4]) } }
                let c = (Y + dy / 2) / 2 * cs + (X + dx / 2) / 2 * 2, o = (y * w + x) * 3
                out[o] = UInt8(s / 16); out[o + 1] = cb[c]; out[o + 2] = cb[c + 1]
            } }
            n = w * h * 3
        }
        return SmallImage(w: w, h: h, px: px)
    }

    // MARK: Dessin

    private func flat(_ c: UIColor) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; m.writesToDepthBuffer = false; return m }
    private func buildNodes() {
        let side = Double(Trail.size) * Trail.cell
        let p = SCNPlane(width: side, height: side); cells.lightingModel = .constant; cells.isDoubleSided = true; cells.writesToDepthBuffer = false
        cells.diffuse.magnificationFilter = .nearest; cells.diffuse.contents = UIColor.clear; p.firstMaterial = cells
        let lay = SCNNode(geometry: p); lay.eulerAngles.x = -.pi / 2; trailNode.addChildNode(lay)
        // Points blancs tous les 25 cm
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in UIColor.white.withAlphaComponent(0.9).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 29, y: 29, width: 6, height: 6)) }
        let g = SCNPlane(width: 5, height: 5), m = flat(.white); m.diffuse.contents = dot; m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat; m.diffuse.contentsTransform = SCNMatrix4MakeScale(20, 20, 1); g.firstMaterial = m
        let gn = SCNNode(geometry: g); gn.eulerAngles.x = -.pi / 2; dots.addChildNode(gn)
        let b = SCNBox(width: 0.25, height: 0.006, length: 0.025, chamferRadius: 0.003); b.firstMaterial = flat(UIColor(Color.gold)); bar.geometry = b
        for a in [Float.pi / 4, -Float.pi / 4] { let s = SCNNode(geometry: SCNBox(width: 0.14, height: 0.002, length: 0.02, chamferRadius: 0)); s.geometry?.firstMaterial = flat(UIColor(Color.hot)); s.eulerAngles.y = a; cross.addChildNode(s) }
        for (i, n) in [dots, trailNode, cross, bar].enumerated() { n.isHidden = true; n.enumerateHierarchy { c, _ in c.renderingOrder = 10 + i }; view.scene.rootNode.addChildNode(n) }
    }
    /// Une case = un pixel ; le haut de l'image est le côté -z du repère.
    private func trailImage(alpha: UInt8 = 140) -> CGImage? {
        let n = Trail.size; let a = Double(alpha) / 255
        var px = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) where run.trail.cells[i] != 0 { px[i * 4] = UInt8(61 * a); px[i * 4 + 1] = UInt8(240 * a); px[i * 4 + 2] = UInt8(176 * a); px[i * 4 + 3] = alpha }
        guard let d = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: d, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    private func plan(_ side: CGFloat, scale: Bool) -> UIImage {
        let half = Double(Trail.size / 2), here = run.nozzle.map { ($0.at.x - origin.x, $0.at.z - origin.z) } ?? (0, 0)
        let b = run.trail.box, x0 = min(b.map { (Double($0.0) - half) * Trail.cell } ?? 0, here.0, 0), x1 = max(b.map { (Double($0.2 + 1) - half) * Trail.cell } ?? 0, here.0, 0)
        let z0 = min(b.map { (Double($0.1) - half) * Trail.cell } ?? 0, here.1, 0), z1 = max(b.map { (Double($0.3 + 1) - half) * Trail.cell } ?? 0, here.1, 0)
        let span = max(1.5, x1 - x0, z1 - z0) * 1.15, k = Double(side) / span, ox = (x0 + x1 - span) / 2, oz = (z0 + z1 - span) / 2
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { c in
            UIColor(Color.panel).setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side)); c.cgContext.interpolationQuality = .none
            if let t = trailImage(alpha: 255) { let w = Double(Trail.size) * Trail.cell; UIImage(cgImage: t).draw(in: CGRect(x: (-w / 2 - ox) * k, y: (-w / 2 - oz) * k, width: w * k, height: w * k)) }
            func dot(_ x: Double, _ z: Double, _ col: Color) { let r = Double(side) * 0.025; UIColor(col).setFill(); c.cgContext.fillEllipse(in: CGRect(x: (x - ox) * k - r, y: (z - oz) * k - r, width: 2 * r, height: 2 * r)) }
            dot(0, 0, .hot); dot(here.0, here.1, .gold)
            if scale { UIColor(Color.ink).setFill(); c.fill(CGRect(x: 28, y: Double(side) - 36, width: k, height: 6)); ("1 m" as NSString).draw(at: CGPoint(x: 28, y: Double(side) - 74), withAttributes: [.font: UIFont(name: "ChakraPetch-Bold", size: 26) ?? .boldSystemFont(ofSize: 26), .foregroundColor: UIColor(Color.ink)]) }
        }
    }

    // MARK: Captures d'écran automatiques (simulateur, sans caméra)

    func demoIfAsked() {
        guard let i = CommandLine.arguments.firstIndex(of: "-demo"), i + 1 < CommandLine.arguments.count else { return }
        #if targetEnvironment(simulator)
        let lens = Lens(fx: 120, fy: 120, cx: 80, cy: 60), name = CommandLine.arguments[i + 1]
        if name == "intro" { return }
        let began = Date(); defer { NSLog("DEMO %@ prête en %.1f s", name, Date().timeIntervalSince(began)) }
        // Vue de dessus : l'image factice est unie, l'embout est donc « non vu » après un moment, ce qui montre aussi une interruption
        func pose(_ t: Double) -> Pose { let k = floor(t / 1.5), q = t / 1.5 - k, z = (Int(k) % 2 == 0 ? q : 1 - q) * 1.6; return Pose(right: V3(1, 0, 0), up: V3(0, 0, -1), back: V3(0, 1, 0), p: V3(0.22 * k, 1, -z)) }
        let im = SmallImage(w: 160, h: 120, px: (0..<(160 * 120 * 3)).map { n in let p = n / 3, x = p % 160, y = p / 160; return abs(x - 80) < 16 && abs(y - 60) < 6 ? 40 : UInt8(170 + (x * 7 + y * 13) % 20) })
        floorY = 0; _ = run.calibrate(Pt(65, 60), Pt(95, 60), image: im, pose: pose(0), lens: lens, floorY: 0); run.start()
        for n in 0..<360 { run.frame(now: Double(n) / 30, pose: pose(Double(n) / 30), lens: lens, floorY: 0, origin: V3(0, 0, 0), image: im, trouble: (150..<170).contains(n) ? "sol trop sombre ou trop uni" : nil) }
        map = plan(236, scale: false); clock = "0:12"; status = String(format: "%.1f m²", run.trail.area).replacingOccurrences(of: ".", with: ","); widthText = "25 cm"; seen = true
        hint = "Pose l'aspirateur, puis touche un bout de l'embout à l'écran, et ensuite l'autre bout."
        switch name {
        case "aim": calibrated = true; controlsOnTop = true; status = "Sol repéré"; stage = .aim
        case "run": stage = .run
        case "finish": stage = .finish
        case "report": report = run.report(back: true, origin: V3(0, 0, 0)); bigMap = plan(700, scale: true); stage = .report
        default: break
        }
        #endif
    }
}
