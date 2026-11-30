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

    func testManualCutAndChangesList() {
        var project = Fixture.project()
        project.decisions["tolerance-1"] = .cut
        project.order = ["hook", "genetics", "adenosine", "block", "crash", "tolerance"]
        project.pace["block"] = 1.1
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
}
