import AVFoundation
import UIKit

/// A source video with the track details the editor needs, loaded once.
struct LoadedMedia {
    let url: URL
    let asset: AVURLAsset
    let videoTrack: AVAssetTrack
    let audioTrack: AVAssetTrack?
    let duration: Double
    let videoRange: CMTimeRange
    let audioRange: CMTimeRange?
    let transform: CGAffineTransform
    /// Size as displayed, after the track's rotation.
    let displaySize: CGSize

    var isPortrait: Bool { displaySize.height >= displaySize.width }
}

enum MediaError: LocalizedError {
    case noVideoTrack
    case nothingToPlay
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "This file has no video track."
        case .nothingToPlay: return "Every part of this video is cut. Restore something first."
        case .exportFailed(let reason): return "Export failed. \(reason)"
        }
    }
}

enum Composer {
    static let timescale: CMTimeScale = 600

    static func load(_ url: URL) async throws -> LoadedMedia {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideoTrack }
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        let (size, transform, videoRange) = try await video.load(.naturalSize, .preferredTransform, .timeRange)
        let audioRange = try await audio?.load(.timeRange)
        let duration = try await asset.load(.duration).seconds
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        return LoadedMedia(url: url, asset: asset, videoTrack: video, audioTrack: audio,
                           duration: duration.isFinite && duration > 0 ? duration : videoRange.duration.seconds,
                           videoRange: videoRange, audioRange: audioRange, transform: transform,
                           displaySize: CGSize(width: abs(rect.width), height: abs(rect.height)))
    }

    /// Builds the edit as a composition: clips in order, each at its beat's speed. The source file is only read.
    static func compose(_ media: LoadedMedia, clips: [Clip]) throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MediaError.noVideoTrack
        }
        video.preferredTransform = media.transform
        let audio = media.audioTrack == nil ? nil : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        // Join pieces that are continuous in the source so playback has no needless seams.
        var merged: [Clip] = []
        for clip in clips {
            if let last = merged.last, abs(last.end - clip.start) < 0.001, abs(last.rate - clip.rate) < 0.001 {
                merged[merged.count - 1].end = clip.end
            } else {
                merged.append(clip)
            }
        }

        var cursor = CMTime.zero
        for clip in merged {
            let wanted = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: timescale),
                                     end: CMTime(seconds: clip.end, preferredTimescale: timescale))
            let videoPart = wanted.intersection(media.videoRange)
            guard videoPart.duration > .zero else { continue }
            try video.insertTimeRange(videoPart, of: media.videoTrack, at: cursor)
            if let audio, let source = media.audioTrack, let range = media.audioRange {
                let audioPart = videoPart.intersection(range)
                if audioPart.duration > .zero {
                    try audio.insertTimeRange(audioPart, of: source, at: cursor + (audioPart.start - videoPart.start))
                }
            }
            var length = videoPart.duration
            if abs(clip.rate - 1) > 0.001 {
                let scaled = CMTimeMultiplyByFloat64(length, multiplier: 1 / clip.rate)
                composition.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: scaled)
                length = scaled
            }
            cursor = cursor + length
        }
        guard cursor > .zero else { throw MediaError.nothingToPlay }
        return composition
    }
}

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
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
            generators[url] = generator
        }
        guard let cg = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image else { return nil }
        let image = UIImage(cgImage: cg)
        cache[key] = image
        return image
    }
}
