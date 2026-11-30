import Foundation
import NaturalLanguage

/// Turns a timed transcript (and, when available, measured silences) into beats and suggested cuts.
/// Everything here is a heuristic: results are suggestions the creator reviews, never applied silently beyond the style defaults.
enum Analyzer {
    struct Result {
        var beats: [Beat]
        var opener: Opener?
    }

    struct Quiet: Hashable {
        var start: Double
        var end: Double
        var duration: Double { end - start }
    }

    static let minPause = 0.2

    private static let fillerWords: Set<String> = ["um", "uh", "umm", "uhh", "uhm", "er", "erm", "hmm", "mm", "ah", "basically", "literally"]
    private static let fillerPhrases: [[String]] = [["you", "know"], ["i", "mean"]]
    private static let hedgePhrases: [[String]] = [["kind", "of"], ["sort", "of"]]
    private static let determiners: Set<String> = ["a", "the", "this", "that", "what", "which", "some", "any", "every", "no", "one", "each", "same", "other", "another", "these", "those", "of"]
    private static let likeVerbs: Set<String> = ["i", "you", "we", "they", "would", "wouldn't", "don't", "didn't", "do", "did", "really", "looks", "look", "looked", "feel", "feels", "felt", "sounds", "sound", "seems", "is", "was", "are", "were", "be", "just", "more", "something", "anything", "nothing", "it's", "its", "to", "not", "people", "who", "also"]
    private static let likeLeadIns: Set<String> = ["was", "is", "it's", "i'm", "were", "are", "and", "but", "so", "that's", "he's", "she's", "they're", "we're"]
    private static let likeIntensifiers: Set<String> = ["really", "so", "super", "totally", "very", "literally", "actually", "just", "kinda", "pretty", "basically", "honestly"]
    private static let restartWords: Set<String> = ["i", "the", "a", "an", "and", "so", "we", "it", "to", "that", "you", "my", "is", "but", "in", "of", "this", "your", "they", "he", "she", "if", "when", "what", "it's", "i'm"]
    private static let asideCues: [[String]] = [
        ["by", "the", "way"], ["side", "note"], ["fun", "fact"], ["funny", "story"], ["funny", "thing"], ["random", "but"],
        ["anyway"], ["anyways"], ["honestly"], ["i", "swear"], ["not", "gonna", "lie"], ["no", "joke"], ["that's", "why"], ["which", "reminds", "me"]
    ]
    private static let hookWords: Set<String> = ["why", "never", "secret", "best", "worst", "actually", "nobody", "everyone", "always", "mistake", "truth", "crazy", "wild"]
    private static let stopwords: Set<String> = ["that", "this", "with", "from", "have", "what", "your", "they", "them", "then", "than", "when", "which", "there", "their", "about", "would", "could", "should", "because", "really", "thing", "things", "people", "something", "stuff", "kind", "sort", "like", "just", "also", "more", "most", "some", "time", "way", "lot", "bit", "piece", "cup"]

    static func normalize(_ text: String) -> String {
        let word = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "'")))
            .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        // The recognizer writes a repeated "first" as "1st", which would hide a restart.
        return spokenForms[word] ?? word
    }

    private static let spokenForms: [String: String] = [
        "1st": "first", "2nd": "second", "3rd": "third", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five",
        "ok": "okay", "gonna": "going", "wanna": "want"
    ]

    private enum Label { case normal, filler, retake }

    static func analyze(words rawWords: [Word], duration: Double, quiet rawQuiet: [Quiet] = []) -> Result {
        let words = rawWords
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
            .map { Word(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), start: max(0, min($0.start, duration)), end: max(0, min(max($0.end, $0.start + 0.02), duration))) }
        let quiet = rawQuiet.filter { $0.duration >= minPause }.sorted { $0.start < $1.start }

        guard !words.isEmpty, duration > 0 else {
            return Result(beats: [silentBeat(duration: duration, quiet: quiet)], opener: nil)
        }

        let tokens = words.map { normalize($0.text) }
        let n = words.count

        // 1. Sentences
        let sentences = splitSentences(words)
        var sentenceOf = [Int](repeating: 0, count: n)
        for (s, range) in sentences.enumerated() { for i in range { sentenceOf[i] = s } }

        // 2. Asides: whole sentences that open with a tangent cue.
        var isAside = [Bool](repeating: false, count: sentences.count)
        // Short sentences only, and never the closing line: a long "that's why…" at the end is the conclusion, not a tangent.
        for (s, range) in sentences.enumerated() where s > 0 && s < sentences.count - 1 && range.count >= 3 && range.count <= 16
            && words[range.upperBound - 1].end - words[range.lowerBound].start <= 6.5 {
            for cue in asideCues where range.count > cue.count {
                if Array(tokens[range.lowerBound..<range.lowerBound + cue.count]) == cue { isAside[s] = true; break }
            }
        }

        // 3. Fillers and retakes, word by word.
        var labels = [Label](repeating: .normal, count: n)
        for i in 0..<n where !isAside[sentenceOf[i]] {
            let token = tokens[i]
            if fillerWords.contains(token) { labels[i] = .filler; continue }
            if token == "like" {
                let after = words[i].text.hasSuffix(","), before = i > 0 && words[i - 1].text.hasSuffix(",")
                let previous = i > 0 ? tokens[i - 1] : ""
                let next = i + 1 < n ? tokens[i + 1] : ""
                // ", like," is always filler. One comma only counts when "like" can't be the verb or a comparison.
                // "was like really…" is filler even when the recognizer leaves the commas out.
                if (after && before) || ((after || before) && !likeVerbs.contains(previous))
                    || (likeLeadIns.contains(previous) && likeIntensifiers.contains(next)) { labels[i] = .filler }
            }
        }
        for phrase in fillerPhrases { mark(phrase, in: tokens, labels: &labels, skip: { isAside[sentenceOf[$0]] }) }
        for phrase in hedgePhrases {
            mark(phrase, in: tokens, labels: &labels, skip: { i in isAside[sentenceOf[i]] || (i > 0 && determiners.contains(tokens[i - 1])) })
        }
        for size in stride(from: 4, through: 1, by: -1) {
            var i = 0
            while i + 2 * size <= n {
                let first = Array(tokens[i..<i + size]), second = Array(tokens[i + size..<i + 2 * size])
                let clean = (i..<i + 2 * size).allSatisfy { labels[$0] == .normal && !isAside[sentenceOf[$0]] }
                let allowed = size > 1 || restartWords.contains(first[0])
                if clean && allowed && first == second && !first.contains("") {
                    for k in i..<i + size { labels[k] = .retake }
                    i += size
                } else {
                    i += 1
                }
            }
        }

        // 4. Pauses, keyed by the word they follow (-1 = before the first word).
        var pauses: [Int: Quiet] = [:]
        func interiorToAside(_ boundary: Int) -> Bool {
            guard boundary >= 0, boundary < n - 1 else { return false }
            return sentenceOf[boundary] == sentenceOf[boundary + 1] && isAside[sentenceOf[boundary]]
        }
        if quiet.isEmpty {
            for i in 0..<(n - 1) where !interiorToAside(i) {
                let gap = Quiet(start: words[i].end + 0.06, end: words[i + 1].start - 0.06)
                if gap.duration >= minPause { pauses[i] = gap }
            }
        } else {
            let mids = words.map { ($0.start + $0.end) / 2 }
            for q in quiet {
                let mid = (q.start + q.end) / 2
                let boundary = (mids.lastIndex { $0 < mid } ?? -1)
                if interiorToAside(boundary) { continue }
                var trimmed = Quiet(start: q.start + 0.05, end: q.end - 0.05)
                if boundary == -1 { trimmed.start = 0 }
                if boundary == n - 1 { trimmed.end = duration }
                guard trimmed.duration >= minPause else { continue }
                if boundary == -1 && trimmed.duration < 0.4 { continue }
                if boundary == n - 1 && trimmed.duration < 0.6 { continue }
                if let existing = pauses[boundary], existing.duration >= trimmed.duration { continue }
                pauses[boundary] = trimmed
            }
        }

        // 5. Give every word a slice of the timeline so the pieces tile [0, duration] with no gaps.
        var spanStart = [Double](repeating: 0, count: n), spanEnd = [Double](repeating: 0, count: n)
        var cursor = pauses[-1]?.end ?? 0
        for i in 0..<n {
            spanStart[i] = cursor
            var end: Double
            if let pause = pauses[i] {
                end = pause.start
            } else if i == n - 1 {
                end = duration
            } else {
                // The recognizer's word times are only good to about a fifth of a second inside a fluent phrase.
                // The midpoint errs toward leaving a sliver of a cut word instead of clipping its neighbour.
                end = (words[i].end + words[i + 1].start) / 2
            }
            // Recognizer timings can overlap or run backwards. Force them forward.
            end = max(end, cursor + 0.01)
            spanEnd[i] = end
            if let pause = pauses[i] {
                let pauseEnd = i == n - 1 ? max(duration, end + 0.01) : max(pause.end, end + 0.01)
                pauses[i] = Quiet(start: end, end: pauseEnd)
                cursor = pauseEnd
            } else {
                cursor = end
            }
        }

        // 6. Group sentences into beats.
        let beatRanges = groupBeats(sentences: sentences, spanStart: spanStart, spanEnd: spanEnd, duration: duration)

        // 7. Emit segments.
        var beats: [Beat] = []
        var counter = 0
        func nextID() -> String { counter += 1; return "s\(counter)" }
        var usedTitles: Set<String> = []

        for (b, sentenceRange) in beatRanges.enumerated() {
            var segments: [Segment] = []
            if b == 0, let lead = pauses[-1] {
                segments.append(Segment(id: nextID(), start: 0, end: lead.end, text: "", kind: .pause))
            }
            for s in sentenceRange {
                let range = sentences[s]
                var i = range.lowerBound
                while i < range.upperBound {
                    let kind: CutKind? = isAside[s] ? .aside : (labels[i] == .filler ? .filler : (labels[i] == .retake ? .retake : nil))
                    var j = i
                    // Extend the run while the label matches and no pause splits it.
                    // Long sentences also break at commas, so a single clause can be cut from the transcript.
                    while j + 1 < range.upperBound, pauses[j] == nil,
                          isAside[s] || labels[j + 1] == labels[i] {
                        if kind == nil, range.count > 12, j - i + 1 >= 4, range.upperBound - (j + 1) >= 3,
                           let last = words[j].text.last, last == "," || last == ";" || last == ":" { break }
                        j += 1
                    }
                    let text = words[i...j].map(\.text).joined(separator: " ")
                    segments.append(Segment(id: nextID(), start: spanStart[i], end: spanEnd[j], text: text, kind: kind))
                    if let pause = pauses[j] {
                        segments.append(Segment(id: nextID(), start: pause.start, end: pause.end, text: "", kind: .pause))
                    }
                    i = j + 1
                }
            }
            let wordRange = sentences[sentenceRange.lowerBound].lowerBound..<sentences[sentenceRange.upperBound - 1].upperBound
            let title = b == 0 ? "Hook" : beatTitle(words: Array(words[wordRange]), all: words, index: b, used: &usedTitles)
            beats.append(Beat(id: "b\(b + 1)", title: title, segments: mergeTinySpeech(segments)))
        }

        // 8. A line worth opening on.
        let opener = pickOpener(sentences: sentences, beatRanges: beatRanges, isAside: isAside, labels: labels, words: words,
                                tokens: tokens, spanStart: spanStart, spanEnd: spanEnd, pauses: pauses)
        return Result(beats: beats, opener: opener)
    }

    // MARK: Pieces

    private static func mark(_ phrase: [String], in tokens: [String], labels: inout [Label], skip: (Int) -> Bool) {
        guard tokens.count >= phrase.count else { return }
        for i in 0...(tokens.count - phrase.count) where Array(tokens[i..<i + phrase.count]) == phrase && !skip(i) {
            for k in i..<i + phrase.count { labels[k] = .filler }
        }
    }

    static func splitSentences(_ words: [Word]) -> [Range<Int>] {
        let enders: Set<Character> = [".", "?", "!"]
        func endsSentence(_ text: String) -> Bool {
            let stripped = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’')"))
            return stripped.last.map { enders.contains($0) } ?? false
        }
        let punctuated = words.contains { endsSentence($0.text) }
        var ranges: [Range<Int>] = []
        var start = 0
        for i in words.indices {
            let last = i == words.count - 1
            var boundary = last
            if !last {
                if punctuated {
                    boundary = endsSentence(words[i].text)
                } else {
                    let gap = words[i + 1].start - words[i].end
                    boundary = gap >= 0.7 || (i - start + 1) >= 18
                }
            }
            if boundary { ranges.append(start..<i + 1); start = i + 1 }
        }
        return ranges
    }

    private static func groupBeats(sentences: [Range<Int>], spanStart: [Double], spanEnd: [Double], duration: Double) -> [Range<Int>] {
        // About one beat per nine seconds, up to seven; longer videos get a few more.
        let cap = duration > 120 ? 10 : 7
        let target: Int = duration < 12 ? 1 : min(cap, max(2, Int((duration / 9).rounded())))
        let count = min(target, sentences.count)
        guard count > 1 else { return [0..<sentences.count] }
        let speechStart = spanStart[sentences[0].lowerBound]
        let total = spanEnd[sentences[sentences.count - 1].upperBound - 1] - speechStart
        var ranges: [Range<Int>] = []
        var start = 0
        for s in sentences.indices {
            let remainingSentences = sentences.count - (s + 1)
            let remainingBeats = count - ranges.count - 1
            if remainingBeats == 0 { break }
            let elapsed = spanEnd[sentences[s].upperBound - 1] - speechStart
            let due = total * Double(ranges.count + 1) / Double(count)
            if elapsed >= due - 0.75 || remainingSentences == remainingBeats {
                if remainingSentences >= remainingBeats, remainingSentences > 0 {
                    ranges.append(start..<s + 1)
                    start = s + 1
                }
            }
        }
        ranges.append(start..<sentences.count)
        return ranges.filter { !$0.isEmpty }
    }

    /// Recognizers sometimes return fragments a few hundredths long. Fold speech slivers into the line before them.
    private static func mergeTinySpeech(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for segment in segments {
            if let last = out.last, last.kind == nil, segment.kind == nil, segment.duration < 0.12 {
                var merged = last
                merged.end = segment.end
                merged.text = [last.text, segment.text].filter { !$0.isEmpty }.joined(separator: " ")
                out[out.count - 1] = merged
            } else {
                out.append(segment)
            }
        }
        return out
    }

    private static func beatTitle(words: [Word], all: [Word], index: Int, used: inout Set<String>) -> String {
        let text = words.map(\.text).joined(separator: " ")
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        var position = 0
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            let word = normalize(String(text[range]))
            position += 1
            if tag == .noun, word.count >= 4, !stopwords.contains(word), Double(word) == nil {
                counts[word, default: 0] += 1
                if firstSeen[word] == nil { firstSeen[word] = position }
            }
            return true
        }
        let overall = Dictionary(grouping: all.map { normalize($0.text) }, by: { $0 }).mapValues(\.count)
        let ranked = counts.keys.filter { !used.contains($0) }.sorted { a, b in
            let scoreA = Double(counts[a]!) / Double(overall[a] ?? 1) + Double(counts[a]!) * 0.5 + Double(a.count) * 0.02
            let scoreB = Double(counts[b]!) / Double(overall[b] ?? 1) + Double(counts[b]!) * 0.5 + Double(b.count) * 0.02
            if scoreA != scoreB { return scoreA > scoreB }
            return firstSeen[a]! < firstSeen[b]!
        }
        guard let pick = ranked.first else { return "Beat \(index + 1)" }
        used.insert(pick)
        return pick.prefix(1).uppercased() + pick.dropFirst()
    }

    private static func pickOpener(sentences: [Range<Int>], beatRanges: [Range<Int>], isAside: [Bool], labels: [Label], words: [Word],
                                   tokens: [String], spanStart: [Double], spanEnd: [Double], pauses: [Int: Quiet]) -> Opener? {
        guard beatRanges.count >= 2 else { return nil }
        let firstBeat = beatRanges[0]
        var best: (score: Double, opener: Opener)?
        for (s, range) in sentences.enumerated() where !firstBeat.contains(s) {
            let start = spanStart[range.lowerBound], end = spanEnd[range.upperBound - 1]
            let length = end - start
            guard length >= 1.2, length <= 6, range.count >= 4 else { continue }
            guard range.allSatisfy({ labels[$0] == .normal }) else { continue }
            // The line has to be one unbroken piece of footage.
            guard (range.lowerBound..<range.upperBound - 1).allSatisfy({ pauses[$0] == nil }) else { continue }
            var score = 0.0
            if isAside[s] { score += 3 }
            let sentenceTokens = tokens[range]
            if sentenceTokens.contains(where: { $0.contains(where: \.isNumber) }) { score += 1 }
            if sentenceTokens.contains(where: { hookWords.contains($0) }) { score += 1 }
            if let last = words[range.upperBound - 1].text.last, last == "?" || last == "!" { score += 1 }
            if length <= 4 { score += 0.5 }
            guard score >= 1 else { continue }
            let opener = Opener(start: start, end: end, text: words[range].map(\.text).joined(separator: " "))
            if best == nil || score > best!.score { best = (score, opener) }
        }
        return best?.opener
    }

    /// No usable transcript: one beat, split only where the audio goes quiet.
    private static func silentBeat(duration: Double, quiet: [Quiet]) -> Beat {
        var segments: [Segment] = []
        var cursor = 0.0
        var counter = 0
        for q in quiet where q.duration >= 0.4 && q.start >= cursor {
            let pause = Quiet(start: max(cursor, q.start + (q.start < 0.05 ? 0 : 0.05)), end: min(duration, q.end - 0.05))
            guard pause.duration >= minPause else { continue }
            if pause.start - cursor > 0.02 {
                counter += 1
                segments.append(Segment(id: "s\(counter)", start: cursor, end: pause.start, text: "", kind: nil))
            }
            counter += 1
            segments.append(Segment(id: "s\(counter)", start: pause.start, end: pause.end, text: "", kind: .pause))
            cursor = pause.end
        }
        if duration - cursor > 0.02 || segments.isEmpty {
            counter += 1
            segments.append(Segment(id: "s\(counter)", start: cursor, end: max(duration, cursor), text: "", kind: nil))
        }
        return Beat(id: "b1", title: "Take", segments: segments)
    }

    // MARK: Style defaults for a new project

    /// Applies the saved style to a freshly analyzed project and records what it did.
    static func applyStyle(_ style: Style, to project: inout Project) {
        project.style = style
        var applied: [AppliedStyle] = []
        let suggestions = EditEngine.suggestions(in: project).map(\.segment)

        let asides = suggestions.filter { $0.kind == .aside }
        if !asides.isEmpty {
            applied.append(style.asides == .keep
                ? AppliedStyle(title: "Asides kept", detail: "\(asides.count) suggested as keep, not cut")
                : AppliedStyle(title: "Asides trimmed", detail: "\(asides.count) suggested as cut"))
        }
        let pauses = suggestions.filter { $0.kind == .pause && $0.duration >= style.pauses.threshold - 0.001 }
        if !pauses.isEmpty {
            applied.append(AppliedStyle(title: "Pauses over \(String(format: "%.2g", style.pauses.threshold))s cut",
                                        detail: "\(pauses.count) found, \(pauses.reduce(0) { $0 + $1.duration }.seconds1) saved"))
        }

        if style.pace == .brisk {
            let rates = speechRates(in: project)
            let sorted = rates.values.sorted()
            if sorted.count >= 3 {
                let median = sorted[sorted.count / 2]
                var count = 0
                for (id, rate) in rates where rate > 0 && rate < median * 0.9 {
                    project.pace[id] = min(1.25, (median / rate * 20).rounded() / 20)
                    count += 1
                }
                if count > 0 { applied.append(AppliedStyle(title: "Slow beats sped up", detail: "\(count) brought up to your usual pace")) }
            }
        }

        if style.order == .yourWay, project.beats.count >= 4, let opener = project.openerCandidate,
           let payoff = project.beats.first(where: { $0.start <= opener.start && $0.end >= opener.end - 0.01 }),
           let index = project.order.firstIndex(of: payoff.id), index >= 2 {
            project.order.remove(at: index)
            project.order.insert(payoff.id, at: 1)
            applied.append(AppliedStyle(title: "Payoff beat placed earlier", detail: "\(payoff.title) moved to second"))
        }
        project.applied = applied
    }

    /// Words per second of speech in each beat.
    static func speechRates(in project: Project) -> [String: Double] {
        var rates: [String: Double] = [:]
        for beat in project.beats {
            let speech = beat.segments.filter { $0.kind != .pause && !$0.text.isEmpty }
            let seconds = speech.reduce(0) { $0 + $1.duration }
            let words = speech.reduce(0) { $0 + $1.text.split(separator: " ").count }
            if seconds > 1, words > 2 { rates[beat.id] = Double(words) / seconds }
        }
        return rates
    }
}

