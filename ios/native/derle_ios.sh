#!/usr/bin/env bash
# omnivoice.cpp (ses klonlama) iOS için derler: cihaz (arm64, Metal) + simülatör (arm64).
# Sonuç: ios/Frameworks/OmniVoice.xcframework (tek statik kütüphane + başlık).
# Kaynak: Sesim/native/kaynak (Android derle.sh'nin indirdiği, sha256 doğrulanmış sürüm).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../Sesim/native/kaynak/omnivoice.cpp"
out="$here/../Frameworks"
cmake="${CMAKE:-$HOME/Library/Android/sdk/cmake/3.22.1/bin/cmake}"
ninja="$(dirname "$cmake")/ninja"
printf 'file(WRITE "${OUTPUT}" "#pragma once\\n#define OMNIVOICE_VERSION \\"040c8b3\\"\\n")\n' > "$src/tools/version.cmake"

build() {  # $1=sdk (iphoneos|iphonesimulator)
  local sdk=$1 b="$here/build/$1"
  "$cmake" -S "$src" -B "$b" -G Ninja -DCMAKE_MAKE_PROGRAM="$ninja" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DOMNIVOICE_SHARED=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_LLAMAFILE=OFF -DGGML_CPU_KLEIDIAI=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=OFF -DGGML_VULKAN=OFF -DGGML_CUDA=OFF \
    -DGGML_CPU_ARM_ARCH="armv8.2-a+dotprod+fp16"
  "$cmake" --build "$b" --target omnivoice-core -j 10
  find "$b" -name "*.a" > "$b/arsivler.txt"
  libtool -static -o "$b/libomnivoice.a" $(cat "$b/arsivler.txt") 2>/dev/null
}
build iphoneos
build iphonesimulator
rm -rf "$out/OmniVoice.xcframework"; mkdir -p "$out" "$here/build/include"
mkdir -p "$here/build/include/OmniVoiceC"; cp "$src/src/omnivoice.h" "$here/build/include/OmniVoiceC/"
cat > "$here/build/include/OmniVoiceC/module.modulemap" <<MM
module OmniVoiceC { header "omnivoice.h" export * }
MM
xcodebuild -create-xcframework \
  -library "$here/build/iphoneos/libomnivoice.a" -headers "$here/build/include" \
  -library "$here/build/iphonesimulator/libomnivoice.a" -headers "$here/build/include" \
  -output "$out/OmniVoice.xcframework"
ls -la "$out/OmniVoice.xcframework"/*
