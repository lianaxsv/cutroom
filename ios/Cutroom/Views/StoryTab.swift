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

                TabHeader(title: "Opening", trailing: "Pick the hook")
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                TakesView(project: project, clips: clips, editor: editor)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
            }
        }
    }

    private func card(_ beat: Beat, index: Int) -> some View {
        let opener = index == 0 && project.useOpener ? project.openerCandidate : nil
        return VStack(alignment: .leading, spacing: 0) {
            Thumb(url: store.mediaURL(for: project), time: (opener?.start ?? beat.start) + 0.6)
                .frame(width: 96, height: 108)
            VStack(alignment: .leading, spacing: 2) {
                Text(beat.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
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

/// Two ways to open: as shot, or with a line lifted from later in the video. The lifted line is used once.
private struct TakesView: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    var body: some View {
        if let opener = project.openerCandidate, let first = project.orderedBeats.first {
            let asShot = first.segments.filter { !EditEngine.isCut($0, in: project, style: store.style) && !(project.useOpener && EditEngine.isBorrowed($0, in: project)) }
                .reduce(0) { $0 + $1.duration } / project.rate(first.id)
            let next = project.orderedBeats.dropFirst().first
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let nodeW = min(82, w * 0.22), takeW = w - nodeW * 2 - 44
                    let midX = w / 2
                    ZStack {
                        Path { p in
                            for y in [46.0, 150.0] {
                                p.move(to: CGPoint(x: nodeW, y: 98))
                                p.addCurve(to: CGPoint(x: midX - takeW / 2, y: y), control1: CGPoint(x: nodeW + 20, y: 98), control2: CGPoint(x: midX - takeW / 2 - 20, y: y))
                                p.move(to: CGPoint(x: midX + takeW / 2, y: y))
                                p.addCurve(to: CGPoint(x: w - nodeW, y: 98), control1: CGPoint(x: midX + takeW / 2 + 20, y: y), control2: CGPoint(x: w - nodeW - 20, y: 98))
                            }
                        }
                        .stroke(Theme.ink3.opacity(0.7), lineWidth: 1.5)

                        node(first.title, EditEngine.beatDuration(first.id, in: clips).seconds1)
                            .frame(width: nodeW).position(x: nodeW / 2, y: 98)
                        take(1, "As shot", asShot, time: first.start + 0.5, selected: !project.useOpener)
                            .frame(width: takeW).position(x: midX, y: 46)
                        take(2, "Cold open", asShot + opener.duration / project.rate(first.id), time: opener.start + 0.6, selected: project.useOpener)
                            .frame(width: takeW).position(x: midX, y: 150)
                        node("Next", next?.title ?? "End")
                            .frame(width: nodeW).position(x: w - nodeW / 2, y: 98)
                    }
                }
                .frame(height: 196)

                Text(project.useOpener
                     ? "Opens on “\(opener.text)” It plays once, so it is skipped where it was shot."
                     : "Take 2 opens on “\(opener.text)”")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(project.beats.count < 2 ? "This video is one beat, so there is no other line to open on." : "No line in this video stood out as a cold open.")
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.ink2)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 14)
        }
    }

    private func node(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .card(radius: 12)
    }

    private func take(_ number: Int, _ label: String, _ length: Double, time: Double, selected: Bool) -> some View {
        Button {
            guard project.useOpener != (number == 2) else { return }
            editor.restartOnNextLoad = true
            store.update(project.id) { $0.useOpener = number == 2 }
            store.show("Hook: Take \(number)", number == 2 ? "Opens on the lifted line. It moves out of its beat so it plays once." : "Opens the way you shot it.")
        } label: {
            HStack(spacing: 9) {
                Thumb(url: store.mediaURL(for: project), time: time)
                    .frame(width: 36, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(number == 1 ? "As shot" : "Cold open").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(label).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.8)
                    Text(length.seconds1).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Theme.accent, in: Circle())
                        .offset(x: 6, y: -6)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Take \(number), \(label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("take\(number)")
    }
}

