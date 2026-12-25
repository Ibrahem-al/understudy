#!/bin/bash
# Builds transcribe.cpp, the library that runs Parakeet and Nemotron, from its pinned source release into VoiceEngine/Vendor.
# mac/setup.sh calls it once, and again when this file or the patch changes. It needs Xcode with its Metal toolchain.
#
# Why not upstream's prebuilt framework: it carries the GPU shaders as source and compiles them inside the app, and
# leaves big freed buffers in the allocator; both take memory. Same code, flags and weights otherwise.
#   1. Shaders are compiled here, with the switches upstream uses at run time. (Upstream's own offline build leaves out
#      the bfloat kernels and the tensor versions of the convolution kernels, and then aborts on newer chips.)
#   2. Vendor/transcribe-scratch-memory.patch gives the loader's temporary buffers, and the stream's growing audio
#      buffer, back to macOS at once.
set -euo pipefail
CDPATH= cd "$(dirname "$0")/../VoiceEngine"
VERSION=0.6.0
SHA256=ae169b69f2406878d61401c2779f7ba33e7de9328b6703362add4aabfcb28253
MACOS=26.0
OUT="$PWD/Vendor"
WORK="$PWD/.build/engine"

rm -rf "$WORK"
mkdir -p "$WORK/src" "$WORK/headers/transcribe" "$WORK/air" "$WORK/air-tensor"
curl -fsSL -o "$WORK/src.tgz" "https://codeload.github.com/handy-computer/transcribe.cpp/tar.gz/refs/tags/v$VERSION"
echo "$SHA256  $WORK/src.tgz" | shasum -a 256 -c -
tar xzf "$WORK/src.tgz" -C "$WORK/src" --strip-components 1
patch -d "$WORK/src" -p1 < "$OUT/transcribe-scratch-memory.patch"

python3 -m venv "$WORK/tools"
cat > "$WORK/tools.txt" <<'TOOLS'
cmake==4.5.1 --hash=sha256:0186dbbe478778bf84be5285ae3ed7efdf16cd7956aa10b150b52d3d3846c853
ninja==1.13.2 --hash=sha256:fd82e26c0706ad4ab88e5fdd26f3fab0a987a90f810160f6c322e752c6af298b
TOOLS
"$WORK/tools/bin/pip" install -q --disable-pip-version-check --only-binary :all: --require-hashes -r "$WORK/tools.txt"
export PATH="$WORK/tools/bin:$PATH"

# The library: upstream's release flags (scripts/ci/build_xcframework.sh), without the embedded shader source.
cmake -B "$WORK/lib" -S "$WORK/src" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS \
    -DTRANSCRIBE_BUILD_SHARED=OFF -DTRANSCRIBE_BUILD_TESTS=OFF -DTRANSCRIBE_BUILD_EXAMPLES=OFF \
    -DTRANSCRIBE_BUILD_TOOLS=OFF -DTRANSCRIBE_INSTALL=OFF -DTRANSCRIBE_USE_OPENMP=OFF -DGGML_OPENMP=OFF \
    -DGGML_NATIVE=OFF -DTRANSCRIBE_METAL=ON -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=OFF
cmake --build "$WORK/lib" --target transcribe --parallel "${JOBS:-4}"

# One archive with one object: archives merged with libtool lose files that share a name.
ARCHIVES=()
while IFS= read -r archive; do ARCHIVES+=(-Xlinker -force_load -Xlinker "$archive"); done < <(find "$WORK/lib" -name '*.a' | sort)
clang++ -r -arch arm64 -mmacosx-version-min=$MACOS -nostdlib "${ARCHIVES[@]}" -o "$WORK/transcribe.o"
strip -S -x "$WORK/transcribe.o"
ar rcs "$WORK/libtranscribe.a" "$WORK/transcribe.o"
cp "$WORK/src/include/transcribe.h" "$WORK/headers/"
cp "$WORK/src/include/transcribe/"*.h "$WORK/headers/transcribe/"
cat > "$WORK/headers/module.modulemap" <<'MAP'
module CTranscribe {
    header "transcribe.h"
    header "transcribe/extensions.h"
    header "transcribe/parakeet.h"
    link "c++"
    link "z"
    link framework "Accelerate"
    link framework "Foundation"
    link framework "Metal"
    link framework "MetalKit"
    export *
}
MAP

# The shaders.
export GGML="$WORK/src/ggml/src" WORK
FLAGS=(-O3 -w -mtargetos=macos$MACOS -DGGML_METAL_HAS_BF16 -I "$GGML" -I "$GGML/ggml-metal" -I "$GGML/ggml-metal/kernels")
for kernel in "$GGML"/ggml-metal/kernels/*.metal; do basename "$kernel" .metal; done | grep -vx 'fa_common\|fa_vec_common' |
    xargs -P "${JOBS:-4}" -I{} sh -c 'k=$1; shift; exec xcrun -sdk macosx metal "$@" -c "$GGML/ggml-metal/kernels/$k.metal" -o "$WORK/air/$k.air"' _ {} "${FLAGS[@]}"
for kernel in mul_mm_tensor fa_tensor conv; do
    xcrun -sdk macosx metal "${FLAGS[@]}" -DGGML_METAL_HAS_TENSOR -c "$GGML/ggml-metal/kernels/$kernel.metal" -o "$WORK/air-tensor/$kernel.air"
done

# Everything built: replace the old result.
rm -rf "$OUT/CTranscribe.xcframework" "$OUT/Shaders"
mkdir -p "$OUT/Shaders"
xcodebuild -create-xcframework -library "$WORK/libtranscribe.a" -headers "$WORK/headers" -output "$OUT/CTranscribe.xcframework"
# The library looks these two up by name in the app's Resources.
xcrun -sdk macosx metallib "$WORK"/air/*.air -o "$OUT/Shaders/default.metallib"
xcrun -sdk macosx metallib "$WORK"/air-tensor/*.air -o "$OUT/Shaders/ggml-tensor.metallib"
cat ../scripts/build-engine.sh "$OUT/transcribe-scratch-memory.patch" | shasum -a 256 | cut -d' ' -f1 > "$OUT/Shaders/made-from"
rm -rf "$WORK"
echo "Built $OUT"
