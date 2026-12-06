import SwiftUI

/// The edit as text. Suggested cuts are colored by reason; tap one to see why, tap a line to play from it.
struct TranscriptTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    @State private var selected: String?

    private var cutCount: Int { EditEngine.cutCount(in: project, style: store.style) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                TabHeader(title: "Transcript",
                          trailing: "\(cutCount) \(cutCount == 1 ? "cut" : "cuts") · \(EditEngine.duration(of: clips).clock)")
                legend.padding(.top, 8)
                Text("Crossed-out parts are cut. Tap one to keep it. Hold any line to cut it or fix its text.")
                    .accessibilityIdentifier("transcriptHint")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                if let note = project.note {
                    Label(note, systemImage: "exclamationmark.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .padding(.top, 12)
                }
                ForEach(Array(project.orderedBeats.enumerated()), id: \.element.id) { index, beat in
                    BeatBlock(project: project, beat: beat, index: index, duration: EditEngine.beatDuration(beat.id, in: clips),
                              editor: editor, selected: $selected)
                        .padding(.top, 18)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([CutKind.retake, .filler, .pause, .aside], id: \.self) { kind in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(kind.color).frame(width: 9, height: 9)
                    Text(kind.label).font(.system(size: 12)).foregroundStyle(Theme.ink2)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Token: Identifiable {
    var id: String
    var segmentID: String
    var text: String
    var isFirst: Bool
    var isLast: Bool
}

private enum TokenLook: Equatable {
    case plain, playing, cut(CutKind), kept, manualCut, moved, opener
}

private struct BeatBlock: View {
    @Environment(Store.self) private var store
    var project: Project
    var beat: Beat
    var index: Int
    var duration: Double
    var editor: EditorModel
    @Binding var selected: String?

    private var hasOpener: Bool { index == 0 && EditEngine.opener(in: project) != nil }
    private var take: Take? { project.take(inUseFor: beat.id) }
    private var takeLabel: String {
        guard let take, let position = project.takes(for: beat.id).firstIndex(where: { $0.id == take.id }) else { return "" }
        return "Take \(position + 2)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(String(format: "%02d", index + 1)).foregroundStyle(Theme.ink3)
                Text(beat.title.uppercased() + (hasOpener ? " · COLD OPEN" : "") + (take == nil ? "" : " · \(takeLabel.uppercased())")).foregroundStyle(Theme.ink2)
                Spacer()
                Text(duration.seconds1).foregroundStyle(Theme.ink3).monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.8)

            FlowLayout(lineSpacing: 5) {
                if hasOpener, let opener = project.openerCandidate {
                    ForEach(tokens(id: "opener", text: opener.text)) { token in
                        TokenView(token: token, look: editor.currentSegment == "opener" ? .playing : .opener)
                            .onTapGesture { editor.player.seek(to: 0); editor.player.play() }
                    }
                }
                if let take {
                    // The beat plays another recording, so its own lines and cuts are not in the edit.
                    let playing = editor.currentSegment == "take-" + beat.id
                    ForEach(tokens(id: "take-" + beat.id, text: take.text.isEmpty ? "No transcript · \(take.duration.seconds1)" : take.text)) { token in
                        TokenView(token: token, look: playing ? .playing : .plain)
                            .onTapGesture { editor.player.seek(toBeat: beat.id); editor.player.play() }
                    }
                } else {
                    ForEach(beat.segments) { segment in
                        SegmentTokens(project: project, segment: segment, editor: editor, selected: $selected)
                    }
                }
            }
        }
    }
}

private func tokens(id: String, text: String) -> [Token] {
    let words = text.split(separator: " ").map(String.init)
    return words.enumerated().map { index, word in
        Token(id: "\(id)#\(index)", segmentID: id, text: word, isFirst: index == 0, isLast: index == words.count - 1)
    }
}

private struct SegmentTokens: View {
    @Environment(Store.self) private var store
    var project: Project
    var segment: Segment
    var editor: EditorModel
    @Binding var selected: String?

    private var look: TokenLook {
        if EditEngine.isBorrowed(segment, in: project) { return .moved }
        let cut = EditEngine.isCut(segment, in: project, style: store.style)
        if let kind = segment.kind { return cut ? .cut(kind) : .kept }
        if cut { return .manualCut }
        return editor.currentSegment == segment.id ? .playing : .plain
    }

    private var pieces: [Token] {
        if segment.kind == .pause {
            return [Token(id: segment.id + "#0", segmentID: segment.id, text: "❙❙ " + segment.duration.seconds1, isFirst: true, isLast: true)]
        }
        if segment.text.isEmpty {
            return [Token(id: segment.id + "#0", segmentID: segment.id, text: "No transcript · \(segment.duration.seconds1)", isFirst: true, isLast: true)]
        }
        return tokens(id: segment.id, text: segment.text)
    }

    var body: some View {
        let look = look
        ForEach(pieces) { token in
            TokenView(token: token, look: look, isPause: segment.kind == .pause)
                // Hold wins over tap, so a slow press never starts playback by mistake.
                .gesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in selected = segment.id }
                    .exclusively(before: TapGesture().onEnded { tap() }))
                .popover(isPresented: Binding(get: { token.isFirst && selected == segment.id }, set: { if !$0 && selected == segment.id { selected = nil } }),
                         attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                    CutPopover(project: project, segment: segment, editor: editor) { selected = nil }
                        .presentationCompactAdaptation(.popover)
                        .presentationBackground(Theme.card)
                }
                .accessibilityIdentifier(token.isFirst ? "seg-\(segment.id)" : "")
        }
        if look == .moved {
            Text("In the opening")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(CutKind.aside.textColor)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(CutKind.aside.soft, in: RoundedRectangle(cornerRadius: 6))
                .padding(.trailing, 5)
        }
    }

    private func tap() {
        if segment.kind != nil || look == .manualCut || look == .moved {
            selected = segment.id
        } else {
            editor.player.seek(toSource: segment.start + 0.01)
            editor.player.play()
        }
    }
}

private struct TokenView: View {
    var token: Token
    var look: TokenLook
    var isPause = false

    var body: some View {
        let filled = background != .clear
        Text(token.text)
            .font(isPause ? .system(size: 12, weight: .semibold) : .system(size: 16.5))
            .foregroundStyle(foreground)
            .strikethrough(strike, color: foreground.opacity(0.7))
            .underline(look == .moved, pattern: .dash, color: CutKind.aside.color.opacity(0.7))
            .padding(.leading, filled && token.isFirst ? 4 : 0)
            .padding(.trailing, token.isLast ? (filled ? 4 : 0) : 4.5)
            .padding(.vertical, isPause ? 4 : 2)
            .background(background, in: UnevenRoundedRectangle(topLeadingRadius: token.isFirst ? 5 : 0, bottomLeadingRadius: token.isFirst ? 5 : 0,
                                                              bottomTrailingRadius: token.isLast ? 5 : 0, topTrailingRadius: token.isLast ? 5 : 0))
            .padding(.trailing, token.isLast ? 4.5 : 0)
            .contentShape(Rectangle())
    }

    private var strike: Bool {
        switch look {
        case .cut, .manualCut: return !isPause
        default: return false
        }
    }

    private var foreground: Color {
        switch look {
        case .plain, .playing, .opener: return Theme.ink
        case .cut(let kind): return kind.textColor
        case .kept: return isPause ? Theme.kept : Theme.ink
        case .manualCut: return Theme.ink3
        case .moved: return Theme.ink2
        }
    }

    private var background: Color {
        switch look {
        case .plain, .moved, .opener: return .clear
        // Neutral on purpose: a red tint here read as the Retake color.
        case .playing: return Color(hex: 0x211A16, alpha: 0.09)
        case .cut(let kind): return kind.soft
        case .kept: return Theme.keptSoft
        case .manualCut: return Color(hex: 0x211A16, alpha: 0.05)
        }
    }
}

/// Why a piece is flagged, with keep and cut.
struct CutPopover: View {
    @Environment(Store.self) private var store
    var project: Project
    var segment: Segment
    var editor: EditorModel
    var close: () -> Void
    @State private var editingText = false

    var body: some View {
        let cut = EditEngine.isCut(segment, in: project, style: store.style)
        let borrowed = EditEngine.isBorrowed(segment, in: project)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 3).fill(segment.kind?.color ?? Theme.ink3).frame(width: 10, height: 10)
                Text(segment.kind?.label ?? "Line").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                Button {
                    editor.player.preview(source: max(0, segment.start - 1.2)...min(project.duration, segment.end + 0.8))
                } label: {
                    Label("Hear it", systemImage: "play.fill").font(.system(size: 12.5, weight: .semibold))
                }
            }
            Text(detail(cut: cut, borrowed: borrowed))
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if segment.kind != .pause {
                Button("Edit text") { editingText = true }
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityIdentifier("correctTranscript")
            }
            if !borrowed {
                HStack(spacing: 8) {
                    choice("Keep it", "arrow.uturn.backward", active: !cut) {
                        if segment.kind == nil { store.clearDecision(segment.id, in: project.id) } else { store.decide(segment, .keep, in: project.id) }
                        close()
                    }
                    choice("Cut", "trash", active: cut) {
                        store.decide(segment, .cut, in: project.id)
                        close()
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: 250, alignment: .leading)
        .sheet(isPresented: $editingText) {
            TranscriptCorrection(projectID: project.id, segment: segment) { close() }
        }
    }

    private func detail(cut: Bool, borrowed: Bool) -> String {
        if borrowed { return "This line opens the video (Take 2), so it is skipped here. Pick Take 1 in Story to put it back." }
        let saves = cut ? "Saves \(segment.duration.seconds1)." : "Cutting it would save \(segment.duration.seconds1)."
        if let kind = segment.kind { return "\(kind.reason) \(saves)" }
        return cut ? "You cut this line. \(saves)" : saves
    }

    private func choice(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? .white : Theme.accent)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(active ? Theme.accent : Theme.accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("popover-\(title)")
    }
}


/// Correct recognition errors without changing the source recording or its timing.
private struct TranscriptCorrection: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var projectID: UUID
    var segment: Segment
    var onSave: () -> Void
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Correct transcript text")
                } header: {
                    Text("Transcript")
                } footer: {
                    Text("Updates the transcript and exported captions. The recorded voice and cut timing stay the same.")
                }
            }
            .navigationTitle("Edit text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.correctTranscript(segment.id, text: text, in: projectID)
                        dismiss()
                        onSave()
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear { text = segment.text }
    }
}
