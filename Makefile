APP := dist/AudioToText.app

# Architectures for the app bundle; `make app ARCHS=arm64` builds a faster,
# Apple-Silicon-only bundle for local testing.
ARCHS ?= arm64 x86_64

.PHONY: build app run install dmg test check format icon clean

# Debug build of the executable (fast compile, no bundle).
build:
	swift build

# Self-contained, ad-hoc signed app bundle in dist/, with the speech model
# inside. The model is downloaded once into .build/models and reused.
# `make app MODEL=large-v3-turbo` bundles the full-precision variant (1.6 GB).
MODEL ?= large-v3-turbo-q5_0
app:
	ARCHS="$(ARCHS)" MODEL="$(MODEL)" ./scripts/build-app.sh

# Always rebuilds first, so a stale version won't run.
run: app
	open $(APP)

# Copy the app into /Applications (replacing an older copy).
install: app
	rm -rf /Applications/AudioToText.app
	ditto $(APP) /Applications/AudioToText.app
	@echo "Installed /Applications/AudioToText.app"

# DMG + zip, named with the version, like the GitHub release.
dmg: app
	./scripts/package.sh

test:
	swift test

# The gate every change must pass (same as CI).
check:
	swift build
	swift format lint --strict --recursive Package.swift Sources Tests
	swift test

format:
	swift format format --in-place --recursive Package.swift Sources Tests

icon:
	swift scripts/make-icon.swift Resources/AppIcon.icns

# Keeps the downloaded model (.build/models) and the compiled ffmpeg
# (.build/ffmpeg) so the next build doesn't fetch or compile them again.
clean:
	rm -rf dist
	find .build -mindepth 1 -maxdepth 1 ! -name models ! -name ffmpeg -exec rm -rf {} + 2>/dev/null || true
