import AppKit
import AudioToTextCore
import Foundation
import Observation

/// All UI state and user actions. Lives on the main actor; heavy work
/// (decoding, model loading, whisper) runs in detached tasks and reports back.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase: Equatable {
        case idle
        case decoding(Double)
        case loadingModel
        case transcribing(Double)
        case finished(TimeInterval)
        case cancelled
        case failed
    }

    // MARK: Input

    private(set) var fileURL: URL?
    private(set) var fileDuration: TimeInterval?
    private(set) var audioTracks: [AudioTrack] = []
    /// Index into `audioTracks`; nil until the file has been probed.
    var selectedTrack: Int? {
        didSet {
            guard selectedTrack != oldValue, let track = audioTracks.first(where: { $0.index == selectedTrack })
            else { return }
            applyLanguage(of: track)
        }
    }

    // MARK: Settings (persisted)

    var modelPath: String {
        didSet { defaults.set(modelPath, forKey: Keys.model) }
    }
    /// The recognition language. Follows the selected track when the file
    /// names its language; only the user's own choice is remembered.
    var language: String {
        didSet {
            if !isFollowingTrack { defaults.set(language, forKey: Keys.language) }
        }
    }
    private var isFollowingTrack = false
    /// Prefix every line with when it was said, e.g. `[01:23]`.
    var showTimestamps: Bool {
        didSet {
            defaults.set(showTimestamps, forKey: Keys.timestamps)
            rerenderTranscript()
        }
    }

    // MARK: Output

    var transcript = ""
    private(set) var segments: [TranscriptSegment] = []
    private(set) var detectedLanguage: String?
    /// What the app last put in the editor; anything else is the user's edit.
    private var renderedTranscript = ""

    var isTranscriptEdited: Bool { transcript != renderedTranscript }

    // MARK: Run state

    private(set) var phase: Phase = .idle {
        didSet {
            if case .transcribing = phase, transcribingSince == nil { transcribingSince = Date() }
        }
    }
    private(set) var startedAt: Date?
    private var transcribingSince: Date?
    var alert: AlertMessage?

    var isRunning: Bool {
        switch phase {
        case .decoding, .loadingModel, .transcribing: true
        default: false
        }
    }

    // MARK: Models

    private(set) var models: [WhisperModel] = []

    var selectedModelURL: URL? {
        models.first { $0.url.path == modelPath }?.url
    }

    var canTranscribe: Bool { fileURL != nil && selectedModelURL != nil && !isRunning }

    // MARK: Private

    private enum Keys {
        static let model = "model"
        static let language = "language"
        static let timestamps = "timestamps"
    }

    private let defaults = UserDefaults.standard
    private var runTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var engine: WhisperEngine?

    private init() {
        modelPath = defaults.string(forKey: Keys.model) ?? ""
        language = defaults.string(forKey: Keys.language) ?? "uk"
        showTimestamps = defaults.object(forKey: Keys.timestamps) as? Bool ?? true
        refreshModels()
    }

    // MARK: - Files

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose Audio or Video"
        panel.allowedContentTypes = MediaTypes.openPanelTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    /// Drag and drop: opens the first supported file. Returns false (so the
    /// drag animates back) when there is none or a run is in progress.
    @discardableResult
    func openDropped(_ urls: [URL]) -> Bool {
        guard !isRunning else { return false }
        guard let url = urls.first(where: MediaTypes.isSupported) else {
            if let first = urls.first {
                alert = AlertMessage(
                    title: "Unsupported File",
                    message: "AudioToText can't transcribe “\(first.lastPathComponent)”. Drop an audio or video file.")
            }
            return false
        }
        open(url)
        return true
    }

    func open(_ url: URL) {
        guard !isRunning else { return }
        fileURL = url
        fileDuration = nil
        audioTracks = []
        selectedTrack = nil
        phase = .idle
        restoreSavedLanguage()
        Task {
            let info = await AudioDecoder.probe(url)
            guard fileURL == url else { return }
            fileDuration = info.duration
            audioTracks = info.audioTracks
            selectedTrack = AudioTrack.preferred(in: info.audioTracks)?.index
        }
    }

    private func applyLanguage(of track: AudioTrack) {
        guard let code = track.whisperLanguage else {
            restoreSavedLanguage()
            return
        }
        isFollowingTrack = true
        language = code
        isFollowingTrack = false
    }

    private func restoreSavedLanguage() {
        let saved = defaults.string(forKey: Keys.language) ?? "uk"
        guard language != saved else { return }
        isFollowingTrack = true
        language = saved
        isFollowingTrack = false
    }

    // MARK: - Transcription

    func transcribe() {
        guard !isRunning, let fileURL, let modelURL = selectedModelURL else { return }

        let options = TranscriptionOptions(language: language)
        let track = selectedTrack
        let flag = CancelFlag()
        cancelFlag = flag
        transcript = ""
        renderedTranscript = ""
        segments = []
        detectedLanguage = nil
        startedAt = Date()
        transcribingSince = nil
        phase = .decoding(0)

        // Keeps macOS from napping the app or sleeping mid-way through a long file.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Transcribing audio")

        runTask = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let samples = try await AudioDecoder.decode(
                    url: fileURL,
                    track: track,
                    leadingSilence: WhisperEngine.leadingPadding,
                    progress: { value in Task { @MainActor in self.updatePhase(.decoding(value)) } },
                    isCancelled: flag.get)
                try flag.check()

                phase = .loadingModel
                let engine = try await loadEngine(modelURL)
                try flag.check()

                phase = .transcribing(0)
                let result = try await Task.detached(priority: .userInitiated) {
                    try engine.transcribe(
                        samples: samples,
                        leadingSilence: WhisperEngine.leadingPadding,
                        options: options,
                        onProgress: { value in Task { @MainActor in self.updatePhase(.transcribing(value)) } },
                        onSegment: { segment in
                            // DispatchQueue keeps segments in order; unstructured
                            // Tasks on the main actor don't guarantee that.
                            DispatchQueue.main.async { MainActor.assumeIsolated { self.appendLive(segment) } }
                        },
                        isCancelled: flag.get)
                }.value

                // The final list replaces the streamed preview, so the editor
                // ends up exactly in sync with what gets exported.
                segments = result.segments
                rerenderTranscript()
                detectedLanguage = result.language
                phase = .finished(elapsed)
                if !NSApp.isActive {
                    NSApp.requestUserAttention(.informationalRequest)
                }
            } catch is CancellationError {
                phase = .cancelled
            } catch {
                phase = .failed
                alert = AlertMessage(title: "Transcription Failed", message: error.localizedDescription)
            }
        }
    }

    func cancel() {
        cancelFlag.set()
        runTask?.cancel()
    }

    func stopAndWait() async {
        cancel()
        await runTask?.value
    }

    func releaseEngine() {
        engine = nil
    }

    var elapsed: TimeInterval {
        startedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    /// Extrapolated from recognition progress so far; nil until there is
    /// enough of it to be meaningful.
    var estimatedRemaining: TimeInterval? {
        guard case .transcribing(let progress) = phase, progress >= 0.05, progress < 1,
            let since = transcribingSince
        else { return nil }
        let spent = Date().timeIntervalSince(since)
        guard spent >= 10 else { return nil }
        return spent / progress * (1 - progress)
    }

    var wordCount: Int {
        segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    private func updatePhase(_ newPhase: Phase) {
        // Late progress callbacks must not resurrect a finished or cancelled run.
        guard isRunning else { return }
        phase = newPhase
    }

    private func appendLive(_ segment: TranscriptSegment) {
        guard isRunning else { return }
        segments.append(segment)
        let line =
            showTimestamps
            ? TranscriptFormatter.timestampedLine(segment, includeHours: usesHourTimestamps)
            : segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line, !line.isEmpty else { return }
        transcript += transcript.isEmpty ? line : "\n" + line
        renderedTranscript = transcript
    }

    /// Rebuilds the editor text from the recognized segments in the current
    /// display mode. Discards manual edits — the UI confirms that first.
    private func rerenderTranscript() {
        transcript =
            showTimestamps
            ? TranscriptFormatter.timestampedText(segments, includeHours: usesHourTimestamps)
            : TranscriptFormatter.plainText(segments)
        renderedTranscript = transcript
    }

    /// Decided from the file's duration, known before recognition starts, so
    /// live lines and the final text use the same format.
    private var usesHourTimestamps: Bool {
        (fileDuration ?? segments.last?.end ?? 0) >= 3600
    }

    private func loadEngine(_ modelURL: URL) async throws -> WhisperEngine {
        if let engine, engine.modelURL == modelURL { return engine }
        // Release the previous model first so two large models never sit in
        // memory at once (matters on 8 GB machines).
        engine = nil
        let loaded = try await Task.detached(priority: .userInitiated) {
            try WhisperEngine(modelURL: modelURL)
        }.value
        engine = loaded
        return loaded
    }

    // MARK: - Output

    func copyTranscript() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript, forType: .string)
    }

    func save(as format: TranscriptFormat) {
        let panel = NSSavePanel()
        panel.title = "Save Transcript"
        let base = fileURL?.deletingPathExtension().lastPathComponent ?? "Transcript"
        panel.nameFieldStringValue = "\(base).\(format.fileExtension)"
        panel.allowedContentTypes = [MediaTypes.contentType(for: format)]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Plain text keeps the user's edits; subtitles need the timings, so
        // they are rendered from the recognized segments.
        let content = format == .text ? transcript : TranscriptFormatter.render(segments, as: format)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            alert = AlertMessage(title: "Couldn't Save", message: error.localizedDescription)
        }
    }

    var hasTranscript: Bool { !transcript.isEmpty }
    var hasSegments: Bool { !segments.isEmpty && !isRunning }

    // MARK: - Models

    func refreshModels() {
        models = ModelLibrary.availableModels()
        // Fall back to the bundled model when the saved one is gone (or on
        // first launch).
        if selectedModelURL == nil {
            modelPath = models.first?.url.path ?? ""
        }
        if let engine, !models.contains(where: { $0.url == engine.modelURL }) {
            self.engine = nil
        }
    }

    /// Optional: lets power users run another whisper.cpp model alongside the
    /// built-in one.
    func addModel() {
        let panel = NSOpenPanel()
        panel.title = "Add whisper.cpp Model"
        panel.message = "Choose a ggml .bin model file"
        panel.allowedContentTypes = [MediaTypes.modelType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try ModelLibrary.importModel(from: url)
            refreshModels()
            modelPath = imported.path
        } catch {
            alert = AlertMessage(title: "Couldn't Add Model", message: error.localizedDescription)
        }
    }

    func revealModelsFolder() {
        try? FileManager.default.createDirectory(at: ModelLibrary.userDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(ModelLibrary.userDirectory)
    }
}

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Thread-safe cancel switch polled by the decoder and by whisper's C callbacks,
/// which can't observe Swift task cancellation.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func set() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    @Sendable func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func check() throws {
        if get() { throw CancellationError() }
    }
}
