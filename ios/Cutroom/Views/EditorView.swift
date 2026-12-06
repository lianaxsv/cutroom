import SwiftUI

enum EditorTab: String, CaseIterable, Identifiable {
    case edit, story, pacing, compare
    var id: String { rawValue }

    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    var icon: String {
        switch self {
        case .edit: return "text.quote"
        case .story: return "film"
        case .pacing: return "speedometer"
        case .compare: return "square.split.2x1"
        }
    }
}

/// Per-screen state for one open project: the loaded video, its players and the undo history.
@MainActor
@Observable
final class EditorModel {
    var media: LoadedMedia?
    /// The loaded video of each alternate take, by take id. Kept for the session so Undo can bring a take back.
    var takeMedia: [String: LoadedMedia] = [:]
    var loadError: String?
    let player = PlayerModel()
    let original = PlayerModel()
    /// Brings in another take of a beat. Lives here so it keeps going while the creator looks at another tab.
    let takeImporter = TakeImporter()
    /// The transcript line under the playhead. "opener" while the cold open plays.
    var currentSegment: String?
    var undoStack: [Project] = []
    @ObservationIgnored var isUndoing = false
    /// Set before an edit that should play from the top, such as switching the opening take.
    @ObservationIgnored var restartOnNextLoad = false
    /// Set before an edit that should play from a beat's start, such as switching that beat to another take.
    @ObservationIgnored var playBeatOnNextLoad: String?
    @ObservationIgnored private var loadedURL: URL?
    @ObservationIgnored private var project: Project?

    init() {
        player.onTick = { [weak self] in
            guard let self, let project = self.project else { return }
            self.updateCurrent(project: project)
        }
    }

    func load(_ url: URL?) async {
        guard let url else { loadError = "The video file for this project is missing."; return }
        guard loadedURL != url else { return }
        do {
            media = try await Composer.load(url)
            loadedURL = url
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Loads the takes of a project that are not loaded yet. A take whose file is gone is left out.
    func loadTakes(of project: Project) async {
        for take in project.allTakes where takeMedia[take.id] == nil {
            if let loaded = try? await Composer.load(Store.mediaFolder.appendingPathComponent(take.file)) { takeMedia[take.id] = loaded }
        }
    }

    func apply(_ clips: [Clip], project: Project) {
        self.project = project
        guard let media else { return }
        player.load(media, takes: takeMedia, clips: clips)
        if restartOnNextLoad {
            restartOnNextLoad = false
            player.seek(to: 0)
        }
        if let beat = playBeatOnNextLoad {
            playBeatOnNextLoad = nil
            player.seek(toBeat: beat)
            player.play()
        }
        if !original.isReady { original.load(media, clips: EditEngine.originalClips(for: project), keepPosition: false) }
        updateCurrent(project: project)
    }

    func updateCurrent(project: Project) {
        guard player.isReady, let hit = EditEngine.sourceTime(forEdit: player.time, in: player.clips) else { return }
        let clip = player.clips[hit.index]
        var found: String?
        if clip.isOpener {
            found = "opener"
        } else if clip.take != nil {
            found = "take-" + clip.beatID
        } else if let beat = project.beat(clip.beatID) {
            found = beat.segments.first { hit.time >= $0.start - 0.001 && hit.time < $0.end }?.id
        }
        if found != currentSegment { currentSegment = found }
    }

    func record(_ old: Project) {
        if isUndoing { isUndoing = false; return }
        undoStack.append(old)
        if undoStack.count > 60 { undoStack.removeFirst() }
    }

    func close() {
        player.detach()
        original.detach()
    }
}

struct EditorView: View {
    @Environment(Store.self) private var store
    let projectID: UUID
    @Binding var path: [Route]

    @State private var editor = EditorModel()
    @State private var tab: EditorTab = .edit
    @State private var showStyle = false

    var body: some View {
        if let project = store.project(projectID) {
            content(project)
        } else {
            VStack { TopBar(back: "Room", title: "", onBack: { path.removeAll() }); Spacer() }
                .background(Theme.cream.ignoresSafeArea())
        }
    }

    private func content(_ project: Project) -> some View {
        let clips = EditEngine.clips(for: project, style: store.style)
        return VStack(spacing: 0) {
            TopBar(back: "Room", title: project.title, onBack: { path.removeAll() }, inset: editor.undoStack.isEmpty ? 84 : 112) {
                HStack(spacing: 4) {
                    if !editor.undoStack.isEmpty {
                        Button {
                            guard let last = editor.undoStack.popLast() else { return }
                            editor.isUndoing = true
                            // A setting that goes back to what it was is no longer marked as just learned.
                            if let now = store.project(projectID)?.style, let then = last.style {
                                if now.pauses != then.pauses { store.learned[projectID]?.remove("pauses") }
                                if now.asides != then.asides { store.learned[projectID]?.remove("asides") }
                            }
                            store.update(projectID) { $0 = last }
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("Undo")
                    }
                    Button("Export") { editor.player.pause(); path.append(.export(projectID)) }
                        .font(.system(size: 17, weight: .semibold))
                        .frame(height: 44)
                        .accessibilityIdentifier("exportNav")
                }
                .foregroundStyle(Theme.accent)
            }

            if tab != .compare {
                PlayerCard(player: editor.player, message: editor.loadError)
                    .frame(height: 196)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
            }

            StyleChips(showStyle: $showStyle, projectStyle: project.style, learned: store.learned[projectID] ?? [])

            Group {
                switch tab {
                case .edit: EditTab(project: project, clips: clips, editor: editor)
                case .story: StoryTab(project: project, clips: clips, editor: editor)
                case .pacing: PacingTab(project: project, clips: clips, editor: editor)
                case .compare: CompareTab(project: project, clips: clips, editor: editor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            TabBar(tab: $tab)
        }
        .background(Theme.cream.ignoresSafeArea())
        .sheet(isPresented: $showStyle) { StyleSheet(projectID: projectID) }
        .task {
            await editor.load(store.mediaURL(for: project))
            await editor.loadTakes(of: project)
            editor.apply(clips, project: project)
        }
        .onChange(of: clips) { _, new in editor.apply(new, project: project) }
        .onChange(of: project) { old, _ in editor.record(old) }
        .onChange(of: tab) { _, _ in editor.original.pause() }
        .onDisappear { editor.player.pause(); editor.original.pause() }
    }
}

/// The video with a play button, time and scrubber.
struct PlayerCard: View {
    var player: PlayerModel
    var message: String?
    var label: String?
    var compact = false
    var gravity: AVLayerVideoGravityBox = .fit

    enum AVLayerVideoGravityBox { case fit, fill }

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.player
            PlayerSurface(player: player.player, gravity: gravity == .fit ? .resizeAspect : .resizeAspectFill)
            if let text = message ?? player.error {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let label {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(.black.opacity(0.5), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            if player.isPreviewing {
                Text("Playing the original")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Theme.accent, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(8)
            }
            controls
        }
        .clipShape(RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onTapGesture { player.toggle() }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 11 : 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: compact ? 28 : 34, height: compact ? 28 : 34)
                    .background(.black.opacity(0.55), in: Circle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("playPause")
            Text(compact ? player.time.clock : "\(player.time.clock) / \(player.duration.clock)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
            Scrubber(player: player)
        }
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.bottom, compact ? 8 : 10)
        .padding(.top, 24)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
    }
}

struct Scrubber: View {
    var player: PlayerModel

    var body: some View {
        GeometryReader { geo in
            let fraction = player.duration > 0 ? min(1, max(0, player.time / player.duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: 3)
                Capsule().fill(.white).frame(width: max(3, geo.size.width * fraction), height: 3)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard player.duration > 0, geo.size.width > 0 else { return }
                player.seek(to: player.duration * min(1, max(0, value.location.x / geo.size.width)))
            })
        }
        .frame(height: 28)
        .accessibilityLabel("Position")
        .accessibilityValue("\(player.time.clock) of \(player.duration.clock)")
    }
}

/// What this video cuts by default, always visible while editing. A setting a keep or cut just changed is outlined in green.
struct StyleChips: View {
    @Environment(Store.self) private var store
    @Binding var showStyle: Bool
    var projectStyle: Style? = nil
    var learned: Set<String> = []
    private var displayedStyle: Style { projectStyle ?? store.style }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("pauses", "timer", CutKind.pause.color, "Pauses", displayedStyle.pauses.label.lowercased())
                chip("asides", "quote.bubble.fill", CutKind.aside.color, "Asides", displayedStyle.asides.label.lowercased())
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    private func chip(_ key: String, _ icon: String, _ color: Color, _ title: String, _ value: String) -> some View {
        let isLearned = learned.contains(key)
        return Button { showStyle = true } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(color, in: Circle())
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(value).font(.system(size: 13)).foregroundStyle(Theme.ink2)
            }
            .padding(.leading, 3)
            .padding(.trailing, 10)
            .frame(height: 28)
            .background(isLearned ? Theme.keptSoft : Color(hex: 0x211A16, alpha: 0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(isLearned ? Theme.kept : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
    }
}

struct TabBar: View {
    @Binding var tab: EditorTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EditorTab.allCases) { item in
                Button { tab = item } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon).font(.system(size: 19, weight: tab == item ? .semibold : .regular)).frame(height: 24)
                        Text(item.label).font(.system(size: 10.5, weight: tab == item ? .semibold : .regular))
                    }
                    .foregroundStyle(tab == item ? Theme.accent : Theme.ink3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab-\(item.rawValue)")
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .background(Theme.cream)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct TabHeader: View {
    var title: String
    var trailing: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.display(22, .semibold)).foregroundStyle(Theme.ink)
            Spacer()
            Text(trailing).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.ink2).lineLimit(1)
        }
    }
}

