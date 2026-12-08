import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Reorder the beats, swap a beat for another take of it, and choose how the video opens.
struct StoryTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    @State private var dragging: String?
    /// The beat whose takes are listed. The first beat until one is tapped.
    @State private var selected: String?

    private var selectedBeat: Beat? { selected.flatMap { project.beat($0) } ?? project.orderedBeats.first }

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

                if let beat = selectedBeat {
                    TabHeader(title: "Takes", trailing: beat.title)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    TakesCard(project: project, beat: beat, editor: editor)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 14)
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
        let opener = index == 0 ? EditEngine.opener(in: project) : nil
        let take = project.take(inUseFor: beat.id)
        let isSelected = selectedBeat?.id == beat.id
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if let take {
                    Thumb(url: Store.mediaFolder.appendingPathComponent(take.file), time: take.start + 0.3, turn: editor.media?.transform ?? .identity)
                } else {
                    Thumb(url: store.mediaURL(for: project), time: (opener?.start ?? beat.start) + 0.6)
                }
            }
            .frame(width: 96, height: 108)
            .overlay(alignment: .topLeading) {
                if let take, let position = project.takes(for: beat.id).firstIndex(where: { $0.id == take.id }) {
                    Text("Take \(position + 2)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(Theme.accent, in: Capsule())
                        .padding(6)
                }
            }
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
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isSelected ? Theme.accent : Theme.line, lineWidth: isSelected ? 2 : 1))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            selected = beat.id
            editor.player.seek(toBeat: beat.id)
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
        .accessibilityLabel("\(beat.title), beat \(index + 1) of \(project.order.count)" + (take == nil ? "" : ", playing another take"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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

/// The recordings of one beat. One of them plays in the edit; the original footage is always one of the choices.
private struct TakesCard: View {
    @Environment(Store.self) private var store
    var project: Project
    var beat: Beat
    var editor: EditorModel

    @State private var showCamera = false
    @State private var picked: PhotosPickerItem?

    private var importer: TakeImporter { editor.takeImporter }
    private var takes: [Take] { project.takes(for: beat.id) }
    private var inUse: Take? { project.take(inUseFor: beat.id) }

    private var originalText: String {
        beat.segments.filter { $0.kind != .pause && !$0.text.isEmpty }.map(\.text).joined(separator: " ")
    }

    private var originalDuration: Double {
        beat.segments.filter { !EditEngine.isBorrowed($0, in: project) && !EditEngine.isCut($0, in: project, style: store.style) }
            .reduce(0) { $0 + $1.duration }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Original", text: originalText, duration: originalDuration, on: inUse == nil, id: "takeRow-original") {
                Thumb(url: store.mediaURL(for: project), time: beat.start + 0.6)
            } choose: { choose(nil) }

            ForEach(Array(takes.enumerated()), id: \.element.id) { index, take in
                divider
                row("Take \(index + 2)", text: take.text, duration: take.duration, on: inUse?.id == take.id, id: "takeRow-\(index + 2)") {
                    Thumb(url: Store.mediaFolder.appendingPathComponent(take.file), time: take.start + 0.3, turn: editor.media?.transform ?? .identity)
                } choose: { choose(take.id) } delete: {
                    store.deleteTake(take.id, from: beat.id, in: project.id)
                }
            }

            if importer.beatID == beat.id {
                divider
                HStack(spacing: 10) {
                    ProgressView()
                    Text(working).font(.system(size: 14)).foregroundStyle(Theme.ink2)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .accessibilityIdentifier("takeWorking")
            }

            divider
            HStack(spacing: 8) {
                if CameraRecorder.isAvailable {
                    Button { editor.player.pause(); showCamera = true } label: { action("Record a take", "video.fill") }
                        .accessibilityIdentifier("takeRecord")
                }
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) { action("Choose a video", "photo.on.rectangle") }
                    .accessibilityIdentifier("takeChoose")
                    // The picker covers the screen, so the video should not keep playing behind it.
                    .simultaneousGesture(TapGesture().onEnded { editor.player.pause() })
            }
            .buttonStyle(.plain)
            .disabled(importer.isWorking)
            .opacity(importer.isWorking ? 0.5 : 1)
            .padding(12)

            if let error = importer.error {
                Text(error).font(.system(size: 12.5)).foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            } else if takes.isEmpty && importer.beatID != beat.id {
                Text(CameraRecorder.isAvailable ? "Record this part again, or choose another video of it. Then pick which one plays."
                                                : "Choose another video of this part. Then pick which one plays.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
        }
        .card(radius: 16)
        .fullScreenCover(isPresented: $showCamera) {
            CameraRecorder { url in
                showCamera = false
                if let url { add(url) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            let beatID = beat.id
            importer.prepare(beatID: beatID)
            Task {
                do {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                        importer.fail("Photos couldn’t hand over that video. Try another one.")
                        return
                    }
                    add(movie.url, to: beatID)
                } catch {
                    importer.fail(error.localizedDescription)
                }
            }
        }
    }

    private var working: String {
        switch importer.stage {
        case .idle, .fitting: return "Fitting it to your video"
        case .listening: return "Finding where you start and stop"
        case .transcribing: return "Transcribing"
        }
    }

    private var divider: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) }

    private func action(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private func row<Picture: View>(_ title: String, text: String, duration: Double, on: Bool, id: String,
                                    @ViewBuilder picture: () -> Picture, choose: @escaping () -> Void, delete: (() -> Void)? = nil) -> some View {
        HStack(alignment: .center, spacing: 12) {
            picture()
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(duration.seconds1).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(Theme.ink2)
                }
                Text(text.isEmpty ? "No transcript" : "“\(text)”")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if let delete {
                Button(action: delete) {
                    Image(systemName: "trash").font(.system(size: 14)).foregroundStyle(Theme.ink3).frame(width: 36, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete \(title)")
            }
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(on ? Theme.accent : Theme.ink3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(duration.seconds1)" + (on ? ", playing in the edit" : ""))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(id)
    }

    /// Puts a recording in the edit and plays the beat, so the choice is heard in place.
    private func choose(_ takeID: String?) {
        if project.activeTake?[beat.id] == takeID {
            editor.player.seek(toBeat: beat.id)
            editor.player.play()
            return
        }
        editor.playBeatOnNextLoad = beat.id
        store.useTake(takeID, for: beat.id, in: project.id)
    }

    private func add(_ url: URL, to beatID: String? = nil) {
        let beatID = beatID ?? beat.id
        guard let main = editor.media else {
            try? FileManager.default.removeItem(at: url)
            importer.fail("The video for this project isn’t loaded yet.")
            return
        }
        let projectID = project.id
        importer.start(source: url, beatID: beatID, main: main) { [editor, store] take, loaded in
            editor.takeMedia[take.id] = loaded
            editor.playBeatOnNextLoad = beatID
            store.addTake(take, to: beatID, in: projectID)
        }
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
                        Text(project.useOpener && EditEngine.opener(in: project) == nil
                             ? "Off for now: the beat this line comes from is playing another take."
                             : project.useOpener ? "It plays first, then the video runs as you ordered it. It is skipped where it was shot."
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
