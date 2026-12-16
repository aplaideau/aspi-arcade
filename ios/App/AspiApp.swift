import SwiftUI

@main struct AspiApp: App {
    @StateObject private var ar = ARController()
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.base.ignoresSafeArea()
                switch ar.stage {
                case .intro: IntroView(ar: ar)
                case .report: ReportView(ar: ar)
                default: RunView(ar: ar)
                }
            }.preferredColorScheme(.dark).statusBarHidden().onAppear { ar.demoIfAsked() }
        }
    }
}

struct IntroView: View {
    @ObservedObject var ar: ARController
    private let steps = ["Tiens le téléphone contre le manche, écran vers toi, caméra vers le sol.", "Cadre l'embout en entier à l'écran. Ta main et le tube ne doivent pas le cacher.", "Allume bien la pièce."]
    var body: some View {
        VStack(spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 10) { Text("ASPI").foregroundStyle(Color.gold); Text("ARCADE").foregroundStyle(Color.hot) }
                        .font(.pixel(44)).minimumScaleFactor(0.6).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 24)
                    Text("Essai du sol").font(.pixel(15)).foregroundStyle(Color.mint)
                    Text("On vérifie une seule chose : le téléphone retient-il où l'aspirateur est passé ?").font(.text)
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(i + 1)").font(.pixel(14)).foregroundStyle(Color.gold); Text(s).font(.text) }
                    }
                    if let e = ar.error { Text(e).font(.text).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.hot.opacity(0.25))) }
                }
            }
            Button("COMMENCER") { ar.begin() }.buttonStyle(ArcadeButton(kind: .main))
        }.foregroundStyle(Color.ink).padding(20)
    }
}

struct RunView: View {
    @ObservedObject var ar: ARController
    var body: some View {
        ZStack {
            ARContainer(ar: ar).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if ar.stage == .run { Text(ar.clock).font(.pixel(18)).foregroundStyle(Color.gold) }
                        Text(ar.status).font(.strong)
                    }.padding(12).background(RoundedRectangle(cornerRadius: 10).fill(ar.alert ? Color(red: 0.49, green: 0.07, blue: 0.15) : Color.base.opacity(0.88)))
                    Spacer()
                    if ar.stage == .run || ar.stage == .finish, let m = ar.map { Image(uiImage: m).resizable().interpolation(.none).frame(width: 118, height: 118).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Plan vu du dessus") }
                }
                if ar.controlsOnTop { controls }
                Spacer()
                if !ar.controlsOnTop { controls }
            }.foregroundStyle(Color.ink).padding(14)
        }
    }
    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            switch ar.stage {
            case .scan: Tip(title: "1. Le sol.", text: ar.slowScan ? "Je ne trouve pas encore le sol. Éloigne un peu le téléphone et balaie doucement la pièce, avec plus de lumière." : "Filme le sol en avançant et reculant doucement. Des points blancs s'y collent quand il est repéré.")
            case .aim:
                if ar.calibrated {
                    Tip(title: ar.seen ? "Embout reconnu." : "Embout non reconnu.", text: ar.seen ? "\(ar.widthText) de large. La barre jaune doit bien le couvrir. Sinon, touche à nouveau un bout." : "Touche à nouveau ses deux bouts, bien cadrés.")
                    Button("C'est bien l'embout") { ar.accept() }.buttonStyle(ArcadeButton(kind: .ok)).disabled(!ar.seen)
                } else { Tip(title: "2. L'embout.", text: ar.hint) }
            case .ready:
                Tip(title: "3. Le repère.", text: "Mets l'embout contre un endroit facile à retrouver, comme un pied de meuble. Tu y reviendras à la fin.")
                Button("DÉMARRER") { ar.start() }.buttonStyle(ArcadeButton(kind: .main)).disabled(!ar.seen)
            case .run: Button("Terminer") { ar.stage = .finish }.buttonStyle(ArcadeButton())
            case .finish:
                Tip(title: nil, text: "Remets l'embout exactement contre ton repère de départ, marqué d'une croix rouge.")
                Button("JE SUIS AU REPÈRE") { ar.finish(back: true) }.buttonStyle(ArcadeButton(kind: .main))
                Button("Terminer sans repère") { ar.finish(back: false) }.buttonStyle(ArcadeButton())
                Button("Continuer à aspirer") { ar.stage = .run }.buttonStyle(ArcadeButton())
            default: EmptyView()
            }
            if ar.stage == .scan || ar.stage == .aim { Button("Annuler") { ar.cancel() }.font(.strong).foregroundStyle(Color.ink).frame(minHeight: 44) }
        }
    }
}

struct ReportView: View {
    @ObservedObject var ar: ARController
    @State private var verdict = "pas répondu"
    @State private var copied = false
    private var text: String { ar.report?.text(verdict: verdict, device: ar.deviceText) ?? "" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Bilan").font(.pixel(21)).foregroundStyle(Color.gold)
                if let m = ar.bigMap { Image(uiImage: m).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Plan de la zone aspirée") }
                Text("Vert : sol aspiré. Rouge : départ. Jaune : arrivée.").font(.text).foregroundStyle(Color.dim)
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
                Button("Refaire un essai") { ar.stage = .intro }.buttonStyle(ArcadeButton())
            }.foregroundStyle(Color.ink).padding(20)
        }
    }
}
