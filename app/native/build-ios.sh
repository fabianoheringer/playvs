#!/usr/bin/env bash
# Compila o motor e a ponte para o iPad (arm64, iOS 16) e junta tudo em
# app/playvs/ios/Frameworks/libplayvs_bridge.a, que o projeto Xcode liga com -force_load.
# Só roda num Mac (CI macos-15). Uso: app/native/build-ios.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build-ios"
cmake -S "$root" -B "$build" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DPLAYVS_BUILD_TESTS=OFF -DPLAYVS_WITH_JUCE=OFF -DPLAYVS_WITH_WHISPER=OFF -DPLAYVS_BUILD_BRIDGE=ON \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
cmake --build "$build" --config Release --target playvs_bridge -- -quiet
out="$root/app/playvs/ios/Frameworks"
mkdir -p "$out"
# bridge_core e drmp3 são bibliotecas de objetos: o gerador Xcode as compila de novo como .a, mas
# os mesmos objetos já estão dentro de libplayvs_bridge.a (juntar os dois duplica os símbolos).
libs=$(find "$build" -name '*.a' -path '*Release-iphoneos*' ! -name 'libplayvs_bridge_core.a' ! -name 'libplayvs_drmp3.a')
echo "$libs"
libtool -static -o "$out/libplayvs_bridge.a" $libs
lipo -info "$out/libplayvs_bridge.a"
nm -gU "$out/libplayvs_bridge.a" 2>/dev/null | grep -c ' T _pvb_' || true
