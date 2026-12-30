"""
Sesim ses eğitimi: Modal üzerinde GPU'lu Piper eğitimi.

Worker (sunucu/worker) bir ses bankası tamamlandığında `baslat` web uç noktasını çağırır; bu dosya:
  1. ses bankası zip'ini Worker'dan indirir,
  2. Türkçe dfki modelinden başlayarak Piper'ı ince ayarlar (Colab defteri Sesim_ses_egitimi.ipynb ile aynı ayarlar),
  3. ilerlemeyi Worker'a bildirir,
  4. modeli sherpa-onnx biçiminde paketleyip Worker'a geri yükler.

Aynı anda tek eğitim çalışır (max_containers=1); sonrakiler Modal kuyruğunda bekler.
Ara dosyalar bir Volume da tutulur ve eğitim biter bitmez (başarılı ya da değil) silinir.

Kurulum (bir kez):
    pip install modal && modal token new
    modal secret create sesim-egitim EGITICI_ANAHTARI=<Worker'daki ile aynı> WORKER_URL=https://sesim-egitim.<hesap>.workers.dev
    modal deploy sunucu/modal_egitim.py      # çıktıdaki "baslat" adresini Worker'ın EGITIM_BASLAT_URL değişkenine yaz

Deneme (kısa eğitim, birkaç sent):
    modal run sunucu/modal_egitim.py --is-id <iş kimliği> --epoch 3
"""
import modal

try:  # web uç noktasının imajında var; eğitim imajında ve yerelde gerekmez
    from fastapi import Request
except ImportError:
    Request = object

PIPER_COMMIT = "6aacdbc98eda4b1cb81d960bef7c7fae710b13fd"
TABAN_URL = ("https://huggingface.co/datasets/rhasspy/piper-checkpoints/resolve/main/"
             "tr/tr_TR/dfki/medium/epoch%3D5679-step%3D1489110.ckpt")
EPOCH = 1000                 # Colab defteriyle aynı (~1,5–3 saat T4)
ZAMAN_ASIMI = 4 * 3600       # tek denemenin üst sınırı (T4 ~0,6 $/saat)

imaj = (
    modal.Image.debian_slim(python_version="3.11")
    .apt_install("git", "build-essential", "wget")
    .pip_install("cmake", "ninja", "scikit-build<1", "requests", "onnx")
    .run_commands(
        "git clone -q https://github.com/OHF-Voice/piper1-gpl.git /piper",
        f"cd /piper && git checkout -q {PIPER_COMMIT}",
        "cd /piper && pip install -q -e '.[train]'",
        "cd /piper && bash build_monotonic_align.sh",
        "cd /piper && python setup.py -q build_ext --inplace",
        f"wget -q -O /taban.ckpt '{TABAN_URL}'",
    )
    .pip_install("soundfile", "numpy")   # ses temizliği (ayrı katman: üstteki büyük katman yeniden kurulmaz)
)

app = modal.App("sesim-egitim")
kalici = modal.Volume.from_name("sesim-egitim-kontrol", create_if_missing=True)
gizli = modal.Secret.from_name("sesim-egitim")

def ses_duzelt(yol: str) -> bool:
    """Sessiz kaydı ayıklar (False döner); değilse kenar sessizliğini kırpar ve tepe ~-1 dBFS olacak şekilde düzeyi eşitler.
    Telefonla yapılan kayıtlar çoğu zaman çok kısık gelir; kısık/sessiz kayıtla eğitilen model de kısık ya da bozuk konuşur."""
    import numpy as np
    import soundfile as sf
    a, sr = sf.read(yol, dtype="float32")
    if a.ndim > 1:
        a = a.mean(axis=1)
    if not len(a) or float(np.abs(a).max()) < 0.02:
        return False
    k = int(sr * 0.02)                          # 20 ms çerçeveler
    n = len(a) // k
    if n == 0:
        return False
    db = 20 * np.log10(np.sqrt((a[: n * k].reshape(n, k) ** 2).mean(1)) + 1e-9)
    konus = np.where(db > db.max() - 40)[0]     # en yüksek çerçeveden 40 dB aşağısı sessizlik
    pay = int(sr * 0.15)                        # konuşmanın önünde/arkasında 150 ms bırak
    a = a[max(konus[0] * k - pay, 0): min((konus[-1] + 1) * k + pay, len(a))]
    if len(a) < sr * 0.5:
        return False
    a = a * (0.89 / float(np.abs(a).max()))
    sf.write(yol, a, sr, subtype="PCM_16")
    return True


# Piper'ı varsayılan checkpoint geri çağrıları olmadan başlatır. Piper her zaman "val_mos"u izleyen bir ModelCheckpoint
# ekler; test örneği vermediğimiz için val_mos hiç yazılmaz ve Lightning ilk doğrulamada (epoch 50) çöker. Ayrıca
# varsayılanlar her epoch ~800 MB'lık last.ckpt ve 5 "en iyi" kopya yazar. Bizim ayar.yaml'daki last.ckpt yeterli.
BASLATICI_PY = r'''
import piper.train.__main__ as m
m._default_callbacks = lambda: []
m.main()
'''

ILERLEME_PY = r'''
import os, time, requests
from lightning.pytorch.callbacks import Callback

class Ilerleme(Callback):
    """Her birkaç epoch'ta Worker'a ilerleme ve tahmini kalan süre bildirir."""
    def __init__(self, her: int = 10):
        self.her, self.t0, self.e0 = her, None, None
        self.url = os.environ["SESIM_DURUM_URL"]
        self.anahtar = os.environ["EGITICI_ANAHTARI"]

    def on_train_epoch_end(self, trainer, pl_module):
        e = trainer.current_epoch + 1
        if self.t0 is None:
            self.t0, self.e0 = time.time(), e
            return
        if e % self.her and e != trainer.max_epochs:
            return
        hiz = (time.time() - self.t0) / max(e - self.e0, 1)
        kalan = (trainer.max_epochs - e) * hiz / 60
        print(f"⏳ Epoch {e}/{trainer.max_epochs} · {hiz:.1f} sn/epoch · kalan ~{kalan:.0f} dk", flush=True)
        try:
            r = requests.post(self.url, json={"durum": "egitiliyor", "ilerleme": round(0.05 + 0.9 * e / trainer.max_epochs, 3),
                                              "kalanDakika": kalan + 3, "mesaj": "Sesin eğitiliyor"},
                              headers={"authorization": f"Bearer {self.anahtar}"}, timeout=15)
            if r.status_code == 404:  # kullanıcı "Sunucudan sil" dedi: GPU'yu boşuna çalıştırma
                print("İş silinmiş, eğitim durduruluyor", flush=True)
                open("/tmp/is_silindi", "w").close()
                trainer.should_stop = True
        except Exception as ex:
            print("ilerleme bildirilemedi:", ex, flush=True)
'''


# Yeniden deneme yok: hata olursa kişinin kontrol noktaları hemen silinir; kullanıcı "Yeniden dene" ile baştan başlatır.
@app.function(image=imaj, gpu="T4", timeout=ZAMAN_ASIMI, retries=0, max_containers=1,
              volumes={"/kalici": kalici}, secrets=[gizli])
def egit(is_id: str, epoch: int = EPOCH):
    import csv, json, os, shutil, subprocess, sys, zipfile
    import requests

    worker = os.environ["WORKER_URL"].rstrip("/")
    basliklar = {"authorization": f"Bearer {os.environ['EGITICI_ANAHTARI']}"}

    class Silindi(Exception):
        pass

    class ZatenBasladi(Exception):
        pass

    def durum(d, **k):
        try:
            r = requests.post(f"{worker}/v1/egitici/{is_id}/durum", json={"durum": d, **k}, headers=basliklar, timeout=15)
        except Exception as ex:
            print("durum bildirilemedi:", ex, flush=True); return
        if r.status_code == 404:
            raise Silindi()
        if r.status_code == 409 and k.get("baslangic"):
            raise ZatenBasladi()

    kosu = f"/kalici/{is_id}"
    ckpt_dir, config = f"{kosu}/ckpt", f"{kosu}/config.json"
    son = f"{ckpt_dir}/last.ckpt"
    shutil.rmtree(kosu, ignore_errors=True)  # her deneme temiz başlar
    os.makedirs(ckpt_dir, exist_ok=True)
    if os.path.exists("/tmp/is_silindi"):
        os.remove("/tmp/is_silindi")
    try:
        # İlk bildirim: iş artık "sirada" değilse bu yinelenen bir başlatmadır; GPU'yu boşa harcamadan çık.
        durum("egitiliyor", ilerleme=0.02, mesaj="Kayıtların hazırlanıyor", baslangic=True)

        # 1. Veriyi indir ve aç
        veri = "/tmp/veri"
        shutil.rmtree(veri, ignore_errors=True); os.makedirs(veri)
        with requests.get(f"{worker}/v1/egitici/{is_id}/veri", headers=basliklar, stream=True, timeout=120) as r:
            r.raise_for_status()
            with open("/tmp/veri.zip", "wb") as f:
                for parca in r.iter_content(1 << 20):
                    f.write(parca)
        with zipfile.ZipFile("/tmp/veri.zip") as z:
            for n in z.namelist():
                hedef = os.path.realpath(os.path.join(veri, n))
                if not hedef.startswith(veri + "/"):
                    raise ValueError("geçersiz zip")
                if n == "metadata.csv" or (n.startswith("wavs/") and n.endswith(".wav")):
                    z.extract(n, veri)
        satirlar, atilan = [], []
        with open(f"{veri}/metadata.csv", encoding="utf-8") as f:
            for row in csv.reader(f, delimiter="|"):
                if len(row) >= 2 and os.path.exists(f"{veri}/wavs/{row[0]}.wav") and row[1].strip():
                    if not ses_duzelt(f"{veri}/wavs/{row[0]}.wav"):
                        atilan.append(row[0]); continue
                    satirlar.append((row[0], row[1].strip()))
        if len(satirlar) < 20:
            raise ValueError(f"yetersiz kayıt: {len(satirlar)}")
        with open(f"{veri}/egitim.csv", "w", encoding="utf-8") as f:
            for ad, metin in satirlar:
                f.write(f"{ad}|{metin}\n")
        print(f"✅ {len(satirlar)} kayıt" + (f" · sessiz olduğu için atılan: {', '.join(atilan)}" if atilan else ""), flush=True)

        # 2. Eğit
        with open("/tmp/ilerleme.py", "w") as f:
            f.write(ILERLEME_PY)
        with open("/tmp/piper_egit.py", "w") as f:
            f.write(BASLATICI_PY)
        with open("/tmp/ayar.yaml", "w") as f:
            f.write(f"""
trainer:
  enable_progress_bar: false
  callbacks:
    - class_path: lightning.pytorch.callbacks.ModelCheckpoint
      init_args:
        dirpath: "{ckpt_dir}"
        filename: last
        save_top_k: 1
        every_n_epochs: {min(25, epoch)}
        save_on_train_epoch_end: true
        enable_version_counter: false
    - class_path: ilerleme.Ilerleme
      init_args:
        her: {10 if epoch >= 50 else 1}
""")
        komut = [sys.executable, "/tmp/piper_egit.py", "fit", "--config", "/tmp/ayar.yaml",
                 "--data.voice_name", "sesim",
                 "--data.csv_path", f"{veri}/egitim.csv",
                 "--data.audio_dir", f"{veri}/wavs",
                 "--model.sample_rate", "22050",
                 "--data.espeak_voice", "tr",
                 "--data.cache_dir", "/tmp/onbellek",
                 "--data.config_path", config,
                 "--data.batch_size", "16",
                 "--data.validation_split", "0.05",
                 "--data.num_test_examples", "0",
                 "--trainer.max_epochs", str(epoch),
                 "--trainer.check_val_every_n_epoch", "50",
                 "--trainer.accelerator", "gpu", "--trainer.devices", "1",
                 "--trainer.default_root_dir", kosu]
        komut += ["--model.warmstart_ckpt", "/taban.ckpt"]
        ortam = dict(os.environ, PYTHONPATH="/tmp:" + os.environ.get("PYTHONPATH", ""),
                     SESIM_DURUM_URL=f"{worker}/v1/egitici/{is_id}/durum")
        durum("egitiliyor", ilerleme=0.05, mesaj="Sesin eğitiliyor")
        p = subprocess.run(komut, cwd="/piper", env=ortam, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(p.stdout[-20000:], flush=True)
        if os.path.exists("/tmp/is_silindi"):
            raise Silindi()
        if p.returncode != 0 or not os.path.exists(son):
            raise RuntimeError("eğitim hata verdi:\n" + p.stdout[-1500:])
        kalici.commit()

        # 3. ONNX'e çevir, sherpa-onnx için paketle
        durum("egitiliyor", ilerleme=0.97, kalanDakika=2, mesaj="Model paketleniyor")
        onnx_yol = "/tmp/model.onnx"
        subprocess.run([sys.executable, "-m", "piper.train.export_onnx", "--checkpoint", son, "--output-file", onnx_yol],
                       cwd="/piper", check=True)
        import onnx
        ayar = json.load(open(config, encoding="utf-8"))
        model = onnx.load(onnx_yol)
        meta = {"model_type": "vits", "comment": "piper", "language": "Turkish", "voice": ayar["espeak"]["voice"],
                "has_espeak": 1, "n_speakers": ayar["num_speakers"], "sample_rate": ayar["audio"]["sample_rate"]}
        del model.metadata_props[:]
        for k, v in meta.items():
            pr = model.metadata_props.add(); pr.key, pr.value = k, str(v)
        # sherpa-onnx her sembolün tek karakter olmasını ister; çok karakterli olanlar uygulamayı çökertir.
        tokens = "".join(f"{s} {ids[0]}\n" for s, ids in ayar["phoneme_id_map"].items() if len(s) == 1)
        paket = "/tmp/sesim_modeli.zip"
        with zipfile.ZipFile(paket, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("model/model.onnx", model.SerializeToString())
            z.writestr("model/tokens.txt", tokens)

        # 4. Worker'a yükle (Worker durumu "hazir" yapar ve kayıtları siler)
        with open(paket, "rb") as f:
            r = requests.put(f"{worker}/v1/egitici/{is_id}/model", data=f, timeout=600,
                             headers={**basliklar, "content-type": "application/zip"})
        r.raise_for_status()
        print(f"✅ Model yüklendi ({os.path.getsize(paket) / 1e6:.0f} MB)", flush=True)
    except Silindi:
        print("İş kullanıcı tarafından silindi; eğitim bırakıldı.", flush=True)
    except ZatenBasladi:
        print("İş zaten başlatılmış (yinelenen çağrı); çıkılıyor.", flush=True)
    except Exception as ex:
        print("❌", repr(ex), flush=True)
        try:
            durum("hata", mesaj="Eğitim tamamlanamadı. Geliştiriciye haber verildi. \"Yeniden dene\" ile tekrar başlatabilirsin.")
        except Silindi:
            pass
        raise
    finally:
        # Kişinin sesinden üretilen ara dosyalar hiçbir durumda kalıcı alanda bırakılmaz.
        shutil.rmtree(kosu, ignore_errors=True)
        kalici.commit()
        shutil.rmtree("/tmp/veri", ignore_errors=True)


@app.function(image=modal.Image.debian_slim().pip_install("fastapi[standard]"), secrets=[gizli])
@modal.fastapi_endpoint(method="POST")
async def baslat(istek: Request):
    """Worker bir yükleme tamamlanınca çağırır: eğitimi kuyruğa alır ve hemen döner."""
    import hmac, os
    from fastapi import HTTPException
    gelen = istek.headers.get("authorization", "").removeprefix("Bearer ").strip()
    if not hmac.compare_digest(gelen, os.environ["EGITICI_ANAHTARI"]):
        raise HTTPException(status_code=401, detail="yetkisiz")
    govde = await istek.json()
    is_id = str(govde.get("id", ""))
    if len(is_id) != 22:
        raise HTTPException(status_code=400, detail="geçersiz iş")
    cagri = await egit.spawn.aio(is_id)
    return {"kuyrukta": True, "cagri": cagri.object_id}


@app.function(volumes={"/kalici": kalici}, schedule=modal.Period(days=1))
def supur():
    """Güvenlik ağı: bir sebeple kalmış, 2 günden eski eğitim klasörlerini siler."""
    import os, shutil, time
    for ad in os.listdir("/kalici"):
        yol = f"/kalici/{ad}"
        if time.time() - os.path.getmtime(yol) > 2 * 86400:
            shutil.rmtree(yol, ignore_errors=True); print("silindi:", ad)
    kalici.commit()


@app.local_entrypoint()
def main(is_id: str, epoch: int):
    """Elle deneme. DİKKAT: bitince modeli Worker'a yükler, işi "hazir" yapar ve o işin ses kayıtlarını siler.
    Yalnızca deneme için açtığın bir işte kullan."""
    if input(f"{is_id} işinde {epoch} epoch eğitilip sonuç yüklenecek. Devam için EVET yaz: ").strip() != "EVET":
        return
    egit.remote(is_id, epoch)
