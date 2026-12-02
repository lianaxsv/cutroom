import XCTest
@testable import Cutroom

final class AnalyzerTests: XCTestCase {
    /// Builds evenly spoken words, with "|0.8" meaning a gap of that many seconds before the next word.
    private func words(_ script: String, pace: Double = 0.3) -> (words: [Word], duration: Double) {
        var t = 0.2
        var out: [Word] = []
        for token in script.split(separator: " ") {
            if token.hasPrefix("|") { t += Double(token.dropFirst())!; continue }
            out.append(Word(text: String(token), start: t, end: t + pace * 0.8))
            t += pace
        }
        return (out, t + 0.2)
    }

    private func check(_ result: Analyzer.Result, duration: Double, file: StaticString = #filePath, line: UInt = #line) {
        let segments = result.beats.flatMap(\.segments)
        XCTAssertEqual(segments.first!.start, 0, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(segments.last!.end, duration, accuracy: 0.0001, file: file, line: line)
        for (a, b) in zip(segments, segments.dropFirst()) {
            XCTAssertEqual(a.end, b.start, accuracy: 0.0001, "gap after \(a.id)", file: file, line: line)
            XCTAssertGreaterThan(a.duration, 0, file: file, line: line)
        }
        XCTAssertEqual(Set(segments.map(\.id)).count, segments.count, file: file, line: line)
    }

    func testFindsEachKindOfCut() {
        let (w, d) = words("Coffee blocks a signal in your brain. Your brain keeps your brain keeps making it. |0.9 It builds up, um, all day long. By the way my roommate drinks six cups. So the crash feels worse later.")
        let result = Analyzer.analyze(words: w, duration: d)
        check(result, duration: d)
        let cuts = result.beats.flatMap(\.segments).filter { $0.kind != nil }
        XCTAssertTrue(cuts.contains { $0.kind == .retake && $0.text == "Your brain keeps" })
        XCTAssertTrue(cuts.contains { $0.kind == .filler && $0.text == "um," })
        XCTAssertTrue(cuts.contains { $0.kind == .aside && $0.text.hasPrefix("By the way") && $0.text.hasSuffix("cups.") })
        let pause = cuts.first { $0.kind == .pause }
        XCTAssertNotNil(pause)
        XCTAssertEqual(pause!.duration, 0.9 + 0.06 - 0.12, accuracy: 0.05)
    }

    func testOrdinaryLikeIsLeftAlone() {
        let (w, d) = words("I like coffee and it tastes like chocolate. It was, like, really strong today.")
        let fillers = Analyzer.analyze(words: w, duration: d).beats.flatMap(\.segments).filter { $0.kind == .filler }
        XCTAssertEqual(fillers.map(\.text), ["like,"])
        // The recognizer often drops the commas.
        let (w2, d2) = words("It was like really surprising to me. It looks like a normal cup.")
        XCTAssertEqual(Analyzer.analyze(words: w2, duration: d2).beats.flatMap(\.segments).filter { $0.kind == .filler }.map(\.text), ["like"])
    }

    func testRestartWrittenAsOrdinalIsARetake() {
        let (w, d) = words("First I, 1st I write down everything that is due. Then I rest for a while.")
        let retakes = Analyzer.analyze(words: w, duration: d).beats.flatMap(\.segments).filter { $0.kind == .retake }
        XCTAssertEqual(retakes.map(\.text), ["First I,"])
    }

    func testClosingLineIsNeverAnAside() {
        let (w, d) = words("Planning takes ten minutes every week. By the way my roommate taught me this. That's why I never skip the Sunday planning now.")
        let asides = Analyzer.analyze(words: w, duration: d).beats.flatMap(\.segments).filter { $0.kind == .aside }
        XCTAssertEqual(asides.count, 1)
        XCTAssertTrue(asides[0].text.hasPrefix("By the way"))
    }

    @MainActor func testTitleSkipsThroatClearing() {
        let (w, _) = words("Okay, so, um, today I want to show you how I plan my week.")
        XCTAssertEqual(ImportModel.title(from: w, fallback: nil), "Today I want to show you")
        XCTAssertEqual(ImportModel.title(from: [], fallback: "IMG_0429.MOV"), "IMG_0429")
        let (hanging, _) = words("Let's break down the science of autumn leaves.")
        XCTAssertEqual(ImportModel.title(from: hanging, fallback: nil), "Let's break down the science")
    }

    func testLongSentencesSplitAtCommas() {
        let (w, d) = words("Your brain keeps producing adenosine, but you stop feeling it so caffeine does not give you energy, it removes the signal telling you that you are tired.")
        let result = Analyzer.analyze(words: w, duration: d)
        check(result, duration: d)
        XCTAssertEqual(result.beats.flatMap(\.segments).filter { $0.kind == nil }.count, 3)
    }

    /// The bundled project is real pipeline output: check it has what the demo relies on.
    func testSampleProjectIsAnalyzedFromItsRealTranscript() async throws {
        let built = await SampleProject.build()
        let project = try XCTUnwrap(built)
        check(Analyzer.Result(beats: project.beats, opener: project.openerCandidate), duration: project.duration)
        XCTAssertGreaterThanOrEqual(project.beats.count, 4)
        XCTAssertEqual(SampleProject.words().count, 209)
        let cuts = EditEngine.suggestions(in: project).map(\.segment)
        XCTAssertTrue(cuts.contains { $0.kind == .aside && $0.text.contains("10 PM") })
        XCTAssertGreaterThanOrEqual(cuts.filter { $0.kind == .pause }.count, 2)
        XCTAssertEqual(project.openerCandidate?.text.contains("espresso"), true)
        XCTAssertLessThan(EditEngine.editedDuration(of: project, style: Style()), project.duration - 2)
    }

    func testMeasuredSilenceBeatsWordTimings() {
        // Word timings show no gap, but the audio is silent from 1.0 to 1.8.
        let w = [Word(text: "Hello", start: 0.1, end: 1.4), Word(text: "there.", start: 1.4, end: 2.2)]
        let result = Analyzer.analyze(words: w, duration: 2.5, quiet: [Analyzer.Quiet(start: 1.0, end: 1.8)])
        check(result, duration: 2.5)
        let pause = result.beats.flatMap(\.segments).first { $0.kind == .pause }!
        XCTAssertEqual(pause.start, 1.05, accuracy: 0.001)
        XCTAssertEqual(pause.end, 1.75, accuracy: 0.001)
    }

    func testLongTalkSplitsIntoBeatsWithAnOpener() {
        var script = ""
        for i in 0..<12 { script += "This is sentence number \(i) about caffeine and adenosine receptors today. " }
        script += "That's why some people drink espresso at 10pm. And then the video keeps going for a little while longer."
        let (w, d) = words(script)
        let result = Analyzer.analyze(words: w, duration: d)
        check(result, duration: d)
        XCTAssertGreaterThanOrEqual(result.beats.count, 3)
        XCTAssertLessThanOrEqual(result.beats.count, 7)
        XCTAssertEqual(result.beats.first?.title, "Hook")
        XCTAssertEqual(result.opener?.text, "That's why some people drink espresso at 10pm.")
        // The opener is exactly one aside segment, so borrowing it removes exactly that line.
        let match = result.beats.flatMap(\.segments).filter { $0.start < result.opener!.end - 0.01 && $0.end > result.opener!.start + 0.01 }
        XCTAssertEqual(match.count, 1)
        XCTAssertEqual(match.first?.kind, .aside)
    }

    func testUnpunctuatedAndMessyTimingsStillTile() {
        let w = [Word(text: "so", start: 0.5, end: 0.9), Word(text: "this", start: 0.85, end: 0.8), Word(text: "works", start: 1.0, end: 1.2),
                 Word(text: "fine", start: 3.0, end: 3.4), Word(text: "", start: 3.5, end: 3.6), Word(text: "okay", start: 3.39, end: 9.0)]
        let result = Analyzer.analyze(words: w, duration: 4.0)
        check(result, duration: 4.0)
    }

    func testNoTranscriptFallsBackToSilences() {
        let result = Analyzer.analyze(words: [], duration: 10, quiet: [Analyzer.Quiet(start: 3, end: 4), Analyzer.Quiet(start: 9.2, end: 10)])
        check(result, duration: 10)
        XCTAssertEqual(result.beats.count, 1)
        XCTAssertEqual(result.beats[0].segments.filter { $0.kind == .pause }.count, 2)
        XCTAssertNil(result.opener)
    }

    func testStyleIsAppliedToANewProject() {
        var script = ""
        for i in 0..<10 { script += "Sentence number \(i) talks about caffeine and adenosine receptors. " }
        script += "That's why some people drink espresso at 10pm. |0.7 And then it keeps going a while longer here."
        let (w, d) = words(script)
        let result = Analyzer.analyze(words: w, duration: d)
        var project = Project(title: "t", media: .file("x.mov"), duration: d, beats: result.beats, order: result.beats.map(\.id), openerCandidate: result.opener)
        var style = Style(); style.asides = .keep
        Analyzer.applyStyle(style, to: &project)
        XCTAssertEqual(project.style, style)
        XCTAssertTrue(project.applied.contains { $0.title == "Asides kept" })
        XCTAssertTrue(project.applied.contains { $0.title.hasPrefix("Pauses over") })
        // The style only decides cuts. Order and speed are left exactly as shot.
        XCTAssertEqual(project.order, project.originalOrder)
        XCTAssertTrue(project.pace.isEmpty)
        XCTAssertEqual(project.applied.count, 2)
    }

    /// Saves from before the style was reduced to two settings still open.
    func testOlderSavedStyleStillLoads() throws {
        let old = #"{"pace":"brisk","pauses":"tightest","asides":"keep","order":"yourWay"}"#
        let style = try JSONDecoder().decode(Style.self, from: Data(old.utf8))
        XCTAssertEqual(style.pauses, .tightest)
        XCTAssertEqual(style.asides, .keep)
        XCTAssertEqual(Style.Pauses.tight.label, "Cut over 0.5s")
        XCTAssertEqual(Style.Pauses.tightest.short, "0.25s")
    }

    @MainActor func testCorrectionsTeachTheStyle() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cutroom-test-\(UUID().uuidString).json")
        let store = Store(fileURL: url)
        store.add(Fixture.project())
        let project = store.projects[0]
        let aside = project.beat("genetics")!.segments[2], shortPause = project.beat("adenosine")!.segments[2]
        store.decide(aside, .keep, in: project.id)
        XCTAssertEqual(store.style.asides, .keep)
        store.decide(shortPause, .cut, in: project.id)
        XCTAssertEqual(store.style.pauses, .tightest)
        // Reordering and pacing are plain edits: they change this video and teach nothing.
        let learned = store.style
        store.toast = nil
        store.move(beat: "crash", to: 1, in: project.id)
        XCTAssertEqual(store.project(project.id)!.order.prefix(3), ["hook", "crash", "adenosine"])
        store.setPace(1.2, beat: "block", in: project.id); store.setPace(1.15, beat: "genetics", in: project.id)
        XCTAssertEqual(store.project(project.id)!.pace, ["block": 1.2, "genetics": 1.15])
        store.setPace(1.0, beat: "block", in: project.id)
        XCTAssertEqual(store.project(project.id)!.pace, ["genetics": 1.15])
        XCTAssertEqual(store.style, learned)
        XCTAssertNil(store.toast)
        store.saveNow()
        let reloaded = Store(fileURL: url)
        XCTAssertEqual(reloaded.projects.count, 1)
        XCTAssertEqual(reloaded.style, store.style)
        XCTAssertEqual(reloaded.projects[0].decisions["genetics-2"], .keep)
    }
    /// A correction changes the project it was made in (so its chips and remaining suggestions follow) and future imports,
    /// in one step, and leaves other projects alone.
    @MainActor func testCorrectionTeachesTheProjectBeingEdited() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Store(fileURL: url)
        store.add(Fixture.project()); store.add(Fixture.project())
        let other = store.projects[1], current = store.projects[0]
        XCTAssertEqual(current.style?.asides, .trim)

        store.decide(current.beat("genetics")!.segments[2], .keep, in: current.id)
        XCTAssertEqual(store.project(current.id)?.style?.asides, .keep)
        XCTAssertEqual(store.style.asides, .keep)
        XCTAssertEqual(store.project(other.id)?.style?.asides, .trim)
        XCTAssertEqual(store.learned[current.id], ["asides"])
        XCTAssertNil(store.learned[other.id])

        // Cutting the 0.3s pause tightens this project, so its other short pauses now default to cut.
        let before = EditEngine.cutCount(in: store.project(current.id)!, style: store.style)
        store.decide(current.beat("adenosine")!.segments[2], .cut, in: current.id)
        XCTAssertEqual(store.project(current.id)?.style?.pauses, .tightest)
        XCTAssertEqual(EditEngine.cutCount(in: store.project(current.id)!, style: store.style), before + 1)

        XCTAssertEqual(store.project(other.id)?.style, other.style)

        // A project that already keeps asides learns nothing new from another keep.
        store.toast = nil
        store.clearDecision("genetics-2", in: current.id)
        store.decide(current.beat("genetics")!.segments[2], .keep, in: current.id)
        XCTAssertNil(store.toast)
    }

    @MainActor func testLearningDoesNotChangeAnotherProject() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Store(fileURL: url)
        store.add(Fixture.project()); store.add(Fixture.project())
        let old = store.projects[1], current = store.projects[0]
        let before = EditEngine.clips(for: old, style: store.style)
        store.decide(current.beat("genetics")!.segments[2], .keep, in: current.id)
        XCTAssertEqual(store.style.asides, .keep)
        XCTAssertEqual(EditEngine.clips(for: store.project(old.id)!, style: store.style), before)
        store.saveNow()
        let reloaded = Store(fileURL: url)
        XCTAssertEqual(EditEngine.clips(for: reloaded.project(old.id)!, style: reloaded.style), before)
        var local = old.style!; local.asides = .keep
        store.setStyle(local, in: old.id)
        XCTAssertNotEqual(EditEngine.clips(for: store.project(old.id)!, style: store.style), before)
    }

    @MainActor func testTranscriptCorrectionPreservesClipsAndUpdatesCaptions() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Store(fileURL: url)
        store.add(Fixture.project())
        let project = store.projects[0]
        let segment = project.beats[0].segments[0]
        let before = EditEngine.clips(for: project, style: store.style)
        store.correctTranscript(segment.id, text: "Corrected opening words", in: project.id)
        let edited = try XCTUnwrap(store.project(project.id))
        XCTAssertEqual(EditEngine.clips(for: edited, style: store.style), before)
        XCTAssertEqual(edited.beats[0].segments[0].text, "Corrected opening words")
        XCTAssertTrue(EditEngine.captionCues(for: edited, style: store.style).contains { $0.text.contains("Corrected") })
        store.saveNow()
        XCTAssertEqual(Store(fileURL: url).project(project.id)?.beats[0].segments[0].text, "Corrected opening words")
    }

}

