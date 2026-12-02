// swift-tools-version:5.10
import PackageDescription

// whisper.cpp is consumed as the official prebuilt XCFramework (Metal + Accelerate,
// universal arm64/x86_64). Bump both the URL and the checksum together; the
// checksum is `shasum -a 256` of the zip.
let whisperRelease = "b5454"  // = whisper.cpp v1.9.5
let whisperChecksum = "e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b"

let package = Package(
    name: "AudioToText",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AudioToText", targets: ["AudioToText"])
    ],
    targets: [
        .binaryTarget(
            name: "whisper",
            url:
                "https://github.com/ggml-org/whisper.cpp/releases/download/\(whisperRelease)/whisper-\(whisperRelease)-xcframework.zip",
            checksum: whisperChecksum
        ),
        // Engine: decoding, whisper wrapper, model catalog, export formats.
        // Must stay free of SwiftUI/AppKit so it is testable on its own.
        .target(
            name: "AudioToTextCore",
            dependencies: ["whisper"]
        ),
        .executableTarget(
            name: "AudioToText",
            dependencies: ["AudioToTextCore"],
            linkerSettings: [
                // The app bundle ships whisper.framework in Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "AudioToTextCoreTests",
            dependencies: ["AudioToTextCore"]
        ),
    ]
)
