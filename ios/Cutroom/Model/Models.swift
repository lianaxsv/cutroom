import Foundation

/// Why a stretch of footage is suggested as a cut.
enum CutKind: String, Codable, CaseIterable, Hashable {
    case pause, filler, retake, aside

    var label: String {
        switch self {
        case .pause: return "Pause"
        case .filler: return "Filler"
        case .retake: return "Retake"
        case .aside: return "Aside"
        }
    }

    var reason: String {
        switch self {
        case .pause: return "A long silence."
        case .filler: return "Verbal filler, no new meaning."
        case .retake: return "You restart the line right after."
        case .aside: return "Off the main point. Often the fun part."
        }
    }
}

enum Decision: String, Codable, Hashable { case cut, keep }

/// A contiguous piece of the source video. A beat's segments cover its source range with no gaps.
struct Segment: Codable, Identifiable, Hashable {
    var id: String
    var start: Double
    var end: Double
    var text: String
    /// nil for ordinary speech.
    var kind: CutKind?

    var duration: Double { end - start }
}

struct Beat: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var segments: [Segment]

    var start: Double { segments.first?.start ?? 0 }
    var end: Double { segments.last?.end ?? 0 }
}

/// A line that can be lifted out of the video and used as a cold open (Take 2).
struct Opener: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
    var duration: Double { end - start }
}

/// Another recording of one beat. It replaces the beat's own footage while it is the one in use.
struct Take: Codable, Identifiable, Hashable {
    var id: String
    /// A file in Documents/Media, already fitted to the main video's frame.
    var file: String
    /// The part of the file that plays: the silence before the first word and after the last is left out.
    var start: Double
    var end: Double
    /// What is said in it. Empty when it could not be transcribed.
    var text: String
    var created = Date()

    var duration: Double { end - start }
}

struct Word: Codable, Hashable {
    var text: String
    var start: Double
    var end: Double
}

enum MediaRef: Codable, Hashable {
    /// A file shipped inside the app bundle (the sample project).
    case bundled(String)
    /// A file in Documents/Media.
    case file(String)
}

/// One thing the saved style did to a project when it was imported.
struct AppliedStyle: Codable, Hashable, Identifiable {
    var id: String { title }
    var title: String
    var detail: String
}

struct Project: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var media: MediaRef
    var duration: Double
    var created = Date()
    /// Beats in the order they were shot.
    var beats: [Beat]
    /// Beat ids in the order they play in the edit.
    var order: [String]
    /// Explicit choices. Anything not listed falls back to the style's default.
    var decisions: [String: Decision] = [:]
    /// Frozen defaults for this project; nil only in older saved documents.
    var style: Style? = nil
    /// Playback speed per beat. 1 when missing.
    var pace: [String: Double] = [:]
    var openerCandidate: Opener?
    var useOpener = false
    var burnCaptions = true
    var applied: [AppliedStyle] = []
    var note: String?
    var isSample = false
    var exportedAt: Date?
    /// Alternate takes per beat id. Optional so documents saved before takes existed still open.
    var takes: [String: [Take]]? = nil
    /// Beat id to the id of the take in use. A beat that is not listed plays its original footage.
    var activeTake: [String: String]? = nil

    func beat(_ id: String) -> Beat? { beats.first { $0.id == id } }
    func takes(for beatID: String) -> [Take] { takes?[beatID] ?? [] }
    /// The take that replaces this beat's footage, or nil when the original plays.
    func take(inUseFor beatID: String) -> Take? {
        guard let id = activeTake?[beatID] else { return nil }
        return takes(for: beatID).first { $0.id == id }
    }
    var allTakes: [Take] { (takes ?? [:]).values.flatMap { $0 } }
    var orderedBeats: [Beat] { order.compactMap { beat($0) } }
    var originalOrder: [String] { beats.map(\.id) }
    func rate(_ beatID: String) -> Double { pace[beatID] ?? 1 }
}

/// How the creator likes to cut: which silences and which tangents go. Saved across projects and updated from what they
/// keep and cut. Beat order and speed are set by hand in Story and Pacing and are not part of the style.
struct Style: Codable, Hashable {
    enum Pauses: String, Codable, CaseIterable, Hashable {
        case natural, tight, tightest

        /// Silences at least this long are cut by default.
        var threshold: Double {
            switch self {
            case .natural: return 0.8
            case .tight: return 0.5
            case .tightest: return 0.25
            }
        }
        /// "0.5s"
        var short: String { String(format: "%.2gs", threshold) }
        var label: String { "Cut over \(short)" }
    }

    enum Asides: String, Codable, CaseIterable, Hashable {
        case trim, keep
        var label: String { self == .trim ? "Cut" : "Keep" }
    }

    var pauses: Pauses = .tight
    var asides: Asides = .trim
}

extension Double {
    /// 0:48
    var clock: String {
        let total = Int(self.rounded())
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    /// 6.7s
    var seconds1: String {
        // 0.25s should not read as 0.2s.
        let tenths = (self * 10).rounded() / 10
        return self < 1 && abs(self - tenths) > 0.011 ? String(format: "%.2fs", self) : String(format: "%.1fs", self)
    }
}

