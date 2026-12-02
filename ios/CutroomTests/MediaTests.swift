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

    /// The whole import pipeline on a real file. The Simulator has no speech recognizer, so this lands on the
    /// pauses-only path; on a device it would transcribe.
    @MainActor func testImportAddsAProjectAndBackingOutLeavesNothing() async throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "sample-caffeine", withExtension: "mp4"))
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: storeURL) }
        let store = Store(fileURL: storeURL)
        func mediaFiles() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: Store.mediaFolder.path)) ?? []) }
        func picked() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).mp4")
            try FileManager.default.copyItem(at: bundled, to: url)
            return url
        }
        // Give the Simulator the sample's transcript the way a Mac-made one is supplied (see README), so the run does not
        // stop at the speech permission prompt, which nothing can answer in a unit test.
        let sidecars = Store.documents.appendingPathComponent("SimTranscripts", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecars, withIntermediateDirectories: true)
        let transcript = try JSONEncoder().encode(SampleProject.words())
        let made = ["d527.json", "d528.json"].map { sidecars.appendingPathComponent($0) }.filter { !FileManager.default.fileExists(atPath: $0.path) }
        for url in made { try transcript.write(to: url) }
        defer { for url in made { try? FileManager.default.removeItem(at: url) } }

        let before = mediaFiles()
        let importer = ImportModel()

        // Back out straight away, then at a few later moments: nothing may be added and no copy may be left behind.
        for delay in [0.0, 0.05, 0.3, 0.8] {
            let source = try picked()
            importer.start(source: source, name: "clip.mp4", store: store)
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            importer.cancel()
            try await Task.sleep(nanoseconds: 2_500_000_000)
            XCTAssertTrue(store.projects.isEmpty, "cancelled after \(delay)s")
            XCTAssertEqual(mediaFiles(), before, "cancelled after \(delay)s")
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path) && delay > 0.3)
            try? FileManager.default.removeItem(at: source)
        }

        // Starting a second import while one runs replaces it cleanly.
        importer.start(source: try picked(), name: "first.mp4", store: store)
        try await Task.sleep(nanoseconds: 200_000_000)
        importer.start(source: try picked(), name: "second.mp4", store: store)
        for _ in 0..<150 where importer.stage != .done && importer.stage != .failed { try await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertEqual(importer.stage, .done, importer.error ?? "")
        XCTAssertEqual(store.projects.count, 1)
        let project = try XCTUnwrap(store.projects.first)
        XCTAssertEqual(importer.projectID, project.id)
        XCTAssertEqual(project.duration, 52.8, accuracy: 0.1)
        XCTAssertNotNil(project.style)
        XCTAssertNotNil(store.mediaURL(for: project))
        #if targetEnvironment(simulator)
        XCTAssertTrue(EditEngine.suggestions(in: project).contains { $0.segment.kind == .aside }, "the transcript was used")
        XCTAssertTrue(project.burnCaptions)
        #endif
        XCTAssertEqual(mediaFiles().subtracting(before).count, 1, "only the finished import keeps a copy")
        XCTAssertTrue(importer.fileLabel.hasPrefix("second.mp4"))
        let segments = project.beats.flatMap(\.segments)
        XCTAssertEqual(segments.first?.start, 0)
        XCTAssertEqual(segments.last!.end, project.duration, accuracy: 0.01)

        store.delete(project.id)
        XCTAssertEqual(mediaFiles(), before)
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

    @MainActor func testSelectedRecordingAndPausePacingReachPreviewAndExport() async throws {
        let media = try await sample()
        let originalBytes = try Data(contentsOf: media.url)
        var project = Fixture.project()
        project.alternateTakes = ["hook": "adenosine"]
        project.selectedAlternates = ["hook"]
        project.pauseRetention = ["hook": 0.5]
        // Render the selected recording only to keep the regression quick.
        project.order = ["hook", "adenosine"]
        let clips = EditEngine.clips(for: project, style: Style())
        XCTAssertEqual(clips.first?.start, 5)
        XCTAssertTrue(clips.allSatisfy { $0.rate == 1 && $0.beatID == "hook" })
        XCTAssertEqual(EditEngine.duration(of: clips), 6.85, accuracy: 0.001)
        let model = PlayerModel()
        defer { model.detach() }
        model.load(media, clips: clips)
        model.play()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertGreaterThan(model.player.currentTime().seconds, 0)
        model.pause()
        let composition = try Composer.compose(media, clips: clips)
        let videos = try await composition.loadTracks(withMediaType: .video)
        let audios = try await composition.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videos.first)
        let audio = try XCTUnwrap(audios.first)
        let videoSegments = try await video.load(.segments).filter { !$0.isEmpty }
        let audioSegments = try await audio.load(.segments).filter { !$0.isEmpty }
        XCTAssertEqual(videoSegments.count, audioSegments.count)
        for (v, a) in zip(videoSegments, audioSegments) {
            XCTAssertEqual(v.timeMapping.source.start.seconds, a.timeMapping.source.start.seconds, accuracy: 0.003)
            XCTAssertEqual(v.timeMapping.target.start.seconds, a.timeMapping.target.start.seconds, accuracy: 0.003)
            XCTAssertEqual(v.timeMapping.target.duration.seconds, v.timeMapping.source.duration.seconds, accuracy: 0.003)
        }
        let outURL = try await Exporter.export(media, clips: clips, captions: EditEngine.captionCues(for: project, style: Style()), title: "Takes and pauses") { _ in }
        defer { try? FileManager.default.removeItem(at: outURL) }
        let out = try await Composer.load(outURL)
        XCTAssertEqual(out.duration, model.duration, accuracy: 0.1)
        XCTAssertNotNil(out.audioTrack)
        XCTAssertEqual(try Data(contentsOf: media.url), originalBytes, "Export must leave the original untouched")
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


