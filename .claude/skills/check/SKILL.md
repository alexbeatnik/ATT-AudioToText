---
name: check
description: Build, format-lint and test the AudioToText Swift package (optionally the app bundle). Use after any code change to confirm it compiles and is clean before finishing or committing.
allowed-tools: Bash, Read, Edit
---

# check — verify the AudioToText project

Run the full quality gate for this SwiftPM project and fix anything it flags.

## Steps

1. From the repo root, run the gate:

   ```sh
   swift build
   swift format lint --strict --recursive Package.swift Sources Tests
   swift test
   ```

   - `swift build` must succeed with no new warnings from `Sources/`.
   - `swift format lint` must print nothing. If it does, run
     `swift format format --in-place --recursive Package.swift Sources Tests`
     (or `make format`) and fix any remaining `LineLength` warnings by hand.
   - `swift test` must pass. The real-model test is skipped unless
     `AUDIOTOTEXT_TEST_MODEL` points at a ggml `.bin`
     (e.g. `.build/models/ggml-large-v3-turbo-q5_0.bin`). Set it when the change
     touches `WhisperEngine` or `AudioDecoder`.

2. If the change touches packaging (`scripts/`, `Resources/`, `Package.swift`
   linker settings) or anything at runtime, also build the bundle and run it
   headlessly:

   ```sh
   make app ARCHS=arm64
   say -o /tmp/a2t.aiff "The weather today is sunny and warm."
   dist/AudioToText.app/Contents/MacOS/AudioToText --transcribe /tmp/a2t.aiff
   ```

   This uses the model bundled in the app. The first build downloads it once
   into `.build/models`. Add `--cpu` to check the CPU path that CI uses.

   It must print the sentence and exit 0. An exit code of 134 with a
   `ggml-metal` assert means a whisper context was still alive at exit.

3. Report the result as a short table (build / format / tests / bundle, each
   pass or fail) and list any fixes you made.

## Notes

- `AudioToTextCore` must not import SwiftUI or AppKit.
- UI state changes happen on the main actor (`AppModel` is `@MainActor`).
- Do not commit or push unless explicitly asked.
