# Sesim

**Türkçe** · [English](#english)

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

## Hedefimiz: diğer diller

Sesim bugün yalnızca Türkçe. Hedefimiz, konuşma güçlüğü yaşayan herkesin kendi dilinde ücretsiz kullanabilmesi için uygulamayı başka dillere de genişletmek. Her yeni dil için arayüz çevirisi, hazır cümleler, ses bankası cümleleri ve o dilde çevrimdışı bir ses gerekiyor. Bir dilin eklenmesine yardım etmek istersen [Issues](https://github.com/andrewfade41/sesim/issues) bölümünden yaz.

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

---

## English

**Sesim** ("my voice" in Turkish) is a free, ad-free Turkish communication app (AAC) for people who have lost, or are losing, the ability to speak because of ALS, MS, stroke, laryngectomy or similar conditions. It runs on iPhone, iPad and Android.

- **App Store:** https://apps.apple.com/tr/app/id6839977032
- **Android:** in testing; not yet publicly available on Google Play.

### Why it matters

People who can no longer speak need a tool that works in their own language, at any moment, without a subscription or an internet connection. Sesim speaks Turkish on the device itself. It also lets people record their voice while they still can, so that they can keep speaking with a voice that resembles their own.

### Features

- **Speak:** type a text or tap a large ready-made phrase; it is spoken in Turkish, offline.
- **My recordings:** play back phrases recorded in the person's own voice.
- **Voice bank:** read at least 145 sentences aloud and have a personal voice model trained from them.
- **Voice clone:** generate a similar voice on the device from a few seconds of audio, with an explicit consent step.
- **Eye mode (experimental, iOS only):** choose phrases by blinking or looking. It is not in the App Store version yet.

### Our goal: more languages

Sesim currently supports Turkish only. Our goal is to expand it to other languages, so that anyone with a speech impairment can use it for free in their own language. Each new language needs a translated interface, ready-made phrases, voice bank sentences and an offline voice. If you would like to help add your language, please open an [issue](https://github.com/andrewfade41/sesim/issues).

### Privacy

Typed text is processed on the device. Voice recordings leave the phone only if the user asks for a personal voice model or chooses to share them. Recordings uploaded for training are deleted from the server once the model is ready.

### Repository

| Folder | Contents |
|---|---|
| [`Sesim/`](Sesim/README.md) | Android app (Kotlin, Jetpack Compose) and voice training notebook |
| [`ios/`](ios/README.md) | iPhone and iPad app (SwiftUI) |
| [`sunucu/`](sunucu/README.md) | Optional voice training server (Cloudflare Worker, Modal) |

Speech runs on [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) with a Piper voice; cloning uses [omnivoice.cpp](https://github.com/ServeurpersoCom/omnivoice.cpp). Models, compiled libraries and signing files are not included; the folder READMEs (in Turkish) explain how to build. Bug reports and suggestions are welcome in Turkish or English through [Issues](https://github.com/andrewfade41/sesim/issues).

Sesim is not a medical device and makes no diagnostic or treatment claims.

### License

The code is licensed under [GPL-3.0](LICENSE). Third-party components keep their own licenses; the OmniVoice model weights are for non-commercial use only.
