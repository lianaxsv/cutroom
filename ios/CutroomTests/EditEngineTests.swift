import XCTest
@testable import Cutroom

final class EditEngineTests: XCTestCase {
    let style = Style()

    func testSampleDefaultsCutFiveSuggestions() {
        let project = Fixture.project()
        // Tight pauses cut 0.5s and longer, so the 0.3s pause stays.
        XCTAssertEqual(EditEngine.cutCount(in: project, style: style), 5)
        XCTAssertEqual(EditEngine.editedDuration(of: project, style: style), 52.8 - (0.25 + 0.25 + 0.6 + 0.25 + 2.7), accuracy: 0.001)
    }

    func testSegmentsTileTheSource() {
        let project = Fixture.project()
        let segments = project.beats.flatMap(\.segments)
        XCTAssertEqual(segments.first?.start, 0)
        XCTAssertEqual(segments.last!.end, project.duration, accuracy: 0.001)
        for (a, b) in zip(segments, segments.dropFirst()) { XCTAssertEqual(a.end, b.start, accuracy: 0.001) }
    }

    func testKeepRestoresFootage() {
        var project = Fixture.project()
        let before = EditEngine.editedDuration(of: project, style: style)
        project.decisions["genetics-2"] = .keep
        XCTAssertEqual(EditEngine.editedDuration(of: project, style: style), before + 2.7, accuracy: 0.001)
        project.decisions["adenosine-2"] = .cut
        XCTAssertEqual(EditEngine.editedDuration(of: project, style: style), before + 2.7 - 0.3, accuracy: 0.001)
    }

    func testStyleChangesDefaultsButNotExplicitChoices() {
        var project = Fixture.project()
        var keepAsides = Style(); keepAsides.asides = .keep
        XCTAssertEqual(EditEngine.cutCount(in: project, style: keepAsides), 4)
        project.decisions["genetics-2"] = .cut
        XCTAssertEqual(EditEngine.cutCount(in: project, style: keepAsides), 5)
        var tightest = Style(); tightest.pauses = .tightest
        XCTAssertTrue(EditEngine.isCut(project.beat("adenosine")!.segments[2], in: project, style: tightest))
    }

    /// The cold open borrows the 10pm line. It must play exactly once whether or not the line was kept.
    func testOpenerPlaysItsLineOnce() {
        for kept in [true, false] {
            var project = Fixture.project()
            if kept { project.decisions["genetics-2"] = .keep }
            project.useOpener = true
            let clips = EditEngine.clips(for: project, style: style)
            XCTAssertTrue(clips[0].isOpener)
            XCTAssertEqual(clips[0].start, 40.2, accuracy: 0.001)
            let covering = clips.filter { $0.start < 42.9 - 0.01 && $0.end > 40.2 + 0.01 }
            XCTAssertEqual(covering.count, 1, "kept=\(kept)")
            XCTAssertEqual(EditEngine.duration(of: clips), 52.8 - (0.25 + 0.25 + 0.6 + 0.25), accuracy: 0.001)
        }
    }

    func testReorderKeepsCutsAttachedToTheirBeat() {
        var project = Fixture.project()
        let before = EditEngine.editedDuration(of: project, style: style)
        project.order = ["hook", "crash", "adenosine", "block", "genetics", "tolerance"]
        let clips = EditEngine.clips(for: project, style: style)
        XCTAssertEqual(EditEngine.duration(of: clips), before, accuracy: 0.001)
        XCTAssertEqual(clips.map(\.beatID).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }, project.order)
        // "like," (29.6–29.85) is still gone after the crash beat moved.
        XCTAssertNil(EditEngine.editTime(forSource: 29.7, in: clips))
        XCTAssertEqual(EditEngine.editTime(forSource: 25, in: clips)!, 5, accuracy: 0.001)
    }

    func testPaceShortensOnlyThatBeat() {
        var project = Fixture.project()
        let clips = EditEngine.clips(for: project, style: style)
        let block = EditEngine.beatDuration("block", in: clips), total = EditEngine.duration(of: clips)
        project.pace["block"] = 1.25
        let faster = EditEngine.clips(for: project, style: style)
        XCTAssertEqual(EditEngine.beatDuration("block", in: faster), block / 1.25, accuracy: 0.001)
        XCTAssertEqual(EditEngine.duration(of: faster), total - block + block / 1.25, accuracy: 0.001)
    }

    func testTimeMappingRoundTrips() {
        var project = Fixture.project()
        project.pace["crash"] = 1.2
        project.useOpener = true
        let clips = EditEngine.clips(for: project, style: style)
        for t in stride(from: 0.2, to: EditEngine.duration(of: clips) - 0.2, by: 1.37) {
            let source = EditEngine.sourceTime(forEdit: t, in: clips)!
            XCTAssertEqual(clips[source.index].start + (source.time - clips[source.index].start), source.time)
            XCTAssertTrue(source.time >= clips[source.index].start - 0.001 && source.time <= clips[source.index].end + 0.001)
        }
        // A cut moment jumps forward to the next thing that plays.
        let plain = EditEngine.clips(for: Fixture.project(), style: style)
        XCTAssertEqual(EditEngine.nextEditTime(fromSource: 13.95, in: plain), EditEngine.editTime(forSource: 14.15, in: plain)!, accuracy: 0.001)
    }

    func testManualCutCountsAndPlaysLikeAnyOtherCut() {
        var project = Fixture.project()
        let before = EditEngine.cutCount(in: project, style: style)
        let length = EditEngine.editedDuration(of: project, style: style)
        project.decisions["tolerance-1"] = .cut
        XCTAssertEqual(EditEngine.cutCount(in: project, style: style), before + 1)
        XCTAssertEqual(EditEngine.editedDuration(of: project, style: style), length - 2, accuracy: 0.001)
        // A line the opening has borrowed is not counted as a cut.
        project.useOpener = true
        XCTAssertEqual(EditEngine.cutCount(in: project, style: style), before)
    }

    /// The Compare overview: grouped, in plain words, and only what actually changed.
    func testOverviewGroupsWhatChanged() {
        var project = Fixture.project()
        XCTAssertEqual(EditEngine.overview(of: project, style: style).map(\.id), ["pause", "filler", "retake", "aside"])
        let fillers = EditEngine.overview(of: project, style: style).first { $0.id == "filler" }!
        XCTAssertEqual(fillers.title, "2 fillers cut")
        XCTAssertTrue(fillers.detail.contains("“um,”") && fillers.detail.contains("saves 0.5s"), fillers.detail)
        XCTAssertEqual(EditEngine.overview(of: project, style: style).first { $0.id == "pause" }?.title, "1 pause cut")

        project.decisions["genetics-2"] = .keep
        project.decisions["tolerance-1"] = .cut
        project.useOpener = true
        project.order = ["hook", "crash", "adenosine", "block", "genetics", "tolerance"]
        project.pace["block"] = 1.25
        let rows = EditEngine.overview(of: project, style: style)
        XCTAssertEqual(rows.map(\.id), ["pause", "filler", "retake", "manual", "opener", "order", "pace"])
        XCTAssertEqual(rows.first { $0.id == "manual" }?.title, "1 line you cut")
        XCTAssertEqual(rows.first { $0.id == "order" }?.detail.hasPrefix("Hook → The crash → Adenosine"), true)
        XCTAssertEqual(rows.first { $0.id == "pace" }?.detail, "Blocking the signal 1.25×")

        // Nothing changed, nothing listed.
        var untouched = Fixture.project()
        for segment in untouched.beats.flatMap(\.segments) where segment.kind != nil { untouched.decisions[segment.id] = .keep }
        XCTAssertTrue(EditEngine.overview(of: untouched, style: style).isEmpty)
    }

    func testCaptionCuesFollowTheEdit() {
        var project = Fixture.project()
        project.useOpener = true
        project.pace["hook"] = 1.25
        let clips = EditEngine.clips(for: project, style: style)
        let cues = EditEngine.captionCues(for: project, style: style)
        XCTAssertEqual(cues.first?.text.hasPrefix("That’s why"), true)
        XCTAssertFalse(cues.contains { $0.text.contains("um,") || $0.text.contains("like,") })
        for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.001) }
        XCTAssertLessThanOrEqual(cues.last!.end, EditEngine.duration(of: clips) + 0.001)
        XCTAssertTrue(cues.allSatisfy { $0.text.count <= 26 || !$0.text.contains(" ") })
    }

    // MARK: Alternate takes

    private func withTake(on beatID: String = "block") -> (Project, Take) {
        var project = Fixture.project()
        let take = Take(id: "t2", file: "take-t2.mp4", start: 0.4, end: 6.4, text: "Caffeine fits the same receptors as adenosine and blocks the signal.")
        project.takes = [beatID: [take]]
        project.activeTake = [beatID: take.id]
        return (project, take)
    }

    func testATakeReplacesItsBeat() {
        let (project, take) = withTake()
        let clips = EditEngine.clips(for: project, style: style)
        let own = clips.filter { $0.beatID == "block" }
        XCTAssertEqual(own, [Clip(beatID: "block", start: 0.4, end: 6.4, rate: 1, take: take.id)])
        // The beat's own cuts (a filler, a retake, a 0.6s pause) no longer count; the other two still do.
        XCTAssertEqual(EditEngine.cutCount(in: project, style: style), 2)
        XCTAssertFalse(EditEngine.suggestions(in: project).contains { $0.beat.id == "block" })
        XCTAssertEqual(EditEngine.beatDuration("block", in: clips), 6, accuracy: 0.001)
        XCTAssertEqual(EditEngine.editStart(ofBeat: "block", in: clips)!, 12 - 0, accuracy: 0.001)
        // Times inside the replaced beat are not in the edit, and a take's own times are not mistaken for the main video's.
        XCTAssertNil(EditEngine.editTime(forSource: 15, in: clips))
        XCTAssertEqual(EditEngine.editTime(forSource: 1, in: clips)!, 1, accuracy: 0.001)
        XCTAssertEqual(EditEngine.nextEditTime(fromSource: 15, in: clips), EditEngine.editStart(ofBeat: "crash", in: clips)!, accuracy: 0.001)
        XCTAssertTrue(EditEngine.overview(of: project, style: style).contains { $0.id == "takes" && $0.detail == "Blocking the signal" })
    }

    func testATakeKeepsItsBeatsPlaceAndSpeed() {
        var (project, take) = withTake()
        project.order = ["block", "hook", "adenosine", "crash", "genetics", "tolerance"]
        project.pace["block"] = 1.5
        let clips = EditEngine.clips(for: project, style: style)
        XCTAssertEqual(clips.first, Clip(beatID: "block", start: 0.4, end: 6.4, rate: 1.5, take: take.id))
        XCTAssertEqual(clips.first!.duration, 4, accuracy: 0.001)
        XCTAssertEqual(EditEngine.editStart(ofBeat: "hook", in: clips)!, 4, accuracy: 0.001)
    }

    func testGoingBackToTheOriginalRestoresTheBeat() {
        var (project, _) = withTake()
        project.activeTake = nil
        XCTAssertEqual(EditEngine.clips(for: project, style: style), EditEngine.clips(for: Fixture.project(), style: style))
        XCTAssertEqual(EditEngine.cutCount(in: project, style: style), 5)
    }

    func testCaptionsUseTheTakesWords() {
        let (project, _) = withTake()
        let clips = EditEngine.clips(for: project, style: style)
        let cues = EditEngine.captionCues(for: project, style: style)
        let from = EditEngine.editStart(ofBeat: "block", in: clips)!
        let inTake = cues.filter { $0.start >= from - 0.001 && $0.end <= from + 6 + 0.001 }
        XCTAssertEqual(inTake.map(\.text).joined(separator: " "), "Caffeine fits the same receptors as adenosine and blocks the signal.")
        XCTAssertFalse(cues.contains { $0.text.contains("structurally") }, "the replaced beat's own lines are not captioned")
        for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.001) }
    }

    func testColdOpenIsOffWhileItsBeatPlaysAnotherTake() {
        var (project, _) = withTake(on: "genetics")
        project.useOpener = true
        XCTAssertNil(EditEngine.opener(in: project))
        XCTAssertFalse(EditEngine.clips(for: project, style: style).contains { $0.isOpener })
        project.activeTake = nil
        XCTAssertNotNil(EditEngine.opener(in: project))
    }

    func testProjectsSavedBeforeTakesStillOpen() throws {
        let data = try JSONEncoder().encode(Fixture.project())
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("activeTake") || text.contains("\"takes\""))
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertTrue(back.takes(for: "block").isEmpty)
        let (project, take) = withTake()
        let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(again.take(inUseFor: "block"), take)
    }

    @MainActor
    func testStoreAddsSwitchesAndDeletesTakes() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("takes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Store(fileURL: url)
        let project = Fixture.project()
        store.add(project)
        let second = Take(id: "t2", file: "take-t2.mp4", start: 0, end: 5, text: "second")
        let third = Take(id: "t3", file: "take-t3.mp4", start: 0, end: 4, text: "third")
        store.addTake(second, to: "block", in: project.id)
        XCTAssertEqual(store.project(project.id)?.take(inUseFor: "block"), second, "a new take goes straight into the edit")
        store.addTake(third, to: "block", in: project.id)
        XCTAssertEqual(store.project(project.id)?.take(inUseFor: "block"), third)
        store.useTake(second.id, for: "block", in: project.id)
        XCTAssertEqual(store.project(project.id)?.take(inUseFor: "block"), second)
        store.useTake(nil, for: "block", in: project.id)
        XCTAssertNil(store.project(project.id)?.take(inUseFor: "block"))
        XCTAssertEqual(store.project(project.id)?.takes(for: "block").count, 2, "the takes stay available")
        store.useTake(third.id, for: "block", in: project.id)
        store.deleteTake(third.id, from: "block", in: project.id)
        XCTAssertNil(store.project(project.id)?.take(inUseFor: "block"), "deleting the take in use goes back to the original")
        XCTAssertEqual(store.project(project.id)?.takes(for: "block"), [second])
    }

    func testTakeIsTrimmedToTheSpeech() {
        let quiet = [Analyzer.Quiet(start: 0, end: 1.1), Analyzer.Quiet(start: 3, end: 3.4), Analyzer.Quiet(start: 7.2, end: 8)]
        let range = TakeImporter.speechRange(quiet: quiet, duration: 8)
        XCTAssertEqual(range.lowerBound, 0.95, accuracy: 0.001)
        XCTAssertEqual(range.upperBound, 7.45, accuracy: 0.001)
        XCTAssertEqual(TakeImporter.speechRange(quiet: [], duration: 5), 0...5)
        // A recording that is nearly all silence is kept whole rather than trimmed to nothing.
        XCTAssertEqual(TakeImporter.speechRange(quiet: [Analyzer.Quiet(start: 0, end: 2.9)], duration: 3), 0...3)
    }

    func testFitTurnsAPhoneRecordingUprightAndFillsTheFrame() {
        // The camera stores portrait video on its side, 1920×1080 with a quarter turn. The main video is 720×1280, upright.
        let camera = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let fit = TakeImporter.fitTransform(take: camera, takeNatural: CGSize(width: 1920, height: 1080), main: .identity, mainNatural: CGSize(width: 720, height: 1280))
        let frame = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(fit)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.01); XCTAssertEqual(frame.minY, 0, accuracy: 0.01)
        XCTAssertEqual(frame.width, 720, accuracy: 0.01); XCTAssertEqual(frame.height, 1280, accuracy: 0.01)
        // The stored top-left corner is the upright picture's top-right.
        let corner = CGPoint.zero.applying(fit)
        XCTAssertEqual(corner.x, 720, accuracy: 0.01); XCTAssertEqual(corner.y, 0, accuracy: 0.01)

        // A landscape take into a portrait video is cropped evenly at the sides, not squashed.
        let wide = TakeImporter.fitTransform(take: .identity, takeNatural: CGSize(width: 1920, height: 1080), main: .identity, mainNatural: CGSize(width: 720, height: 1280))
        let covered = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(wide)
        XCTAssertEqual(covered.height, 1280, accuracy: 0.01)
        XCTAssertEqual(covered.midX, 360, accuracy: 0.01)
        XCTAssertEqual(wide.a, wide.d, accuracy: 0.0001)

        // A main video that is itself stored on its side gets the take in that same layout.
        let both = TakeImporter.fitTransform(take: camera, takeNatural: CGSize(width: 1920, height: 1080), main: camera, mainNatural: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(both.a, 1, accuracy: 0.0001); XCTAssertEqual(both.d, 1, accuracy: 0.0001)
        XCTAssertEqual(both.tx, 0, accuracy: 0.01); XCTAssertEqual(both.ty, 0, accuracy: 0.01)
    }
}
