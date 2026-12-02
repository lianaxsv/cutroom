import SwiftUI
import UniformTypeIdentifiers

/// Reorder the beats and choose how the video opens.
struct StoryTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    @State private var dragging: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TabHeader(title: "Storyboard", trailing: project.beats.count > 1 ? "Hold and drag" : "")
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(project.orderedBeats.enumerated()), id: \.element.id) { index, beat in
                            card(beat, index: index)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                }

                if project.order != project.originalOrder {
                    Button {
                        store.update(project.id) { $0.order = $0.originalOrder }
                    } label: {
                        Label("Back to the order you shot", systemImage: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                if project.openerCandidate != nil {
                    TabHeader(title: "Opening", trailing: "")
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    OpeningCard(project: project, editor: editor)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }
                Spacer(minLength: 24)
            }
        }
    }

    private func card(_ beat: Beat, index: Int) -> some View {
        let opener = index == 0 && project.useOpener ? project.openerCandidate : nil
        return VStack(alignment: .leading, spacing: 0) {
            Thumb(url: store.mediaURL(for: project), time: (opener?.start ?? beat.start) + 0.6)
                .frame(width: 96, height: 108)
            VStack(alignment: .leading, spacing: 2) {
                // One long word shrinks to fit instead of breaking mid-word.
                Text(beat.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(beat.title.contains(" ") ? 2 : 1).minimumScaleFactor(0.7)
                Text(EditEngine.beatDuration(beat.id, in: clips).seconds1).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.ink2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(width: 96, height: 62, alignment: .topLeading)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            editor.player.seek(toSource: beat.start + 0.01)
            editor.player.play()
        }
        .onDrag {
            dragging = beat.id
            return NSItemProvider(object: beat.id as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDelegate(target: beat.id, dragging: $dragging) { moving, target in
            guard let to = project.order.firstIndex(of: target) else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { store.move(beat: moving, to: to, in: project.id) }
        })
        .contextMenu {
            if index > 0 {
                Button { withAnimation { store.move(beat: beat.id, to: index - 1, in: project.id) } } label: { Label("Move earlier", systemImage: "arrow.left") }
                Button { withAnimation { store.move(beat: beat.id, to: 0, in: project.id) } } label: { Label("Move to the start", systemImage: "arrow.left.to.line") }
            }
            if index < project.order.count - 1 {
                Button { withAnimation { store.move(beat: beat.id, to: index + 1, in: project.id) } } label: { Label("Move later", systemImage: "arrow.right") }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(beat.title), beat \(index + 1) of \(project.order.count)")
        .accessibilityAction(named: "Move earlier") { if index > 0 { store.move(beat: beat.id, to: index - 1, in: project.id) } }
        .accessibilityAction(named: "Move later") { if index < project.order.count - 1 { store.move(beat: beat.id, to: index + 1, in: project.id) } }
        .accessibilityIdentifier("beat-\(beat.id)")
    }
}

private struct ReorderDelegate: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging, target)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// One switch: start the video with a strong line lifted from later on. The line then plays once, at the start.
private struct OpeningCard: View {
    @Environment(Store.self) private var store
    var project: Project
    var editor: EditorModel

    var body: some View {
        if let opener = project.openerCandidate {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Thumb(url: store.mediaURL(for: project), time: opener.start + 0.6)
                        .frame(width: 54, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("“\(opener.text)”")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { editor.player.preview(source: max(0, opener.start - 0.1)...min(project.duration, opener.end + 0.1)) }

                Rectangle().fill(Theme.line).frame(height: 1)

                Toggle(isOn: Binding(get: { project.useOpener }, set: { on in
                    editor.restartOnNextLoad = true
                    store.update(project.id) { $0.useOpener = on }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start the video with this line").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        Text(project.useOpener ? "It plays first, then the video runs as you ordered it. It is skipped where it was shot."
                                               : "A cold open: your strongest line first, before the intro.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.accent)
                .accessibilityIdentifier("openingToggle")
            }
            .padding(14)
            .card(radius: 16)
        }
    }
}
