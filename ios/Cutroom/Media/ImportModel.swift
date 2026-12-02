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

    /// Shows the import screen straight away while Photos hands the video over, which can take a while for a large or
    /// iCloud-only file.
    func prepare() {
        cancel()
        reset(label: "Video")
    }

    func start(source: URL, name: String?, store: Store) {
        cancel()
        reset(label: name ?? "Video")
        task = Task { await run(source: source, name: name, store: store) }
    }

    /// Reports a video that could not be handed over at all.
    func fail(_ message: String) {
        cancel()
        error = message
        stage = .failed
    }

    /// Stops an import that hasn't finished and removes its copy of the video.
    func cancel() {
        task?.cancel()
        task = nil
        if projectID == nil, let storedName {
            try? FileManager.default.removeItem(at: Store.mediaFolder.appendingPathComponent(storedName))
        }
        storedName = nil
    }

    private func reset(label: String) {
        stage = .copying; transcribeProgress = 0; beatsFound = 0; error = nil; note = nil; projectID = nil; mediaURL = nil; fileLabel = label
    }

    private func run(source: URL, name: String?, store: Store) async {
        // A cancelled run keeps going until its next await returns. It must not touch the screen or the library after that,
        // because a newer import may already be using this model.
        let stored = "\(UUID().uuidString).\(source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased())"
        let destination = Store.mediaFolder.appendingPathComponent(stored)
        var speechFile: URL?
        do {
            // 1. Keep our own copy. The original in Photos or Files is never touched.
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            // A file the picker already copied into our temporary folder is moved, not copied a second time.
            let ours = source.path.hasPrefix(FileManager.default.temporaryDirectory.path)
            try await Task.detached {
                if ours { try FileManager.default.moveItem(at: source, to: destination) } else { try FileManager.default.copyItem(at: source, to: destination) }
            }.value
            try Task.checkCancellation()
            storedName = stored

            let media = try await Composer.load(destination)
            try Task.checkCancellation()
            mediaURL = destination
            let size = "\(Int(media.displaySize.width))×\(Int(media.displaySize.height))"
            fileLabel = [name ?? "Video", media.duration.clock, size].joined(separator: " · ")

            // 2. Measure the silences and pull out the audio for speech recognition.
            stage = .listening
            let audio = try await AudioAnalysis.analyze(media)
            speechFile = audio.speechFile
            try Task.checkCancellation()

            // 3. Transcribe on the device.
            stage = .transcribing
            var words: [Word] = []
            var missing: String?
            if let speech = audio.speechFile, !audio.isSilent {
                do {
                    words = try await Transcriber.transcribe(audio: speech, duration: media.duration) { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.storedName == stored else { return }
                            self.transcribeProgress = max(self.transcribeProgress, value)
                        }
                    }
                } catch {
                    let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                    missing = reason + ". Pauses were still marked from the audio."
                }
            } else {
                missing = media.audioTrack == nil ? "This video has no sound, so there is nothing to transcribe." : "The audio is silent, so there is nothing to transcribe."
            }
            if let speech = speechFile { try? FileManager.default.removeItem(at: speech) }
            speechFile = nil
            try Task.checkCancellation()
            note = missing
            transcribeProgress = 1

            // 4. Beats and suggested cuts.
            stage = .marking
            let result = Analyzer.analyze(words: words, duration: media.duration, quiet: audio.quiet)
            for count in 1...max(1, result.beats.count) {
                beatsFound = count
                try await Task.sleep(nanoseconds: 110_000_000)
            }

            var project = Project(title: Self.title(from: words, fallback: name), media: .file(stored), duration: media.duration,
                                  beats: result.beats, order: result.beats.map(\.id), openerCandidate: result.opener, note: note)
            // Captions start off: a video that already has captions on it would get a second set on top.
            project.burnCaptions = false
            Analyzer.applyStyle(store.style, to: &project)
            store.add(project)
            projectID = project.id
            stage = .done
        } catch {
            if let speechFile { try? FileManager.default.removeItem(at: speechFile) }
            if Task.isCancelled || error is CancellationError {
                // Backed out, or replaced by a newer import: remove this run's copy and say nothing.
                try? FileManager.default.removeItem(at: destination)
                return
            }
            try? FileManager.default.removeItem(at: destination)
            if storedName == stored { storedName = nil }
            self.error = error.localizedDescription
            stage = .failed
        }
    }

    private static let openers: Set<String> = ["okay", "so", "um", "uh", "well", "alright", "right", "hey", "hi", "hello", "yeah", "and", "now", "like", "basically", "guys", "everyone", "everybody"]

    /// A title from the first thing said, skipping the throat-clearing.
    private static let dangling: Set<String> = ["of", "the", "a", "an", "and", "or", "but", "to", "in", "on", "at", "for", "with", "by", "from", "into", "about", "behind", "is", "are", "that", "so"]

    static func title(from words: [Word], fallback: String?) -> String {
        let spoken = words.drop { openers.contains(Analyzer.normalize($0.text)) }
        // Six words, minus any left hanging at the end ("…the science of").
        var lead = Array(spoken.prefix(6))
        while lead.count > 2, let last = lead.last, dangling.contains(Analyzer.normalize(last.text)) { lead.removeLast() }
        let text = lead.map(\.text).joined(separator: " ")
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
