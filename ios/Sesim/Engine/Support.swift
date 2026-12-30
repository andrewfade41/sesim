import StoreKit
import SwiftUI

/// İsteğe bağlı destek alımları (StoreKit 2, tüketilebilir ürünler).
/// Alımlar hiçbir özelliği açmaz: Sesim ücretsizdir; destek sunucu ve geliştirme masraflarına katkıdır.
@MainActor
final class SupportStore: ObservableObject {
    struct Item: Identifiable { let id: String; let title: String; let detail: String; var product: Product? }

    @Published private(set) var items: [Item] = [
        Item(id: "tr.sesim.iletisim.destek250", title: "Sesim'e destek ol", detail: "Sunucu ve geliştirme masraflarına katkı"),
        Item(id: "tr.sesim.iletisim.destek500", title: "Bir kişiye ses ol", detail: "Bir kullanıcının ses eğitimini destekle"),
        Item(id: "tr.sesim.iletisim.destek1500", title: "Beş kişiye ses ol", detail: "Beş kullanıcının ses eğitimini destekle"),
    ]
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    @Published var thanks = false
    /// Son tamamlanan alım: destekçi listesine ad yazdırmak için sunucuya gönderilir.
    private(set) var lastPurchase: (product: String, transaction: String)?
    @Published private(set) var buying: String?
    private var updates: Task<Void, Never>?

    init() {
        // Uygulama dışında tamamlanan (ör. onay bekleyen) alımları da bitir.
        updates = Task { [weak self] in
            for await r in Transaction.updates { if case .verified(let t) = r { await t.finish(); self?.done(t) } }
        }
    }

    private var allLoaded: Bool { items.allSatisfy { $0.product != nil } }

    /// Ürünleri App Store'dan çeker; eksik kalırsa birkaç kez artan aralıklarla yeniden dener.
    func load(attempts: Int = 4) async {
        guard !allLoaded else { return }
        for n in 0..<attempts {
            if n > 0 { try? await Task.sleep(nanoseconds: UInt64(n) * 2_000_000_000) }
            do {
                let products = try await Product.products(for: items.map(\.id))
                for p in products { if let i = items.firstIndex(where: { $0.id == p.id }) { items[i].product = p } }
            } catch {}
            if allLoaded { break }
        }
        loaded = true
        error = items.contains { $0.product != nil } ? nil : "Mağazaya şu an ulaşılamadı. Bir seçeneğe dokunarak tekrar deneyebilirsin."
    }

    func buy(_ item: Item) async {
        buying = item.id
        defer { buying = nil }
        if item.product == nil { error = nil; await load(attempts: 2) }
        guard let p = items.first(where: { $0.id == item.id })?.product else { return }
        error = nil
        do {
            if case .success(let r) = try await p.purchase(), case .verified(let t) = r {
                await t.finish(); done(t)
            }
        } catch { self.error = "Ödeme tamamlanamadı" }
    }

    private func done(_ t: StoreKit.Transaction) {
        lastPurchase = (t.productID, String(t.id))
        thanks = true
    }
}

struct SupportCard: View {
    @StateObject private var store = SupportStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sesim'e destek ol 💚").font(.title3.bold())
            Text("Sesim ücretsizdir ve öyle kalacak. Ses eğitimi bir GPU sunucusunda yapılır ve her eğitimin bize bir maliyeti var. Desteğin bu sunucu masraflarını ve uygulamanın geliştirilmesini karşılar; böylece başka kullanıcılar da seslerini ücretsiz oluşturabilir. Destek olmak isteğe bağlıdır ve hiçbir özelliği açmaz.")
                .font(.callout)
            if let e = store.error { Text(e).font(.footnote).muted() }
            ForEach(store.items) { item in
                Button { Task { await store.buy(item) } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text(item.detail).font(.footnote).muted()
                        }
                        Spacer()
                        if store.buying == item.id { ProgressView() } else { Text(item.product?.displayPrice ?? "…").font(.headline) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered).disabled(store.buying != nil)
            }
            if !store.loaded && store.error == nil { Text("Seçenekler yükleniyor…").font(.footnote).muted() }
        }
        .task { await store.load() }
        .sheet(isPresented: $store.thanks) { SupporterNameSheet(purchase: store.lastPurchase) }
    }
}

// MARK: - Destekçilerimiz

enum SupportersAPI {
    static let base = URL(string: "https://boralabs.app/api/sesim/")!

    struct State: Decodable { let supporters: [String]; let kurumsal: String? }

    static func load() async throws -> State {
        let (d, _) = try await URLSession.shared.data(from: base.appendingPathComponent("destekciler"))
        return try JSONDecoder().decode(State.self, from: d)
    }

    /// Hata yoksa nil, varsa kullanıcıya gösterilecek metin.
    static func post(_ path: String, _ body: [String: String]) async -> (ok: Bool, error: String?) {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (d, _) = try? await URLSession.shared.data(for: r),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (false, "network") }
        return ((o["ok"] as? Bool) == true, o["error"] as? String)
    }
}

struct SupporterNameSheet: View {
    let purchase: (product: String, transaction: String)?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var sending = false
    @State private var error: String?
    @State private var added = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Teşekkürler! 💚").font(.largeTitle.bold())
                Text("Desteğin sayesinde Sesim herkes için ücretsiz kalmaya devam ediyor.").font(.title3)
                if added {
                    Text("Adın Destekçilerimiz listesine eklendi.").font(.title3.bold())
                    Button("Kapat") { dismiss() }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                } else if purchase != nil {
                    Text("İstersen adını Ayarlar'daki Destekçilerimiz listesine yazalım. Liste herkese açıktır; ad, takma ad ya da baş harflerini yazabilirsin.")
                        .font(.callout).muted()
                    TextField("Adın (isteğe bağlı)", text: $name)
                        .textFieldStyle(.roundedBorder).font(.title3).textInputAutocapitalization(.words)
                    if let error { Text(error).font(.callout).foregroundStyle(.red) }
                    Button { Task { await send() } } label: {
                        if sending { ProgressView() } else { Text("Listeye ekle").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 44) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).count < 2 || sending)
                    Button("Hayır, adım görünmesin") { dismiss() }.frame(maxWidth: .infinity)
                } else {
                    Button("Kapat") { dismiss() }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                }
                Spacer()
            }
            .padding(24)
        }
        .presentationDetents([.large])
    }

    private func send() async {
        guard let p = purchase else { return }
        sending = true; error = nil
        let r = await SupportersAPI.post("destekci", ["platform": "ios", "productId": p.product, "transactionId": p.transaction, "name": name])
        sending = false
        if r.ok { added = true; return }
        switch r.error {
        case "name": error = "Bu ad kabul edilmedi. 2–24 karakter; harf, rakam ve boşluk kullanabilirsin."
        case "network": error = "İnternete bağlanılamadı. Daha sonra tekrar dene."
        default: error = "Şu an eklenemedi. Daha sonra tekrar dene."
        }
    }
}

struct SupportersSection: View {
    @State private var state: SupportersAPI.State?
    @State private var failed = false
    @State private var reported: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Destekçilerimiz 💚").font(.title3.bold())
            if let k = state?.kurumsal { Text(k).font(.headline) }
            if let s = state {
                if s.supporters.isEmpty {
                    Text("Henüz kimse yok. İlk destekçi sen olabilirsin.").font(.callout).muted()
                } else {
                    ForEach(s.supporters, id: \.self) { n in
                        Text(n).font(.body)
                            .contextMenu {
                                Button("Uygunsuz olarak bildir", systemImage: "flag") {
                                    Task { _ = await SupportersAPI.post("bildir", ["name": n]); reported = n }
                                }
                            }
                    }
                    Text("Uygunsuz bir ad görürsen üzerine basılı tutup bildirebilirsin.").font(.footnote).muted()
                }
            } else if failed {
                Text("Liste yüklenemedi (internet gerekir).").font(.callout).muted()
            } else {
                ProgressView()
            }
        }
        .task {
            do { state = try await SupportersAPI.load() } catch { failed = true }
        }
        .alert("Bildirildi", isPresented: Binding(get: { reported != nil }, set: { if !$0 { reported = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: { Text("Teşekkürler. Bu adı inceleyip gerekirse kaldıracağız.") }
    }
}
