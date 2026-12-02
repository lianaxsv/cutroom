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
    /// Legacy speed settings, retained for decoding old projects. New edits always play at 1×.
    var pace: [String: Double] = [:]
    /// Fraction of each detected pause to retain, 0...1; absent uses the project's style.
    var pauseRetention: [String: Double]? = nil
    /// Target beat -> another recorded beat in this source. Both recordings remain available.
    var alternateTakes: [String: String]? = nil
    var selectedAlternates: Set<String>? = nil
    var openerCandidate: Opener?
    var useOpener = false
    var burnCaptions = true
    var applied: [AppliedStyle] = []
    var note: String?
    var isSample = false
    var exportedAt: Date?

    func beat(_ id: String) -> Beat? { beats.first { $0.id == id } }
    var activeOrder: [String] {
        let donors = Set((alternateTakes ?? [:]).values)
        return order.filter { !donors.contains($0) }
    }
    func activeBeat(_ id: String) -> Beat? {
        guard var original = beat(id) else { return nil }
        if selectedAlternates?.contains(id) == true, let donor = alternateTakes?[id], let recorded = beat(donor) {
            original.segments = recorded.segments
        }
        return original
    }
    var orderedBeats: [Beat] { activeOrder.compactMap { activeBeat($0) } }
    var originalOrder: [String] { beats.map(\.id) }
    func rate(_ beatID: String) -> Double { 1 }
}

/// How the creator likes to cut. Saved across projects and updated from their corrections.
struct Style: Codable, Hashable {
    enum Pace: String, Codable, CaseIterable, Hashable {
        case natural, brisk
        var label: String { self == .natural ? "Natural" : "Brisk" }
    }

    enum Pauses: String, Codable, CaseIterable, Hashable {
        case natural, tight, tightest
        var label: String {
            switch self {
            case .natural: return "Natural"
            case .tight: return "Tight"
            case .tightest: return "Tightest"
            }
        }
        /// Silences at least this long are cut by default.
        var threshold: Double {
            switch self {
            case .natural: return 0.8
            case .tight: return 0.5
            case .tightest: return 0.25
            }
        }
    }

    enum Asides: String, Codable, CaseIterable, Hashable {
        case trim, keep
        var label: String { self == .trim ? "Trim" : "Keep" }
    }

    enum Order: String, Codable, CaseIterable, Hashable {
        case asShot, yourWay
        var label: String { self == .asShot ? "As shot" : "Your way" }
    }

    var pace: Pace = .natural
    var pauses: Pauses = .tight
    var asides: Asides = .trim
    var order: Order = .asShot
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


