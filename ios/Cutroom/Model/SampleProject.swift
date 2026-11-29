import Foundation

/// The built-in project: Jean Tran's (@jeans.scenes) caffeine reel, used with her permission.
/// Its transcript is real output of the app's speech pipeline (three misheard words corrected by hand), stored with word timings.
/// Beats and suggested cuts are computed by the same analysis every imported video goes through.
enum SampleProject {
    static let mediaName = "sample-caffeine.mp4"
    static let title = "The biology behind coffee"

    static var mediaURL: URL? { Bundle.main.url(forResource: "sample-caffeine", withExtension: "mp4") }

    static func words() -> [Word] {
        guard let url = Bundle.main.url(forResource: "sample-caffeine.words", withExtension: "json"),
              let data = try? Data(contentsOf: url), let words = try? JSONDecoder().decode([Word].self, from: data) else { return [] }
        return words
    }

    static func make(duration: Double, quiet: [Analyzer.Quiet]) -> Project {
        let result = Analyzer.analyze(words: words(), duration: duration, quiet: quiet)
        var project = Project(title: title, media: .bundled(mediaName), duration: duration, beats: result.beats,
                              order: result.beats.map(\.id), openerCandidate: result.opener)
        // Jean's reel already has captions in the picture.
        project.burnCaptions = false
        project.isSample = true
        return project
    }

    /// Measures the sample's silences, then analyses it like any import.
    static func build() async -> Project? {
        guard let url = mediaURL, let media = try? await Composer.load(url) else { return nil }
        let audio = try? await AudioAnalysis.analyze(media)
        if let file = audio?.speechFile { try? FileManager.default.removeItem(at: file) }
        return make(duration: media.duration, quiet: audio?.quiet ?? [])
    }
}
