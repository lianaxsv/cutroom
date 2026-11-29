import AVFoundation
import Speech

enum TranscribeError: LocalizedError {
    case denied
    case unavailable
    case noSpeech
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .denied: return "Speech recognition is turned off for cutroom. Turn it on in Settings, or continue with pauses only."
        case .unavailable: return "Speech recognition isn’t available on this device right now."
        case .noSpeech: return "No speech was recognized in this video."
        case .failed(let reason): return "Transcription failed. \(reason)"
        }
    }
}

/// On-device speech to text with a time for every word.
/// iOS 26 uses SpeechAnalyzer (built for long recordings). Earlier versions, and any failure, fall back to SFSpeechRecognizer.
enum Transcriber {
    static let locale = Locale(identifier: "en-US")

    static func authorize() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
        }
    }

    static func transcribe(audio url: URL, duration: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        #if DEBUG && targetEnvironment(simulator)
        if let words = simulatorTranscript(duration: duration) { progress(1); return clean(words) }
        #endif
        guard await authorize() else { throw TranscribeError.denied }
        var firstError: Error?
        if #available(iOS 26.0, *) {
            do {
                let words = try await modern(url: url, duration: duration, progress: progress)
                if !words.isEmpty { return clean(words) }
            } catch {
                firstError = error
            }
        }
        do {
            let words = try await legacy(url: url, duration: duration, progress: progress)
            if words.isEmpty { throw TranscribeError.noSpeech }
            return clean(words)
        } catch {
            if case TranscribeError.unavailable = error, let firstError {
                throw TranscribeError.failed(firstError.localizedDescription)
            }
            throw error
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// The Simulator has no speech recognizer. For testing there, a transcript made on a Mac with the same API can be
    /// placed in Documents/SimTranscripts as d<duration in tenths of a second>.json. Never compiled into device builds.
    private static func simulatorTranscript(duration: Double) -> [Word]? {
        let url = Store.documents.appendingPathComponent("SimTranscripts/d\(Int(duration * 10)).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([Word].self, from: data)
    }
    #endif

    // MARK: iOS 26

    @available(iOS 26.0, *)
    private static func modern(url: URL, duration: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        guard SpeechTranscriber.isAvailable else { throw TranscribeError.unavailable }
        let supported = await SpeechTranscriber.supportedLocales
        guard let match = supported.first(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) })
                ?? supported.first(where: { $0.language.languageCode == locale.language.languageCode }) else {
            throw TranscribeError.unavailable
        }
        let transcriber = SpeechTranscriber(locale: match, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)

        let collector = Task { () -> [Word] in
            var words: [Word] = []
            for try await result in transcriber.results {
                let text = result.text
                for run in text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let piece = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !piece.isEmpty else { continue }
                    words.append(Word(text: piece, start: range.start.seconds, end: range.end.seconds))
                    if duration > 0 { progress(min(1, range.end.seconds / duration)) }
                }
            }
            return words
        }

        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            throw error
        }
        return try await collector.value
    }

    // MARK: iOS 17–18

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var committed: [Word] = []
        private var latest: [Word] = []
        private var finished = false
        var lastActivity = Date()

        /// Long recordings can come back in several passes, each restarting its text. Keep every pass.
        func take(_ words: [Word]) {
            lock.lock(); defer { lock.unlock() }
            lastActivity = Date()
            if let previous = latest.first, let current = words.first, current.start > previous.start + 1 {
                committed.append(contentsOf: latest)
            }
            if !words.isEmpty { latest = words }
        }

        func all() -> [Word] {
            lock.lock(); defer { lock.unlock() }
            return committed + latest
        }

        /// True the first time it is called.
        func finishOnce() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if finished { return false }
            finished = true
            return true
        }
    }

    private static func legacy(url: URL, duration: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { throw TranscribeError.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let collector = Collector()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[Word], Error>) in
            var task: SFSpeechRecognitionTask?
            func finish(_ error: Error?) {
                guard collector.finishOnce() else { return }
                task?.cancel()
                let words = collector.all()
                if words.isEmpty, let error {
                    let ns = error as NSError
                    // 1110 / 203: nothing recognizable in the audio.
                    if ns.code == 1110 || ns.code == 203 { continuation.resume(throwing: TranscribeError.noSpeech) }
                    else { continuation.resume(throwing: TranscribeError.failed(error.localizedDescription)) }
                } else {
                    continuation.resume(returning: words)
                }
            }
            task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    let words = result.bestTranscription.segments.map {
                        Word(text: $0.substring, start: $0.timestamp, end: $0.timestamp + max($0.duration, 0.05))
                    }
                    collector.take(words)
                    if let last = words.last, duration > 0 { progress(min(1, last.end / duration)) }
                    if result.isFinal { finish(nil) }
                }
                if let error { finish(error) }
            }
            // Give up waiting if the recognizer goes quiet.
            Task {
                while true {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Date().timeIntervalSince(collector.lastActivity) > max(30, duration * 0.75) {
                        finish(TranscribeError.failed("The recognizer stopped responding."))
                        return
                    }
                    if task?.state == .completed || task?.state == .canceling { return }
                }
            }
        }
    }

    /// Sorts, drops repeats from overlapping passes, and keeps times moving forward.
    static func clean(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for word in words.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, word.start < last.start + 0.03, Analyzer.normalize(word.text) == Analyzer.normalize(last.text) { continue }
            out.append(word)
        }
        return out
    }
}
