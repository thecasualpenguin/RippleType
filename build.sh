#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
cache="${RIPPLETYPE_CACHE:-$HOME/Library/Caches/RippleType}"
# Keep the same identity on later local builds when explicitly configured.
if [[ -z "${SIGN_IDENTITY:-}" && -f "$cache/signing-identity" ]]; then
    SIGN_IDENTITY="$(cat "$cache/signing-identity")"
fi
src="$cache/whisper-v1.8.2"
out="$cache/lib-v1.8.2"
if [[ ! -d "$src/.git" ]]; then
    mkdir -p "$cache"
    git clone --depth 1 --branch v1.8.2 https://github.com/ggml-org/whisper.cpp.git "$src"
fi
[[ "$(git -C "$src" rev-parse HEAD)" == 4979e04f5dcaccb36057e059bbaed8a2f5288315 ]] || exit 1
cmake -S "$src" -B "$out" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF -DGGML_BLAS=ON
cmake --build "$out" --config Release -j 6
if [[ ${1:-} == --engine ]]; then exit 0; fi
app=".build/RippleType.app/Contents"
mkdir -p "$app"/{MacOS,Resources} .build
cp Info.plist "$app/"
cp "$src/LICENSE" "$app/Resources/whisper.cpp-LICENSE.txt"
cp RippleType.icns "$app/Resources/"
libs=()
while IFS= read -r -d '' lib; do libs+=("$lib"); done < <(find "$out/src" "$out/ggml" -name 'lib*.a' -print0)
clang++ -O3 -std=c++17 -I "$src/ggml/include" -I "$src/include" Engine.cpp "${libs[@]}" \
    -framework Metal -framework MetalKit -framework Accelerate -framework Foundation \
    -o "$app/MacOS/RippleEngine"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app/MacOS/RippleEngine"
if [[ ${1:-} == --helper ]]; then exit 0; fi
swiftc -O -swift-version 5 Tools/RippleRelaunch.swift -o "$app/MacOS/RippleRelaunch"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app/MacOS/RippleRelaunch"
swiftc -O -swift-version 5 -parse-as-library Sources/*.swift -framework Carbon \
    -o "$app/MacOS/RippleType"
plutil -lint "$app/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none .build/RippleType.app
codesign --verify --strict .build/RippleType.app
echo "Built $PWD/.build/RippleType.app"
