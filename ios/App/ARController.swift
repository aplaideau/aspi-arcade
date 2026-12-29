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
    enum Stage { case intro, setup, relocate, scan, aim, ready, run, finish, report }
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
    @Published var rooms: [RoomPlan] = []
    @Published private(set) var room: RoomPlan?
    @Published var relocSlow = false
    @Published private(set) var manual = false
    @Published var saveNote: String?
    @Published var mapNote: String?
    @Published var mapReady = false
    /// Vitesse de l'embout (m/s) et alerte « trop vite ».
    @Published var speed = 0.0
    @Published var tooFast = false
    /// Réglages : vitesse maximum (m/s) et temps d'aspiration pour qu'une zone soit verte (s).
    @Published var speedLimit = UserDefaults.standard.object(forKey: "vitesseMax") as? Double ?? 1.0 { didSet { UserDefaults.standard.set(speedLimit, forKey: "vitesseMax") } }
    @Published var needed = UserDefaults.standard.object(forKey: "passagesNecessaires") as? Int ?? 2 { didSet { UserDefaults.standard.set(needed, forKey: "passagesNecessaires") } }
    private let buzz = UINotificationFeedbackGenerator()
    private var lastBuzz = 0.0
    /// Recalage de l'embout en cours de partie : le chrono est en pause, la trace est gardée.
    @Published private(set) var recal = false
    @Published private(set) var autoFound = false
    // Jeu
    @Published var player = UserDefaults.standard.string(forKey: "pseudo") ?? "AAA" { didSet { UserDefaults.standard.set(player, forKey: "pseudo") } }
    @Published var mode = GameMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .five { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") } }
    @Published private(set) var pendingRoom: RoomPlan?
    @Published private(set) var gameOn = false
    @Published var mult = 1
    /// Phrase d'aide en bas de l'écran, et sens de la flèche vers l'objet le plus proche hors de l'écran (radians, 0 = vers le haut).
    @Published var help: String?
    @Published var pointer: Double?
    @Published var pointerGold = true
    @Published private(set) var discovering = false
    @Published var showTuto = false
    /// Captures d'écran de démonstration : feuille à ouvrir sur l'accueil.
    @Published var demoSheet: String?
    /// Captures d'écran de démonstration : ce que filmerait la caméra (le simulateur n'en a pas).
    @Published var demoBackground: UIImage?
    static func demoImage(_ name: String) -> UIImage? { Bundle.main.path(forResource: name, ofType: "jpg").flatMap { UIImage(contentsOfFile: $0) } }
    @Published private(set) var timeNote: String?
    private var newRef: Double?, newBest: Double?
    @Published var score = 0
    @Published var comboFrac = 0.0
    @Published var coinsWon = 0
    @Published var bossProgress: Double?
    @Published var flash: String?
    @Published var flashId = 0
    @Published private(set) var lastGame: GameRecord?
    @Published private(set) var lastBest: GameRecord?
    @Published private(set) var lastRank = 0
    private var game: GameSession?, gameT = 0.0, flashUntil = 0.0, recordSaved = false
    private let sfx = Sfx(), layer = GameLayer()
    let scores = ScoreStore()
    let wallet = WalletStore()
    /// Fin de partie : pièces ajoutées à la cagnotte, ou raison pour laquelle elles ne le sont pas.
    @Published private(set) var walletNote: String?
    /// Partage avec les autres téléphones de la maison.
    weak var sync: HouseSync?
    private func pushSync() { Task { @MainActor [weak self] in await self?.sync?.run() } }
    let view = ARSCNView()

    private let small = (w: 160, h: 120)
    private var run = CleaningRun()
    private var floorID: UUID?, floorY: Double?, mark: ARAnchor?, markPos = V3(0, 0, 0)
    // Repère de la pièce : son plan est dessiné à partir de là
    private var piece: ARAnchor?, origin = V3(0, 0, 0), yaw = 0.0, relocStart = 0.0
    private var roomDays: [Int32] = [], today = RoomPlan.day(Date()), grid: [UInt8] = [], summary: RoomPlan.Summary?, box: (Int, Int, Int, Int)?
    private var pendingMap: ARWorldMap?, newRoomDir = 0.0
    let store = RoomStore()
    private var nozzleMemory: NozzleMemory? = UserDefaults.standard.data(forKey: "embout").flatMap { try? JSONDecoder().decode(NozzleMemory.self, from: $0) }
    private var firstTap: Pt?, tapNode: SCNNode?, frameNo = 0, scanStart = 0.0, floorSince: Double?, painted = -1
    private let trailNode = SCNNode(), dots = SCNNode(), bar = SCNNode(), cross = SCNNode()
    private let cells = SCNMaterial()

    override init() {
        super.init()
        view.session.delegate = self
        view.automaticallyUpdatesLighting = false
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        buildNodes()
        trailNode.addChildNode(layer.root)
        rooms = store.list()
    }

    // MARK: Déroulement

    /// `room` nil : nouvelle pièce. `manualRealign` : on n'utilise pas la carte, l'utilisateur se recale sur le départ.
    func begin(_ room: RoomPlan? = nil, manualRealign: Bool = false) {
        error = nil
        guard ARWorldTrackingConfiguration.isSupported else { error = "Cet iPhone ne gère pas la réalité augmentée."; return }
        AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async {
            guard ok else { self.error = "La caméra est bloquée. Autorise-la dans Réglages > Aspi Arcade, puis réessaie."; return }
            self.run = CleaningRun(); self.floorID = nil; self.floorY = nil; self.mark = nil; self.piece = nil; self.floorSince = nil; self.scanStart = 0; self.painted = -1
            self.resetTaps(); self.map = nil; self.slowScan = false; self.relocSlow = false; self.controlsOnTop = false; self.cells.diffuse.contents = UIColor.clear
            self.room = room; self.today = RoomPlan.day(Date()); self.roomDays = room?.dense() ?? []; self.pendingMap = nil; self.saveNote = nil; self.mapNote = nil; self.mapReady = false; self.recal = false
            self.refreshGrid()
            for n in [self.trailNode, self.dots, self.bar, self.cross] { n.isHidden = true }
            let c = ARWorldTrackingConfiguration(); c.planeDetection = [.horizontal]; c.worldAlignment = .gravity; c.isLightEstimationEnabled = false
            let saved = room != nil && !manualRealign ? self.store.map(room!) : nil
            c.initialWorldMap = saved
            self.manual = room != nil && saved == nil
            self.view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
            UIApplication.shared.isIdleTimerDisabled = true
            self.alert = false; self.relocStart = 0
            if saved != nil { self.status = "Je reconnais la pièce"; self.stage = .relocate } else { self.status = "Je cherche le sol"; self.stage = .scan }
        } }
    }
    func realignByHand() { begin(room, manualRealign: true) }
    func delete(_ p: RoomPlan) { store.delete(p); scores.deleteRoom(p.id); rooms = store.list(); let s = sync, id = p.id; Task { @MainActor in s?.deleted(id) } }
    /// Des pièces ou des scores sont arrivés d'un autre téléphone.
    func reloadShared() { rooms = store.list() }
    /// Écran de préparation de la partie, avant la caméra.
    func prepare(_ room: RoomPlan?) {
        pendingRoom = room; error = nil
        // Pièce nouvelle : on la découvre d'abord en entier, sans chrono. Pièce connue : jusqu'à 100 % par défaut.
        if mode != .free { mode = canPlayFull ? .full : .discover }
        stage = .setup
    }
    /// « Jusqu'à 100 % » n'a de sens que pour une pièce dont on connaît déjà le sol.
    var canPlayFull: Bool { pendingRoom.map { progress(of: $0).known > 0 } ?? false }
    func topScores(_ room: String) -> [GameRecord] { scores.top(room) }
    func progress(of p: RoomPlan) -> RoomPlan.Summary { RoomPlan.classify(days: p.dense(), trail: nil, today: RoomPlan.day(Date())).summary }
    func cancel() { halt(); stage = .intro }
    private func halt() { view.session.pause(); UIApplication.shared.isIdleTimerDisabled = false; run.stop(); sfx.stop(); gameOn = false; game = nil; layer.clear() }
    func accept() {
        controlsOnTop = false
        if let m = run.memory, let d = try? JSONEncoder().encode(m) { nozzleMemory = m; UserDefaults.standard.set(d, forKey: "embout") }
        if recal { recal = false; run.resume(); stage = .run } else { stage = .ready }
    }
    func recalibrate() { run.hold(); resetTaps(); recal = true; controlsOnTop = false; stage = .aim }
    func start() {
        guard let n = run.nozzle, let y = floorY else { return }
        var t = matrix_identity_float4x4; t.columns.3 = SIMD4(Float(n.at.x), Float(y), Float(n.at.z), 1)
        let a = ARAnchor(name: "repere", transform: t); view.session.add(anchor: a); mark = a; markPos = V3(n.at.x, y, n.at.z)
        if piece == nil {
            // Nouvelle pièce : son repère est ce départ. Pièce non reconnue : on la recale sur le sens du tout premier départ.
            let worldDir = atan2(n.dz, n.dx)
            let turn = room.map { $0.startDir - worldDir } ?? 0
            newRoomDir = worldDir
            let c = Float(cos(turn)), sn = Float(sin(turn))
            var m = matrix_identity_float4x4
            m.columns.0 = SIMD4(c, 0, -sn, 0); m.columns.2 = SIMD4(sn, 0, c, 0); m.columns.3 = t.columns.3
            let p = ARAnchor(name: "piece", transform: m); view.session.add(anchor: p); piece = p
            origin = markPos; yaw = turn
        }
        run.speedLimit = speedLimit; run.needed = needed; buzz.prepare()
        run.start(); trailNode.isHidden = false; cross.isHidden = false; dots.isHidden = true; stage = .run
        // La partie
        layer.clear(); lastGame = nil; recordSaved = false; gameT = 0
        if mode != .free {
            game = GameSession(duration: mode.duration, discover: mode == .discover, refTime: room.flatMap { $0.bestTime ?? $0.refTime }); discovering = mode == .discover; gameOn = true; help = nil; pointer = nil; mult = 1; score = 0; comboFrac = 0; coinsWon = 0; bossProgress = nil
            sfx.start(); sfx.play("go"); say("ASPIRE !", 1.5)
        } else { game = nil; gameOn = false }
    }
    private func say(_ t: String, _ secs: Double = 1.6) { flash = t; flashId += 1; flashUntil = CACurrentMediaTime() + secs }
    /// Fait avancer la partie d'une image.
    /// Phrase d'aide et flèche vers l'objet à aller chercher.
    private func aim(_ g: GameSession) {
        let here = run.nozzle.map { $0.at.inRoom(origin: origin, yaw: yaw) }
        let target = g.boss ?? g.items.first { $0.kind == .monster } ?? g.items.first { $0.kind == .giant }
            ?? g.items.filter { $0.kind == .coin }.min { a, b in here.map { hypot(a.x - $0.x, a.z - $0.z) < hypot(b.x - $0.x, b.z - $0.z) } ?? false }
        var text: String
        if run.isTooFast { text = "Ralentis : trop vite, ça ne compte pas" }
        else if let t = target {
            switch t.kind {
            case .boss: text = "Rends tout le grand cercle rouge vert !"
            case .monster: text = "Monstre ! Rends son cercle vert pour l'aspirer"
            case .giant: text = "Pièce géante : aspire sous elle jusqu'au vert"
            case .coin: text = "Aspire sous une pièce d'or : elle est gagnée quand le sol devient vert"
            }
            if t.progress > 0.05, t.kind != .coin { text += " · \(Int(t.progress * 100)) %" }
        } else { text = g.discover ? "Aspire toute la pièce, puis touche « Pièce finie »" : "Continue à faire du vert" }
        set(\.help, text)
        // Flèche si l'objet est hors de l'écran (ou derrière le téléphone)
        guard let t = target else { set(\.pointer, nil); return }
        let w = trailNode.convertPosition(SCNVector3(t.x, 0, t.z), to: nil), p = view.projectPoint(w), size = view.bounds.size
        let behind = p.z > 1, cx = Double(size.width) / 2, cy = Double(size.height) / 2
        var vx = Double(p.x) - cx, vy = Double(p.y) - cy
        if behind { vx = -vx; vy = -vy }
        let inside = !behind && abs(vx) < cx * 0.85 && abs(vy) < cy * 0.8
        set(\.pointerGold, t.kind == .coin || t.kind == .giant)
        set(\.pointer, inside ? nil : (atan2(vx, -vy) * 12).rounded() / 12)
    }
    private func stepGame(_ now: Double) {
        guard var g = game, stage == .run else { return }
        let dt = gameT == 0 ? 0 : min(0.25, now - gameT); gameT = now
        let here = run.nozzle.map { $0.at.inRoom(origin: origin, yaw: yaw) }
        let ev = g.frame(dt: dt, trail: run.trail, days: roomDays, today: today, nozzle: here, tooFast: run.isTooFast, paused: run.pause != nil, percent: summary?.percent ?? 0)
        game = g
        for e in ev {
            switch e {
            case .coin(_, let v): sfx.play(v > 1 ? "bigcoin" : "coin")
            case .giant(let p): sfx.play("giant"); say("+\(p) !")
            case .spawnGiant: sfx.play("up"); say("PIÈCE GÉANTE !")
            case .monster: sfx.play("alarm"); say("MONSTRE DE\nPOUSSIÈRE !")
            case .monsterDown(let p): sfx.play("giant"); say("MONSTRE ASPIRÉ\n+\(p)")
            case .escaped: sfx.play("lost"); say("IL S'EST ENFUI")
            case .bossStart: sfx.play("alarm"); say("BOSS !\nRENDS SA ZONE VERTE", 2.5); buzz.notificationOccurred(.warning)
            case .bossWin: sfx.play("win"); say("BOSS VAINCU !\nSCORE x2", 3); buzz.notificationOccurred(.success)
            case .bossFail: sfx.play("lose"); say("LE BOSS\nS'EST ÉCHAPPÉ", 2.5)
            case .multUp(let m): sfx.play("up"); say(m == GameSession.maxMult ? "x8 MAXIMUM !" : "x\(m)", 1)
            case .comboLost: sfx.play("lost"); say("COMBO PERDU", 1.2)
            case .timeBonus(let p, let s): sfx.play("win"); say("PLUS RAPIDE !\n-\(Int(s.rounded())) s : +\(p)", 3)
            case .end: break
            }
        }
        layer.sync(g.items, blink: Int(now * 6) % 2 == 0)
        set(\.mult, g.mult); set(\.coinsWon, g.coins); set(\.score, g.score)
        if frameNo % 3 == 0 { set(\.comboFrac, g.mult == GameSession.maxMult ? 1 : (g.combo / GameSession.comboStep * 20).rounded() / 20) }
        set(\.bossProgress, g.boss.map { ($0.progress * 20).rounded() / 20 })
        if flash != nil, CACurrentMediaTime() > flashUntil { flash = nil }
        if frameNo % 3 == 0 { aim(g) }
        if g.over { endGame() }
    }
    /// Fin de partie (temps écoulé, pièce finie, ou bouton Terminer).
    func endGame() {
        guard let g = game else { return }
        lastGame = GameRecord(who: player, room: room?.id ?? "", score: g.score, coins: g.coins, date: Date().timeIntervalSince1970, duration: g.elapsed, boss: g.bossWon)
        let list = room.map { scores.top($0.id) } ?? []
        lastBest = list.first; lastRank = 1 + list.filter { $0.score > g.score }.count
        // Temps de la pièce entière : référence à la découverte, record ensuite
        newRef = nil; newBest = nil; timeNote = nil
        let mmss = { (t: Double) in String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
        if g.discover { newRef = g.elapsed; timeNote = "Temps de référence : \(mmss(g.elapsed)). La prochaine fois, finis la pièce plus vite pour gagner un bonus." }
        else if g.duration == nil, (summary?.percent ?? 0) >= 100 {
            let best = room?.bestTime ?? room?.refTime
            if best.map({ g.elapsed < $0 }) ?? true { newBest = g.elapsed; timeNote = "Nouveau record de la pièce : \(mmss(g.elapsed))" + (best.map { " (avant \(mmss($0)))" } ?? "") }
            else if let b = best { timeNote = "Pièce finie en \(mmss(g.elapsed)). Record à battre : \(mmss(b))." }
        }
        // Cagnotte : l'appli vérifie que la partie a été jouée pour de vrai
        let seen = run.time > 0 ? run.seen / run.time : 0, fast = run.time > 0 ? run.tooFast / run.time : 0
        if let why = Wallet.check(duration: g.elapsed, green: run.trail.doneArea, tracked: seen, tooFast: fast) { walletNote = "Pas de pièces pour la cagnotte : \(why.lowercased())." }
        else if g.coins > 0, let rec = lastGame {
            wallet.change { $0.earn(who: player, coins: g.coins, room: room?.id ?? "", label: room?.name ?? "Nouvelle pièce", score: g.score, percent: summary?.percent ?? 0, duration: g.elapsed, id: rec.id ?? UUID().uuidString) }
            walletNote = "+\(g.coins) pièces dans ta cagnotte (\(wallet.wallet.balance(player)) en tout)"
        } else { walletNote = nil }
        game = nil; gameOn = false; discovering = false; help = nil; pointer = nil; layer.clear(); flash = nil
        finish(back: false)
    }
    private func saveRecord(_ roomId: String) {
        guard var r = lastGame, !recordSaved else { return }
        r.room = roomId; scores.add(r); lastGame = r; recordSaved = true
        if let id = r.id, let name = room?.name { wallet.change { $0.attach(id, room: roomId, label: name) } }
    }
    func finish(back: Bool) {
        refreshGrid()
        var extra: [(String, String)] = []
        if let sm = summary {
            extra.append(("Pièce", room?.name ?? "nouvelle"))
            if room != nil { extra.append(("Fait aujourd'hui", "\(sm.percent) % du sol connu")) }
            if sm.once > 0 { extra.append(("À repasser (pas assez aspiré)", m2(RoomPlan.Summary.area(sm.once)))) }
            if sm.forgotten > 0 { extra.append(("Oublié ou à refaire", m2(RoomPlan.Summary.area(sm.forgotten)))) }
        }
        report = run.report(back: back, origin: markPos).adding(extra)
        bigMap = plan(700, scale: true)
        let quality = view.session.currentFrame?.worldMappingStatus
        if quality != .mapped && quality != .extending { mapNote = "La pièce a été peu filmée : la prochaine fois, je risque de ne pas la reconnaître. Filme aussi les murs et les meubles en jouant." }
        run.stop(); stage = .report
        if let m = mark { view.session.remove(anchor: m) }
        // La carte de la pièce, pour la reconnaître la prochaine fois
        view.session.getCurrentWorldMap { map, _ in DispatchQueue.main.async {
            self.pendingMap = map; self.mapReady = true; self.halt()
            if self.room != nil { self.saveRoom(name: nil) }
        } }
    }
    /// Pièce déjà connue : on ajoute la partie. Nouvelle pièce : on l'enregistre sous ce nom.
    func saveRoom(name: String?) {
        var p = room ?? RoomPlan(name: name ?? "Pièce", created: Date().timeIntervalSince1970, startDir: newRoomDir)
        if let n = name { p.name = n }
        p.updated = Date().timeIntervalSince1970
        p.merge(run.trail, day: today)
        if let r = newRef, p.refTime == nil { p.refTime = r }
        if let b = newBest { p.bestTime = b; if p.refTime == nil { p.refTime = b } }
        newRef = nil; newBest = nil
        do { try store.save(p, map: pendingMap); room = p; rooms = store.list(); saveRecord(p.id); pushSync(); saveNote = "\(p.name) est enregistré. Choisis-le la prochaine fois pour continuer son plan." }
        catch { saveNote = "Je n'ai pas pu enregistrer la pièce : \(error.localizedDescription)" }
    }
    private func m2(_ v: Double) -> String { String(format: "%.1f m²", v).replacingOccurrences(of: ".", with: ",") }
    var deviceText: String { "iOS \(UIDevice.current.systemVersion), appli \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")" }

    private func resetTaps() { autoFound = false; firstTap = nil; tapNode?.removeFromParentNode(); tapNode = nil; calibrated = false; seen = false; bar.isHidden = true; run.clearNozzle(); hint = "Pose l'aspirateur, puis touche un bout de l'embout à l'écran, et ensuite l'autre bout." }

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
        if let id = mark?.identifier, let a = f.anchors.first(where: { $0.identifier == id }) { let c = a.transform.columns.3; markPos = V3(Double(c.x), Double(c.y), Double(c.z)) }
        // Repère de la pièce, retrouvé avec la carte ou posé au départ ; ARKit peut l'affiner en cours de route
        if let p = f.anchors.first(where: { $0.name == "piece" }), trouble == nil || piece != nil {
            piece = p; let m = p.transform; origin = V3(Double(m.columns.3.x), Double(m.columns.3.y), Double(m.columns.3.z)); yaw = Double(atan2(-m.columns.0.z, m.columns.0.x))
        }
        // Les repères de départ des parties précédentes ne servent plus
        for a in f.anchors where a.name == "repere" && a.identifier != mark?.identifier { session.remove(anchor: a) }

        if stage == .relocate {
            if relocStart == 0 { relocStart = now }
            if piece != nil, trouble == nil { stage = .scan; set(\.status, "\(room?.name ?? "Pièce") reconnu") }
            else { set(\.status, "Je reconnais la pièce"); if now - relocStart > 20 { set(\.relocSlow, true) } }
            show(floorY ?? 0, trouble); return
        }

        if stage == .scan {
            if scanStart == 0 { scanStart = now }
            if floorY != nil, trouble == nil { floorSince = floorSince ?? now } else { floorSince = nil }
            set(\.status, trouble.map { "Je cherche le sol (\($0))" } ?? (floorY == nil ? "Je cherche le sol" : "Sol repéré"))
            if now - scanStart > 15, floorY == nil { set(\.slowScan, true) }
            if let s = floorSince, now - s > 1.5 { stage = .aim }
        }
        guard let y = floorY else { return }
        // Embout déjà connu : on le cherche tout seul, sans attendre qu'il soit touché à l'écran
        if stage == .aim, !calibrated, firstTap == nil, frameNo % 10 == 0, trouble == nil, let m = nozzleMemory, let im = shrink(f.capturedImage),
           case .ok(let w)? = run.find(m, image: im, pose: pose(f), lens: lens(f), floorY: y) {
            calibrated = true; seen = true; autoFound = true; widthText = "\(Int((w * 100).rounded())) cm"
        }
        let image = run.nozzle != nil && frameNo % 2 == 0 ? shrink(f.capturedImage) : nil
        run.frame(now: now, pose: pose(f), lens: lens(f), floorY: y, origin: origin, yaw: yaw, image: image, trouble: trouble)
        show(y, trouble)
        stepGame(now)
    }
    private func set<T: Equatable>(_ k: ReferenceWritableKeyPath<ARController, T>, _ v: T) { if self[keyPath: k] != v { self[keyPath: k] = v } }

    private func show(_ y: Double, _ trouble: String?) {
        if piece != nil {
            trailNode.isHidden = false; trailNode.position = SCNVector3(origin.x, y + 0.003, origin.z); trailNode.eulerAngles.y = Float(yaw)
            if frameNo % 6 == 0, painted != run.trail.count { painted = run.trail.count; refreshGrid(); cells.diffuse.contents = trailImage() }
        }
        if stage == .relocate { return }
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
        cross.position = SCNVector3(markPos.x, y + 0.006, markPos.z)
        let t = game?.left.map { Int($0.rounded(.up)) } ?? Int(run.time); set(\.clock, String(format: "%d:%02d", t / 60, t % 60)); set(\.alert, run.pause != nil)
        if frameNo % 6 == 0 { set(\.speed, (run.speed * 100).rounded() / 100) }
        set(\.tooFast, run.isTooFast)
        if run.isTooFast, run.time - lastBuzz > 1.2 { lastBuzz = run.time; buzz.notificationOccurred(.warning) }
        switch run.pause {
        case .tracking(let w)?: set(\.status, "Position perdue (\(w))")
        case .nozzle?: set(\.status, "Embout non vu")
        case _ where !run.tracked: set(\.status, "Je cherche l'embout")
        default: set(\.status, room != nil ? "\(summary?.percent ?? 0) % fait · " + m2(run.trail.area) : m2(run.trail.area))
        }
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
        if run.running, let id = floorID, let p = planes.first(where: { $0.identifier == id }) {
            // Un sol nettement plus bas et assez grand est apparu (l'ancien était un tapis, un meuble…) : on le prend
            if best.identifier != id, height(best) < height(p) - 0.04, best.planeExtent.width * best.planeExtent.height > 1 { floorID = best.identifier; floorY = Double(height(best)); return }
            floorY = Double(height(p)); return
        }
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
    private func refreshGrid() { let c = RoomPlan.classify(days: roomDays, trail: run.trail, today: today); grid = c.grid; summary = c.summary; box = c.box }
    /// Couleurs : vert fait aujourd'hui, gris fait ces 7 derniers jours, rouge oublié depuis plus longtemps.
    private static let colors: [(UInt8, UInt8, UInt8, UInt8)] = [(0, 0, 0, 0), (61, 240, 176, 150), (190, 200, 215, 55), (255, 64, 88, 130), (255, 207, 51, 130)]
    /// Une case = un pixel ; le haut de l'image est le côté -z du repère de la pièce.
    private func trailImage(opaque: Bool = false) -> CGImage? {
        let n = Trail.size
        var px = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<min(grid.count, n * n) where grid[i] != 0 {
            let c = Self.colors[Int(grid[i])], a = opaque ? 255 : Double(c.3)
            px[i * 4] = UInt8(Double(c.0) * a / 255); px[i * 4 + 1] = UInt8(Double(c.1) * a / 255); px[i * 4 + 2] = UInt8(Double(c.2) * a / 255); px[i * 4 + 3] = UInt8(a)
        }
        guard let d = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: d, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    /// Plan vu du dessus, dans le repère de la pièce.
    private func plan(_ side: CGFloat, scale: Bool) -> UIImage {
        let half = Double(Trail.size / 2), cell = Trail.cell
        let here = run.nozzle.map { $0.at.inRoom(origin: origin, yaw: yaw) }.map { ($0.x, $0.z) } ?? (0, 0)
        let ms = markPos.inRoom(origin: origin, yaw: yaw), start: (Double, Double) = piece != nil ? (ms.x, ms.z) : (0, 0)
        let x0 = min(box.map { (Double($0.0) - half) * cell } ?? 0, here.0, start.0), x1 = max(box.map { (Double($0.2 + 1) - half) * cell } ?? 0, here.0, start.0)
        let z0 = min(box.map { (Double($0.1) - half) * cell } ?? 0, here.1, start.1), z1 = max(box.map { (Double($0.3 + 1) - half) * cell } ?? 0, here.1, start.1)
        let span = max(1.5, x1 - x0, z1 - z0) * 1.15, k = Double(side) / span, ox = (x0 + x1 - span) / 2, oz = (z0 + z1 - span) / 2
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { c in
            UIColor(Color.panel).setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side)); c.cgContext.interpolationQuality = .none
            if let t = trailImage(opaque: true) { let w = Double(Trail.size) * cell; UIImage(cgImage: t).draw(in: CGRect(x: (-w / 2 - ox) * k, y: (-w / 2 - oz) * k, width: w * k, height: w * k)) }
            func dot(_ p: (Double, Double), _ col: Color) { let r = Double(side) * 0.025; UIColor(col).setFill(); UIColor.black.setStroke(); let e = CGRect(x: (p.0 - ox) * k - r, y: (p.1 - oz) * k - r, width: 2 * r, height: 2 * r); c.cgContext.fillEllipse(in: e); c.cgContext.setLineWidth(r * 0.3); c.cgContext.strokeEllipse(in: e) }
            dot(start, .hot); dot(here, .gold)
            if scale { UIColor(Color.ink).setFill(); c.fill(CGRect(x: 28, y: Double(side) - 36, width: k, height: 6)); ("1 m" as NSString).draw(at: CGPoint(x: 28, y: Double(side) - 74), withAttributes: [.font: UIFont(name: "ChakraPetch-Bold", size: 26) ?? .boldSystemFont(ofSize: 26), .foregroundColor: UIColor(Color.ink)]) }
        }
    }

    // MARK: Captures d'écran automatiques (simulateur, sans caméra)

    func demoIfAsked() {
        guard let i = CommandLine.arguments.firstIndex(of: "-demo"), i + 1 < CommandLine.arguments.count else { return }
        #if targetEnvironment(simulator)
        let lens = Lens(fx: 120, fy: 120, cx: 80, cy: 60), name = CommandLine.arguments[i + 1]
        let began = Date(); defer { NSLog("DEMO %@ prête en %.1f s", name, Date().timeIntervalSince(began)) }
        // Un salon bien délimité (4 m x 3,6 m, canapé et armoire contre les murs), aspiré en bandes :
        // la partie gauche il y a 9 jours (rouge, oubliée), le reste il y a 2 jours (gris)
        today = RoomPlan.day(Date())
        typealias Box = (x0: Double, x1: Double, z0: Double, z1: Double)
        func sweep(_ r: Box, holes: [Box], keep: (Double) -> Bool) -> Trail {
            var t = Trail()
            for x in stride(from: r.x0 + 0.12, through: r.x1 - 0.12, by: 0.22) where keep(x) {
                // la bande s'arrête aux meubles
                var cuts = [(r.z0, r.z1)]
                for h in holes where x > h.x0 - 0.12 && x < h.x1 + 0.12 {
                    cuts = cuts.flatMap { c -> [(Double, Double)] in
                        let a = max(c.0, h.z0 - 0.04), b = min(c.1, h.z1 + 0.04)
                        return a >= b ? [c] : [(c.0, a), (b, c.1)].filter { $0.1 - $0.0 > 0.1 }
                    }
                }
                for c in cuts { for _ in 0..<2 { t.paint(from: V3(x, 0, c.1 - 0.12), to: V3(x, 0, c.0 + 0.12), dx: 1, dz: 0, width: 0.25) } }
            }
            return t
        }
        let salonBox: Box = (-1.6, 2.4, -3.0, 0.6), furniture: [Box] = [(1.5, 2.4, -3.0, -1.3), (-1.6, -1.0, -3.0, -2.45)]
        var salon = RoomPlan(id: "demo", name: "Salon", created: 0, startDir: 0)
        salon.merge(sweep(salonBox, holes: furniture, keep: { $0 < -0.6 }), day: today - 9)
        salon.merge(sweep(salonBox, holes: furniture, keep: { $0 >= -0.6 }), day: today - 2)
        var kitchen = RoomPlan(id: "demo2", name: "Cuisine", created: 0, startDir: 0)
        kitchen.merge(sweep((-1.2, 1.8, -2.4, 0.4), holes: [(-0.2, 0.8, -1.4, -0.6), (-1.2, 1.8, -2.4, -2.0)], keep: { _ in true }), day: today - 12)
        rooms = [kitchen, salon]
        if name == "intro" { return }
        if name == "setup" { prepare(salon); return }
        if name == "tuto" { prepare(nil); showTuto = true; return }
        if name == "cagnotte" || name == "boutique" {
            player = "ANT"
            if wallet.wallet.entries.isEmpty {
                wallet.change { w in
                    w.earn(who: "ANT", coins: 63, room: "d", label: "Salon", score: 12_480, percent: 100, duration: 300, id: UUID().uuidString)
                    w.earn(who: "ANT", coins: 41, room: "d", label: "Couloir", score: 6_200, percent: 92, duration: 240, id: UUID().uuidString)
                    w.earn(who: "ACH", coins: 28, room: "d", label: "Cuisine", score: 3_900, percent: 80, duration: 200, id: UUID().uuidString)
                    _ = try? w.redeem(w.settings.rewards[0].id, who: "ANT")
                }
            }
            demoSheet = name; return
        }
        // Bandes côte à côte, chacune aller-retour (deux passages : elle devient verte)
        func pose(_ t: Double) -> Pose { let k = floor(t / 5), q = (t - 5 * k) / 2.5, z = (q < 1 ? q : 2 - q) * 1.6; return Pose(right: V3(1, 0, 0), up: V3(0, 0, -1), back: V3(0, 1, 0), p: V3(-0.3 + 0.2 * k, 1, -z)) }
        let im = SmallImage(w: 160, h: 120, px: (0..<(160 * 120 * 3)).map { n in let p = n / 3, x = p % 160, y = p / 160; return abs(x - 80) < 16 && abs(y - 60) < 6 ? 40 : UInt8(170 + (x * 7 + y * 13) % 20) })
        room = name == "save" ? nil : salon; roomDays = room?.dense() ?? []
        floorY = 0; _ = run.calibrate(Pt(65, 60), Pt(95, 60), image: im, pose: pose(0), lens: lens, floorY: 0); run.speedLimit = speedLimit; run.start()
        for n in 0..<900 { run.frame(now: Double(n) / 30, pose: pose(Double(n) / 30), lens: lens, floorY: 0, origin: V3(0, 0, 0), image: im, trouble: (400..<420).contains(n) ? "sol trop sombre ou trop uni" : nil) }
        refreshGrid(); map = plan(236, scale: false); clock = "0:12"; speed = (run.speed * 100).rounded() / 100; tooFast = name == "run"; widthText = "25 cm"; seen = true
        status = room != nil ? "\(summary?.percent ?? 0) % fait · " + m2(run.trail.area) : m2(run.trail.area)
        hint = "Pose l'aspirateur, puis touche un bout de l'embout à l'écran, et ensuite l'autre bout."
        switch name {
        case "relocate": status = "Je reconnais la pièce"; relocSlow = true; stage = .relocate
        case "aim": calibrated = true; controlsOnTop = true; status = "Sol repéré"; stage = .aim
        case "run": stage = .run
        case "game":
            demoBackground = Self.demoImage("demo-jeu")
            gameOn = true; mult = 3; score = 8_420; comboFrac = 0.6; coinsWon = 27; bossProgress = 0.45; flash = "MONSTRE ASPIRÉ\n+600"; clock = "0:24"; tooFast = false
            help = "Rends tout le grand cercle rouge vert ! · 45 %"; pointer = nil
            status = "\(summary?.percent ?? 0) % fait · " + m2(run.trail.area); stage = .run
        case "discover":
            demoBackground = Self.demoImage("demo-decouverte")
            gameOn = true; discovering = true; mult = 2; score = 1_260; comboFrac = 0.3; coinsWon = 9; clock = "3:12"; tooFast = false
            help = "Aspire sous une pièce d'or : elle est gagnée quand le sol devient vert"; pointer = -2.4; pointerGold = true
            status = m2(run.trail.area); stage = .run
        case "report", "save", "gameover":
            var extra: [(String, String)] = [("Pièce", room?.name ?? "nouvelle")]
            if let sm = summary, room != nil { extra.append(("Fait aujourd'hui", "\(sm.percent) % du sol connu")); extra.append(("À repasser (pas assez aspiré)", m2(RoomPlan.Summary.area(sm.once)))) }
            report = run.report(back: true, origin: V3(0, 0, 0)).adding(extra); bigMap = plan(700, scale: true)
            mapReady = true
            if room != nil { saveNote = "Salon est enregistré. Choisis-le la prochaine fois pour continuer son plan." }
            if name == "gameover" { lastGame = GameRecord(who: "ANT", room: "demo", score: 12_480, coins: 63, date: Date().timeIntervalSince1970, duration: 300, boss: true); lastRank = 1; timeNote = "Nouveau record de la pièce : 4:41 (avant 6:05)"; walletNote = "+63 pièces dans ta cagnotte (167 en tout)" }
            stage = .report
        default: break
        }
        #endif
    }
}
