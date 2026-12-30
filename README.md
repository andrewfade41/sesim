# Sesim

ALS, MS, felç ya da ses kaybı gibi nedenlerle konuşmakta zorlananlar için ücretsiz ve reklamsız Türkçe iletişim uygulaması (iOS ve Android).

<p>
  <img src="ios/magaza/iphone-6.9/1-konus.png" width="24%" alt="Konuş ekranı">
  <img src="ios/magaza/iphone-6.9/2-ses-bankasi.png" width="24%" alt="Ses Bankası ekranı">
  <img src="ios/magaza/iphone-6.9/3-klon.png" width="24%" alt="Klon Ses ekranı">
  <img src="ios/magaza/iphone-6.9/4-ayarlar.png" width="24%" alt="Ayarlar ekranı">
</p>

- **App Store:** https://apps.apple.com/tr/app/id6839977032
- **Android:** deneme aşamasında; mağazada henüz herkese açık değil.
- **Site:** https://boralabs.app/sesim/ · [Gizlilik politikası](https://boralabs.app/sesim/gizlilik/)

## Özellikler

- **Konuş:** Yazılan metni ya da dokunulan hazır cümleyi internet olmadan Türkçe seslendirir.
- **Kayıtlarım:** Kişinin kendi sesiyle kaydettiği ifadeleri olduğu gibi çalar.
- **Ses Bankası:** Okunan cümlelerden kişiye özel bir ses modeli eğitilebilir.
- **Klon Ses:** Birkaç saniyelik kayıttan, telefonda çalışan benzer bir ses üretir.
- **Göz Modu (deneysel, yalnızca iOS):** Göz kırparak ya da bakarak cümle seçtirir. Yayındaki sürümde yoktur.

## Klasörler

| Klasör | İçerik |
|---|---|
| [`Sesim/`](Sesim/README.md) | Android uygulaması (Kotlin, Compose) ve ses eğitimi defteri |
| [`ios/`](ios/README.md) | iPhone ve iPad uygulaması (SwiftUI) |
| [`sunucu/`](sunucu/README.md) | İsteğe bağlı ses eğitimi sunucusu (Cloudflare Worker, Modal) |

Ses modelleri, derlenmiş kütüphaneler ve imza dosyaları depoda yoktur. Derleme adımları klasörlerin README dosyalarındadır.

## Önemli

Sesim tıbbi bir cihaz değildir; teşhis ya da tedavi amacı taşımaz. Klon Ses yalnızca kişinin kendi sesi ya da açıkça izin verilmiş bir ses için kullanılmalıdır.

## Lisans

Sesim'in kodu [GPL-3.0](LICENSE) ile lisanslıdır: kullanabilir, değiştirebilir ve dağıtabilirsin; dağıttığın sürümün kaynak kodunu da aynı lisansla açman gerekir.

Kullanılan üçüncü taraf bileşenlerin lisansları [`Sesim/README.md`](Sesim/README.md) içindedir. OmniVoice model ağırlıkları yalnızca ticari olmayan kullanıma açıktır.
