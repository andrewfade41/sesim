import SwiftUI

struct TourStep { let tab: Tab; let title: String; let text: String }

let tour: [TourStep] = [
    TourStep(tab: .konus, title: "Sesim'e hoş geldin 👋",
             text: "Sesim, konuşmak zorlaştığında yazdıklarını senin yerine söyler. İnternet gerekmez; her şey telefonda çalışır. Kısa bir tur yapalım."),
    TourStep(tab: .konus, title: "Konuş",
             text: "Söylemek istediğini yaz ve ▶ Konuş'a bas. Klavye düğmesi ya da boş bir yere dokunmak klavyeyi kapatır.\n\n+ Sakla: cümleyi aşağıdaki hazır düğmelere ekler.\n⬇: yazdığının sesini dosya olarak kaydeder ya da gönderir.\nHazır bir cümleye basılı tutarak silebilir ya da öne alabilirsin."),
    TourStep(tab: .kayitlar, title: "Kayıtlarım",
             text: "\"Seni seviyorum\", isimler, gülme… Kendi gerçek sesinle kaydettiklerin olduğu gibi çalınır. Kayıttan sonra bir ad verirsin; ✎ ile adını sonradan değiştirebilirsin."),
    TourStep(tab: .banka, title: "Ses Bankası: kalıcı kendi sesin",
             text: "Ekrandaki cümleleri tek tek, sakin bir sesle oku. \(BANK_MIN) cümleye ulaşınca \"Sesimi oluştur\"a bas; bu kayıtlarla senin sesine özel bir ses modeli eğitilir (birkaç saat sürer) ve hazır olunca buradan tek dokunuşla telefonuna kurulur.\n\n450 cümleye kadar devam edip tekrar gönderirsen model yenilenir, sesin daha doğal olur."),
    TourStep(tab: .klon, title: "Klon Ses: hemen, ama daha yavaş",
             text: "Klon ses için eğitim gerekmez: 5–8 saniyelik tek bir kayıt yeter, ses birkaç dakikada telefonda oluşturulur.\n\nAma her yeni cümleyi üretmek standart sesten çok daha uzun sürer. Bu yüzden hazır cümleler önceden hazırlanıp saklanır; onlar anında çalar."),
    TourStep(tab: .klon, title: "Hangisini kullanmalıyım?",
             text: "Klon Ses → hemen başlamak için. Tek kayıt, eğitim yok; sese benzerlik orta, yeni cümleler yavaş.\n\nSes Bankası → uzun vadede asıl çözüm. 145–450 cümle kaydı ve bir eğitim gerekir; sonuç sana çok daha fazla benzer, her cümleyi 1–2 saniyede söyler ve internetsiz çalışır.\n\nÖneri: sesin henüz yerindeyken Ses Bankası'nı tamamla; beklerken Klon Ses'i kullanabilirsin."),
    TourStep(tab: .ayarlar, title: "Ayarlar",
             text: "Konuşma hızını ayarla. Kendi sesin hazır olunca burada görünür; sesler arasında buradan geçiş yapabilirsin. Bu turu buradan yeniden açabilirsin."),
]

struct TourOverlay: View {
    let step: Int
    let onBack: () -> Void
    let onNext: () -> Void
    let onSkip: () -> Void

    var body: some View {
        let s = tour[step]
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture {}  // arkadaki ekranla etkileşimi engelle
            VStack(alignment: .leading, spacing: 10) {
                Text("\(step + 1) / \(tour.count)").font(.footnote).muted()
                Text(s.title).font(.title2).bold()
                ScrollView { Text(s.text).font(.system(size: 17)).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Atla", action: onSkip)
                    Spacer()
                    if step > 0 { Button("Geri", action: onBack).buttonStyle(.bordered) }
                    Button(step == tour.count - 1 ? "Başlayalım" : "İleri", action: onNext).buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16))
            .padding(12).padding(.bottom, 50)
        }
    }
}
