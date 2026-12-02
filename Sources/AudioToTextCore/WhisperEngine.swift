import Foundation
import whisper

public struct TranscriptionOptions: Sendable, Equatable {
    /// ISO code such as "uk", or "auto" to let whisper detect the language.
    public var language: String
    public var beamSize: Int
    public var threads: Int

    public init(language: String = "auto", beamSize: Int = 5, threads: Int? = nil) {
        self.language = language
        self.beamSize = beamSize
        // Same default as whisper-cli: more CPU threads don't help once the
        // heavy lifting runs on the GPU, and they starve the UI on 6-core chips.
        self.threads = threads ?? min(4, max(1, ProcessInfo.processInfo.activeProcessorCount))
    }
}

public struct TranscriptionResult: Sendable {
    public var segments: [TranscriptSegment]
    /// Language whisper used (detected or forced), e.g. "uk".
    public var language: String?
}

public enum WhisperError: LocalizedError {
    case modelNotFound(String)
    case modelLoadFailed(String, log: String)
    case transcriptionFailed(Int32, log: String)

    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let path):
            "Model file not found: \(path)"
        case .modelLoadFailed(let path, let log):
            "Failed to load the model \((path as NSString).lastPathComponent). "
                + "The file may be damaged or not a whisper.cpp (ggml) model." + Self.details(log)
        case .transcriptionFailed(let code, let log):
            "Transcription failed (whisper error \(code))." + Self.details(log)
        }
    }

    private static func details(_ log: String) -> String {
        log.isEmpty ? "" : "\n\n\(log)"
    }
}

/// A loaded whisper.cpp model. Loading is the expensive part (seconds and
/// hundreds of MB), so callers keep one instance around and reuse it.
///
/// whisper contexts are not thread-safe; `transcribe` serializes callers.
public final class WhisperEngine: @unchecked Sendable {
    public let modelURL: URL
    private let context: OpaquePointer
    private let lock = NSLock()

    public init(modelURL: URL, useGPU: Bool = true) throws {
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw WhisperError.modelNotFound(modelURL.path)
        }
        WhisperLog.install()
        WhisperLog.reset()

        var params = whisper_context_default_params()
        params.use_gpu = useGPU
        params.flash_attn = true
        guard let context = whisper_init_from_file_with_params(modelURL.path, params) else {
            throw WhisperError.modelLoadFailed(modelURL.path, log: WhisperLog.problems())
        }
        self.modelURL = modelURL
        self.context = context
    }

    deinit {
        whisper_free(context)
    }

    public static var version: String { String(cString: whisper_version()) }

    /// Runs the full pipeline over 16 kHz mono samples. Blocking — call it
    /// off the main thread.
    ///
    /// - Parameters:
    ///   - leadingSilence: seconds of silence `samples` already starts with
    ///     (see `AudioDecoder.decode(leadingSilence:)`). When it is at least
    ///     `leadingPadding`, the samples are used as they are, without a copy.
    ///   - onProgress: 0…1, called from whisper's worker thread.
    ///   - onSegment: every segment as soon as it is decoded, for live output.
    ///   - isCancelled: polled by whisper between compute steps.
    public func transcribe(
        samples: [Float],
        leadingSilence: TimeInterval = 0,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onSegment: @escaping @Sendable (TranscriptSegment) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws -> TranscriptionResult {
        lock.lock()
        defer { lock.unlock() }
        WhisperLog.reset()

        // whisper tends to drop the first word when speech starts at the very
        // first sample (common in trimmed clips), so the audio must start with
        // a short silence, which is subtracted from every timestamp again.
        let padded: [Float]
        let offset: TimeInterval
        if leadingSilence >= Self.leadingPadding {
            padded = samples
            offset = leadingSilence
        } else {
            var copy = [Float](repeating: 0, count: Self.leadingPaddingSamples)
            copy.reserveCapacity(copy.count + samples.count)
            copy.append(contentsOf: samples)
            padded = copy
            offset = leadingSilence + Self.leadingPadding
        }

        let callbacks = Callbacks(
            offset: offset, onProgress: onProgress, onSegment: onSegment, isCancelled: isCancelled)
        let userData = Unmanaged.passUnretained(callbacks).toOpaque()

        let strategy = options.beamSize > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY
        var params = whisper_full_default_params(strategy)
        params.n_threads = Int32(options.threads)
        // Always transcribe verbatim in the spoken language.
        params.translate = false
        params.beam_search.beam_size = Int32(max(1, options.beamSize))
        params.print_progress = false
        params.print_realtime = false
        params.print_special = false
        params.print_timestamps = false

        params.progress_callback = { _, _, progress, userData in
            guard let userData else { return }
            Unmanaged<Callbacks>.fromOpaque(userData).takeUnretainedValue().onProgress(Double(progress) / 100)
        }
        params.progress_callback_user_data = userData

        params.new_segment_callback = { _, state, newCount, userData in
            guard let userData, let state else { return }
            let callbacks = Unmanaged<Callbacks>.fromOpaque(userData).takeUnretainedValue()
            let total = whisper_full_n_segments_from_state(state)
            for index in max(0, total - newCount)..<total {
                callbacks.onSegment(WhisperEngine.segment(state: state, index: index, offset: callbacks.offset))
            }
        }
        params.new_segment_callback_user_data = userData

        // Checked both before each encoder pass and inside ggml compute, so a
        // cancel takes effect within a fraction of a second even on long audio.
        params.encoder_begin_callback = { _, _, userData in
            guard let userData else { return true }
            return !Unmanaged<Callbacks>.fromOpaque(userData).takeUnretainedValue().isCancelled()
        }
        params.encoder_begin_callback_user_data = userData
        params.abort_callback = { userData in
            guard let userData else { return false }
            return Unmanaged<Callbacks>.fromOpaque(userData).takeUnretainedValue().isCancelled()
        }
        params.abort_callback_user_data = userData

        let status: Int32 = withExtendedLifetime(callbacks) {
            options.language.withCString { language in
                params.language = language
                return padded.withUnsafeBufferPointer { buffer in
                    whisper_full(context, params, buffer.baseAddress, Int32(buffer.count))
                }
            }
        }

        if isCancelled() { throw CancellationError() }
        guard status == 0 else {
            throw WhisperError.transcriptionFailed(status, log: WhisperLog.problems())
        }

        let count = whisper_full_n_segments(context)
        let segments = (0..<count).map { index in
            Self.makeSegment(
                t0: whisper_full_get_segment_t0(context, index),
                t1: whisper_full_get_segment_t1(context, index),
                text: whisper_full_get_segment_text(context, index),
                offset: offset)
        }
        let languageID = whisper_full_lang_id(context)
        let language = languageID >= 0 ? String(cString: whisper_lang_str(languageID)) : nil
        return TranscriptionResult(segments: segments, language: language)
    }

    public static let leadingPadding: TimeInterval = 0.3
    private static let leadingPaddingSamples = Int(leadingPadding * Double(AudioDecoder.sampleRate))

    private static func segment(state: OpaquePointer, index: Int32, offset: TimeInterval) -> TranscriptSegment {
        makeSegment(
            t0: whisper_full_get_segment_t0_from_state(state, index),
            t1: whisper_full_get_segment_t1_from_state(state, index),
            text: whisper_full_get_segment_text_from_state(state, index),
            offset: offset)
    }

    /// whisper timestamps are in centiseconds and include the leading silence.
    private static func makeSegment(
        t0: Int64, t1: Int64, text: UnsafePointer<CChar>?, offset: TimeInterval
    ) -> TranscriptSegment {
        TranscriptSegment(
            start: max(0, Double(t0) / 100 - offset),
            end: max(0, Double(t1) / 100 - offset),
            text: text.map { String(cString: $0) } ?? "")
    }

    private final class Callbacks {
        let offset: TimeInterval
        let onProgress: @Sendable (Double) -> Void
        let onSegment: @Sendable (TranscriptSegment) -> Void
        let isCancelled: @Sendable () -> Bool

        init(
            offset: TimeInterval,
            onProgress: @escaping @Sendable (Double) -> Void,
            onSegment: @escaping @Sendable (TranscriptSegment) -> Void,
            isCancelled: @escaping @Sendable () -> Bool
        ) {
            self.offset = offset
            self.onProgress = onProgress
            self.onSegment = onSegment
            self.isCancelled = isCancelled
        }
    }
}

/// Captures whisper/ggml log output so failures can show the user what the
/// engine actually reported instead of a bare error code.
enum WhisperLog {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static var lines: [(level: ggml_log_level, text: String)] = []
    nonisolated(unsafe) private static var pending = ""
    nonisolated(unsafe) private static var pendingLevel = GGML_LOG_LEVEL_INFO

    static func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        whisper_log_set(
            { level, text, _ in
                guard let text else { return }
                WhisperLog.append(level: level, text: String(cString: text))
            }, nil)
    }

    static func reset() {
        lock.lock()
        lines.removeAll()
        pending = ""
        lock.unlock()
    }

    /// Warning and error lines since the last reset.
    static func problems() -> String {
        lock.lock()
        defer { lock.unlock() }
        return
            lines
            .filter { $0.level == GGML_LOG_LEVEL_WARN || $0.level == GGML_LOG_LEVEL_ERROR }
            .suffix(20)
            .map(\.text)
            .joined(separator: "\n")
    }

    // ggml streams messages in fragments (and CONT continues the previous
    // level), so text is buffered until a full line arrives.
    private static func append(level: ggml_log_level, text: String) {
        lock.lock()
        defer { lock.unlock() }
        if level != GGML_LOG_LEVEL_CONT {
            pendingLevel = level
        }
        pending += text
        while let newline = pending.firstIndex(of: "\n") {
            let line = String(pending[..<newline]).trimmingCharacters(in: .whitespaces)
            pending.removeSubrange(...newline)
            if !line.isEmpty {
                lines.append((pendingLevel, line))
            }
        }
        if lines.count > 500 {
            lines.removeFirst(lines.count - 500)
        }
        #if DEBUG
            FileHandle.standardError.write(Data(text.utf8))
        #endif
    }
}
