import Foundation

/// A piece of source footage as it plays in the edit.
struct Clip: Equatable, Hashable {
    var beatID: String
    var start: Double
    var end: Double
    var rate: Double
    var isOpener = false

    /// Length in the source.
    var sourceDuration: Double { end - start }
    /// Length once the beat's speed is applied.
    var duration: Double { (end - start) / rate }
}

/// A change the edit makes to the original, for the Compare list.
struct Change: Identifiable, Hashable {
    enum Kind: Hashable {
        case segment(Segment, beatTitle: String)
        case opener
        case order
        case pace
    }
    var id: String
    var kind: Kind
    var title: String
    var detail: String
    var tag: String
    /// True when the change is currently applied to the edit.
    var isOn: Bool
    /// False when the row can't be toggled right now (a line moved to the opening).
    var canToggle = true
}

/// Turns a project (decisions in source time) into a playable list. The footage itself is never changed.
enum EditEngine {
    static let minClip = 1.0 / 30.0

    // MARK: Decisions

    static func defaultDecision(for segment: Segment, style: Style) -> Decision {
        guard let kind = segment.kind else { return .keep }
        switch kind {
        case .pause: return segment.duration >= style.pauses.threshold - 0.001 ? .cut : .keep
        case .filler, .retake: return .cut
        case .aside: return style.asides == .trim ? .cut : .keep
        }
    }

    static func decision(for segment: Segment, in project: Project, style: Style) -> Decision {
        project.decisions[segment.id] ?? defaultDecision(for: segment, style: project.style ?? style)
    }

    static func isCut(_ segment: Segment, in project: Project, style: Style) -> Bool {
        decision(for: segment, in: project, style: style) == .cut
    }

    /// True when the cold open has taken this segment, so it must not play again in its own beat.
    static func isBorrowed(_ segment: Segment, in project: Project) -> Bool {
        guard project.useOpener, let opener = project.openerCandidate else { return false }
        return segment.start < opener.end - 0.01 && segment.end > opener.start + 0.01
    }

    // MARK: The edit as clips

    static func clips(for project: Project, style: Style) -> [Clip] {
        var clips: [Clip] = []
        let order = project.order

        if project.useOpener, let opener = project.openerCandidate, let first = order.first {
            clips.append(Clip(beatID: first, start: opener.start, end: opener.end, rate: project.rate(first), isOpener: true))
        }

        for beatID in order {
            guard let beat = project.beat(beatID) else { continue }
            let rate = project.rate(beatID)
            for segment in beat.segments {
                if isBorrowed(segment, in: project) { continue }
                if isCut(segment, in: project, style: style) { continue }
                if var last = clips.last, !last.isOpener, last.beatID == beatID, abs(last.end - segment.start) < 0.001 {
                    last.end = segment.end
                    clips[clips.count - 1] = last
                } else {
                    clips.append(Clip(beatID: beatID, start: segment.start, end: segment.end, rate: rate))
                }
            }
        }
        return clips.filter { $0.duration >= minClip }
    }

    static func originalClips(for project: Project) -> [Clip] {
        [Clip(beatID: project.beats.first?.id ?? "", start: 0, end: project.duration, rate: 1)]
    }

    static func duration(of clips: [Clip]) -> Double { clips.reduce(0) { $0 + $1.duration } }

    static func editedDuration(of project: Project, style: Style) -> Double {
        duration(of: clips(for: project, style: style))
    }

    static func beatDuration(_ beatID: String, in clips: [Clip]) -> Double {
        clips.filter { $0.beatID == beatID }.reduce(0) { $0 + $1.duration }
    }

    // MARK: Time mapping

    /// Where a moment of the source lands in the edit, or nil if that moment is cut.
    static func editTime(forSource time: Double, in clips: [Clip]) -> Double? {
        var cursor = 0.0
        for clip in clips {
            if time >= clip.start - 0.0005 && time < clip.end {
                return cursor + max(0, time - clip.start) / clip.rate
            }
            cursor += clip.duration
        }
        return nil
    }

    /// The first moment at or after `time` in the source that survives the edit.
    static func nextEditTime(fromSource time: Double, in clips: [Clip]) -> Double {
        if let exact = editTime(forSource: time, in: clips) { return exact }
        var cursor = 0.0
        var best: (distance: Double, time: Double)?
        for clip in clips {
            if clip.start >= time {
                let distance = clip.start - time
                if best == nil || distance < best!.distance { best = (distance, cursor) }
            }
            cursor += clip.duration
        }
        return best?.time ?? 0
    }

    static func sourceTime(forEdit time: Double, in clips: [Clip]) -> (time: Double, index: Int)? {
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            if time < cursor + clip.duration || index == clips.count - 1 {
                let offset = min(max(0, time - cursor), clip.duration)
                return (clip.start + offset * clip.rate, index)
            }
            cursor += clip.duration
        }
        return nil
    }

    // MARK: Suggestions and changes

    /// Every suggested cut, in the order it was shot.
    static func suggestions(in project: Project) -> [(beat: Beat, segment: Segment)] {
        project.beats.flatMap { beat in beat.segments.filter { $0.kind != nil }.map { (beat, $0) } }
    }

    /// Segments the creator cut by hand in the transcript.
    static func manualCuts(in project: Project) -> [(beat: Beat, segment: Segment)] {
        project.beats.flatMap { beat in
            beat.segments.filter { $0.kind == nil && project.decisions[$0.id] == .cut }.map { (beat, $0) }
        }
    }

    static func cutCount(in project: Project, style: Style) -> Int {
        project.beats.flatMap(\.segments).filter {
            !isBorrowed($0, in: project) && isCut($0, in: project, style: style)
        }.count
    }

    static func changes(in project: Project, style: Style) -> [Change] {
        var list: [Change] = []
        let all = suggestions(in: project) + manualCuts(in: project)
        for (beat, segment) in all.sorted(by: { $0.segment.start < $1.segment.start }) {
            let cut = isCut(segment, in: project, style: style)
            let borrowed = isBorrowed(segment, in: project)
            let title = segment.kind == .pause ? "Pause" : segment.text
            let detail: String
            if borrowed {
                detail = "\(beat.title) · moved to the opening"
            } else if cut {
                detail = "\(beat.title) · cut, saves \(segment.duration.seconds1)"
            } else {
                detail = "\(beat.title) · kept"
            }
            list.append(Change(id: segment.id, kind: .segment(segment, beatTitle: beat.title), title: title, detail: detail,
                               tag: segment.kind?.label ?? "Your cut", isOn: cut && !borrowed, canToggle: !borrowed))
        }
        if let opener = project.openerCandidate {
            list.append(Change(id: "opener", kind: .opener, title: "Cold open", detail: project.useOpener ? "Opens on “\(opener.text)”" : "Opens as shot",
                               tag: "Take", isOn: project.useOpener))
        }
        if project.order != project.originalOrder {
            let names = project.orderedBeats.map(\.title).joined(separator: " → ")
            list.append(Change(id: "order", kind: .order, title: "Beat order", detail: names, tag: "Story", isOn: true))
        }
        let paced = project.beats.filter { abs(project.rate($0.id) - 1) > 0.005 }
        if !paced.isEmpty {
            let names = paced.map { "\($0.title) \(String(format: "%.2f×", project.rate($0.id)))" }.joined(separator: ", ")
            list.append(Change(id: "pace", kind: .pace, title: "Beat speed", detail: names, tag: "Pacing", isOn: true))
        }
        return list
    }

    // MARK: Captions

    struct Cue: Hashable {
        var start: Double
        var end: Double
        var text: String
    }

    /// Short caption lines timed against the edit.
    static func captionCues(for project: Project, style: Style, maxCharacters: Int = 26) -> [Cue] {
        let clips = clips(for: project, style: style)
        var cues: [Cue] = []
        var cursor = 0.0
        let segments = project.beats.flatMap(\.segments).filter { $0.kind != .pause && !$0.text.isEmpty }
        for clip in clips {
            for segment in segments where segment.start >= clip.start - 0.001 && segment.end <= clip.end + 0.001 {
                let from = cursor + (segment.start - clip.start) / clip.rate
                let length = segment.duration / clip.rate
                let lines = wrap(segment.text, limit: maxCharacters)
                let total = Double(lines.reduce(0) { $0 + $1.count })
                var t = from
                for line in lines {
                    let share = total > 0 ? length * Double(line.count) / total : length
                    cues.append(Cue(start: t, end: t + share, text: line))
                    t += share
                }
            }
            cursor += clip.duration
        }
        return cues
    }

    static func wrap(_ text: String, limit: Int) -> [String] {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ") {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count <= limit {
                current += " " + word
            } else {
                lines.append(current)
                current = String(word)
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}

