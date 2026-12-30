#!/usr/bin/env bash
# sherpa-onnx kütüphanesini ve varsayılan Türkçe sesi indirir (projeyi sıfırdan kuranlar için).
# Kullanım: bash scripts/modeli-indir.sh [dfki|fahrettin|fettah]
set -euo pipefail
cd "$(dirname "$0")/.."
SES="${1:-fahrettin}"
AAR=app/libs/sherpa-onnx-1.13.8.aar
AAR_SHA=633c24321e06b1fe79feafa03ea16cbc0f8a286641e2da3559bac91bdb13bd96
mkdir -p app/libs
if [ ! -f "$AAR" ]; then
  curl -fL -o "$AAR" https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/sherpa-onnx-1.13.8.aar
fi
echo "$AAR_SHA  $AAR" | shasum -a 256 -c -

TMP=$(mktemp -d)
curl -fL -o "$TMP/m.tar.bz2" "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-tr_TR-${SES}-medium.tar.bz2"
tar xjf "$TMP/m.tar.bz2" -C "$TMP"
SRC="$TMP/vits-piper-tr_TR-${SES}-medium"
DST=app/src/main/assets/model
rm -rf "$DST"; mkdir -p "$DST"
cp "$SRC/tr_TR-${SES}-medium.onnx" "$DST/model.onnx"
cp "$SRC/tokens.txt" "$DST/"
cp "$SRC/MODEL_CARD" "$DST/" 2>/dev/null || true
cp -R "$SRC/espeak-ng-data" "$DST/"
rm -rf "$TMP"
echo "Hazır: $DST (tr_TR-${SES}-medium)"
