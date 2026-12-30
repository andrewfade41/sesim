# Sesim

ALS gibi konuşmayı zorlaştıran durumlar için Türkçe, çevrimdışı çalışan bir Android iletişim uygulaması.

- **Konuş:** yaz ve "Konuş"a bas. Sık kullanılan cümleler büyük düğmelerde durur. ⬇ düğmesi yazılanın sesini WAV olarak kaydeder ya da paylaşır.
- **Kayıtlarım:** kendi gerçek sesinle kaydettiğin ifadeler ("Seni seviyorum", isimler, gülme) olduğu gibi çalınır. Kayıttan sonra ad sorulur; Android 13+ telefonlarda konuşmanın ilk iki kelimesi cihaz üzerinde tanınıp önerilir.
- **Ses Bankası:** 450 cümleyi tek tek gösterir ve 22 kHz WAV olarak kaydeder. 145 kayıttan sonra kayıtlar zip (Piper / LJSpeech biçimi) olarak indirilebilir ya da e-postayla geliştiriciye gönderilebilir; 450'ye tamamlanınca yeniden gönderilip model yenilenir.
- **Klon Ses:** 5–8 saniyelik bir kayıttan, eğitim gerekmeden, yazılanı kişinin sesine benzeyen bir sesle söyler (OmniVoice, telefonda çalışır). Üretim yavaş olduğu için (cümle başına 20–90 sn) hazır cümleler önceden hazırlanıp saklanır ve anında çalar. Yeni metin için "beklemeden standart sesle söyle" seçeneği vardır.
- **Ayarlar:** konuşma hızı; eğitilmiş ses modellerini içe aktarma, adlandırma, aralarında geçiş ve silme; tanıtım turunu yeniden açma.

İlk açılışta bir tanıtım turu gösterilir. Uygulama açık ve koyu temayı destekler.

Ses ya da metin, kullanıcı ses bankasını kendisi e-postayla göndermedikçe hiçbir yere gönderilmez; internet yalnızca isteğe bağlı klon modelini indirmek için kullanılır. APK'lar Android 6.0 ve üstünde, Play sürümü Android 7.0 ve üstünde çalışır (klon ses: 64 bit telefon, 4 GB+ bellek).

## Kaynaktan derleme

Gerekenler: Android Studio (ya da Android SDK 36) ve JDK 17.

```bash
bash scripts/modeli-indir.sh      # sherpa-onnx + varsayılan Türkçe ses (ilk kez)
bash native/derle.sh              # ses klonlama motoru (omnivoice.cpp) — NDK 27.1 + CMake 3.22.1 gerekir
./gradlew assembleRelease -PapkMinSdk=23   # elle kurulan APK'lar (Android 6+)
./gradlew bundleRelease                     # Google Play paketi (Android 7+)
```

`native/derle.sh`, omnivoice.cpp'yi sabit bir commit'ten indirir (SHA-256 doğrulamalı) ve arm64 için iki sürüm üretir: dotprod destekli hızlı sürüm ve eski işlemciler için yedek. Uygulama çalışırken uygun olanı seçer.

Varsayılan ses `fahrettin`'dir. Başka bir hazır ses için `bash scripts/modeli-indir.sh dfki` ya da `fettah` kullanılabilir.

## Arkadaşının sesiyle model (yol haritası)

1. **Kayıt:** Ses Bankası'ndaki cümleleri kaydedin; en az 145, mümkünse 450 cümlenin tamamı. Ayrıntılar için [KAYIT_LISTESI.md](KAYIT_LISTESI.md).
2. **Dışa aktarma:** "Kayıtları paylaş / yedekle" düğmesi `ses_bankasi.zip` üretir. İçinde `wavs/` klasörü ve `metadata.csv` dosyası var.
3. **Eğitim:** [egitim/Sesim_ses_egitimi.ipynb](egitim/Sesim_ses_egitimi.ipynb) defterini Google Colab'da açın (Dosya → Not defteri yükle), çalışma zamanını T4 GPU yapın ve "Tümünü çalıştır" deyin. Zip istendiğinde yükleyin. Türkçe dfki modelinden (CC-BY-NC-SA 4.0) ince ayar yapılır; ~1,5–3 saat sürer.
4. **Sonuç:** defter sonunda `sesim_modeli.zip` iner (elle dönüştürmek için `egitim/sherpa_icin_hazirla.py` de var).
5. **Yükleme:** zip'i telefona atın, sonra Ayarlar → "Kendi ses modelini içe aktar".

## Lisanslar

- Uygulama kodu: [GPL-3.0](../LICENSE).
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx): Apache-2.0.
- Varsayılan ses Piper `tr_TR-fahrettin-medium`: veri seti CC0 (NabuCasa voice-datasets).
- espeak-ng verileri: GPL-3.0.
- [omnivoice.cpp](https://github.com/ServeurpersoCom/omnivoice.cpp) ve ggml: MIT.
- OmniVoice model ağırlıkları (uygulamayla gelmez, kullanıcı indirir): CC-BY-NC 4.0 — yalnızca ticari olmayan kullanım.
