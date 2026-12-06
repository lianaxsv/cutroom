import AVFoundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Brings another recording of a beat into a project: fits it to the main video's frame, finds where the speech starts
/// and ends, and transcribes it. The recording it was given is only read.
@MainActor
@Observable
final class TakeImporter {
    enum Stage { case idle, fitting, listening, transcribing }

    var stage: Stage = .idle
    /// The beat the take is for, while one is being brought in.
    var beatID: String?
    var error: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    var isWorking: Bool { stage != .idle }

    /// Shows the working state straight away, while Photos is still handing the video over.
    func prepare(beatID: String) {
        task?.cancel()
        error = nil
        self.beatID = beatID
        stage = .fitting
    }

    func fail(_ message: String) {
        task?.cancel()
        stage = .idle
        beatID = nil
        error = message
    }

    /// `source` is a recording in the temporary folder; it is removed when the take is ready or has failed.
    func start(source: URL, beatID: String, main: LoadedMedia, done: @escaping @MainActor (Take, LoadedMedia) -> Void) {
        prepare(beatID: beatID)
        task = Task {
            defer { try? FileManager.default.removeItem(at: source) }
            do {
                let (take, media) = try await Self.make(source: source, main: main) { [weak self] stage in self?.stage = stage }
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: Store.mediaFolder.appendingPathComponent(take.file))
                    return
                }
                stage = .idle
                self.beatID = nil
                done(take, media)
            } catch {
                if Task.isCancelled { return }
                fail(error.localizedDescription)
            }
        }
    }

    // MARK: Making a take

    nonisolated static func make(source: URL, main: LoadedMedia, stage: @MainActor (Stage) -> Void = { _ in }) async throws -> (Take, LoadedMedia) {
        let id = UUID().uuidString
        let file = "take-\(id).mp4"
        let destination = Store.mediaFolder.appendingPathComponent(file)
        do {
            await stage(.fitting)
            try await fit(source, to: main, output: destination)
            let media = try await Composer.load(destination)

            await stage(.listening)
            let audio = try await AudioAnalysis.analyze(media)
            defer { if let speech = audio.speechFile { try? FileManager.default.removeItem(at: speech) } }
            let range = speechRange(quiet: audio.quiet, duration: media.duration)

            await stage(.transcribing)
            var text = ""
            if let speech = audio.speechFile, !audio.isSilent {
                // A take is still usable without its words, so a failed transcription is not an error.
                let words = (try? await Transcriber.transcribe(audio: speech, duration: media.duration) { _ in }) ?? []
                text = words.map(\.text).joined(separator: " ")
            }
            return (Take(id: id, file: file, start: range.lowerBound, end: range.upperBound, text: text), media)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// The stretch of a recording between the silence before the first sound and the silence after the last, with a
    /// little room on each side so no word is clipped.
    nonisolated static func speechRange(quiet: [Analyzer.Quiet], duration: Double) -> ClosedRange<Double> {
        var start = 0.0
        var end = duration
        if let first = quiet.first, first.start <= 0.06 { start = max(0, first.end - 0.15) }
        if let last = quiet.last, last.end >= duration - 0.12, last.start > start { end = min(duration, last.start + 0.25) }
        return end - start >= 0.5 ? start...end : 0...duration
    }

    // MARK: Fitting the frame

    /// A track transform moved so the upright picture starts at the origin, and the size of that picture.
    nonisolated static func upright(_ transform: CGAffineTransform, natural: CGSize) -> (transform: CGAffineTransform, size: CGSize) {
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        return (transform.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY)),
                CGSize(width: abs(rect.width), height: abs(rect.height)))
    }

    /// Maps the take's stored pixels into the main video's stored pixels so that, shown through the main video's own
    /// rotation, the take is upright and fills the frame. Anything outside the frame is cropped evenly from both sides.
    nonisolated static func fitTransform(take: CGAffineTransform, takeNatural: CGSize, main: CGAffineTransform, mainNatural: CGSize) -> CGAffineTransform {
        let from = upright(take, natural: takeNatural)
        let to = upright(main, natural: mainNatural)
        let scale = max(to.size.width / from.size.width, to.size.height / from.size.height)
        let fill = CGAffineTransform(scaleX: scale, y: scale).concatenating(
            CGAffineTransform(translationX: (to.size.width - from.size.width * scale) / 2, y: (to.size.height - from.size.height * scale) / 2))
        return from.transform.concatenating(fill).concatenating(to.transform.inverted())
    }

    /// Writes a copy of `source` with the same frame size and rotation as the main video, so both can sit on one track.
    nonisolated static func fit(_ source: URL, to main: LoadedMedia, output: URL) async throws {
        let take = try await Composer.load(source)
        let mainNatural = try await main.videoTrack.load(.naturalSize)
        let (takeNatural, rate) = try await take.videoTrack.load(.naturalSize, .nominalFrameRate)
        let length = try await take.asset.load(.duration)

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: take.videoTrack)
        layer.setTransform(fitTransform(take: take.transform, takeNatural: takeNatural, main: main.transform, mainNatural: mainNatural), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: length)
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = mainNatural
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate >= 1 ? min(60, rate.rounded()) : 30))
        video.instructions = [instruction]

        guard let session = AVAssetExportSession(asset: take.asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaError.exportFailed("This device can’t read that recording.")
        }
        session.videoComposition = video
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .mp4
        await session.export()
        guard session.status == .completed else {
            throw MediaError.exportFailed(session.error?.localizedDescription ?? "The recording could not be prepared.")
        }
    }
}

/// The system camera, recording one video. Not available in the Simulator.
struct CameraRecorder: UIViewControllerRepresentable {
    var onFinish: (URL?) -> Void

    /// The Simulator can report a camera that records nothing, and opening it there throws, so video has to be offered too.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
            && (UIImagePickerController.availableMediaTypes(for: .camera) ?? []).contains(UTType.movie.identifier)
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (URL?) -> Void
        init(onFinish: @escaping (URL?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let recorded = info[.mediaURL] as? URL else { onFinish(nil); return }
            // The camera's own file can be cleared once the camera closes, so keep a copy first.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).\(recorded.pathExtension.isEmpty ? "mov" : recorded.pathExtension)")
            do {
                try FileManager.default.copyItem(at: recorded, to: copy)
                onFinish(copy)
            } catch {
                onFinish(nil)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
