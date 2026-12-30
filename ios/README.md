# Sesim – iOS

Android uygulamasının (`../Sesim`) SwiftUI ile yazılmış iPhone/iPad sürümü. Özellikler aynı:
Konuş, Kayıtlarım, Ses Bankası (450 cümle, zip, e-posta), Klon Ses (OmniVoice, Metal ile GPU'da),
ses modeli içe aktarma, tanıtım turu, koyu tema.

Ses modeli (`model/`) ve cümle listesi (`cumleler.txt`) Android projesinden doğrudan alınır (tek kaynak).

## Derleme

Gerekenler: Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

Ses modeli ve yerel kütüphaneler depoda yoktur; önce indirilip derlenir (deponun kökünden):

```bash
bash Sesim/scripts/modeli-indir.sh      # Türkçe ses modeli
bash Sesim/native/derle.sh              # omnivoice.cpp kaynağını indirir (Android NDK gerekir)
mkdir -p ios/indirilen
curl -fL https://github.com/k2-fsa/sherpa-onnx/archive/refs/tags/v1.13.8.tar.gz | tar xz -C ios/indirilen
bash ios/native/derle_ios.sh            # OmniVoice.xcframework
bash ios/native/sherpa_ios.sh           # sherpa-onnx.xcframework + onnxruntime.xcframework
cd ios && xcodegen && open Sesim.xcodeproj
```

Betikler Android SDK'daki CMake 3.22.1'i kullanır (`CMAKE=` ile değiştirilebilir).

## İmzalama

Gerçek cihaz için `project.yml` içindeki `DEVELOPMENT_TEAM` alanına kendi ekip kimliğini yaz.

Klon modeli için `com.apple.developer.kernel.increased-memory-limit` yetkisi kullanılır
(otomatik imzalamada Xcode App ID'ye ekler).

## Lisanslar

Varsayılan ses: Piper tr_TR "fahrettin" (CC0). sherpa-onnx (Apache-2.0), onnxruntime (MIT),
espeak-ng (GPL-3.0, sherpa-onnx içinde). OmniVoice modeli CC-BY-NC 4.0 (yalnızca ticari olmayan kullanım),
omnivoice.cpp ve ggml (MIT).
