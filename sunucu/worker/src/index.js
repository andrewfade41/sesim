// Sesim ses eğitimi sunucusu (Cloudflare Worker + R2).
//
// Uygulama ses bankasını parça parça yükler, eğitici (Modal, GPU) zip'i buradan çeker, ilerlemeyi bildirir ve
// hazır modeli geri yükler; uygulama durumu sorar ve modeli indirir. Kayıtlar model hazır olunca silinir,
// geri kalan her şey R2 yaşam döngüsü kuralıyla 30 günde silinir.
//
// İş kimliği (128 bit, tahmin edilemez) bir işin tek anahtarıdır. Eğitici uçları ortak bir gizli anahtar ister.
//
// Uygulama uçları                                  Eğitici uçları (Authorization: Bearer EGITICI_ANAHTARI)
//   POST   /v1/isler                 iş aç           GET  /v1/egitici/:id/veri    ses bankası zip'i
//   PUT    /v1/isler/:id/parca/:n    parça yükle     POST /v1/egitici/:id/durum   {durum, ilerleme, mesaj}
//   POST   /v1/isler/:id/tamamla     eğitimi başlat  PUT  /v1/egitici/:id/model   hazır model zip'i
//   POST   /v1/isler/:id/yeniden     hata verenleri sunucudaki kayıtlarla yeniden eğit
//   GET    /v1/isler/:id             durum
//   GET    /v1/isler/:id/model       modeli indir
//   DELETE /v1/isler/:id             her şeyi sil
//   GET    /v1/haklar                cihazın kalan eğitim hakkı
//
// Cihaz sınırı: her cihaz ömür boyu HAK_SINIRI (2) eğitim hakkına sahiptir. Uygulama, cihaz kimliğinin SHA-256
// özetini "x-sesim-cihaz" başlığıyla gönderir; sunucu bunu gizli anahtarla bir kez daha HMAC'ler ve yalnızca
// bu sonucu saklar (ham kimlik telefondan hiç çıkmaz). Hak, eğitim başladığında düşer; eğitim hata verir ve
// kullanıcı işi silerse iade edilir. Aynı kayıtlarla ikinci kez eğitim yapılmaz. Ek hak: POST /v1/yonetim/ek-hak.

const PARCA = 8 * 1024 * 1024;           // R2 çok parçalı yükleme: son parça hariç hepsi aynı boyda olmalı
const EN_BUYUK_ZIP = 400 * 1024 * 1024;  // 450 cümle × ~5 sn × 44 KB/sn ≈ 100 MB; pay bırak
const EN_BUYUK_MODEL = 95 * 1024 * 1024; // istek gövdesi sınırı 100 MB
const EN_AZ_CUMLE = 100;
const AYLIK_VARSAYILAN = 10;             // ayda en fazla bu kadar eğitim (GPU kredisini korur)
const ID_RE = /^[A-Za-z0-9_-]{22}$/;
const DURUMLAR = ["yukleniyor", "sirada", "egitiliyor", "hazir", "hata"];
const HAK_SINIRI = 2;                    // cihaz başına ömür boyu eğitim
const GUNLUK_IP_SINIRI = 3;              // aynı internet bağlantısından günde en fazla bu kadar eğitim
const CIHAZ_RE = /^[0-9a-f]{64}$/;

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET, POST, PUT, DELETE, OPTIONS",
  "access-control-allow-headers": "content-type, authorization, x-sesim-cihaz",
};

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") return new Response(null, { headers: CORS });
    try {
      return await yonlendir(request, env, ctx);
    } catch (e) {
      if (e instanceof Hata) return json({ hata: e.message }, e.status);
      console.error(e && e.stack || e);
      return json({ hata: "sunucu hatası" }, 500);
    }
  },
};

class Hata extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

async function yonlendir(request, env, ctx) {
  const url = new URL(request.url);
  const p = url.pathname.split("/").filter(Boolean); // ["v1", "isler", id, ...]
  const m = request.method;
  if (p[0] !== "v1") return json({ hata: "bulunamadı" }, 404);

  if (p[1] === "haklar" && p.length === 2 && m === "GET") return haklarVer(request, env);
  if (p[1] === "yonetim" && p[2] === "ek-hak" && m === "POST") { await egiticiDogrula(request, env); return ekHak(request, env); }
  if (p[1] === "isler") {
    if (p.length === 2 && m === "POST") return isAc(request, env);
    const id = kimlik(p[2]);
    if (p.length === 3 && m === "GET") return durumVer(env, ctx, id);
    if (p.length === 3 && m === "DELETE") return sil(env, id);
    if (p.length === 5 && p[3] === "parca" && m === "PUT") return parcaYukle(request, env, id, p[4]);
    if (p.length === 4 && p[3] === "tamamla" && m === "POST") return tamamla(request, env, ctx, id);
    if (p.length === 4 && p[3] === "yeniden" && m === "POST") return yeniden(env, ctx, id);
    if (p.length === 4 && p[3] === "model" && m === "GET") return modelVer(env, id);
  }
  if (p[1] === "egitici") {
    await egiticiDogrula(request, env);
    const id = kimlik(p[2]);
    if (p.length === 4 && p[3] === "veri" && m === "GET") return veriVer(env, id);
    if (p.length === 4 && p[3] === "durum" && m === "POST") return egiticiDurum(request, env, ctx, id);
    if (p.length === 4 && p[3] === "model" && m === "PUT") return modelAl(request, env, ctx, id);
  }
  return json({ hata: "bulunamadı" }, 404);
}

/* ------------------------------------------------------------------ uygulama uçları */

async function isAc(request, env) {
  const ip = request.headers.get("cf-connecting-ip") || "yerel";
  if (env.IS_SINIRI && !(await env.IS_SINIRI.limit({ key: ip })).success) throw new Hata(429, "çok fazla istek, biraz sonra dene");
  let govde;
  try { govde = await request.json(); } catch { throw new Hata(400, "geçersiz istek"); }
  const boyut = Number(govde.boyut), cumle = Number(govde.cumle);
  if (!Number.isInteger(boyut) || boyut < 1 || boyut > EN_BUYUK_ZIP) throw new Hata(413, "dosya boyutu uygun değil");
  if (!Number.isInteger(cumle) || cumle < EN_AZ_CUMLE) throw new Hata(400, `en az ${EN_AZ_CUMLE} cümle gerekli`);

  const ay = new Date().toISOString().slice(0, 7);
  const sayac = (await jsonOku(env, `sayac/${ay}.json`)) || { adet: 0 };
  const sinir = Number(env.AYLIK_SINIR || AYLIK_VARSAYILAN);
  if (sayac.adet >= sinir) throw new Hata(503, "bu ayın eğitim kotası doldu; lütfen gelecek ay tekrar dene");

  const cihaz = await cihazOku(request, env);
  if (kalan(cihaz) <= 0) throw new Hata(403, "Bu telefonun ses oluşturma hakkı doldu");
  const parmakizi = /^[0-9a-f]{64}$/.test(String(govde.parmakizi || "")) ? govde.parmakizi : null;
  if (parmakizi && cihaz.parmakizleri.includes(parmakizi)) throw new Hata(409, "Bu kayıtlarla zaten bir ses oluşturdun. Yeni cümleler kaydedince tekrar gönderebilirsin.");

  const id = yeniKimlik();
  const yukleme = await env.KOVA.createMultipartUpload(`isler/${id}/veri.zip`, { httpMetadata: { contentType: "application/zip" } });
  const parcaSayisi = Math.ceil(boyut / PARCA);
  const is = {
    id, durum: "yukleniyor", olusturma: Date.now(), guncelleme: Date.now(),
    boyut, cumle, platform: String(govde.platform || "").slice(0, 20), surum: String(govde.surum || "").slice(0, 20),
    uploadId: yukleme.uploadId, parcaSayisi, parcalar: {}, ilerleme: 0, mesaj: "",
    cihaz: cihaz.anahtar, parmakizi,
  };
  await isYaz(env, is);
  return json({ id, parcaBoyutu: PARCA, parcaSayisi }, 201);
}

async function parcaYukle(request, env, id, nStr) {
  const is = await isOku(env, id);
  if (is.durum !== "yukleniyor") throw new Hata(409, "yükleme zaten tamamlandı");
  const n = Number(nStr);
  if (!Number.isInteger(n) || n < 1 || n > is.parcaSayisi) throw new Hata(400, "geçersiz parça numarası");
  const beklenen = n < is.parcaSayisi ? PARCA : is.boyut - PARCA * (is.parcaSayisi - 1);
  const uzunluk = Number(request.headers.get("content-length"));
  if (uzunluk !== beklenen) throw new Hata(400, `parça boyutu ${beklenen} olmalı`);
  if (env.GECIKME_MS) await new Promise((r) => setTimeout(r, Number(env.GECIKME_MS))); // yalnızca yerel deneme (.dev.vars)
  const yukleme = env.KOVA.resumeMultipartUpload(`isler/${id}/veri.zip`, is.uploadId);
  const parca = await yukleme.uploadPart(n, request.body);
  // Aynı anda gelen parçalar birbirinin kaydını ezmesin: her parçanın etiketini ayrı bir nesneye yaz.
  await env.KOVA.put(`isler/${id}/parcalar/${n}`, parca.etag);
  return json({ parca: n });
}

async function tamamla(request, env, ctx, id) {
  const is = await isOku(env, id);
  if (is.durum !== "yukleniyor") return json(disaGoster(is));
  const cihaz = is.cihaz ? await cihazKaydi(env, is.cihaz) : null;
  if (cihaz && kalan(cihaz) <= 0) throw new Hata(403, "Bu telefonun ses oluşturma hakkı doldu");
  await ipSiniri(request, env);
  const liste = await env.KOVA.list({ prefix: `isler/${id}/parcalar/` });
  const parcalar = [];
  for (const o of liste.objects) {
    const n = Number(o.key.split("/").pop());
    const etag = await (await env.KOVA.get(o.key)).text();
    parcalar.push({ partNumber: n, etag });
  }
  parcalar.sort((a, b) => a.partNumber - b.partNumber);
  const eksik = [];
  for (let n = 1; n <= is.parcaSayisi; n++) if (!parcalar.find((x) => x.partNumber === n)) eksik.push(n);
  if (eksik.length) return json({ hata: "eksik parçalar var", eksik }, 409);

  const buAy = await kotaKullan(env);
  await env.KOVA.resumeMultipartUpload(`isler/${id}/veri.zip`, is.uploadId).complete(parcalar);
  await Promise.all(liste.objects.map((o) => env.KOVA.delete(o.key)));
  if (cihaz) { cihaz.kullanilan += 1; await cihazYaz(env, cihaz); is.hakDustu = true; }

  is.durum = "sirada"; is.mesaj = "Eğitim sırası bekleniyor"; delete is.uploadId;
  await isYaz(env, is);
  ctx.waitUntil(egitimiBaslat(env, is).then(() => bildir(env,
    "Sesim: yeni ses eğitimi",
    `Yeni bir ses bankası yüklendi ve eğitime gönderildi.\n\nİş: ${id}\nCümle: ${is.cumle}\nBoyut: ${(is.boyut / 1e6).toFixed(1)} MB\nPlatform: ${is.platform} ${is.surum}\nBu ay: ${buAy}\n`)));
  return json(disaGoster(is));
}

async function yeniden(env, ctx, id) {
  const is = await isOku(env, id);
  if (is.durum !== "hata") throw new Hata(409, "yalnızca hata veren işler yeniden denenebilir");
  if (!(await env.KOVA.head(`isler/${id}/veri.zip`))) throw new Hata(409, "kayıtlar sunucuda yok; yeniden gönder");
  await kotaKullan(env);
  is.durum = "sirada"; is.ilerleme = 0; is.mesaj = "Eğitim sırası bekleniyor"; is.kalanDakika = null;
  is.deneme = (is.deneme || 1) + 1;
  await isYaz(env, is);
  await env.KOVA.delete(`isler/${id}/baslatma.json`); // önceki denemenin "başladı" kaydı yeni denemeyi gizlemesin
  ctx.waitUntil(egitimiBaslat(env, is));
  return json(disaGoster(is));
}

async function kotaKullan(env) {
  const ay = new Date().toISOString().slice(0, 7);
  const sayac = (await jsonOku(env, `sayac/${ay}.json`)) || { adet: 0 };
  if (sayac.adet >= Number(env.AYLIK_SINIR || AYLIK_VARSAYILAN)) throw new Hata(503, "bu ayın eğitim kotası doldu; lütfen gelecek ay tekrar dene");
  sayac.adet += 1;
  await env.KOVA.put(`sayac/${ay}.json`, JSON.stringify(sayac));
  return sayac.adet;
}

async function durumVer(env, ctx, id) {
  const is = await isOku(env, id);
  const cikti = disaGoster(is);
  // Güvenlik ağı: Modal'a başlatma çağrısı ulaşmadıysa (soğuk başlangıç, ağ hatası) iş "sirada"da takılı kalmasın.
  // Uygulama durumu düzenli sorduğu için başlatma onaylanmamış işler burada yeniden denenir.
  if (is.durum === "sirada") {
    const b = await jsonOku(env, `isler/${id}/baslatma.json`);
    if (!b || (!b.ok && Date.now() - b.zaman > 120_000)) ctx.waitUntil(egitimiBaslat(env, is));
  }
  if (is.durum === "yukleniyor") {
    const liste = await env.KOVA.list({ prefix: `isler/${id}/parcalar/` });
    cikti.yuklenenParcalar = liste.objects.map((o) => Number(o.key.split("/").pop())).sort((a, b) => a - b);
    cikti.parcaSayisi = is.parcaSayisi;
    cikti.parcaBoyutu = PARCA;
  }
  return json(cikti);
}

async function modelVer(env, id) {
  const is = await isOku(env, id);
  if (is.durum !== "hazir") throw new Hata(409, "model henüz hazır değil");
  const o = await env.KOVA.get(`isler/${id}/model.zip`);
  if (!o) throw new Hata(404, "model bulunamadı");
  return new Response(o.body, {
    headers: { ...CORS, "content-type": "application/zip", "content-length": String(o.size), "content-disposition": 'attachment; filename="sesim_modeli.zip"' },
  });
}

async function sil(env, id) {
  const is = await isOku(env, id);
  // Eğitim bizim tarafımızda başarısız olduysa ve kullanıcı vazgeçtiyse hakkını geri ver.
  if (is.durum === "hata" && is.hakDustu && is.cihaz) {
    const c = await cihazKaydi(env, is.cihaz);
    c.kullanilan = Math.max(0, c.kullanilan - 1); await cihazYaz(env, c);
  }
  if (is.uploadId) {
    try { await env.KOVA.resumeMultipartUpload(`isler/${id}/veri.zip`, is.uploadId).abort(); } catch {}
  }
  let imlec;
  do {
    const liste = await env.KOVA.list({ prefix: `isler/${id}/`, cursor: imlec });
    if (liste.objects.length) await env.KOVA.delete(liste.objects.map((o) => o.key));
    imlec = liste.truncated ? liste.cursor : undefined;
  } while (imlec);
  return json({ silindi: true });
}

/* ------------------------------------------------------------------ eğitici uçları */

async function egiticiDogrula(request, env) {
  const beklenen = env.EGITICI_ANAHTARI;
  const gelen = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!beklenen || !(await esit(gelen, beklenen))) throw new Hata(401, "yetkisiz");
}

async function veriVer(env, id) {
  await isOku(env, id);
  const o = await env.KOVA.get(`isler/${id}/veri.zip`);
  if (!o) throw new Hata(404, "veri yok");
  return new Response(o.body, { headers: { "content-type": "application/zip", "content-length": String(o.size) } });
}

async function egiticiDurum(request, env, ctx, id) {
  const is = await isOku(env, id);
  const g = await request.json();
  if (!DURUMLAR.includes(g.durum) || g.durum === "hazir") throw new Hata(400, "geçersiz durum");
  if (is.durum === "hazir") return json(disaGoster(is)); // geç gelen bir bildirim hazır modeli bozmasın
  // Eğiticinin ilk bildirimi: iş sırada değilse (yinelenen başlatma) eğitici GPU'yu boşuna çalıştırmadan durur.
  if (g.baslangic && is.durum !== "sirada") return json({ hata: "iş zaten başlatıldı", durum: is.durum }, 409);
  is.durum = g.durum;
  if (g.ilerleme != null) is.ilerleme = Math.max(0, Math.min(1, Number(g.ilerleme) || 0));
  if (g.mesaj != null) is.mesaj = String(g.mesaj).slice(0, 300);
  if (g.kalanDakika != null) is.kalanDakika = Math.max(0, Math.round(Number(g.kalanDakika) || 0));
  await isYaz(env, is);
  if (g.durum === "hata") ctx.waitUntil(bildir(env, "Sesim: ses eğitimi hata verdi", `İş: ${id}\n\n${is.mesaj}\n`));
  return json(disaGoster(is));
}

async function modelAl(request, env, ctx, id) {
  const is = await isOku(env, id);
  const uzunluk = Number(request.headers.get("content-length"));
  if (!uzunluk || uzunluk > EN_BUYUK_MODEL) throw new Hata(413, "model boyutu uygun değil");
  await env.KOVA.put(`isler/${id}/model.zip`, request.body, { httpMetadata: { contentType: "application/zip" } });
  await env.KOVA.delete(`isler/${id}/veri.zip`); // kayıtlar artık gerekmiyor: hemen sil
  is.durum = "hazir"; is.ilerleme = 1; is.mesaj = "Sesin hazır"; is.modelBoyutu = uzunluk; is.kalanDakika = 0;
  await isYaz(env, is);
  if (is.cihaz && is.parmakizi) {
    const c = await cihazKaydi(env, is.cihaz);
    if (!c.parmakizleri.includes(is.parmakizi)) { c.parmakizleri.push(is.parmakizi); await cihazYaz(env, c); }
  }
  ctx.waitUntil(bildir(env, "Sesim: ses modeli hazır", `İş: ${id}\nModel: ${(uzunluk / 1e6).toFixed(1)} MB\nSüre: ${Math.round((Date.now() - is.olusturma) / 60000)} dk\n`));
  return json(disaGoster(is));
}

/* ------------------------------------------------------------------ cihaz hakları */

async function haklarVer(request, env) {
  const c = await cihazOku(request, env);
  return json({ limit: HAK_SINIRI + c.ek, kullanilan: c.kullanilan, kalan: kalan(c), kod: c.kod });
}

async function ekHak(request, env) {
  const g = await request.json();
  const kod = String(g.kod || "").toUpperCase().replace(/[^0-9A-F]/g, "");
  const adet = Math.max(1, Math.min(5, Number(g.adet) || 1));
  const anahtar = await (await env.KOVA.get(`kodlar/${kod}`))?.text();
  if (!anahtar) throw new Hata(404, "cihaz kodu bulunamadı");
  const c = await cihazKaydi(env, anahtar);
  c.ek += adet; await cihazYaz(env, c);
  return json({ kod: c.kod, limit: HAK_SINIRI + c.ek, kalan: kalan(c) });
}

/** Başlıktaki cihaz özetinden kalıcı cihaz kaydını bulur ya da oluşturur. */
async function cihazOku(request, env) {
  const ozet = (request.headers.get("x-sesim-cihaz") || "").toLowerCase();
  if (!CIHAZ_RE.test(ozet)) throw new Hata(400, "Uygulamayı güncelle: cihaz bilgisi eksik");
  const anahtar = await hmac(env.EGITICI_ANAHTARI || "yerel", "cihaz:" + ozet);
  return cihazKaydi(env, anahtar);
}

async function cihazKaydi(env, anahtar) {
  const c = await jsonOku(env, `cihazlar/${anahtar}.json`);
  if (c) return c;
  // Kullanıcının destek için söyleyebileceği kısa kod (anahtardan türetilir, tek başına bir şey açmaz).
  const kod = anahtar.slice(0, 8).toUpperCase();
  await env.KOVA.put(`kodlar/${kod}`, anahtar);
  return { anahtar, kod, kullanilan: 0, ek: 0, parmakizleri: [], olusturma: Date.now() };
}

async function cihazYaz(env, c) {
  await env.KOVA.put(`cihazlar/${c.anahtar}.json`, JSON.stringify(c), { httpMetadata: { contentType: "application/json" } });
}

function kalan(c) { return Math.max(0, HAK_SINIRI + (c.ek || 0) - (c.kullanilan || 0)); }

async function ipSiniri(request, env) {
  const ip = request.headers.get("cf-connecting-ip") || "yerel";
  const gun = new Date().toISOString().slice(0, 10);
  const anahtar = `ipler/${gun}/${(await hmac(env.EGITICI_ANAHTARI || "yerel", "ip:" + ip)).slice(0, 32)}`;
  const n = Number(await (await env.KOVA.get(anahtar))?.text() || 0);
  if (n >= GUNLUK_IP_SINIRI) throw new Hata(429, "Bugün bu bağlantıdan çok fazla ses oluşturuldu; yarın tekrar dene");
  await env.KOVA.put(anahtar, String(n + 1));
}

async function hmac(gizli, veri) {
  const enc = new TextEncoder();
  const k = await crypto.subtle.importKey("raw", enc.encode(gizli), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const imza = new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(veri)));
  return [...imza].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/* ------------------------------------------------------------------ yardımcılar */

async function egitimiBaslat(env, is) {
  if (!env.EGITIM_BASLAT_URL) { console.log("EGITIM_BASLAT_URL yok; iş sırada bekliyor:", is.id); return; }
  // Başlatma kaydı: Modal "kuyrukta" diyene kadar ok:false kalır; durumVer bunu görüp 2 dk sonra yeniden dener.
  const kayit = `isler/${is.id}/baslatma.json`;
  await env.KOVA.put(kayit, JSON.stringify({ ok: false, zaman: Date.now() }));
  let r;
  try {
    r = await fetch(env.EGITIM_BASLAT_URL, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${env.EGITICI_ANAHTARI}` },
      body: JSON.stringify({ id: is.id, cumle: is.cumle }),
      signal: AbortSignal.timeout(25_000),
    });
  } catch (e) {
    console.error("eğitim başlatma çağrısı ulaşmadı:", is.id, String(e)); // kayıt ok:false kalır, yeniden denenir
    return;
  }
  if (r.ok) { await env.KOVA.put(kayit, JSON.stringify({ ok: true, zaman: Date.now() })); return; }
  {
    const metin = (await r.text()).slice(0, 300);
    is.durum = "hata"; is.mesaj = "Eğitim başlatılamadı. Geliştiriciye haber verildi."; await isYaz(env, is);
    await bildir(env, "Sesim: eğitim başlatılamadı", `İş: ${is.id}\nHTTP ${r.status}\n${metin}\n`);
  }
}

async function bildir(env, konu, metin) {
  if (!env.BILDIRIM) return;
  try {
    const { EmailMessage } = await import("cloudflare:email");
    const from = env.BILDIRIM_GONDEREN, to = env.BILDIRIM_ALICI;
    await env.BILDIRIM.send(new EmailMessage(from, to, mime(from, to, konu, metin)));
  } catch (e) { console.error("e-posta gönderilemedi", e && e.message); }
}

function mime(from, to, subject, text) {
  const b64 = (s) => btoa(unescape(encodeURIComponent(s)));
  return [
    `From: Sesim <${from}>`, `To: ${to}`, `Subject: =?UTF-8?B?${b64(subject)}?=`,
    `Date: ${new Date().toUTCString()}`, `Message-ID: <${crypto.randomUUID()}@boralabs.app>`,
    "MIME-Version: 1.0", 'Content-Type: text/plain; charset="UTF-8"', "Content-Transfer-Encoding: base64", "",
    b64(text).replace(/(.{76})/g, "$1\r\n"),
  ].join("\r\n");
}

function yeniKimlik() {
  const b = crypto.getRandomValues(new Uint8Array(16));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function kimlik(s) {
  if (!s || !ID_RE.test(s)) throw new Hata(404, "iş bulunamadı");
  return s;
}

async function isOku(env, id) {
  const is = await jsonOku(env, `isler/${id}/is.json`);
  if (!is) throw new Hata(404, "iş bulunamadı");
  return is;
}

async function isYaz(env, is) {
  is.guncelleme = Date.now();
  await env.KOVA.put(`isler/${is.id}/is.json`, JSON.stringify(is), { httpMetadata: { contentType: "application/json" } });
}

async function jsonOku(env, anahtar) {
  const o = await env.KOVA.get(anahtar);
  return o ? o.json() : null;
}

function disaGoster(is) {
  return {
    id: is.id, durum: is.durum, ilerleme: is.ilerleme || 0, mesaj: is.mesaj || "",
    kalanDakika: is.kalanDakika ?? null, modelBoyutu: is.modelBoyutu ?? null,
    olusturma: is.olusturma, guncelleme: is.guncelleme,
  };
}

async function esit(a, b) {
  const enc = new TextEncoder();
  const [x, y] = await Promise.all([crypto.subtle.digest("SHA-256", enc.encode(a)), crypto.subtle.digest("SHA-256", enc.encode(b))]);
  return crypto.subtle.timingSafeEqual(x, y);
}

function json(veri, status = 200) {
  return new Response(JSON.stringify(veri), { status, headers: { ...CORS, "content-type": "application/json; charset=utf-8" } });
}
