# Sesim ses eğitimi sunucusu

Uygulamadaki **"Sesimi oluştur"** düğmesinin arkasındaki sistem:

```
Telefon ──(8 MB parçalar)──▶ Cloudflare Worker + R2 (egitim.boralabs.app) ──▶ Modal GPU (T4, Piper eğitimi)
   ▲                                   │  ▲                                          │
   └──── durum / model indirme ────────┘  └──── ilerleme, hazır model ───────────────┘
```

- `worker/` – Cloudflare Worker (uygulama ve eğitici uçları, R2 depolama, kota, e-posta bildirimi).
  boralabs.app sitesinden **ayrı** bir Worker'dır; site ve diğer uygulamalar etkilenmez.
- `modal_egitim.py` – Modal uygulaması: zip'i çeker, kayıtları temizler (sessiz kayıtları atar, kenar sessizliğini
  kırpar, ses düzeyini eşitler), Colab defteriyle (`Sesim/egitim/`) aynı ayarlarla eğitir,
  sherpa-onnx biçiminde paketler, geri yükler. Aynı anda tek eğitim; hata olursa uygulamadan "Yeniden dene" ile baştan başlar.

## Gizlilik ve maliyet korumaları
- İş kimliği 128 bit rastgele; tek anahtar odur. Eğitici uçları ortak gizli anahtar (`EGITICI_ANAHTARI`) ister.
- Ses kayıtları model hazır olunca hemen silinir; model, kullanıcı kurunca silinir. R2 yaşam döngüsü kuralı her şeyi 30 günde siler.
- Ayda en fazla `AYLIK_SINIR` (10) eğitim (yeniden denemeler dahil), IP başına dakikada 3 iş açma, zip ≤ 400 MB, model ≤ 95 MB, en az 100 cümle.
- Modal'da `max_containers=1`: aynı anda tek GPU; tek deneme en fazla 4 saat, otomatik yeniden deneme yok.
  Her iş ~1,5–3 saat T4 ≈ 1–2 $; en kötü durumda ayda 10 × 4 saat × 0,59 $ ≈ 24 $ (Modal Starter planı aylık 30 $ kredi içerir).
  Ayrıca Modal panelinden aylık harcama sınırı koy (Settings → Usage → spend limit).
- Kullanıcı "Sunucudan sil" derse eğitim bir sonraki ilerleme bildiriminde (≤10 epoch) durur; ara dosyalar her durumda silinir,
  günlük `supur` görevi 2 günden eski artıkları temizler.
- **Cihaz başına ömür boyu 2 eğitim.** Uygulama cihaz kimliğinin SHA-256 özetini `x-sesim-cihaz` başlığıyla yollar
  (Android: ANDROID_ID, iPhone: Anahtar Zinciri'ndeki rastgele kimlik; ikisi de uygulama silinip kurulunca korunur);
  sunucu bunu gizli anahtarla HMAC'leyip `cihazlar/` altında saklar. Hak eğitim başlayınca düşer; eğitim hata verip
  kullanıcı işi silerse iade edilir. Aynı kayıtlar (parmak izi) ikinci kez eğitilmez. Aynı IP'den günde en fazla 3 eğitim.
- **Ek hak vermek:** kullanıcı uygulamada görünen 8 haneli kodu yollar; `POST /v1/yonetim/ek-hak` ucuna
  `{"kod":"ABCD1234","adet":1}` gövdesiyle, `authorization: Bearer <sesim-egitici-anahtari.txt>` başlığıyla istek at.
- R2 yaşam döngüsü yalnızca `isler/` ve `ipler/` için 30 gün; `cihazlar/`, `kodlar/` ve `sayac/` kalıcıdır.
- Her yeni eğitim, hata ve hazır model için `wrangler.jsonc` içindeki `BILDIRIM_ALICI` adresine e-posta gider.

## Kurulum (bir kez)

1. **Cloudflare R2'yi aç** (panel → R2 Object Storage). Sonra:
   ```bash
   cd sunucu/worker
   npx wrangler r2 bucket create sesim-egitim
   npx wrangler r2 bucket lifecycle add sesim-egitim isler-30-gun isler/ --expire-days 30 -y
   npx wrangler r2 bucket lifecycle add sesim-egitim ipler-30-gun ipler/ --expire-days 30 -y
   # Ortak anahtarı ekrana basmadan üret, yalnızca senin okuyabileceğin bir dosyada sakla:
   (umask 077; openssl rand -hex 32 > ~/anahtarlar/sesim-egitici-anahtari.txt)
   npx wrangler secret put EGITICI_ANAHTARI < ~/anahtarlar/sesim-egitici-anahtari.txt
   npx wrangler deploy
   ```
2. **Modal:** `pip install modal && modal token new`, sonra
   ```bash
   modal secret create sesim-egitim EGITICI_ANAHTARI="$(cat ~/anahtarlar/sesim-egitici-anahtari.txt)" WORKER_URL=https://egitim.boralabs.app
   modal deploy sunucu/modal_egitim.py
   ```
   Çıktıdaki `baslat` adresini `worker/wrangler.jsonc` → `EGITIM_BASLAT_URL` alanına yaz ve `npx wrangler deploy`.
3. **Deneme:** kısa bir eğitim (birkaç sent): `modal run sunucu/modal_egitim.py --is-id <iş> --epoch 3`

## Yerel deneme (hesap gerekmez)
```bash
cd sunucu/worker && echo 'EGITICI_ANAHTARI=yerel-test-anahtari' > .dev.vars && npx wrangler dev --local --port 8799
```
Uygulamanın **hata ayıklama** sürümü sunucu adresini bir ayardan okur:
- Android: `shared_prefs/egitim.xml` içinde `sunucu = http://localhost:8799` ve `adb reverse tcp:8799 tcp:8799`
- iOS simülatör: `xcrun simctl spawn <cihaz> defaults write tr.sesim.iletisim egitim_sunucu http://localhost:8799`

Eğiticiyi elle taklit etmek için: `curl -H "authorization: Bearer yerel-test-anahtari" ...` ile
`/v1/egitici/<iş>/durum` ve `/v1/egitici/<iş>/model` uçları.
