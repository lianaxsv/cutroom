import AVFoundation
import CoreImage
import Photos
import UIKit

/// Renders the edit to a real MP4, with captions burned in when asked.
enum Exporter {
    static func export(_ media: LoadedMedia, takes: [String: LoadedMedia] = [:], clips: [Clip], captions: [EditEngine.Cue], title: String,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let composition = try Composer.compose(media, takes: takes, clips: clips)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaError.exportFailed("This device can’t encode the video.")
        }
        session.audioTimePitchAlgorithm = .spectral
        session.shouldOptimizeForNetworkUse = true

        if !captions.isEmpty {
            // Each caption line is drawn once, then laid over the frames it covers.
            let overlays = captionOverlays(captions, size: media.displaySize)
            let video = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
                let time = request.compositionTime.seconds
                var frame = request.sourceImage
                if let hit = overlays.first(where: { time >= $0.start && time < $0.end }) {
                    let extent = frame.extent
                    let x = extent.minX + (extent.width - hit.image.extent.width) / 2
                    let y = extent.minY + extent.height * 0.30 - hit.image.extent.height
                    frame = hit.image.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())).composited(over: frame)
                }
                request.finish(with: frame, context: nil)
            }
            session.videoComposition = video
        } else {
            // Always render through a video composition. Without one, a re-timed beat with footage after it makes the
            // encoder fail (error -16364), so a single Pacing change would break export.
            session.videoComposition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: composition)
        }

        let safe = title.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
            .trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "cutroom" : safe)-\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        session.outputFileType = .mp4

        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { ticker.cancel() }

        await session.export()
        switch session.status {
        case .completed:
            await progress(1)
            return url
        case .cancelled:
            throw CancellationError()
        default:
            throw MediaError.exportFailed(session.error?.localizedDescription ?? "Unknown error.")
        }
    }

    struct CaptionOverlay: @unchecked Sendable {
        var start: Double
        var end: Double
        var image: CIImage
    }

    /// White text on a dark rounded box, sized for the video's pixels.
    static func captionOverlays(_ cues: [EditEngine.Cue], size: CGSize) -> [CaptionOverlay] {
        let fontSize = (min(size.width, size.height) * 0.062).rounded()
        let font = UIFont(name: "FunnelDisplay-Bold", size: fontSize) ?? UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let maxWidth = size.width * 0.86
        let padX = fontSize * 0.5, padY = fontSize * 0.28
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false

        return cues.filter { $0.end - $0.start > 0.03 }.compactMap { cue in
            let string = NSAttributedString(string: cue.text, attributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: paragraph])
            let bounds = string.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let text = CGSize(width: ceil(bounds.width) + 2, height: ceil(bounds.height) + 2)
            let box = CGSize(width: text.width + padX * 2, height: text.height + padY * 2)
            let image = UIGraphicsImageRenderer(size: box, format: format).image { _ in
                UIColor(white: 0, alpha: 0.62).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: fontSize * 0.35).fill()
                string.draw(with: CGRect(x: padX, y: padY, width: text.width, height: text.height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
            guard let cg = image.cgImage else { return nil }
            return CaptionOverlay(start: cue.start, end: cue.end, image: CIImage(cgImage: cg))
        }
    }

    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaError.exportFailed("cutroom isn’t allowed to add to Photos. Turn it on in Settings, or use Share instead.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
