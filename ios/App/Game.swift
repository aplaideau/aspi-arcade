import AVFoundation
import AspiCore
import SceneKit
import SwiftUI

/// Mode de jeu choisi avant la partie.
enum GameMode: String, CaseIterable, Identifiable {
    case discover, full, five, ten, free
    var id: String { rawValue }
    var label: String { switch self { case .discover: return "Découverte, sans chrono"; case .five: return "5 min"; case .ten: return "10 min"; case .full: return "Jusqu'à 100 %"; case .free: return "Libre, sans jeu" } }
    var about: String {
        switch self {
        case .discover: return "Première fois dans cette pièce : aspire-la en entier, à ton rythme, puis touche « Pièce finie ». Ton temps devient le temps à battre."
        case .full: return "La partie finit quand tout le sol connu est vert. Le boss arrive à 85 %. Plus vite que ton record : bonus de points."
        case .five, .ten: return "Partie courte : un maximum de points avant la fin du chrono. Le boss arrive dans les 30 dernières secondes."
        case .free: return "Juste la trace au sol, sans pièces ni chrono."
        }
    }
    var duration: Double? { switch self { case .five: return 300; case .ten: return 600; default: return nil } }
}

/// Sons rétro, fabriqués à la volée (ondes carrées).
final class Sfx {
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var cache: [String: AVAudioPCMBuffer] = [:]
    init() {
        engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: format)
        let songs: [String: [(Double, Double)]] = [
            "coin": [(988, 0.05), (1319, 0.12)], "bigcoin": [(1319, 0.05), (1568, 0.05), (1976, 0.15)],
            "giant": [(523, 0.06), (659, 0.06), (784, 0.06), (1047, 0.06), (1319, 0.16)],
            "up": [(440, 0.05), (660, 0.05), (880, 0.1)], "lost": [(392, 0.1), (262, 0.22)],
            "alarm": [(392, 0.13), (311, 0.13), (392, 0.13), (311, 0.13), (392, 0.13), (311, 0.13)],
            "hit": [(220, 0.06), (160, 0.1)], "win": [(523, 0.1), (523, 0.1), (523, 0.1), (659, 0.15), (784, 0.15), (0, 0.08), (659, 0.1), (784, 0.1), (1047, 0.3)],
            "lose": [(392, 0.16), (349, 0.16), (311, 0.16), (262, 0.3)], "go": [(440, 0.12), (0, 0.1), (440, 0.12), (0, 0.1), (880, 0.3)],
        ]
        for (k, v) in songs { cache[k] = tones(v) }
    }
    private func tones(_ notes: [(Double, Double)]) -> AVAudioPCMBuffer? {
        let sr = 44100.0, total = notes.reduce(0) { $0 + $1.1 }
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total * sr) + 1), let d = b.floatChannelData?[0] else { return nil }
        var i = 0
        for (f, len) in notes {
            let n = Int(len * sr)
            for k in 0..<n {
                let t = Double(k) / sr, env = exp(-t / max(0.04, len * 0.6)) * min(1, Double(n - k) / 200)
                d[i] = f > 0 ? Float((sin(2 * .pi * f * t) >= 0 ? 0.22 : -0.22) * env) : 0; i += 1
            }
        }
        b.frameLength = AVAudioFrameCount(i); return b
    }
    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try? engine.start() }
        player.play()
    }
    func stop() { player.stop(); engine.stop() }
    func play(_ name: String) { guard engine.isRunning, let b = cache[name] else { return }; player.scheduleBuffer(b, at: nil, options: .interrupts) }
}

/// Les objets du jeu posés au sol, dans le repère de la pièce.
final class GameLayer {
    let root = SCNNode()
    private var nodes: [Int: SCNNode] = [:]
    static let monsterRows = ["..#..##..##..#..", ".##.########.##.", "..############..", ".##############.", "###oo######oo###", "##oooo####oooo##", "##ookk####kkoo##", "###okk####kko###",
                              ".##############.", "###kkkkkkkkkk###", ".##kwkkwwkkwk##.", ".###kkkkkkkk###.", "..############..", ".##.##.##.##.##.", ".#...#..#..#..#."]
    static func monster(_ color: UIColor) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 16, height: 15), format: f).image { c in
            for (j, row) in monsterRows.enumerated() { for (i, ch) in row.enumerated() where ch != "." {
                (ch == "#" ? color : ch == "k" ? UIColor(red: 0.08, green: 0.02, blue: 0.04, alpha: 1) : UIColor(Color.ink)).setFill()
                c.fill(CGRect(x: i, y: j, width: 1, height: 1))
            } }
        }
    }
    private static func ring(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
            color.withAlphaComponent(0.18).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 8, y: 8, width: 240, height: 240))
            color.setStroke(); c.cgContext.setLineWidth(10); c.cgContext.setLineDash(phase: 0, lengths: [26, 14]); c.cgContext.strokeEllipse(in: CGRect(x: 8, y: 8, width: 240, height: 240))
        }
    }
    private static let shadow = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { c in
        let g = CGGradient(colorsSpace: nil, colors: [UIColor(white: 0, alpha: 0.55).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
        c.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
    }
    private static let fillDisc = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { c in
        UIColor(Color.mint).withAlphaComponent(0.45).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 2, y: 2, width: 124, height: 124))
    }
    private static let coinFace = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in
        UIColor(Color.gold).setFill(); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        UIColor(red: 0.85, green: 0.55, blue: 0.05, alpha: 1).setStroke(); c.cgContext.setLineWidth(5); c.cgContext.strokeEllipse(in: CGRect(x: 10, y: 10, width: 44, height: 44))
    }
    /// Disque posé à plat sur le sol (dans le repère de l'objet).
    private func floorDisc(radius: Double, image: UIImage, name: String?, y: Float) -> SCNNode {
        let p = SCNPlane(width: radius * 2, height: radius * 2); p.firstMaterial = Self.flat(image); p.firstMaterial?.writesToDepthBuffer = false
        let d = SCNNode(geometry: p); d.eulerAngles.x = -.pi / 2; d.position.y = y; d.name = name; return d
    }
    private static func flat(_ c: Any) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; m.diffuse.magnificationFilter = .nearest; return m }
    private let purple = UIColor(red: 0.71, green: 0.55, blue: 1, alpha: 1), red = UIColor(Color.hot)

    func clear() { nodes.values.forEach { $0.removeFromParentNode() }; nodes = [:] }
    func sync(_ items: [GameSession.Item], blink: Bool) {
        let ids = Set(items.map { $0.id })
        for (id, n) in nodes where !ids.contains(id) {
            nodes[id] = nil
            n.runAction(.sequence([.group([.scale(to: 1.8, duration: 0.25), .fadeOut(duration: 0.25)]), .removeFromParentNode()]))
        }
        for it in items {
            let n = nodes[it.id] ?? make(it)
            n.opacity = it.fading && blink ? 0.3 : 1
            // Disque vert qui grandit avec la part de sol déjà verte
            if let f = n.childNode(withName: "fill", recursively: false) { let k = Float(max(0.05, min(1, it.progress))); f.scale = SCNVector3(k, k, 1) }
        }
    }
    private func make(_ it: GameSession.Item) -> SCNNode {
        let n = SCNNode(); n.position = SCNVector3(it.x, 0, it.z)
        switch it.kind {
        case .coin, .giant:
            // Jeton posé à plat sur le sol, qui tourne sur lui-même, avec son ombre et un anneau doré
            let r = it.kind == .giant ? 0.1 : 0.06
            let g = SCNCylinder(radius: r, height: 0.012)
            g.materials = [Self.flat(UIColor(red: 0.9, green: 0.6, blue: 0.07, alpha: 1)), Self.flat(Self.coinFace), Self.flat(Self.coinFace)]
            let disc = SCNNode(geometry: g); disc.position.y = 0.012
            disc.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: it.kind == .giant ? 1.6 : 2.2)))
            n.addChildNode(floorDisc(radius: r * 1.15, image: Self.shadow, name: nil, y: 0.002))
            n.addChildNode(floorDisc(radius: it.radius + 0.03, image: Self.ring(UIColor(Color.gold)), name: nil, y: 0.003))
            n.addChildNode(disc)
        case .monster, .boss:
            let col = it.kind == .boss ? red : purple, size = it.kind == .boss ? 0.6 : 0.32
            let p = SCNPlane(width: size, height: size * 15 / 16); p.firstMaterial = Self.flat(Self.monster(col)); p.firstMaterial?.transparencyMode = .aOne
            let m = SCNNode(geometry: p); m.position.y = Float(size * 0.5); let b = SCNBillboardConstraint(); b.freeAxes = .Y; m.constraints = [b]
            m.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 0.03, z: 0, duration: 0.25), .moveBy(x: 0, y: -0.03, z: 0, duration: 0.25)])))
            let z = SCNPlane(width: it.radius * 2, height: it.radius * 2); z.firstMaterial = Self.flat(Self.ring(col)); z.firstMaterial?.writesToDepthBuffer = false
            let zone = SCNNode(geometry: z); zone.eulerAngles.x = -.pi / 2; zone.position.y = 0.004
            zone.runAction(.repeatForever(.rotateBy(x: 0, y: 0, z: .pi * 2, duration: 8)))
            n.addChildNode(floorDisc(radius: size * 0.3, image: Self.shadow, name: nil, y: 0.002))
            n.addChildNode(zone); n.addChildNode(m)
        }
        n.addChildNode(floorDisc(radius: it.radius, image: Self.fillDisc, name: "fill", y: 0.005))
        n.scale = SCNVector3(0.2, 0.2, 0.2); n.runAction(.scale(to: 1, duration: 0.2))
        root.addChildNode(n); nodes[it.id] = n
        return n
    }
}

/// Classement des parties, par pièce, dans le téléphone.
final class ScoreStore {
    private let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scores.json")
    private(set) var all: [GameRecord] = []
    init() {
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([GameRecord].self, from: $0) } ?? []
        // Anciens scores sans identifiant : on leur en donne un, pour pouvoir les partager
        if all.contains(where: { $0.id == nil }) { all = all.map { var r = $0; if r.id == nil { r.id = UUID().uuidString }; return r }; write() }
    }
    private func write() { if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) } }
    /// Ajoute les scores des autres téléphones de la maison. Vrai s'il y en avait de nouveaux.
    func merge(_ list: [GameRecord]) -> Bool {
        let have = Set(all.compactMap(\.id)), new = list.filter { $0.id != nil && !have.contains($0.id!) }
        guard !new.isEmpty else { return false }
        all += new; write(); return true
    }
    func top(_ room: String, _ n: Int = 10) -> [GameRecord] { Array(all.filter { $0.room == room }.sorted { $0.score > $1.score }.prefix(n)) }
    func add(_ r: GameRecord) { all.append(r); if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) } }
    func deleteRoom(_ room: String) { all.removeAll { $0.room == room }; if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) } }
}

// MARK: Écrans

struct SetupView: View {
    @ObservedObject var ar: ARController
    @State private var letters: [Character] = ["A", "A", "A"]
    @State private var startAfter = false
    var body: some View {
        VStack(spacing: 18) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack { Text("Nouvelle partie").font(.pixel(18)).foregroundStyle(Color.gold); Spacer(); Button("Retour") { ar.stage = .intro }.font(.strong).foregroundStyle(Color.dim).frame(minHeight: 44) }
                    Text(ar.pendingRoom?.name ?? "Nouvelle pièce").font(.strong)
                    Text("Ton pseudo").font(.pixel(13)).foregroundStyle(Color.mint)
                    HStack(spacing: 14) { ForEach(0..<3, id: \.self) { i in wheel(i) } }.frame(maxWidth: .infinity)
                    Text("La partie").font(.pixel(13)).foregroundStyle(Color.mint)
                    ForEach(GameMode.allCases.filter { ar.canPlayFull ? $0 != .discover : ($0 == .discover || $0 == .free) }) { m in
                        Button { ar.mode = m } label: {
                            Text(m.label).font(.strong).frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(ar.mode == m ? Color.gold : .ink)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.panel))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(ar.mode == m ? Color.gold : .line, lineWidth: 2))
                        }
                    }
                    Text(ar.mode.about).font(.text).foregroundStyle(Color.dim)
                    if let t = ar.pendingRoom.flatMap({ $0.bestTime ?? $0.refTime }) { Text("Temps à battre : " + String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)).font(.strong).foregroundStyle(Color.gold) }
                    Button("Comment jouer ?") { ar.showTuto = true }.font(.strong).foregroundStyle(Color.mint).frame(minHeight: 44)
                }
            }
            Button("C'EST PARTI") {
                ar.player = String(letters)
                if ar.mode != .free && !UserDefaults.standard.bool(forKey: "tutoVu") { startAfter = true; ar.showTuto = true } else { ar.begin(ar.pendingRoom) }
            }.buttonStyle(ArcadeButton(kind: .main))
        }.foregroundStyle(Color.ink).padding(20)
        .sheet(isPresented: $ar.showTuto, onDismiss: { if startAfter { startAfter = false; ar.begin(ar.pendingRoom) } }) { TutorialView { UserDefaults.standard.set(true, forKey: "tutoVu"); ar.showTuto = false } }.onAppear { letters = Array(ar.player.padding(toLength: 3, withPad: "A", startingAt: 0).prefix(3)) }
    }
    private func wheel(_ i: Int) -> some View {
        func turn(_ d: Int) { let c = Int(letters[i].asciiValue ?? 65) - 65; letters[i] = Character(UnicodeScalar(UInt8(65 + (c + d + 26) % 26))) }
        return VStack(spacing: 4) {
            Button { turn(1) } label: { Text("▲").frame(width: 68, height: 46) }.background(RoundedRectangle(cornerRadius: 8).fill(Color.panel)).foregroundStyle(Color.gold).accessibilityLabel("Lettre \(i + 1) suivante")
            Text(String(letters[i])).font(.pixel(40)).padding(.vertical, 6)
            Button { turn(-1) } label: { Text("▼").frame(width: 68, height: 46) }.background(RoundedRectangle(cornerRadius: 8).fill(Color.panel)).foregroundStyle(Color.gold).accessibilityLabel("Lettre \(i + 1) précédente")
        }
    }
}

/// Affichage pendant la partie.
struct GameHUD: View {
    @ObservedObject var ar: ARController
    var body: some View {
        VStack {
            if let b = ar.bossProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BOSS : RENDS SA ZONE VERTE").font(.pixel(11)).foregroundStyle(Color.hot)
                    GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.base.opacity(0.8)); Capsule().fill(Color.hot).frame(width: g.size.width * min(1, b / 0.85)) } }.frame(height: 12)
                }.padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.base.opacity(0.85)))
            }
            Spacer()
            if let m = ar.flash {
                Text(m).font(.pixel(24)).multilineTextAlignment(.center).foregroundStyle(Color.gold).shadow(color: .black, radius: 0, x: 3, y: 3)
                    .padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.base.opacity(0.75))).id(ar.flashId).transition(.scale.combined(with: .opacity))
            }
            Spacer()
            if let h = ar.help {
                Text(h).font(.strong).multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 10).fill(Color.base.opacity(0.8)))
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("x\(ar.mult)").font(.pixel(30)).foregroundStyle(Color.mint)
                    GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.base.opacity(0.8)); Capsule().fill(Color.mint).frame(width: g.size.width * ar.comboFrac) } }.frame(width: 96, height: 10)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) { Text("\(ar.coinsWon)").font(.pixel(18)).foregroundStyle(Color.gold); Text("PIÈCES").font(.pixel(10)) }
            }.padding(12).background(RoundedRectangle(cornerRadius: 12).fill(Color.base.opacity(0.75)))
        }
        // Flèche vers l'objet hors de l'écran, autour du centre
        .overlay {
            if let a = ar.pointer {
                Image(systemName: "arrowtriangle.up.fill").font(.system(size: 44)).foregroundStyle(ar.pointerGold ? Color.gold : Color.hot)
                    .shadow(color: .black, radius: 0, x: 2, y: 2).rotationEffect(.radians(a))
                    .offset(x: sin(a) * 110, y: -cos(a) * 110).accessibilityLabel("Par là")
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: ar.flashId)
    }
}

/// En tête du bilan après une partie.
struct GameOverView: View {
    let record: GameRecord, best: GameRecord?, rank: Int, note: String?, cagnotte: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SCORE").font(.pixel(13)).foregroundStyle(Color.mint)
            Text(record.score.formatted(.number.locale(Locale(identifier: "fr_BE")))).font(.pixel(38)).foregroundStyle(Color.gold).minimumScaleFactor(0.5).lineLimit(1)
            Text("\(record.coins) pièces · " + (record.boss ? "boss vaincu, score doublé !" : "le boss s'est échappé")).font(.strong)
            if let t = note { Text(t).font(.strong).foregroundStyle(Color.mint) }
            if let c = cagnotte { Text(c).font(.strong).foregroundStyle(c.hasPrefix("+") ? Color.gold : Color.dim) }
            if rank == 1 { Text("NOUVEAU RECORD !").font(.pixel(16)).foregroundStyle(Color.hot) }
            else if let b = best { Text("Record à battre : \(b.who), \(b.score.formatted(.number.locale(Locale(identifier: "fr_BE"))))").font(.text).foregroundStyle(Color.dim) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
    }
}

struct ScoresView: View {
    @ObservedObject var ar: ARController
    @Environment(\.dismiss) private var dismiss
    @State private var room: String?
    var body: some View {
        let rooms = ar.rooms, pick = room ?? rooms.first?.id
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Scores").font(.pixel(21)).foregroundStyle(Color.gold); Spacer(); Button("OK") { dismiss() }.font(.strong).frame(minHeight: 44) }
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { ForEach(rooms) { r in
                Button(r.name) { room = r.id }.font(.strong).padding(.horizontal, 14).frame(minHeight: 46).foregroundStyle(pick == r.id ? Color.gold : .ink)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.panel)).overlay(RoundedRectangle(cornerRadius: 10).stroke(pick == r.id ? Color.gold : .line, lineWidth: 2))
            } } }
            let list = pick.map { ar.topScores($0) } ?? []
            if list.isEmpty { Text(rooms.isEmpty ? "Enregistre une pièce après une partie pour voir son classement." : "Aucune partie ici pour l'instant. Le premier score sera le record.").font(.text).foregroundStyle(Color.dim) }
            ScrollView { VStack(spacing: 0) { ForEach(Array(list.enumerated()), id: \.offset) { i, r in
                HStack(spacing: 12) {
                    Text("\(i + 1).").font(.pixel(13)).foregroundStyle(i == 0 ? Color.gold : .dim).frame(width: 34, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.who).font(.pixel(15)).foregroundStyle(i == 0 ? Color.gold : .ink)
                        Text(Date(timeIntervalSince1970: r.date).formatted(date: .abbreviated, time: .omitted) + " · \(Int(r.duration / 60)) min" + (r.boss ? " · boss vaincu" : "")).font(.text).foregroundStyle(Color.dim)
                    }
                    Spacer()
                    Text(r.score.formatted(.number.locale(Locale(identifier: "fr_BE")))).font(.pixel(14)).foregroundStyle(Color.gold)
                }.padding(.vertical, 12).overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
            } } }
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}


/// Trois écrans pour comprendre le jeu, avant la première partie (et depuis « Comment jouer ? »).
struct TutorialView: View {
    let done: () -> Void
    @State private var page = 0
    private let pages: [(String, String, Color)] = [
        ("LES PIÈCES D'OR", "Des pièces d'or apparaissent au sol, là où ce n'est pas encore propre. Passe dessus avec l'aspirateur, deux fois ou en restant un peu : quand le sol sous la pièce devient vert, elle est à toi. Une flèche montre la plus proche.", .gold),
        ("LE COMBO", "Continue à faire du vert sans t'arrêter : ton multiplicateur monte jusqu'à x8. Si tu vas trop vite (TROP VITE à l'écran) ou si tu t'arrêtes, il retombe à x1. Trop vite, le passage ne compte pas : la zone reste jaune.", .mint),
        ("MONSTRE ET BOSS", "Un monstre de poussière se pose dans un cercle violet : rends tout le cercle vert avant qu'il s'enfuie. À la fin, le boss arrive dans un grand cercle rouge : rends-le vert pour doubler ton score !", .hot),
    ]
    var body: some View {
        VStack(spacing: 20) {
            TabView(selection: $page) {
                ForEach(0..<pages.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 18) {
                        Text("\(i + 1) / \(pages.count)").font(.pixel(11)).foregroundStyle(Color.dim)
                        Text(pages[i].0).font(.pixel(20)).foregroundStyle(pages[i].2)
                        if i == 2 { Image(uiImage: GameLayer.monster(UIColor(red: 0.71, green: 0.55, blue: 1, alpha: 1))).resizable().interpolation(.none).frame(width: 96, height: 90) }
                        else { Circle().fill(pages[i].2).frame(width: 80, height: 80).overlay(Circle().stroke(Color.base, lineWidth: 6).padding(14)) }
                        Text(pages[i].1).font(.text).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }.padding(.horizontal, 4).tag(i)
                }
            }.tabViewStyle(.page(indexDisplayMode: .always))
            Button(page < pages.count - 1 ? "SUIVANT" : "J'AI COMPRIS") { if page < pages.count - 1 { withAnimation { page += 1 } } else { done() } }.buttonStyle(ArcadeButton(kind: .main))
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}
