import AspiCore
import SwiftUI

@main struct AspiApp: App {
    @StateObject private var ar: ARController
    @StateObject private var sync: HouseSync
    @Environment(\.scenePhase) private var phase
    init() { let a = ARController(); _ar = StateObject(wrappedValue: a); _sync = StateObject(wrappedValue: HouseSync(store: a.store, scores: a.scores)) }
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.base.ignoresSafeArea()
                switch ar.stage {
                case .intro: IntroView(ar: ar, sync: sync)
                case .setup: SetupView(ar: ar)
                case .report: ReportView(ar: ar)
                default: RunView(ar: ar)
                }
            }.preferredColorScheme(.dark).statusBarHidden()
            .onAppear {
                ar.sync = sync; sync.wallet = ar.wallet; sync.changed = { [weak ar] in ar?.reloadShared() }
                ar.demoIfAsked(); Task { await sync.run() }
            }
            .onChange(of: phase) { p in if p == .active { Task { await sync.run() } } }
            .onChange(of: ar.stage) { s in if s == .intro { Task { await sync.run() } } }
        }
    }
}

struct IntroView: View {
    @ObservedObject var ar: ARController
    @ObservedObject var sync: HouseSync
    @State private var showHouse = false
    @State private var showWallet = false
    @State private var showShop = false
    @State private var toDelete: RoomPlan?
    @State private var settings = false
    @State private var showScores = false
    private let steps = ["Tiens le téléphone contre le manche, écran vers toi, caméra vers le sol.", "Cadre l'embout en entier à l'écran. Ta main et le tube ne doivent pas le cacher.", "Allume bien la pièce."]
    private var syncLine: String {
        if sync.busy { return "Synchronisation…" }
        if let p = sync.problem { return p }
        guard let d = sync.lastSync else { return "Pas encore synchronisé" }
        return "Synchronisé " + d.formatted(.relative(presentation: .named).locale(Locale(identifier: "fr_BE")))
    }
    private func last(_ p: RoomPlan) -> String {
        guard let d = p.lastDay else { return "jamais aspirée" }
        let n = Int(RoomPlan.day(Date()) - d)
        return n <= 0 ? "aspirée aujourd'hui" : n == 1 ? "aspirée hier" : "aspirée il y a \(n) jours"
    }
    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 10) { Text("ASPI").foregroundStyle(Color.gold); Text("ARCADE").foregroundStyle(Color.hot) }
                        .font(.pixel(44)).minimumScaleFactor(0.6).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 20)
                    if !ar.rooms.isEmpty {
                        Text(sync.house.map { "Pièces de \($0.name)" } ?? "Tes pièces").font(.pixel(15)).foregroundStyle(Color.mint)
                        if sync.joined { Text(syncLine).font(.text).foregroundStyle(Color.dim) }
                        ForEach(ar.rooms) { p in RoomRow(room: p, detail: "\(last(p)) · \(ar.progress(of: p).percent) % fait aujourd'hui", play: { ar.prepare(p) }, remove: { toDelete = p }) }
                    }
                    Text(ar.rooms.isEmpty ? "Avant de commencer" : "Rappel").font(.pixel(15)).foregroundStyle(Color.mint)
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(i + 1)").font(.pixel(14)).foregroundStyle(Color.gold); Text(s).font(.text) }
                    }
                    if let e = ar.error { Text(e).font(.text).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.hot.opacity(0.25))) }
                }
            }
            Button("NOUVELLE PIÈCE") { ar.prepare(nil) }.buttonStyle(ArcadeButton(kind: ar.rooms.isEmpty ? .main : .plain))
            VStack(spacing: 4) {
                HStack(spacing: 26) {
                    Button("Cagnotte · \(ar.wallet.wallet.balance(ar.player))") { showWallet = true }.font(.strong).foregroundStyle(Color.gold).frame(minHeight: 44)
                    Button("Scores") { showScores = true }.font(.strong).foregroundStyle(Color.gold).frame(minHeight: 44)
                }
                HStack(spacing: 26) {
                    Button("Maison") { showHouse = true }.font(.strong).foregroundStyle(Color.mint).frame(minHeight: 44)
                    Button("Accessoires") { showShop = true }.font(.strong).foregroundStyle(Color.mint).frame(minHeight: 44)
                    Button("Réglages") { settings = true }.font(.strong).foregroundStyle(Color.dim).frame(minHeight: 44)
                }
            }
        }.foregroundStyle(Color.ink).padding(20)
        .sheet(isPresented: $settings) { SettingsView(ar: ar) }
        .sheet(isPresented: $showScores) { ScoresView(ar: ar) }
        .sheet(isPresented: $showHouse) { HouseView(sync: sync, who: ar.player) }
        .sheet(isPresented: $showWallet) { CagnotteView(store: ar.wallet, me: ar.player) }
        .onChange(of: ar.demoSheet) { d in guard let d else { return }; ar.demoSheet = nil; if d == "cagnotte" { showWallet = true } else { showShop = true } }
        .sheet(isPresented: $showShop) { AccessoriesView(server: sync.server) }
        .confirmationDialog("Supprimer \(toDelete?.name ?? "") ?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button(sync.joined ? "Supprimer pour toute la maison" : "Supprimer la pièce et son plan", role: .destructive) { if let p = toDelete { ar.delete(p) }; toDelete = nil }
        } message: { Text("Son plan et ses dates de passage seront effacés. Ça ne peut pas être annulé.") }
    }
}

struct RunView: View {
    @ObservedObject var ar: ARController
    var body: some View {
        ZStack {
            ARContainer(ar: ar).ignoresSafeArea()
            if let bg = ar.demoBackground { Image(uiImage: bg).resizable().scaledToFill().ignoresSafeArea().accessibilityHidden(true) }
            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if ar.stage == .run && ar.gameOn {
                            Text(ar.score.formatted(.number.locale(Locale(identifier: "fr_BE")))).font(.pixel(22)).foregroundStyle(Color.gold).accessibilityLabel("Score")
                        }
                        if ar.stage == .run {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(ar.clock).font(.pixel(ar.gameOn ? 14 : 18)).foregroundStyle(ar.gameOn ? Color.ink : Color.gold)
                                Text(String(format: "%.1f m/s", ar.speed).replacingOccurrences(of: ".", with: ",")).font(.strong)
                                    .foregroundStyle(ar.speed > ar.speedLimit ? Color.hot : ar.speed > ar.speedLimit * 0.7 ? Color.gold : Color.mint)
                                    .accessibilityLabel("Vitesse")
                            }
                        }
                        Text(ar.status).font(.strong)
                    }.padding(12).background(RoundedRectangle(cornerRadius: 10).fill(ar.alert ? Color(red: 0.49, green: 0.07, blue: 0.15) : Color.base.opacity(0.88)))
                    Spacer()
                    if ar.stage == .run || ar.stage == .finish, let m = ar.map { Image(uiImage: m).resizable().interpolation(.none).frame(width: 118, height: 118).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Plan vu du dessus") }
                }
                if ar.controlsOnTop { controls }
                if ar.gameOn && ar.stage == .run {
                    if ar.tooFast { tooFastBanner }
                    GameHUD(ar: ar)
                } else {
                    Spacer()
                    if ar.tooFast && ar.stage == .run { tooFastBanner; Spacer() }
                }
                if !ar.controlsOnTop { controls }
            }.foregroundStyle(Color.ink).padding(14)
        }
    }
    private var tooFastBanner: some View {
        Text("TROP VITE").font(.pixel(28)).foregroundStyle(Color.hot).padding(.horizontal, 18).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.base.opacity(0.9))).accessibilityLabel("Trop vite, ralentis")
    }
    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            switch ar.stage {
            case .relocate:
                Tip(title: "Je cherche \(ar.room?.name ?? "la pièce").", text: ar.relocSlow ? "Je ne la reconnais pas encore. Tu peux continuer à filmer, ou te recaler à la main sur ton tout premier départ." : "Place-toi près de l'endroit où tu as commencé la dernière fois, puis filme lentement le sol, les murs et les meubles.")
                if ar.relocSlow { Button("Me recaler à la main") { ar.realignByHand() }.buttonStyle(ArcadeButton()) }
            case .scan: Tip(title: "1. Le sol.", text: ar.slowScan ? "Je ne trouve pas encore le sol. Éloigne un peu le téléphone et balaie doucement la pièce, avec plus de lumière." : "Filme le sol en avançant et reculant doucement. Des points blancs s'y collent quand il est repéré.")
            case .aim:
                if ar.calibrated {
                    Tip(title: ar.seen ? (ar.autoFound ? "Embout retrouvé tout seul." : "Embout reconnu.") : "Embout non reconnu.", text: ar.seen ? "\(ar.widthText) de large. La barre jaune doit bien le couvrir. Sinon, touche un bout de l'embout, puis l'autre." : "Touche à nouveau ses deux bouts, bien cadrés.")
                    Button(ar.recal ? "REPRENDRE LA PARTIE" : "C'est bien l'embout") { ar.accept() }.buttonStyle(ArcadeButton(kind: .ok)).disabled(!ar.seen)
                } else { Tip(title: ar.recal ? "Partie en pause." : "2. L'embout.", text: ar.hint) }
            case .ready:
                if ar.manual {
                    Tip(title: "3. Le recalage.", text: "Mets l'embout exactement là où tu avais démarré la toute première fois dans \(ar.room?.name ?? "cette pièce"), et dans le même sens.")
                } else {
                    Tip(title: "3. Le repère.", text: (ar.room != nil ? "Le plan de \(ar.room!.name) est en place au sol. " : "") + "Mets l'embout contre un endroit facile à retrouver, comme un pied de meuble. Tu y reviendras à la fin.")
                }
                Button("DÉMARRER") { ar.start() }.buttonStyle(ArcadeButton(kind: .main)).disabled(!ar.seen)
            case .run:
                HStack(spacing: 12) {
                    Button("Recaler l'embout") { ar.recalibrate() }.buttonStyle(ArcadeButton())
                    Button(ar.discovering ? "Pièce finie" : "Terminer") { if ar.gameOn { ar.endGame() } else { ar.stage = .finish } }.buttonStyle(ArcadeButton(kind: ar.discovering ? .ok : .plain))
                }
            case .finish:
                Tip(title: nil, text: "Remets l'embout exactement contre ton repère de départ, marqué d'une croix rouge.")
                Button("JE SUIS AU REPÈRE") { ar.finish(back: true) }.buttonStyle(ArcadeButton(kind: .main))
                Button("Terminer sans repère") { ar.finish(back: false) }.buttonStyle(ArcadeButton())
                Button("Continuer à aspirer") { ar.stage = .run }.buttonStyle(ArcadeButton())
            default: EmptyView()
            }
            if [.relocate, .scan, .aim, .ready].contains(ar.stage) && !ar.recal {
                Button("Annuler") { ar.cancel() }.font(.strong).foregroundStyle(Color.ink).padding(.horizontal, 22).frame(minHeight: 44).background(Capsule().fill(Color.base.opacity(0.88)))
            }
        }
    }
}

struct ReportView: View {
    @ObservedObject var ar: ARController
    @State private var verdict = "pas répondu"
    @State private var copied = false
    @State private var name = ""
    private var text: String { ar.report?.text(verdict: verdict, device: ar.deviceText) ?? "" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(ar.lastGame != nil ? "Fin de partie" : "Bilan").font(.pixel(21)).foregroundStyle(Color.gold)
                if let g = ar.lastGame { GameOverView(record: g, best: ar.lastBest, rank: ar.lastRank, note: ar.timeNote, cagnotte: ar.walletNote) }
                if let m = ar.bigMap { Image(uiImage: m).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Plan de la zone aspirée") }
                Text("Vert : assez aspiré aujourd'hui. Jaune : pas assez de passages ou passé trop vite, à repasser. Gris : fait ces 7 derniers jours. Rouge : oublié ou à refaire. Point rouge : départ, point jaune : arrivée.").font(.text).foregroundStyle(Color.dim)
                if ar.room == nil && ar.stage == .report {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Enregistrer cette pièce").font(.pixel(13)).foregroundStyle(Color.mint)
                        Text("La prochaine fois, je la reconnaîtrai et je continuerai son plan.").font(.text)
                        TextField("Salon, cuisine…", text: $name).font(.strong).padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color.base)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line, lineWidth: 2)).submitLabel(.done)
                        Button(ar.mapReady ? "ENREGISTRER LA PIÈCE" : "PRÉPARATION…") { ar.saveRoom(name: name.trimmingCharacters(in: .whitespaces)) }.buttonStyle(ArcadeButton(kind: .ok))
                            .disabled(!ar.mapReady || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }.padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
                }
                if let n = ar.saveNote { Text(n).font(.strong).foregroundStyle(Color.mint) }
                if let n = ar.mapNote { Text(n).font(.text).foregroundStyle(Color.gold) }
                ForEach(Array((ar.report?.rows ?? []).enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline) { Text(r.0).font(.text); Spacer(); Text(r.1).font(.strong).foregroundStyle(Color.gold).multilineTextAlignment(.trailing) }
                }
                ForEach(Array((ar.report?.pauses ?? []).enumerated()), id: \.offset) { _, p in Text(p).font(.text) }
                Text("La trace restait-elle collée au sol ?").font(.strong).padding(.top, 6)
                HStack(spacing: 10) { ForEach(["Oui", "Un peu décalée", "Non"], id: \.self) { v in
                    Button(v) { verdict = v; copied = false }.font(.strong).padding(.horizontal, 14).frame(minHeight: 48).foregroundStyle(verdict == v ? Color.gold : .ink)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.panel)).overlay(RoundedRectangle(cornerRadius: 10).stroke(verdict == v ? Color.gold : .line, lineWidth: 2))
                } }
                Button(copied ? "COPIÉ" : "COPIER LE BILAN") { UIPasteboard.general.string = text; copied = true }.buttonStyle(ArcadeButton(kind: .main))
                Button("Retour aux pièces") { ar.stage = .intro }.buttonStyle(ArcadeButton())
            }.foregroundStyle(Color.ink).padding(20)
        }
    }
}

struct RoomRow: View {
    let room: RoomPlan, detail: String, play: () -> Void, remove: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room.name).font(.strong)
                        Text(detail).font(.text).foregroundStyle(Color.dim)
                    }
                    Spacer()
                    Text("JOUER").font(.pixel(11)).foregroundStyle(Color.gold)
                }.padding(14).frame(minHeight: 64).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
            }.foregroundStyle(Color.ink)
            Button(action: remove) { Image(systemName: "trash").frame(width: 48, height: 64) }.foregroundStyle(Color.dim).accessibilityLabel("Supprimer \(room.name)")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var ar: ARController
    @Environment(\.dismiss) private var dismiss
    private func f(_ v: Double, _ unit: String) -> String { String(format: "%.1f ", v).replacingOccurrences(of: ".", with: ",") + unit }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Réglages").font(.pixel(21)).foregroundStyle(Color.gold)
            ScrollView { VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Vitesse maximum").font(.strong); Spacer(); Text(f(ar.speedLimit, "m/s")).font(.strong).foregroundStyle(Color.gold) }
                Slider(value: $ar.speedLimit, in: 0.2...1.2, step: 0.1).tint(Color.mint).accessibilityLabel("Vitesse maximum")
                Text("Plus vite que ça, le passage ne compte pas et la zone reste jaune.").font(.text).foregroundStyle(Color.dim)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Passages pour une zone verte").font(.strong); Spacer(); Text("\(ar.needed)").font(.strong).foregroundStyle(Color.gold) }
                Picker("Passages pour une zone verte", selection: $ar.needed) { ForEach(1...3, id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented)
                Text("Nombre de fois qu'il faut passer sur une zone pour qu'elle devienne verte. Rester un moment sur place compte aussi.").font(.text).foregroundStyle(Color.dim)
            }
            RewardsEditor(store: ar.wallet)
            } }
            Button("OK") { dismiss() }.buttonStyle(ArcadeButton(kind: .ok))
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}
