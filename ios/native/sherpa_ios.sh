#!/usr/bin/env bash
# sherpa-onnx v1.13.8'i iOS için derler (resmi build-ios.sh'nin sadeleştirilmiş hali: cihaz arm64 + simülatör arm64).
# Sonuç: ios/Frameworks/sherpa-onnx.xcframework ve onnxruntime.xcframework
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../indirilen/sherpa-onnx-1.13.8"
out="$here/../Frameworks"
cmake="${CMAKE:-$HOME/Library/Android/sdk/cmake/3.22.1/bin/cmake}"
export PATH="$(dirname "$cmake"):$PATH"
ort=1.28.2
cd "$src"; mkdir -p build-ios; cd build-ios
if [ ! -d ios-onnxruntime/onnxruntime.xcframework ]; then
  mkdir -p ios-onnxruntime; cd ios-onnxruntime
  curl -fsSL -o ort.zip "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v$ort/onnxruntime-ios-static-xcframework-$ort.xcframework.zip"
  shasum -a 256 ort.zip; unzip -q ort.zip; rm ort.zip; cd ..
fi
ls ios-onnxruntime/onnxruntime.xcframework
build() { # $1=PLATFORM $2=dir $3=ort slice
  export SHERPA_ONNXRUNTIME_LIB_DIR=$PWD/ios-onnxruntime/onnxruntime.xcframework/$3
  export SHERPA_ONNXRUNTIME_INCLUDE_DIR=$PWD/ios-onnxruntime/onnxruntime.xcframework/$3/onnxruntime.framework/Headers
  cmake -G Ninja -S .. -B build/$2 -DCMAKE_TOOLCHAIN_FILE=./toolchains/ios.toolchain.cmake -DPLATFORM=$1 \
    -DBUILD_PIPER_PHONMIZE_EXE=OFF -DBUILD_PIPER_PHONMIZE_TESTS=OFF -DBUILD_ESPEAK_NG_EXE=OFF -DBUILD_ESPEAK_NG_TESTS=OFF \
    -DENABLE_BITCODE=0 -DENABLE_ARC=1 -DENABLE_VISIBILITY=0 -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=./install \
    -DBUILD_SHARED_LIBS=OFF -DSHERPA_ONNX_ENABLE_PYTHON=OFF -DSHERPA_ONNX_ENABLE_BINARY=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF \
    -DSHERPA_ONNX_ENABLE_CHECK=OFF -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF -DSHERPA_ONNX_ENABLE_JNI=OFF -DSHERPA_ONNX_ENABLE_C_API=ON \
    -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF -DDEPLOYMENT_TARGET=16.0
  cmake --build build/$2 -j 10
  libs=""; for f in libkaldi-native-fbank-core libkissfft-float libsherpa-onnx-c-api libsherpa-onnx-core libsherpa-onnx-fstfar \
     libssentencepiece_core libsherpa-onnx-fst libsherpa-onnx-kaldifst-core libkaldi-decoder-core libucd libpiper_phonemize libespeak-ng; do
     libs="$libs build/$2/lib/$f.a"; done
  libtool -static -o build/$2/libsherpa.a $libs
}
build OS64 os64 ios-arm64
cmake --build build/os64 --target install
build SIMULATORARM64 sim ios-arm64_x86_64-simulator
inc=$PWD/hdr; rm -rf "$inc"; mkdir -p "$inc/SherpaOnnxC"; cp install/include/sherpa-onnx/c-api/c-api.h "$inc/SherpaOnnxC/"
printf 'module SherpaOnnxC {\n  header "c-api.h"\n  export *\n}\n' > "$inc/SherpaOnnxC/module.modulemap"
mkdir -p "$out"; rm -rf "$out/sherpa-onnx.xcframework" "$out/onnxruntime.xcframework"
xcodebuild -create-xcframework -library build/os64/libsherpa.a -headers "$inc" -library build/sim/libsherpa.a -headers "$inc" \
  -output "$out/sherpa-onnx.xcframework"
cp -R ios-onnxruntime/onnxruntime.xcframework "$out/"
du -sh "$out"/*
