import AVFoundation
import UIKit

/// Frames pulled from the source for storyboard cards, review cards and posters.
actor Thumbnails {
    static let shared = Thumbnails()
    private var cache: [String: UIImage] = [:]
    private var generators: [URL: AVAssetImageGenerator] = [:]

    func image(for url: URL, at time: Double, maxSide: CGFloat = 480) async -> UIImage? {
        let key = "\(url.lastPathComponent)@\(Int((time * 10).rounded()))"
        if let hit = cache[key] { return hit }
        let generator: AVAssetImageGenerator
        if let existing = generators[url] {
            generator = existing
        } else {
            generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSide, height: maxSide)
            // A nearby frame is fine and far quicker to decode than the exact one, which matters on 4K footage.
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.6, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.6, preferredTimescale: 600)
            generators[url] = generator
        }
        guard let cg = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image else { return nil }
        let image = UIImage(cgImage: cg)
        cache[key] = image
        return image
    }
}
