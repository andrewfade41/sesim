# Ses Bankası Kayıt Listesi

Bu listenin iki amacı var:

1. **Ses modeli eğitmek** (Bölüm B): arkadaşının sesiyle konuşan bir model için düz, net okunmuş cümleler.
2. **Doğrudan çalmak** (Bölüm A ve C): kendi gerçek sesinden, duygusuyla birlikte saklanacak ifadeler.

## Kayıt kuralları

- Sessiz bir oda seçin: buzdolabı, klima, televizyon kapalı olsun. Halı, perde ya da yatak gibi yumuşak eşyalar yankıyı azaltır.
- Telefon ağızdan 20–30 cm uzakta olsun ve hep aynı mesafede tutulsun. Telefonu bir yere sabitlemek en iyisi.
- **Her cümle ayrı bir dosya** olsun, başında ve sonunda yarım saniye sessizlik bulunsun.
- Model eğitimi için cümleler **doğal ve sakin bir tonda** okunsun, abartılı oyunculuk olmasın. Takılırsanız aynı cümleyi baştan kaydedin.
- Yorulmadan önce bırakın: günde 15–20 dakika, haftalarca kaydetmekten daha iyidir. Ses yorulunca kalite düşer.
- Kayıtlar mümkünse **WAV** formatında olsun. Sesim uygulaması bunu otomatik yapıyor (22.050 Hz, mono).
- Dosyaların yedeğini alın: bilgisayar, bulut ve harici disk gibi en az iki farklı yere.

---

## A. Günlük ihtiyaç ifadeleri (öncelikli, duygusuyla birlikte)

Bunları **kendi doğal tonuyla** kaydedin. Uygulamada model değil, bu gerçek kayıtlar çalınacak.

- Evet. / Hayır. / Bilmiyorum. / Belki.
- Tamam. / Olur. / Olmaz.
- Teşekkür ederim. / Sağ ol.
- Lütfen. / Bir dakika. / Bekle.
- Su istiyorum.
- Acıktım. / Doydum.
- Ağrım var. / Burası ağrıyor.
- Üşüyorum. / Sıcakladım.
- Yoruldum, dinlenmek istiyorum.
- Tuvalete gitmem gerekiyor.
- Beni çevirir misin? / Pozisyonumu değiştir.
- Nefes almakta zorlanıyorum.
- Doktoru çağır. / Hemşireyi çağır.
- İyiyim, merak etme.
- Şimdi değil, sonra.
- Yalnız kalmak istiyorum.
- Yanımda kal.

## B. Model eğitimi için cümleler

Uygulamanın **Ses Bankası** bölümü bu cümleleri tek tek gösterip kaydettiriyor. Liste [`app/src/main/assets/cumleler.txt`](app/src/main/assets/cumleler.txt) dosyasında; şu an 145 cümle var.

- Cümleler kısa ve gündelik.
- Türkçedeki bütün sesler var: ç, ğ, ı, ö, ş, ü; soru, ünlem, sayı ve tarih.
- Hedef: en az 150 cümle, yaklaşık 15–20 dakika. Daha iyi sonuç için 400 cümle ya da fazlası, yaklaşık 45–60 dakika.
- Dosyaya kendi cümlelerinizi de ekleyebilirsiniz. Gazete, kitap ya da kendi yazdığı mesajlardan gelebilir; her satıra bir cümle.

## C. Kişisel ve duygusal kayıtlar (en değerlileri)

Bunlar yapay olarak üretilemez, sadece şimdi kaydedilebilir:

- Sevdiklerinin **isimleri**, ona özgü söylenişleriyle: eş, çocuklar, torunlar, kardeşler, arkadaşlar, evcil hayvanlar.
- Hitaplar: "Canım", "Kuzum", "Aşkım", "Oğlum", "Kızım"…
- "Seni seviyorum." / "Seninle gurur duyuyorum." / "Hepinizi çok seviyorum."
- **Gülme**, kahkaha, "hmm", iç çekme, şaşırma ("Vay be!", "Hadi canım!", "Yok artık!").
- Ona özgü **kalıp sözler, espriler, lafları**: ailenin "aa, tam onun gibi" diyeceği şeyler.
- Sevdiği bir şarkıdan bir iki dize, bir dua ya da bir şiir.
- Doğum günü ve bayram tebrikleri: "Doğum günün kutlu olsun!", "Bayramın mübarek olsun!"
- Torunlara ya da çocuklara kısa mesajlar, ileride dinlemeleri için.
- Telefonu açarken söylediği şey ("Alo, efendim?"), vedalaşırken söylediği şey.
- Uzun ve serbest konuşma: bir anısını ya da hayat hikâyesini anlatsın, 5–10 dakika. Hem çok değerli bir hatıra olur hem de ses klonlama için ideal bir referans.

---

## Ne kadar kayıt neye yeter?

| Kayıt miktarı | Ne yapılabilir |
|---|---|
| 10–30 sn temiz kayıt | Hızlı klonlama (OmniVoice gibi): benzer bir ses, ama kusursuz değil |
| 15–20 dk (yaklaşık 150–200 cümle) | Hazır Türkçe modelden ince ayar: tanınabilir bir ses |
| 45–60 dk ve fazlası (400+ cümle) | Çok daha doğal, ona çok benzeyen bir ses |
