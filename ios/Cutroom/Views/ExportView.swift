import SwiftUI

/// Preview the finished edit, render it to a real video file, then save or share it.
struct ExportView: View {
    @Environment(Store.self) private var store
    let projectID: UUID
    @Binding var path: [Route]

    @State private var player = PlayerModel()
    @State private var media: LoadedMedia?
    @State private var takes: [String: LoadedMedia] = [:]
    @State private var progress: Double?
    @State private var exported: URL?
    @State private var failure: String?
    @State private var savedToPhotos = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        if let project = store.project(projectID) {
            content(project)
        } else {
            VStack { TopBar(back: "Room", title: "Export", onBack: { path.removeAll() }); Spacer() }
                .background(Theme.cream.ignoresSafeArea())
        }
    }

    private func content(_ project: Project) -> some View {
        let clips = EditEngine.clips(for: project, style: store.style)
        let cues = project.burnCaptions ? EditEngine.captionCues(for: project, style: store.style) : []
        let hasWords = project.beats.contains { $0.segments.contains { !$0.text.isEmpty } }
        let portrait = media?.isPortrait ?? true
        return VStack(spacing: 0) {
            TopBar(back: "Edit", title: "Export", onBack: { leave() })

            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottom) {
                        PlayerCard(player: player, gravity: portrait ? .fill : .fit)
                        if let cue = cues.first(where: { player.time >= $0.start && player.time < $0.end }) {
                            Text(cue.text)
                                .font(.display(17, .bold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 7))
                                .padding(.horizontal, 20)
                                .padding(.bottom, portrait ? 96 : 46)
                                .allowsHitTesting(false)
                        }
                    }
                    .aspectRatio(portrait ? 9.0 / 13.0 : 16.0 / 9.0, contentMode: .fit)
                    .frame(maxHeight: 400)
                    .shadow(color: Color(hex: 0x321E0F, alpha: 0.25), radius: 18, y: 12)
                    .padding(.top, 6)

                    Text(project.title)
                        .font(.display(20, .semibold))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .padding(.top, 14)

                    HStack(spacing: 8) {
                        pill(media.map { $0.isPortrait ? "Vertical" : "Landscape" } ?? "Video")
                        pill(EditEngine.duration(of: clips).clock)
                        if hasWords {
                            Button {
                                store.update(projectID) { $0.burnCaptions.toggle() }
                                exported = nil
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: project.burnCaptions ? "captions.bubble.fill" : "captions.bubble")
                                    Text(project.burnCaptions ? "Captions on" : "Captions off")
                                }
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(project.burnCaptions ? .white : Theme.ink)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(project.burnCaptions ? Theme.ink : Color(hex: 0x211A16, alpha: 0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("captionsToggle")
                        }
                    }
                    .padding(.top, 10)

                    Text(summary(project, clips: clips))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)

                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card(radius: 12)
                            .padding(.top, 12)
                    }

                    if exported != nil {
                        Button {
                            path.removeAll()
                        } label: {
                            HStack(spacing: 4) { Text("Next project"); Image(systemName: "arrow.right") }.font(.system(size: 15, weight: .semibold))
                        }
                        .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }

            bottom(project, clips: clips, cues: cues)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .background(Theme.cream.ignoresSafeArea())
        .task {
            guard media == nil, let url = store.mediaURL(for: project) else { return }
            media = try? await Composer.load(url)
            for take in project.allTakes {
                if let loaded = try? await Composer.load(Store.mediaFolder.appendingPathComponent(take.file)) { takes[take.id] = loaded }
            }
            if let media { player.load(media, takes: takes, clips: clips, keepPosition: false) }
        }
        .onChange(of: clips) { _, new in
            if let media { player.load(media, takes: takes, clips: new) }
            exported = nil
        }
        .onDisappear { player.detach(); task?.cancel() }
    }

    @ViewBuilder private func bottom(_ project: Project, clips: [Clip], cues: [EditEngine.Cue]) -> some View {
        if let progress {
            VStack(spacing: 8) {
                ProgressView(value: progress).tint(Theme.accent)
                HStack {
                    Text("Rendering \(Int(progress * 100))%").monospacedDigit()
                    Spacer()
                    Button("Cancel") { task?.cancel() }
                }
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink2)
            }
            .frame(height: 56)
        } else if let exported {
            HStack(spacing: 10) {
                Button {
                    Task {
                        do {
                            try await Exporter.saveToPhotos(exported)
                            savedToPhotos = true
                            store.show("Saved to Photos", "\(project.title) · \(EditEngine.duration(of: clips).clock)")
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                } label: {
                    Label(savedToPhotos ? "Saved" : "Save to Photos", systemImage: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !savedToPhotos))
                .disabled(savedToPhotos)
                .accessibilityIdentifier("saveToPhotos")

                ShareLink(item: exported) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 118, height: 56)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                }
                .accessibilityIdentifier("share")
            }
        } else {
            Button {
                start(project, clips: clips, cues: cues)
            } label: {
                Label("Export video", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(PrimaryButtonStyle(enabled: media != nil && !clips.isEmpty))
            .disabled(media == nil || clips.isEmpty)
            .accessibilityIdentifier("exportButton")
        }
    }

    private func start(_ project: Project, clips: [Clip], cues: [EditEngine.Cue]) {
        guard let media else { return }
        player.pause()
        failure = nil
        savedToPhotos = false
        progress = 0
        task = Task {
            do {
                let url = try await Exporter.export(media, takes: takes, clips: clips, captions: cues, title: project.title) { value in
                    if progress != nil { progress = value }
                }
                exported = url
                store.update(projectID) { $0.exportedAt = Date() }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            progress = nil
        }
    }

    private func leave() {
        task?.cancel()
        if !path.isEmpty { path.removeLast() }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color(hex: 0x211A16, alpha: 0.06), in: Capsule())
    }

    private func summary(_ project: Project, clips: [Clip]) -> String {
        var parts: [String] = []
        let cuts = EditEngine.cutCount(in: project, style: store.style)
        if cuts > 0 { parts.append("\(cuts) \(cuts == 1 ? "cut" : "cuts")") }
        if EditEngine.opener(in: project) != nil { parts.append("cold open") }
        let retaken = project.order.filter { project.take(inUseFor: $0) != nil }.count
        if retaken > 0 { parts.append("\(retaken) new \(retaken == 1 ? "take" : "takes")") }
        if project.order != project.originalOrder { parts.append("reordered") }
        let paced = project.pace.values.filter { abs($0 - 1) > 0.005 }.count
        if paced > 0 { parts.append("\(paced) \(paced == 1 ? "beat" : "beats") re-timed") }
        let saved = project.duration - EditEngine.duration(of: clips)
        let head = parts.isEmpty ? "No changes from the original" : parts.joined(separator: " · ")
        return saved > 0.05 ? "\(head)\n\(saved.seconds1) shorter than the \(project.duration.clock) original" : head
    }
}
