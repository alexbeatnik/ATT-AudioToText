#!/usr/bin/env bash
# Downloads the whisper model that ships inside the app, verifies its SHA-256
# and prints its path. The file is cached, so only the first build downloads.
#
#   MODEL        catalog name (default: large-v3-turbo-q5_0)
#   MODEL_CACHE  cache directory (default: .build/models)
set -euo pipefail

cd "$(dirname "$0")/.."
MODEL=${MODEL:-large-v3-turbo-q5_0}
MODEL_CACHE=${MODEL_CACHE:-$(pwd)/.build/models}

# Pinned from Hugging Face's X-Linked-ETag (the LFS object's SHA-256), so a
# changed or corrupted upstream file fails the build instead of shipping.
case "$MODEL" in
large-v3-turbo-q5_0) sha256=394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2 ;;
large-v3-turbo) sha256=1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69 ;;
*)
    echo "Unknown MODEL '$MODEL' (no pinned checksum)" >&2
    exit 1
    ;;
esac

file="$MODEL_CACHE/ggml-$MODEL.bin"
mkdir -p "$MODEL_CACHE"

verify() { [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$sha256" ]]; }

if ! verify "$file"; then
    echo "==> Downloading ggml-$MODEL.bin" >&2
    curl -L --fail --retry 3 --progress-bar -o "$file.partial" \
        "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$MODEL.bin" >&2
    if ! verify "$file.partial"; then
        echo "Checksum mismatch for ggml-$MODEL.bin" >&2
        rm -f "$file.partial"
        exit 1
    fi
    mv "$file.partial" "$file"
fi

echo "$file"
