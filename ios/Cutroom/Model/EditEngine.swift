import Foundation

/// A piece of source footage as it plays in the edit.
struct Clip: Equatable, Hashable {
    var beatID: String
    var start: Double
    var end: Double
    var rate: Double
    var isOpener = false
    /// Id of the alternate take this plays from. nil plays the main video, and `start`/`end` are then times in it.
    var take: String? = nil

    /// Length in the source.
    var sourceDuration: Double { end - start }
    /// Length once the beat's speed is applied.
    var duration: Double { (end - start) / rate }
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

    /// The cold open, when it is switched on and can play. It is lifted from the original footage, so it is off while the
    /// beat it comes from plays another take: the line would otherwise be said twice.
    static func opener(in project: Project) -> Opener? {
        guard project.useOpener, let opener = project.openerCandidate else { return nil }
        let home = project.beats.first { $0.start < opener.end - 0.01 && $0.end > opener.start + 0.01 }
        if let home, project.take(inUseFor: home.id) != nil { return nil }
        return opener
    }

    /// True when the cold open has taken this segment, so it must not play again in its own beat.
    static func isBorrowed(_ segment: Segment, in project: Project) -> Bool {
        guard let opener = opener(in: project) else { return false }
        return segment.start < opener.end - 0.01 && segment.end > opener.start + 0.01
    }

    /// Segments of beats that play their own footage. A beat replaced by another take contributes none.
    static func liveSegments(in project: Project) -> [Segment] {
        project.beats.filter { project.take(inUseFor: $0.id) == nil }.flatMap(\.segments)
    }

    // MARK: The edit as clips

    static func clips(for project: Project, style: Style) -> [Clip] {
        var clips: [Clip] = []
        let order = project.order

        if let opener = opener(in: project), let first = order.first {
            clips.append(Clip(beatID: first, start: opener.start, end: opener.end, rate: project.rate(first), isOpener: true))
        }

        for beatID in order {
            guard let beat = project.beat(beatID) else { continue }
            let rate = project.rate(beatID)
            if let take = project.take(inUseFor: beatID) {
                clips.append(Clip(beatID: beatID, start: take.start, end: take.end, rate: rate, take: take.id))
                continue
            }
            for segment in beat.segments {
                if isBorrowed(segment, in: project) { continue }
                if isCut(segment, in: project, style: style) { continue }
                if var last = clips.last, !last.isOpener, last.take == nil, last.beatID == beatID, abs(last.end - segment.start) < 0.001 {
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

    /// Where a beat starts in the edit, or nil when nothing of it plays.
    static func editStart(ofBeat beatID: String, in clips: [Clip]) -> Double? {
        var cursor = 0.0
        for clip in clips {
            if clip.beatID == beatID && !clip.isOpener { return cursor }
            cursor += clip.duration
        }
        return nil
    }

    /// Where a moment of the main video lands in the edit, or nil if that moment is cut or replaced by another take.
    static func editTime(forSource time: Double, in clips: [Clip]) -> Double? {
        var cursor = 0.0
        for clip in clips {
            if clip.take == nil && time >= clip.start - 0.0005 && time < clip.end {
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
            if clip.take == nil && clip.start >= time {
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

    /// Every suggested cut, in the order it was shot. A beat that plays another take has none to review.
    static func suggestions(in project: Project) -> [(beat: Beat, segment: Segment)] {
        project.beats.filter { project.take(inUseFor: $0.id) == nil }
            .flatMap { beat in beat.segments.filter { $0.kind != nil }.map { (beat, $0) } }
    }

    static func cutCount(in project: Project, style: Style) -> Int {
        liveSegments(in: project).filter {
            !isBorrowed($0, in: project) && isCut($0, in: project, style: style)
        }.count
    }

    // MARK: Overview

    /// One line of the "what changed" overview. It reports; it is not a control.
    struct OverviewRow: Identifiable, Hashable {
        var id: String
        /// nil for changes that are not a kind of cut (opening, order, speed, lines cut by hand).
        var kind: CutKind?
        var title: String
        var detail: String
    }

    /// What the edit does to the original, grouped so a long video still reads as a handful of lines.
    static func overview(of project: Project, style: Style) -> [OverviewRow] {
        var rows: [OverviewRow] = []
        let cut = liveSegments(in: project).filter { !isBorrowed($0, in: project) && isCut($0, in: project, style: style) }
        func quotes(_ segments: [Segment]) -> String {
            let texts = segments.prefix(3).map { "“\($0.text.count > 44 ? String($0.text.prefix(44)) + "…" : $0.text)”" }
            return texts.joined(separator: ", ") + (segments.count > 3 ? " and \(segments.count - 3) more" : "")
        }
        func saved(_ segments: [Segment]) -> String { "saves \(segments.reduce(0) { $0 + $1.duration }.seconds1)" }

        let names: [(CutKind, String, String)] = [(.pause, "pause", "pauses"), (.filler, "filler", "fillers"), (.retake, "retake", "retakes"), (.aside, "aside", "asides")]
        for (kind, one, many) in names {
            let group = cut.filter { $0.kind == kind }
            guard !group.isEmpty else { continue }
            let detail = kind == .pause ? saved(group) : "\(quotes(group)) · \(saved(group))"
            rows.append(OverviewRow(id: kind.rawValue, kind: kind, title: "\(group.count) \(group.count == 1 ? one : many) cut", detail: detail))
        }
        let manual = cut.filter { $0.kind == nil }
        if !manual.isEmpty {
            rows.append(OverviewRow(id: "manual", kind: nil, title: "\(manual.count) \(manual.count == 1 ? "line" : "lines") you cut",
                                    detail: "\(quotes(manual)) · \(saved(manual))"))
        }
        let retaken = project.orderedBeats.filter { project.take(inUseFor: $0.id) != nil }
        if !retaken.isEmpty {
            rows.append(OverviewRow(id: "takes", kind: nil, title: "\(retaken.count) \(retaken.count == 1 ? "beat uses" : "beats use") another take",
                                    detail: retaken.map(\.title).joined(separator: ", ")))
        }
        if let opener = opener(in: project) {
            rows.append(OverviewRow(id: "opener", kind: nil, title: "Opens with a later line", detail: "“\(opener.text)”"))
        }
        if project.order != project.originalOrder {
            rows.append(OverviewRow(id: "order", kind: nil, title: "Beats reordered", detail: project.orderedBeats.map(\.title).joined(separator: " → ")))
        }
        let paced = project.orderedBeats.filter { abs(project.rate($0.id) - 1) > 0.005 }
        if !paced.isEmpty {
            rows.append(OverviewRow(id: "pace", kind: nil, title: "\(paced.count) \(paced.count == 1 ? "beat" : "beats") re-timed",
                                    detail: paced.map { "\($0.title) \(String(format: "%.2f×", project.rate($0.id)))" }.joined(separator: ", ")))
        }
        return rows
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
        let segments = liveSegments(in: project).filter { $0.kind != .pause && !$0.text.isEmpty }
        for clip in clips {
            if clip.take != nil {
                // Another take has no word timings of its own: its lines share the clip by length.
                let lines = wrap(project.take(inUseFor: clip.beatID)?.text ?? "", limit: maxCharacters)
                let total = Double(lines.reduce(0) { $0 + $1.count })
                var t = cursor
                for line in lines where total > 0 {
                    let share = clip.duration * Double(line.count) / total
                    cues.append(Cue(start: t, end: t + share, text: line))
                    t += share
                }
                cursor += clip.duration
                continue
            }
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

