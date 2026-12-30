"""Ham ekran görüntülerinden başlıklı mağaza görselleri üretir (App Store + Google Play)."""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

KOK = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
YESIL, KOYU = (46, 107, 94), (24, 60, 52)
FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
FONT2 = "/System/Library/Fonts/Supplemental/Arial.ttf"

BASLIK = {
    "konus": ("Yaz, dokun, konuş", "Konuşmak zorlaştığında Sesim senin yerine söyler"),
    "ses-bankasi": ("Sesini bugünden sakla", "Ses bankası ile sana özel ses modeli"),
    "klon": ("Kendi sesinle konuş", "Birkaç saniyelik kayıtla klon ses, telefonda"),
    "ayarlar": ("Ücretsiz ve reklamsız", "Konuşma hızını ayarla, kendi sesini yükle"),
    "kayitlarim": ("Sevdiklerine kendi sesinle", "“Seni seviyorum”u kaydet, istediğin an çal"),
}

def sar(d, metin, font, gen):
    satirlar, s = [], ""
    for k in metin.split():
        t = (s + " " + k).strip()
        if d.textlength(t, font=font) <= gen: s = t
        else: satirlar.append(s); s = k
    return satirlar + [s]

def uret(ham, cikti, anahtar, W, H):
    b1, b2 = BASLIK[anahtar]
    tuval = Image.new("RGB", (W, H), YESIL)
    d = ImageDraw.Draw(tuval)
    f1 = ImageFont.truetype(FONT, int(W * 0.085)); f2 = ImageFont.truetype(FONT2, int(W * 0.045))
    y = int(H * 0.045)
    for s in sar(d, b1, f1, W * 0.88):
        d.text((W / 2, y), s, font=f1, fill="white", anchor="ma"); y += int(f1.size * 1.15)
    y += int(H * 0.01)
    for s in sar(d, b2, f2, W * 0.86):
        d.text((W / 2, y), s, font=f2, fill=(220, 240, 234), anchor="ma"); y += int(f2.size * 1.25)
    ust = y + int(H * 0.03)
    ekran = Image.open(ham).convert("RGB")
    olcek = min((W * 0.86) / ekran.width, (H - ust) / ekran.height)
    ew, eh = int(ekran.width * olcek), int(ekran.height * olcek)
    ekran = ekran.resize((ew, eh), Image.LANCZOS)
    r = int(ew * 0.06)
    maske = Image.new("L", (ew, eh), 0); ImageDraw.Draw(maske).rounded_rectangle((0, 0, ew, eh + r), r, fill=255)
    x = (W - ew) // 2
    golge = Image.new("L", (W, H), 0); ImageDraw.Draw(golge).rounded_rectangle((x, ust + 12, x + ew, H + r), r, fill=120)
    tuval.paste(Image.new("RGB", (W, H), KOYU), (0, 0), golge.filter(ImageFilter.GaussianBlur(18)))
    tuval.paste(ekran, (x, ust), maske)
    os.makedirs(os.path.dirname(cikti), exist_ok=True)
    tuval.save(cikti, optimize=True)

ios = f"{KOK}/ios/magaza"
for i, k in enumerate(["konus", "ses-bankasi", "klon", "ayarlar"], 1):
    uret(f"{ios}/ham/iphone-{i}-{k}.png", f"{ios}/iphone-6.9/{i}-{k}.png", k, 1320, 2868)
for i, k in [(1, "konus"), (3, "klon")]:
    uret(f"{ios}/ham/ipad-{i}-{k}.png", f"{ios}/ipad-13/{i}-{k}.png", k, 2064, 2752)
play = f"{KOK}/Sesim/play/gorseller"
for i, k in [(1, "konus"), (2, "kayitlarim"), (3, "ses-bankasi"), (4, "ayarlar")]:
    uret(f"{play}/ekran-{i}-{k}.png", f"{play}/magaza/{i}-{k}.png", k, 1080, 2160)
print("tamam")
