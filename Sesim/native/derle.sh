#!/usr/bin/env bash
# omnivoice.cpp'yi (ses klonlama) Android için derler ve app/src/main/jniLibs altına koyar.
# Gerekenler: Android SDK, NDK 27.1.12297006, CMake 3.22.1 (Android Studio SDK Manager'dan).
# Kullanım: bash native/derle.sh
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
app="$root/../app/src/main/jniLibs"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ndk="$sdk/ndk/27.1.12297006"
cmake="$sdk/cmake/3.22.1/bin/cmake"
ninja="$sdk/cmake/3.22.1/bin/ninja"

OMNI=040c8b344d8c670ce1475194751d119b5ef82c78
OMNI_SHA=8384a94c1530a4b2befc07c253ea9af084cbbfd06b6ecb9aa728894c82fcd038
GGML=d5152bf4348453068aa8de0d479caef40a613b9d
GGML_SHA=227b00e62a113dff4e1c22ed00208f7e0df41b7b404a82dfc5ef8876a3fef408

src="$root/kaynak/omnivoice.cpp"
if [[ ! -f "$src/src/omnivoice.h" ]]; then
  mkdir -p "$root/kaynak"; cd "$root/kaynak"
  curl -fsSL -o omni.tar.gz "https://codeload.github.com/ServeurpersoCom/omnivoice.cpp/tar.gz/$OMNI"
  curl -fsSL -o ggml.tar.gz "https://codeload.github.com/ServeurpersoCom/ggml/tar.gz/$GGML"
  echo "$OMNI_SHA  omni.tar.gz" | shasum -a 256 -c -
  echo "$GGML_SHA  ggml.tar.gz" | shasum -a 256 -c -
  rm -rf omnivoice.cpp; tar xzf omni.tar.gz; mv "omnivoice.cpp-$OMNI" omnivoice.cpp
  rm -rf omnivoice.cpp/ggml; tar xzf ggml.tar.gz; mv "ggml-$GGML" omnivoice.cpp/ggml
fi
# Arşivde .git yok: sürüm başlığını sabit commit ile üret
printf 'file(WRITE "${OUTPUT}" "#pragma once\\n#define OMNIVOICE_VERSION \\"%s\\"\\n")\n' "$OMNI" > "$src/tools/version.cmake"

# 32 bit telefonlarda klonlama yok (model 1–2 GB bellek ister).
# arm64 için iki sürüm: "dp" (armv8.2 + dotprod + fp16; 2018 sonrası hemen her telefon, çok daha hızlı)
# ve "v80" (eski çekirdekler için yedek). Uygulama /proc/cpuinfo'ya bakıp uygun olanı yükler.
build() {  # $1=abi  $2=ad soneki  $3=march (boş olabilir)
  local abi=$1 tag=$2 march=$3
  local common=(-G Ninja -DCMAKE_MAKE_PROGRAM="$ninja" -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake"
    -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-23 -DANDROID_STL=c++_static
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF)
  local arch=(); [[ -n "$march" ]] && arch=(-DGGML_CPU_ARM_ARCH="$march")
  # 1) omnivoice.cpp + ggml (yalnızca CPU)
  "$cmake" -S "$src" -B "$root/build/omni-$abi$tag" "${common[@]}" ${arch[@]+"${arch[@]}"} -DOMNIVOICE_SHARED=OFF \
    -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_LLAMAFILE=OFF -DGGML_CPU_KLEIDIAI=OFF \
    -DGGML_METAL=OFF -DGGML_BLAS=OFF -DGGML_VULKAN=OFF -DGGML_CUDA=OFF
  "$cmake" --build "$root/build/omni-$abi$tag" --target omnivoice-core -j 8
  # 2) JNI köprüsü
  "$cmake" -S "$root" -B "$root/build/jni-$abi$tag" "${common[@]}" -DOMNI_SOURCE="$src" -DOMNI_BUILD="$root/build/omni-$abi$tag" -DLIB_NAME="sesim_omni$tag"
  "$cmake" --build "$root/build/jni-$abi$tag" -j 8
  mkdir -p "$app/$abi"
  cp "$root/build/jni-$abi$tag/libsesim_omni$tag.so" "$app/$abi/"
  "$ndk"/toolchains/llvm/prebuilt/*/bin/llvm-strip --strip-unneeded "$app/$abi/libsesim_omni$tag.so"
}
rm -f "$app"/*/libsesim_omni*.so
build arm64-v8a _dp "armv8.2-a+dotprod+fp16"
build arm64-v8a "" ""
build x86_64 "" ""   # yalnızca emülatör
ls -la "$app"/*/
