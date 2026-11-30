import AVFoundation
import XCTest
@testable import Cutroom

/// These run against the bundled sample video: real decoding, composing and encoding.
final class MediaTests: XCTestCase {
    private func sample() async throws -> LoadedMedia {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "sample-caffeine", withExtension: "mp4"))
        return try await Composer.load(url)
    }

    func testCompositionLengthMatchesTheEditModel() async throws {
        let media = try await sample()
        XCTAssertEqual(media.duration, 52.8, accuracy: 0.1)
        XCTAssertTrue(media.isPortrait)
        var project = Fixture.project()
        project.useOpener = true
        project.order = ["hook", "crash", "adenosine", "block", "genetics", "tolerance"]
        project.pace["block"] = 1.25
        project.pace["genetics"] = 0.8
        let clips = EditEngine.clips(for: project, style: Style())
        let composition = try Composer.compose(media, clips: clips)
        let length = try await composition.load(.duration).seconds
        XCTAssertEqual(length, EditEngine.duration(of: clips), accuracy: 0.08)
        let audio = try await composition.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
    }

    func testEverythingCutIsAnError() async throws {
        let media = try await sample()
        XCTAssertThrowsError(try Composer.compose(media, clips: []))
    }

    func testAudioAnalysisFindsTheRealPauses() async throws {
        let media = try await sample()
        let result = try await AudioAnalysis.analyze(media)
        XCTAssertFalse(result.isSilent)
        let speech = try XCTUnwrap(result.speechFile)
        let size = try FileManager.default.attributesOfItem(atPath: speech.path)[.size] as! Int
        XCTAssertEqual(Double(size), 52.75 * 16000 * 2, accuracy: 16000)
        // The reel has music under the voice, so only the clearest gaps register. One sits at about 10.3–10.6.
        XCTAssertTrue(result.quiet.contains { $0.start < 10.5 && $0.end > 10.45 }, "quiet: \(result.quiet)")
        XCTAssertTrue(result.quiet.allSatisfy { $0.duration >= AudioAnalysis.minQuiet - 0.001 && $0.end <= media.duration + 0.01 })
        try? FileManager.default.removeItem(at: speech)
    }

    func testExportWritesAPlayableFileWithCaptions() async throws {
        let media = try await sample()
        var project = Fixture.project()
        project.useOpener = true
        project.pace["hook"] = 1.25
        // Keep the test quick: only the first two beats.
        for beat in project.beats.dropFirst(2) { for segment in beat.segments where !EditEngine.isBorrowed(segment, in: project) { project.decisions[segment.id] = .cut } }
        let clips = EditEngine.clips(for: project, style: Style())
        let cues = EditEngine.captionCues(for: project, style: Style())
        XCTAssertFalse(cues.isEmpty)
        let url = try await Exporter.export(media, clips: clips, captions: cues, title: "Test: export!") { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let out = try await Composer.load(url)
        XCTAssertEqual(out.duration, EditEngine.duration(of: clips), accuracy: 0.15)
        XCTAssertNotNil(out.audioTrack)
        XCTAssertTrue(out.isPortrait)
        XCTAssertEqual(out.displaySize.width, 540, accuracy: 2)

        // A caption box (dark, near 70% down) is burned into a frame where a cue is showing.
        let cue = cues[1]
        let generator = AVAssetImageGenerator(asset: out.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: (cue.start + cue.end) / 2, preferredTimescale: 600)).image
        let plain = try await AVAssetImageGenerator(asset: media.asset).image(at: CMTime(seconds: 41, preferredTimescale: 600)).image
        XCTAssertGreaterThan(Self.whiteFraction(frame), Self.whiteFraction(plain) + 0.002)
        if let data = UIImage(cgImage: frame).pngData() {
            let shot = FileManager.default.temporaryDirectory.appendingPathComponent("cutroom-caption-frame.png")
            try? data.write(to: shot)
            print("CAPTION_FRAME \(shot.path)")
        }
    }

    @MainActor func testScrubbingHearItRestoresEditedComposition() async throws {
        let media = try await sample()
        let clips = [Clip(beatID: "second", start: 12, end: 16, rate: 0.75),
                     Clip(beatID: "first", start: 1, end: 4, rate: 1.5)]
        let model = PlayerModel()
        defer { model.detach() }
        model.load(media, clips: clips)
        let editedItem = try XCTUnwrap(model.player.currentItem)
        model.preview(source: 20...23)
        XCTAssertTrue(model.isPreviewing)
        XCTAssertFalse(model.player.currentItem === editedItem)
        model.seek(to: 2)
        XCTAssertFalse(model.isPreviewing)
        XCTAssertTrue(model.player.currentItem === editedItem)
        XCTAssertEqual(model.time, 2, accuracy: 0.01)
        XCTAssertEqual(model.sourceTime, 13.5, accuracy: 0.01)
        XCTAssertEqual(model.duration, 4 / 0.75 + 3 / 1.5, accuracy: 0.01)
        model.play()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(model.player.currentItem === editedItem)
        XCTAssertGreaterThan(model.player.currentTime().seconds, 2)
    }

    @MainActor func testPauseAndEditDuringHearItRestoreCorrectItems() async throws {
        let media = try await sample()
        let model = PlayerModel()
        defer { model.detach() }
        model.load(media, clips: [Clip(beatID: "a", start: 5, end: 10, rate: 1)])
        let first = try XCTUnwrap(model.player.currentItem)
        model.preview(source: 20...22)
        model.pause()
        XCTAssertTrue(model.player.currentItem === first)
        XCTAssertFalse(model.isPreviewing)
        model.preview(source: 20...22)
        let changed = [Clip(beatID: "b", start: 10, end: 13, rate: 1.5)]
        model.load(media, clips: changed)
        XCTAssertFalse(model.isPreviewing)
        XCTAssertEqual(model.clips, changed)
        XCTAssertTrue(model.player.currentItem?.asset is AVComposition)
        XCTAssertEqual(model.duration, 2, accuracy: 0.01)
        XCTAssertTrue(model.isPlaying)
        model.pause()
        model.load(media, clips: [])
        model.preview(source: 20...22)
        model.seek(to: 1)
        XCTAssertFalse(model.isPreviewing)
        XCTAssertNil(model.player.currentItem, "An empty edit must not restore an obsolete composition")
    }

    /// Share of near-white pixels in the caption band.
    private static func whiteFraction(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var white = 0, total = 0
        for y in Int(Double(h) * 0.66)..<Int(Double(h) * 0.84) {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if pixels[i] > 245 && pixels[i + 1] > 245 && pixels[i + 2] > 245 { white += 1 }
                total += 1
            }
        }
        return Double(white) / Double(total)
    }
}

