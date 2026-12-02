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
        project.pauseRetention = ["block": 0.5]
        let faster = EditEngine.clips(for: project, style: style)
        XCTAssertEqual(EditEngine.beatDuration("block", in: faster), block + 0.3, accuracy: 0.001)
        XCTAssertEqual(EditEngine.duration(of: faster), total + 0.3, accuracy: 0.001)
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

    func testManualCutAndChangesList() {
        var project = Fixture.project()
        project.decisions["tolerance-1"] = .cut
        project.order = ["hook", "genetics", "adenosine", "block", "crash", "tolerance"]
        project.pauseRetention = ["block": 0.25]
        project.useOpener = true
        let changes = EditEngine.changes(in: project, style: style)
        XCTAssertTrue(changes.contains { $0.id == "tolerance-1" && $0.isOn && $0.tag == "Your cut" })
        XCTAssertTrue(changes.contains { $0.id == "genetics-2" && !$0.canToggle })
        XCTAssertTrue(changes.contains { $0.id == "order" })
        XCTAssertTrue(changes.contains { $0.id == "pace" })
        XCTAssertTrue(changes.contains { $0.id == "opener" && $0.isOn })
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

    func testPauseGraphPreservesSpeechAndExplicitReviewWins() {
        var project = Fixture.project()
        project.pauseRetention = ["block": 0.5]
        let clips = EditEngine.clips(for: project, style: style)
        XCTAssertTrue(clips.allSatisfy { $0.rate == 1 })
        XCTAssertNotNil(EditEngine.editTime(forSource: 20.3, in: clips))
        XCTAssertNil(EditEngine.editTime(forSource: 20.6, in: clips))
        let speech = project.beat("block")!.segments.filter { $0.kind == nil }
        for segment in speech {
            let start = EditEngine.editTime(forSource: segment.start + 0.001, in: clips)!
            let end = EditEngine.editTime(forSource: segment.end - 0.001, in: clips)!
            XCTAssertEqual(end - start, segment.duration - 0.002, accuracy: 0.001)
        }
        project.decisions["block-5"] = .keep
        XCTAssertNotNil(EditEngine.editTime(forSource: 20.7, in: EditEngine.clips(for: project, style: style)))
        project.decisions["block-5"] = .cut
        XCTAssertNil(EditEngine.editTime(forSource: 20.3, in: EditEngine.clips(for: project, style: style)))
        project.decisions["block-5"] = nil
        project.pauseRetention = ["block": 1]
        let preserved = EditEngine.editedDuration(of: project, style: style)
        project.pauseRetention = ["block": 0]
        XCTAssertEqual(preserved - EditEngine.editedDuration(of: project, style: style), 0.6, accuracy: 0.001)
    }

    @MainActor func testRecordedTakesSwitchPersistAndRestore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Store(fileURL: url)
        let original = Fixture.project()
        store.add(original)
        store.linkTake("crash", to: "block", in: original.id)
        var project = store.project(original.id)!
        XCTAssertEqual(project.orderedBeats.count, 5)
        XCTAssertFalse(project.activeOrder.contains("crash"))
        XCTAssertNotNil(EditEngine.editTime(forSource: 12.5, in: EditEngine.clips(for: project, style: style)))
        XCTAssertNil(EditEngine.editTime(forSource: 26, in: EditEngine.clips(for: project, style: style)))
        store.selectTake(true, beat: "block", in: original.id)
        store.move(beat: "block", to: 0, in: original.id)
        store.saveNow()
        project = Store(fileURL: url).project(original.id)!
        let clips = EditEngine.clips(for: project, style: style)
        XCTAssertEqual(clips.first?.beatID, "block")
        XCTAssertEqual(clips.first?.start, 25)
        XCTAssertEqual(project.orderedBeats.first?.segments, original.beat("crash")?.segments)
        XCTAssertNil(EditEngine.editTime(forSource: 12.5, in: clips))
        XCTAssertEqual(clips.filter { $0.start <= 26 && $0.end > 26 }.count, 1)
        let captions = EditEngine.captionCues(for: project, style: style)
        XCTAssertTrue(captions.first?.text.hasPrefix("When it wears off") == true)
        XCTAssertFalse(captions.contains { $0.text.contains("structurally") })
        store.selectTake(false, beat: "block", in: original.id)
        XCTAssertNotNil(EditEngine.editTime(forSource: 12.5, in: EditEngine.clips(for: store.project(original.id)!, style: style)))
        store.unlinkTake("block", in: original.id)
        XCTAssertEqual(store.project(original.id)?.orderedBeats.count, 6)
        XCTAssertEqual(store.project(original.id)?.beats, original.beats)
    }

    func testLegacyProjectDecodesAndNoLongerSpeedsSpeech() throws {
        var old = Fixture.project()
        old.pace["block"] = 1.5
        let data = try JSONEncoder().encode(old)
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "pauseRetention")
        json.removeValue(forKey: "alternateTakes")
        json.removeValue(forKey: "selectedAlternates")
        let restored = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(EditEngine.clips(for: restored, style: style).allSatisfy { $0.rate == 1 })
        XCTAssertEqual(restored.orderedBeats.count, old.beats.count)
    }
}
