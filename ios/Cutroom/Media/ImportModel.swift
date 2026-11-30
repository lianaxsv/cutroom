import AVFoundation
import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// A video handed over by the Photos picker, copied somewhere we can read it.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Copies a video into the app, transcribes it on the device, and turns it into a project.
@MainActor
@Observable
final class ImportModel {
    enum Stage: Int, Comparable {
        case copying, listening, transcribing, marking, done, failed
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    var stage: Stage = .copying
    var transcribeProgress: Double = 0
    var beatsFound = 0
    var fileLabel = ""
    var mediaURL: URL?
    var error: String?
    /// Why the transcript is missing, when it is.
    var note: String?
    var projectID: UUID?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var storedName: String?

    func start(source: URL, name: String?, store: Store) {
        task?.cancel()
        stage = .copying; transcribeProgress = 0; beatsFound = 0; error = nil; note = nil; projectID = nil; fileLabel = name ?? "Video"
        task = Task { await run(source: source, name: name, store: store) }
    }

    func cancel() {
        task?.cancel()
        if projectID == nil, let storedName {
            try? FileManager.default.removeItem(at: Store.mediaFolder.appendingPathComponent(storedName))
        }
    }

    private func run(source: URL, name: String?, store: Store) async {
        do {
            // 1. Keep our own copy. The original in Photos or Files is never touched.
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
            let stored = "\(UUID().uuidString).\(ext)"
            let destination = Store.mediaFolder.appendingPathComponent(stored)
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            try await Task.detached { try FileManager.default.copyItem(at: source, to: destination) }.value
            storedName = stored
            if source.path.hasPrefix(FileManager.default.temporaryDirectory.path) { try? FileManager.default.removeItem(at: source) }

            let media = try await Composer.load(destination)
            mediaURL = destination
            let size = "\(Int(media.displaySize.width))×\(Int(media.displaySize.height))"
            fileLabel = [name ?? "Video", media.duration.clock, size].joined(separator: " · ")
            try Task.checkCancellation()

            // 2. Measure the silences and pull out the audio for speech recognition.
            stage = .listening
            let audio = try await AudioAnalysis.analyze(media)
            try Task.checkCancellation()

            // 3. Transcribe on the device.
            stage = .transcribing
            var words: [Word] = []
            if let speech = audio.speechFile, !audio.isSilent {
                do {
                    words = try await Transcriber.transcribe(audio: speech, duration: media.duration) { [weak self] value in
                        Task { @MainActor in self?.transcribeProgress = max(self?.transcribeProgress ?? 0, value) }
                    }
                } catch {
                    let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                    note = reason + ". Pauses were still marked from the audio."
                }
                try? FileManager.default.removeItem(at: speech)
            } else {
                note = media.audioTrack == nil ? "This video has no sound, so there is nothing to transcribe." : "The audio is silent, so there is nothing to transcribe."
            }
            transcribeProgress = 1
            try Task.checkCancellation()

            // 4. Beats and suggested cuts.
            stage = .marking
            let result = Analyzer.analyze(words: words, duration: media.duration, quiet: audio.quiet)
            for count in 1...max(1, result.beats.count) {
                beatsFound = count
                try? await Task.sleep(nanoseconds: 110_000_000)
            }

            var project = Project(title: Self.title(from: words, fallback: name), media: .file(stored), duration: media.duration,
                                  beats: result.beats, order: result.beats.map(\.id), openerCandidate: result.opener, note: note)
            project.burnCaptions = !words.isEmpty
            Analyzer.applyStyle(store.style, to: &project)
            store.add(project)
            projectID = project.id
            stage = .done
        } catch is CancellationError {
            cancel()
        } catch {
            self.error = error.localizedDescription
            stage = .failed
        }
    }

    private static let openers: Set<String> = ["okay", "so", "um", "uh", "well", "alright", "right", "hey", "hi", "hello", "yeah", "and", "now", "like", "basically", "guys", "everyone", "everybody"]

    /// A title from the first thing said, skipping the throat-clearing.
    static func title(from words: [Word], fallback: String?) -> String {
        let spoken = words.drop { openers.contains(Analyzer.normalize($0.text)) }
        let text = spoken.prefix(6).map(\.text).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:—-"))
        if text.count >= 8 {
            let short = text.count > 34 ? String(text.prefix(34)).trimmingCharacters(in: .whitespaces) + "…" : text
            return short.prefix(1).uppercased() + short.dropFirst()
        }
        if let fallback, !fallback.isEmpty { return (fallback as NSString).deletingPathExtension }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, h:mm a"
        return "Cut from \(formatter.string(from: Date()))"
    }
}
