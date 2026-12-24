import AspiCore
import CryptoKit
import SwiftUI
import Foundation
import Security
import UIKit

/// La maison : les téléphones d'une même famille partagent leurs pièces, leurs plans et leurs scores par le serveur.
/// Sans réseau, l'appli marche comme avant ; tout se rattrape à la prochaine synchronisation.
@MainActor
final class HouseSync: ObservableObject {
    struct Member: Codable, Identifiable, Equatable { let id: String; let who: String; let device: String?; let joined: Double? }
    struct House: Codable, Equatable { let id: String; let name: String; let code: String; let members: [Member] }
    private struct RemoteRoom: Codable { let id: String; let name: String?; let planRev: Int?; let mapHash: String? }
    private struct PlanReply: Codable { let plan: RoomPlan; let planRev: Int; let mapHash: String? }
    private struct Joined: Codable { let key: String; let member: String; let house: House }
    /// Ce qu'on sait de chaque pièce depuis la dernière synchronisation.
    private struct RoomState: Codable { var planRev = 0; var mapHash: String?; var localMapHash: String?; var updated: Double? }
    private struct State: Codable { var rooms: [String: RoomState] = [:]; var sentScores: Set<String> = [] }

    @Published private(set) var house: House?
    @Published private(set) var memberId: String?
    @Published var server: String { didSet { UserDefaults.standard.set(server, forKey: "serveur") } }
    @Published private(set) var busy = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var problem: String?
    var joined: Bool { house != nil && key != nil }

    private let store: RoomStore, scores: ScoreStore
    /// Cagnotte partagée (attachée par l'appli au démarrage).
    var wallet: WalletStore?
    /// Appelé quand des pièces ou des scores sont arrivés d'un autre téléphone.
    var changed: () -> Void = {}
    private var state: State
    private let stateFile = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("synchro.json")
    private var again = false

    init(store: RoomStore, scores: ScoreStore) {
        self.store = store; self.scores = scores
        let builtIn = (Bundle.main.object(forInfoDictionaryKey: "AspiServer") as? String ?? "").trimmingCharacters(in: .whitespaces)
        server = UserDefaults.standard.string(forKey: "serveur") ?? builtIn
        house = (UserDefaults.standard.data(forKey: "maison")).flatMap { try? JSONDecoder().decode(House.self, from: $0) }
        memberId = UserDefaults.standard.string(forKey: "membre")
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        if house != nil && key == nil { house = nil }
    }

    // MARK: Maison

    func create(name: String, who: String) async { await enter("/v1/houses", ["name": name, "who": who, "device": Self.model]) }
    func join(code: String, who: String) async { await enter("/v1/join", ["code": code, "who": who, "device": Self.model]) }
    private func enter(_ path: String, _ body: [String: String]) async {
        problem = nil
        do {
            let j: Joined = try await call("POST", path, json: body, authed: false)
            key = j.key; memberId = j.member; setHouse(j.house)
            state = State(); saveState()
            await run()
        } catch { problem = message(error) }
    }
    func refreshHouse() async { do { let h: House = try await call("GET", "/v1/house"); setHouse(h) } catch { problem = message(error) } }
    func newCode() async { do { let h: House = try await call("POST", "/v1/house/code"); setHouse(h) } catch { problem = message(error) } }
    func remove(_ m: Member) async {
        do { let h: House = try await call("DELETE", "/v1/members/\(m.id)"); if m.id == memberId { leaveLocally() } else { setHouse(h) } } catch { problem = message(error) }
    }
    /// Quitter la maison : ce téléphone garde ses pièces, mais ne les partage plus.
    func leave() async { if let me = house?.members.first(where: { $0.id == memberId }) { await remove(me) } else { leaveLocally() } }
    /// Supprimer la maison et toutes ses données sur le serveur, pour tous les téléphones. Les pièces restent dans ce téléphone.
    func deleteHouse() async {
        do { let _: [String: Bool] = try await call("DELETE", "/v1/house"); leaveLocally() } catch { problem = message(error) }
    }
    private func leaveLocally() { key = nil; memberId = nil; setHouse(nil); state = State(); saveState(); lastSync = nil }
    private func setHouse(_ h: House?) {
        house = h
        if let h, let d = try? JSONEncoder().encode(h) { UserDefaults.standard.set(d, forKey: "maison") } else { UserDefaults.standard.removeObject(forKey: "maison") }
        UserDefaults.standard.set(memberId, forKey: "membre")
    }
    /// Texte à envoyer à l'autre téléphone pour qu'il rejoigne la maison.
    var invitation: String? {
        guard let h = house else { return nil }
        return "Rejoins la maison « \(h.name) » dans Aspi Arcade : Maison > Rejoindre, code \(h.code), serveur \(server)"
    }

    /// Une pièce a été supprimée sur ce téléphone : elle l'est aussi pour toute la maison.
    func deleted(_ id: String) {
        guard joined else { return }
        state.rooms[id] = nil; saveState()
        Task { let _: [String: Bool]? = try? await call("DELETE", "/v1/rooms/\(id)") }
    }

    // MARK: Synchronisation

    /// Envoie ce qui a changé ici, et récupère ce que les autres téléphones ont fait.
    func run() async {
        guard joined else { return }
        if busy { again = true; return }
        busy = true; problem = nil
        defer { busy = false; if again { again = false; Task { await run() } } }
        do {
            let remote: [String: [RemoteRoom]] = try await call("GET", "/v1/rooms")
            let byId = Dictionary((remote["rooms"] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var got = false
            for p in store.list() {
                var s = state.rooms[p.id], cur = p
                if let r = byId[p.id] {
                    // Plan modifié ailleurs : on fusionne
                    if r.planRev ?? 0 != s?.planRev ?? -1 {
                        let rp: PlanReply = try await call("GET", "/v1/rooms/\(p.id)/plan")
                        let m = cur.merged(with: rp.plan)
                        if m != cur { cur = m; try store.savePlan(cur); got = true }
                        if s == nil { s = RoomState() }
                        s!.planRev = rp.planRev
                    }
                    // Carte : on récupère celle du serveur si la nôtre n'a pas changé depuis la dernière fois
                    let local = store.mapHash(p.id), localChanged = local != s?.localMapHash
                    if let rh = r.mapHash, rh != s?.mapHash, rh != local, !localChanged || local == nil {
                        let d = try await raw("GET", "/v1/rooms/\(p.id)/map")
                        try store.saveMap(d, for: p.id); s!.mapHash = rh; s!.localMapHash = store.mapHash(p.id); got = true
                    }
                } else if s != nil {
                    // Supprimée par un autre téléphone
                    store.delete(p); scores.deleteRoom(p.id); state.rooms[p.id] = nil; got = true; continue
                }
                if s == nil { s = RoomState() }
                // Plan modifié ici : on l'envoie (le serveur fusionne)
                if s!.updated == nil || (cur.updated ?? 0) > (s!.updated ?? 0) || byId[p.id] == nil {
                    let rp: PlanReply = try await call("PUT", "/v1/rooms/\(p.id)/plan", body: try JSONEncoder().encode(cur))
                    if rp.plan != cur { try store.savePlan(rp.plan); cur = rp.plan; got = true }
                    s!.planRev = rp.planRev; s!.mapHash = rp.mapHash
                }
                // Carte modifiée ici : on l'envoie
                let local = store.mapHash(p.id)
                if let lh = local, lh != s!.localMapHash || s!.mapHash == nil, let d = store.mapData(p.id) {
                    let rep: [String: String] = try await call("PUT", "/v1/rooms/\(p.id)/map", body: d, type: "application/octet-stream")
                    s!.mapHash = rep["mapHash"]; s!.localMapHash = lh
                }
                s!.updated = cur.updated ?? 0
                state.rooms[p.id] = s; saveState()
            }
            // Pièces créées par un autre téléphone
            let mine = Set(store.list().map(\.id))
            for r in byId.values where !mine.contains(r.id) {
                let rp: PlanReply = try await call("GET", "/v1/rooms/\(r.id)/plan")
                if r.mapHash != nil, let d = try? await raw("GET", "/v1/rooms/\(r.id)/map") { try store.saveMap(d, for: r.id) }
                try store.savePlan(rp.plan)
                state.rooms[r.id] = RoomState(planRev: rp.planRev, mapHash: rp.mapHash, localMapHash: store.mapHash(r.id), updated: rp.plan.updated ?? 0)
                saveState(); got = true
            }
            // Scores : on envoie les nôtres, on reçoit tous ceux de la maison
            let mineScores = scores.all.filter { $0.id != nil && !state.sentScores.contains($0.id!) }
            let rep: [String: [GameRecord]] = mineScores.isEmpty ? try await call("GET", "/v1/scores")
                : try await call("POST", "/v1/scores", json: ["scores": mineScores])
            state.sentScores.formUnion(mineScores.compactMap(\.id))
            if scores.merge(rep["scores"] ?? []) { got = true }
            // Cagnotte : opérations et récompenses de la maison
            if let ws = wallet {
                struct Entries: Codable { let entries: [Wallet.Entry] }
                struct Settings: Codable { let settings: Wallet.Settings? }
                let le: Entries = try await call("POST", "/v1/ledger", json: Entries(entries: ws.wallet.entries))
                let se: Settings = try await call("PUT", "/v1/settings", json: Settings(settings: ws.wallet.settings))
                var changedWallet = false
                ws.change { changedWallet = $0.merge(entries: le.entries, settings: se.settings) }
                if changedWallet { got = true }
            }
            saveState(); lastSync = Date()
            if got { changed() }
            if house != nil { await refreshHouse() }
        } catch let e as SyncError where e.status == 401 {
            leaveLocally(); problem = "Ce téléphone a été retiré de la maison."
        } catch { problem = message(error) }
    }

    // MARK: Réseau

    struct SyncError: LocalizedError { let status: Int; let text: String; var errorDescription: String? { text } }
    private var key: String? {
        get { Keychain.read("cle-maison") }
        set { if let v = newValue { Keychain.write("cle-maison", v) } else { Keychain.delete("cle-maison") } }
    }
    private func url(_ path: String) throws -> URL {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s + path), u.scheme == "https", u.host != nil else { throw SyncError(status: 0, text: "Adresse du serveur invalide : elle doit commencer par https://") }
        return u
    }
    private func raw(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json", authed: Bool = true) async throws -> Data {
        var r = URLRequest(url: try url(path), timeoutInterval: body.map { $0.count > 1_000_000 ? 180 : 30 } ?? 60)
        r.httpMethod = method; r.httpBody = body
        if body != nil { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        if authed { guard let k = key else { throw SyncError(status: 401, text: "Pas de maison") }; r.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: d))?["error"] ?? "Erreur du serveur (\(code))"
            throw SyncError(status: code, text: msg)
        }
        return d
    }
    private func call<T: Decodable>(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json", authed: Bool = true) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await raw(method, path, body: body, type: type, authed: authed))
    }
    private func call<T: Decodable, B: Encodable>(_ method: String, _ path: String, json: B, authed: Bool = true) async throws -> T {
        try await call(method, path, body: try JSONEncoder().encode(json), authed: authed)
    }
    private func message(_ e: Error) -> String {
        if let s = e as? SyncError { return s.text }
        if (e as? URLError)?.code == .notConnectedToInternet { return "Pas de connexion : ce sera synchronisé plus tard." }
        return "Serveur injoignable : ce sera synchronisé plus tard."
    }
    private func saveState() { if let d = try? JSONEncoder().encode(state) { try? d.write(to: stateFile, options: .atomic) } }

    /// Modèle du téléphone (ex. « iPhone15,4 ») : UIDevice.name ne donne plus que « iPhone ».
    static var model: String {
        var u = utsname(); uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// Clé secrète de la maison, gardée dans le trousseau du téléphone.
enum Keychain {
    private static func query(_ k: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "aspi-arcade", kSecAttrAccount as String: k] }
    static func read(_ k: String) -> String? {
        var q = query(k); q[kSecReturnData as String] = true; var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? (out as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
    }
    static func write(_ k: String, _ v: String) {
        delete(k); var q = query(k); q[kSecValueData as String] = Data(v.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func delete(_ k: String) { SecItemDelete(query(k) as CFDictionary) }
}

extension RoomStore {
    private var base: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pieces", isDirectory: true) }
    func mapData(_ id: String) -> Data? { try? Data(contentsOf: base.appendingPathComponent(id).appendingPathComponent("carte.arworldmap")) }
    func mapHash(_ id: String) -> String? { mapData(id).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } }
    func saveMap(_ d: Data, for id: String) throws {
        let dir = base.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try d.write(to: dir.appendingPathComponent("carte.arworldmap"), options: .atomic)
    }
    func savePlan(_ p: RoomPlan) throws {
        let dir = base.appendingPathComponent(p.id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: dir.appendingPathComponent("plan.json"), options: .atomic)
    }
}

/// Écran « Maison » : créer ou rejoindre une maison, inviter, retirer un téléphone, tout supprimer.
struct HouseView: View {
    @ObservedObject var sync: HouseSync
    let who: String
    @Environment(\.dismiss) private var dismiss
    @State private var joining = true
    @State private var name = ""
    @State private var code = ""
    @State private var confirmLeave = false
    @State private var confirmDelete = false
    @State private var working = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("Maison").font(.pixel(21)).foregroundStyle(Color.gold); Spacer(); Button("OK") { dismiss() }.font(.strong).frame(minHeight: 44) }
            ScrollView { VStack(alignment: .leading, spacing: 18) { if let h = sync.house, sync.joined { joined(h) } else { setup } } }
        }.foregroundStyle(Color.ink).padding(22).background(Color.base.ignoresSafeArea()).preferredColorScheme(.dark)
        .confirmationDialog("Quitter la maison ?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Quitter", role: .destructive) { act { await sync.leave() } }
        } message: { Text("Ce téléphone garde ses pièces, mais ne les partage plus. Les autres téléphones gardent les leurs.") }
        .confirmationDialog("Supprimer la maison ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer la maison et ses données", role: .destructive) { act { await sync.deleteHouse() } }
        } message: { Text("Les pièces, cartes et scores partagés seront effacés du serveur, pour tous les téléphones. Chaque téléphone garde sa propre copie de ses pièces. Ça ne peut pas être annulé.") }
    }
    private func act(_ f: @escaping () async -> Void) { working = true; Task { await f(); working = false } }

    @ViewBuilder private var setup: some View {
        Text("Partage tes pièces, leurs plans et les scores avec les autres téléphones de la famille. Chacun voit ce que l'autre a aspiré, et le classement est commun.").font(.text).foregroundStyle(Color.dim)
        Picker("", selection: $joining) { Text("Rejoindre").tag(true); Text("Créer une maison").tag(false) }.pickerStyle(.segmented)
        if joining {
            field("Code d'invitation", text: $code, hint: "6 lettres et chiffres, affiché sur l'autre téléphone").textInputAutocapitalization(.characters)
        } else {
            field("Nom de la maison", text: $name, hint: "Par exemple : Maison, Naxos…")
        }
        field("Adresse du serveur", text: $sync.server, hint: "Commence par https://").keyboardType(.URL).textInputAutocapitalization(.never)
        Text("Ton pseudo dans la maison : \(who)").font(.strong)
        if let p = sync.problem { Text(p).font(.text).foregroundStyle(Color.hot) }
        Button(working ? "UN INSTANT…" : joining ? "REJOINDRE" : "CRÉER LA MAISON") {
            act { if joining { await sync.join(code: code, who: who) } else { await sync.create(name: name.isEmpty ? "Maison" : name, who: who) } }
        }.buttonStyle(ArcadeButton(kind: .main)).disabled(working || (joining && code.count < 6))
        Text("Envoyé au serveur : le pseudo de 3 lettres, le modèle du téléphone, le plan du sol des pièces, leur carte (des points repérés par la caméra, pas de photos) et les scores. Aucun nom, aucune adresse e-mail.").font(.text).foregroundStyle(Color.dim)
    }

    @ViewBuilder private func joined(_ h: HouseSync.House) -> some View {
        Text(h.name).font(.pixel(17)).foregroundStyle(Color.mint)
        VStack(alignment: .leading, spacing: 6) {
            Text("Code pour inviter un téléphone").font(.strong)
            Text(h.code).font(.pixel(30)).foregroundStyle(Color.gold).textSelection(.enabled).accessibilityLabel(h.code.map(String.init).joined(separator: " "))
            if let t = sync.invitation { ShareLink(item: t) { Label("Envoyer l'invitation", systemImage: "square.and.arrow.up").font(.strong).frame(minHeight: 44) } }
            Button("Changer de code") { act { await sync.newCode() } }.font(.text).foregroundStyle(Color.dim).frame(minHeight: 44)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.panel))
        Text("Téléphones").font(.pixel(13)).foregroundStyle(Color.mint)
        ForEach(h.members) { m in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.who).font(.pixel(15))
                    Text([m.device, m.id == sync.memberId ? "ce téléphone" : nil].compactMap { $0 }.joined(separator: " · ")).font(.text).foregroundStyle(Color.dim)
                }
                Spacer()
                if m.id != sync.memberId { Button("Retirer") { act { await sync.remove(m) } }.font(.text).foregroundStyle(Color.hot).frame(minHeight: 44) }
            }.overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1).offset(y: 6) }
        }
        if let p = sync.problem { Text(p).font(.text).foregroundStyle(Color.hot) }
        Button(sync.busy ? "SYNCHRONISATION…" : "SYNCHRONISER MAINTENANT") { Task { await sync.run() } }.buttonStyle(ArcadeButton(kind: .ok)).disabled(sync.busy)
        Button("Quitter la maison") { confirmLeave = true }.font(.strong).foregroundStyle(Color.dim).frame(minHeight: 44)
        Button("Supprimer la maison et toutes ses données") { confirmDelete = true }.font(.strong).foregroundStyle(Color.hot).frame(minHeight: 44)
    }
    private func field(_ title: String, text: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.strong)
            TextField(hint, text: text).font(.text).autocorrectionDisabled().padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.panel)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line, lineWidth: 1))
        }
    }
}
