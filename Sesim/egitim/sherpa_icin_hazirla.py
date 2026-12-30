#!/usr/bin/env python3
"""
Eğitilmiş bir Piper modelini (.onnx + .onnx.json) Sesim uygulamasının içe
aktarabileceği zip'e dönüştürür.

sherpa-onnx, Piper modelinin içinde birkaç meta veri ve ayrı bir tokens.txt
bekler. Bu betik ikisini de ekler.

Kullanım:
    pip install onnx
    python sherpa_icin_hazirla.py arkadasim.onnx arkadasim.onnx.json  ->  arkadasim_sesim.zip

Çıkan zip'i telefona atın ve Sesim → Ayarlar → "Kendi ses modelini içe aktar" ile yükleyin.
"""
import json
import sys
import zipfile
from pathlib import Path

import onnx


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    model_path, config_path = Path(sys.argv[1]), Path(sys.argv[2])
    config = json.loads(config_path.read_text(encoding="utf-8"))

    model = onnx.load(str(model_path))
    meta = {
        "model_type": "vits",
        "comment": "piper",
        # Yeni Piper eğitim kodu (piper1-gpl) config'e "language" yazmıyor.
        "language": config.get("language", {}).get("name_english", "Turkish"),
        "voice": config["espeak"]["voice"],
        "has_espeak": 1,
        "n_speakers": config["num_speakers"],
        "sample_rate": config["audio"]["sample_rate"],
    }
    del model.metadata_props[:]
    for key, value in meta.items():
        prop = model.metadata_props.add()
        prop.key, prop.value = key, str(value)

    out = model_path.with_name(model_path.stem + "_sesim.zip")
    # sherpa-onnx her sembolün tek karakter olmasını ister; çok karakterli (aɪ, oʊ…) olanlar uygulamayı çökertir.
    tokens = "".join(f"{sym} {ids[0]}\n" for sym, ids in config["phoneme_id_map"].items() if len(sym) == 1)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("model/model.onnx", model.SerializeToString())
        z.writestr("model/tokens.txt", tokens)
    print(f"Hazır: {out}  (meta: {meta})")


if __name__ == "__main__":
    main()
