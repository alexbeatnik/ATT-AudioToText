#!/usr/bin/env bash
# Builds the small, decode-only ffmpeg that ships inside the app, so mkv, avi,
# webm, wma and friends open with nothing installed. Prints the directory that
# holds the `ffmpeg` binary and its license notices.
#
# The source tarball is pinned by SHA-256 and the result is cached per script
# revision and architecture set, so only the first build compiles anything.
#
#   ARCHS         architectures (default: "arm64 x86_64" → universal)
#   FFMPEG_CACHE  cache directory (default: .build/ffmpeg)
#
# License: only LGPL parts of ffmpeg are enabled (no --enable-gpl, no
# --enable-nonfree), and the binary is a separate program the app runs, so
# shipping it alongside the app is allowed. The notices travel with it.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
ARCHS=${ARCHS:-arm64 x86_64}
FFMPEG_CACHE=${FFMPEG_CACHE:-$ROOT/.build/ffmpeg}
MIN_MACOS=14.0

VERSION=9.1
# ffmpeg.org's release tarball; checked to match the n9.1 tag on GitHub.
SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
URL="https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"

# Audio only. Video streams are skipped with -vn, so no video decoders are
# needed; their codec names still show up in the stream list.
DEMUXERS=(
    matroska avi asf flv mpegps mpegts ogg mov wav w64 aiff caf au voc
    aac loas ac3 eac3 dts dtshd truehd mlp mp3 flac ape wv tta tak mpc mpc8
    shorten dsf xwma amr amrnb amrwb rm mxf nut spdif
)
DECODERS=(
    aac aac_latm ac3 eac3 dca truehd mlp
    mp1 mp1float mp2 mp2float mp3 mp3float mp3adu mp3adufloat mp3on4 mp3on4float
    vorbis opus flac alac als ape tak tta wavpack shorten mpc7 mpc8
    wmav1 wmav2 wmapro wmalossless wmavoice xma1 xma2
    amrnb amrwb gsm gsm_ms g723_1 g729 qcelp evrc ilbc comfortnoise
    cook ra_144 ra_288 sipr atrac1 atrac3 atrac3al atrac3p atrac3pal atrac9
    qdm2 qdmc nellymoser mace3 mace6 dolby_e osq apac ftr
    'pcm_*' 'adpcm_*' 'dsd_*'
)
PARSERS=(aac aac_latm ac3 amr cook dca dolby_e flac ftr g723_1 g729 gsm mlp mpegaudio opus sipr tak vorbis xma)

join() {
    local IFS=,
    echo "$*"
}

CONFIGURE_FLAGS=(
    --disable-everything
    --disable-autodetect
    --disable-programs --enable-ffmpeg
    --disable-doc --disable-debug --disable-network
    --disable-avdevice --disable-swscale
    --disable-x86asm
    --enable-small
    --enable-zlib --enable-bzlib
    --enable-protocol=file,pipe
    --enable-demuxer="$(join "${DEMUXERS[@]}")"
    --enable-decoder="$(join "${DECODERS[@]}")"
    --enable-parser="$(join "${PARSERS[@]}")"
    --enable-filter=aresample,aformat,anull,atrim,format,null
    --enable-encoder=pcm_f32le
    --enable-muxer=pcm_f32le
    --pkg-config=false
)

key=$( (cat "$0" && echo "$ARCHS") | shasum -a 256 | cut -c1-12)
OUT="$FFMPEG_CACHE/$VERSION-$key"
if [[ -x "$OUT/ffmpeg" ]]; then
    echo "$OUT"
    exit 0
fi

mkdir -p "$FFMPEG_CACHE"
tarball="$FFMPEG_CACHE/ffmpeg-$VERSION.tar.xz"
verify() { [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$SHA256" ]]; }
if ! verify "$tarball"; then
    echo "==> Downloading ffmpeg $VERSION source" >&2
    curl -L --fail --retry 3 --progress-bar -o "$tarball.partial" "$URL" >&2
    if ! verify "$tarball.partial"; then
        echo "Checksum mismatch for ffmpeg-$VERSION.tar.xz" >&2
        rm -f "$tarball.partial"
        exit 1
    fi
    mv "$tarball.partial" "$tarball"
fi

work="$FFMPEG_CACHE/work-$key"
rm -rf "$work"
mkdir -p "$work"
tar -xJf "$tarball" -C "$work"
src="$work/ffmpeg-$VERSION"

binaries=()
for arch in $ARCHS; do
    echo "==> Building ffmpeg $VERSION for $arch" >&2
    build="$work/build-$arch"
    mkdir -p "$build"
    (
        cd "$build"
        # Cross-compile flags for both architectures keep the configuration
        # identical whatever the host is (CI runners are arm64).
        "$src/configure" \
            --enable-cross-compile --target-os=darwin --arch="$arch" \
            --cc="clang -arch $arch" \
            --extra-cflags="-mmacosx-version-min=$MIN_MACOS" \
            --extra-ldflags="-mmacosx-version-min=$MIN_MACOS" \
            "${CONFIGURE_FLAGS[@]}" >configure.log
        if ! grep -q '#define FFMPEG_LICENSE "LGPL' config.h; then
            echo "ffmpeg is not configured as LGPL; refusing to ship it" >&2
            exit 1
        fi
        make -j"$(sysctl -n hw.ncpu)" ffmpeg >make.log 2>&1 || {
            tail -40 make.log >&2
            exit 1
        }
    )
    binaries+=("$build/ffmpeg")
done

stage="$work/out"
mkdir -p "$stage/licenses"
lipo -create "${binaries[@]}" -output "$stage/ffmpeg"
cp "$src/LICENSE.md" "$src/COPYING.LGPLv2.1" "$stage/licenses/"
cat >"$stage/licenses/README.txt" <<EOF
AudioToText includes a build of FFmpeg $VERSION (https://ffmpeg.org), used only
to read audio from containers macOS can't open. FFmpeg is licensed under the
GNU Lesser General Public License, version 2.1 or later (see COPYING.LGPLv2.1).

Source: $URL
SHA-256: $SHA256
It was built, unmodified, by scripts/build-ffmpeg.sh in
https://github.com/alexbeatnik/AudioToText with:
  configure ${CONFIGURE_FLAGS[*]}
EOF

rm -rf "$OUT"
mv "$stage" "$OUT"
rm -rf "$work"
echo "$OUT"
