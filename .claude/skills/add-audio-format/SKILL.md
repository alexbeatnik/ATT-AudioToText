---
name: add-audio-format
description: Add support for a new audio/video file extension (e.g. .amr, .mxf) to AudioToText, wiring the open panel and deciding native (AVFoundation) vs bundled-ffmpeg decoding. Use when the user wants the app to accept another format.
allowed-tools: Bash, Read, Edit
---

# add-audio-format — support a new extension

## Decide: native or bundled ffmpeg?

Prefer native: macOS decoding needs nothing extra. Test whether AVFoundation
opens the format with a quick probe (`AVURLAsset` + `loadTracks(withMediaType: .audio)`
+ `AVAssetReader`). The app itself can't tell you, because it silently falls
back to ffmpeg.

- Decodes → add the extension to `AudioDecoder.nativeExtensions`
  in [Sources/AudioToTextCore/AudioDecoder.swift](Sources/AudioToTextCore/AudioDecoder.swift).
- "Cannot Open" → add it to `AudioDecoder.ffmpegExtensions`, and make sure the
  bundled ffmpeg can read it: its container's demuxer and its audio codec's
  decoder must be in the `DEMUXERS` / `DECODERS` lists in
  [scripts/build-ffmpeg.sh](scripts/build-ffmpeg.sh). Names come from
  `configure --list-demuxers` / `--list-decoders` in the ffmpeg source. Never add
  GPL or non-free components.

Then check it with the real bundle, which prefers its own ffmpeg:

```sh
make app ARCHS=arm64
dist/AudioToText.app/Contents/MacOS/AudioToText --transcribe sample.<ext> --list-tracks
dist/AudioToText.app/Contents/MacOS/AudioToText --transcribe sample.<ext>
```

## Steps

1. Add the lowercase extension (no dot) to exactly one of the two lists. The
   `extensionListsDoNotOverlap` test enforces this.
2. If it's a video container, add it to the list in `MediaTypes.isVideo` when
   its UTType doesn't conform to `.movie`, so the file header shows the film icon.
3. Update the format list in [README.md](README.md) (and the hint text in
   `EmptyStateView` in `ContentView.swift` if it's a common format).
4. Run the `check` skill.

## Notes

- `Info.plist` declares `public.audio` / `public.movie` document types. A format
  whose UTType conforms to neither won't be offered under **Open With**, but it
  still works via the open panel and drag and drop.
- Never write temp files next to the user's media. The ffmpeg path streams
  through a pipe.
