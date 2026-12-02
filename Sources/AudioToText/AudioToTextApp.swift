import AppKit
import AudioToTextCore
import SwiftUI

@main
enum Main {
    static func main() {
        // `AudioToText --transcribe <file>` runs headless (scripting, CI smoke
        // tests); anything else starts the normal app.
        if CommandLine.arguments.contains("--transcribe") || CommandLine.arguments.contains("--help") {
            CommandLineMode.run()
        } else {
            AudioToTextApp.main()
        }
    }
}

struct AudioToTextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("AudioToText", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 640, minHeight: 460)
        }
        .defaultSize(width: 820, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.chooseFile() }
                    .keyboardShortcut("o")
                    .disabled(model.isRunning)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Transcript…") { model.save(as: .text) }
                    .keyboardShortcut("s")
                    .disabled(!model.hasTranscript)
                Menu("Export Subtitles") {
                    Button("SubRip (.srt)…") { model.save(as: .srt) }
                    Button("WebVTT (.vtt)…") { model.save(as: .vtt) }
                }
                .disabled(!model.hasSegments)
            }
            CommandMenu("Transcription") {
                Button("Transcribe") { model.transcribe() }
                    .keyboardShortcut("r")
                    .disabled(!model.canTranscribe)
                Button("Stop") { model.cancel() }
                    .keyboardShortcut(".")
                    .disabled(!model.isRunning)
                Divider()
                Button("Add Model File…") { model.addModel() }
                    .disabled(model.isRunning)
                Button("Show Models Folder") { model.revealModelsFolder() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // ggml's Metal backend asserts in its static destructors if a whisper
    // context is still alive or still computing at exit, so quitting stops a
    // running transcription first and frees the model.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let model = AppModel.shared
            guard model.isRunning else {
                model.releaseEngine()
                return .terminateNow
            }
            Task { @MainActor in
                await model.stopAndWait()
                model.releaseEngine()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    /// Files dropped on the Dock icon or opened with "Open With → AudioToText".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: MediaTypes.isSupported) else { return }
        MainActor.assumeIsolated {
            AppModel.shared.open(url)
        }
    }
}
