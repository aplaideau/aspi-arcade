import AspiCore
import SwiftUI

/// La cagnotte gardée dans le téléphone (et partagée avec la maison).
final class WalletStore: ObservableObject {
    private let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("cagnotte.json")
    @Published private(set) var wallet: Wallet
    init() { wallet = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Wallet.self, from: $0) } ?? Wallet() }
    func change(_ f: (inout Wallet) throws -> Void) rethrows {
        var w = wallet; try f(&w); wallet = w
        if let d = try? JSONEncoder().encode(w) { try? d.write(to: file, options: .atomic) }
    }
}

/// Cagnotte d'un joueur : son solde, les récompenses à échanger, l'historique.
struct CagnotteView: View {
    @ObservedObject var store: WalletStore
    let me: String
    @Environment(\.dismiss) private var dismiss
    @State private var who: String = ""
    @State private var got: Wallet.Entry?
    @State private var pick: Wallet.Reward?
    var body: some View {
        let w = store.wallet, players = Array(Set(w.players + [me])).sorted(), cur = who.isEmpty ? me : who
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Cagnotte").font(.pixel(21)).foregroundStyle(Color.gold); Spacer(); Button("OK") { dismiss() }.font(.strong).frame(minHeight: 44) }
            if players.count > 1 {
                Picker("Joueur", selection: Binding(get: { cur }, set: { who = $0 })) { ForEach(players, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
            }
            ScrollView { VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(cur).font(.pixel(13)).foregroundStyle(Color.mint)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(Color.gold).frame(width: 26, height: 26).overlay(Circle().stroke(Color.base, lineWidth: 4).padding(5))
                        Text("\(w.balance(cur))").font(.pixel(40)).foregroundStyle(Color.gold)
                        Text("pièces").font(.strong)
                    }
                    Text("Chaque pièce d'or ramassée en partie va dans la cagnotte, si la partie a été jouée pour de vrai.").font(.text).foregroundStyle(Color.dim)
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
                Text("Récompenses").font(.pixel(13)).foregroundStyle(Color.mint)
                if w.settings.rewards.isEmpty { Text("Aucune récompense : ajoutes-en dans Réglages.").font(.text).foregroundStyle(Color.dim) }
                ForEach(w.settings.rewards) { r in
                    let can = w.balance(cur) >= r.cost
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(.strong); Text("\(r.cost) pièces").font(.text).foregroundStyle(Color.gold) }
                        Spacer()
                        Button(can ? "Échanger" : "Encore \(r.cost - w.balance(cur))") { pick = r }
                            .font(.strong).padding(.horizontal, 14).frame(minHeight: 44).foregroundStyle(can ? Color.base : Color.dim)
                            .background(RoundedRectangle(cornerRadius: 10).fill(can ? Color.mint : Color.panel)).disabled(!can)
                    }
                }
                Text("Historique").font(.pixel(13)).foregroundStyle(Color.mint)
                let h = w.history(cur)
                if h.isEmpty { Text("Pas encore de partie. Lance une partie pour remplir la cagnotte !").font(.text).foregroundStyle(Color.dim) }
                ForEach(h.prefix(40)) { e in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.kind == .earn ? e.label : "Récompense : \(e.label)").font(.strong)
                            Text(Date(timeIntervalSince1970: e.date).formatted(date: .abbreviated, time: .shortened)).font(.text).foregroundStyle(Color.dim)
                        }
                        Spacer()
                        Text(e.kind == .earn ? "+\(e.coins)" : "−\(e.coins)").font(.pixel(13)).foregroundStyle(e.kind == .earn ? Color.gold : Color.hot)
                    }
                }
            } }
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
        .confirmationDialog(pick.map { "Échanger \($0.cost) pièces ?" } ?? "", isPresented: Binding(get: { pick != nil }, set: { if !$0 { pick = nil } }), titleVisibility: .visible) {
            Button("Échanger contre « \(pick?.name ?? "") »") { if let r = pick { got = try? store.make { try $0.redeem(r.id, who: cur) } } ; pick = nil }
        }
        .sheet(item: $got) { e in RewardWon(entry: e) }
    }
}
extension WalletStore {
    /// Après `redeem`, l'opération créée (la plus récente du joueur).
    func make(_ f: (inout Wallet) throws -> Wallet.Entry) throws -> Wallet.Entry {
        var out: Wallet.Entry?
        try change { w in out = try f(&w) }
        return out!
    }
}

/// Écran à montrer aux parents : la récompense obtenue.
struct RewardWon: View {
    let entry: Wallet.Entry
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("RÉCOMPENSE\nOBTENUE !").font(.pixel(26)).multilineTextAlignment(.center).foregroundStyle(Color.gold)
            Text(entry.label).font(.pixel(18)).multilineTextAlignment(.center).foregroundStyle(Color.mint)
            Text("\(entry.who) · \(entry.coins) pièces · \(Date(timeIntervalSince1970: entry.date).formatted(date: .abbreviated, time: .shortened))").font(.strong)
            Text("Montre cet écran à tes parents.").font(.text).foregroundStyle(Color.dim)
            Spacer()
            Button("OK") { dismiss() }.buttonStyle(ArcadeButton(kind: .main))
        }.foregroundStyle(Color.ink).padding(24).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}

/// Liste des récompenses, dans les Réglages.
struct RewardsEditor: View {
    @ObservedObject var store: WalletStore
    @State private var name = ""
    @State private var cost = 50
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Récompenses de la cagnotte").font(.strong)
            ForEach(store.wallet.settings.rewards) { r in
                HStack {
                    Text(r.name).font(.text); Spacer(); Text("\(r.cost)").font(.strong).foregroundStyle(Color.gold)
                    Button { store.change { $0.setRewards($0.settings.rewards.filter { $0.id != r.id }) } } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .foregroundStyle(Color.hot).accessibilityLabel("Supprimer \(r.name)")
                }
            }
            TextField("Nouvelle récompense", text: $name).font(.text).padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color.panel))
            Stepper("Prix : \(cost) pièces", value: $cost, in: 5...2000, step: 5).font(.text)
            Button("Ajouter") {
                let n = name.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
                store.change { $0.setRewards($0.settings.rewards + [Wallet.Reward(name: n, cost: cost)]) }; name = ""
            }.font(.strong).foregroundStyle(Color.mint).frame(minHeight: 44).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}

/// Accessoires : supports pour fixer le téléphone, vendus par des partenaires.
struct AccessoriesView: View {
    struct Item: Codable, Identifiable { let id: String; let name: String; let about: String; let price: String?; let url: String; let code: String?; let group: String? }
    struct Catalog: Codable { let note: String?; let items: [Item] }
    let server: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var catalog: Catalog?
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Accessoires").font(.pixel(21)).foregroundStyle(Color.gold); Spacer(); Button("OK") { dismiss() }.font(.strong).frame(minHeight: 44) }
            ScrollView { VStack(alignment: .leading, spacing: 14) {
                Text("Un support tient le téléphone sur l'aspirateur : les mains restent libres et le suivi du sol est bien plus précis.").font(.text).foregroundStyle(Color.dim)
                ForEach(groups, id: \.self) { g in
                    if !g.isEmpty { Text(g).font(.pixel(13)).foregroundStyle(Color.mint) }
                    ForEach(items(in: g)) { it in ItemCard(item: it) { open(it) } }
                }
                Text((catalog ?? Self.builtIn).note ?? "").font(.text).foregroundStyle(Color.dim)
                if failed { Text("Liste hors ligne : elle sera mise à jour à la prochaine connexion.").font(.text).foregroundStyle(Color.dim) }
            } }
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
        .task { await load() }
    }
    private var all: [Item] { (catalog ?? Self.builtIn).items }
    /// Groupes dans l'ordre où ils apparaissent dans le catalogue.
    private var groups: [String] {
        var out: [String] = []
        for it in all { let g = it.group ?? ""; if !out.contains(g) { out.append(g) } }
        return out
    }
    private func items(in g: String) -> [Item] { all.filter { ($0.group ?? "") == g } }
    private func open(_ it: Item) { if let u = URL(string: it.url), u.scheme == "https" { openURL(u) } }
    private struct ItemCard: View {
        let item: Item, action: () -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name).font(.strong)
                Text(item.about).font(.text).foregroundStyle(Color.dim)
                HStack {
                    if let p = item.price { Text(p).font(.strong).foregroundStyle(Color.gold) }
                    if let c = item.code { Text("Code \(c)").font(.text).padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.base)) }
                    Spacer()
                    Button("Voir", action: action).font(.strong).padding(.horizontal, 16).frame(minHeight: 44)
                        .foregroundStyle(Color.base).background(RoundedRectangle(cornerRadius: 10).fill(Color.mint))
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
        }
    }
    private func load() async {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines); while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s + "/v1/catalog"), u.scheme == "https" else { failed = !s.isEmpty; return }
        do { let (d, _) = try await URLSession.shared.data(from: u); catalog = try JSONDecoder().decode(Catalog.self, from: d) } catch { failed = true }
    }
    /// Liste intégrée, si le serveur n'est pas joignable.
    static let builtIn = Catalog(note: "Liens partenaires : une commission peut être versée sur les achats. Les noms de marques indiquent seulement la compatibilité.", items: [
        Item(id: "balai", name: "Support grand modèle", about: "Pour les aspirateurs balais les plus courants (Dyson, Rowenta, Samsung, Philips, Bosch…).", price: "Bientôt disponible", url: "https://github.com/aplaideau/aspi-arcade", code: nil, group: "Aspirateur balai"),
        Item(id: "universel", name: "Support universel", about: "Sangle réglable : pour la plupart des aspirateurs.", price: "Bientôt disponible", url: "https://github.com/aplaideau/aspi-arcade", code: nil, group: "Universel"),
        Item(id: "compact", name: "Support compact", about: "Le petit modèle, léger et discret.", price: "Bientôt disponible", url: "https://github.com/aplaideau/aspi-arcade", code: nil, group: "Universel"),
        Item(id: "traineau", name: "Support pour aspirateur traîneau", about: "Se clipse sur le tube.", price: "Bientôt disponible", url: "https://github.com/aplaideau/aspi-arcade", code: nil, group: "Aspirateur traîneau"),
    ])
}
