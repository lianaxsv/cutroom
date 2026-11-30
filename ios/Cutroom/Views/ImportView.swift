import SwiftUI

/// Progress while a video is copied, transcribed and split into beats.
struct ImportView: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]
    var importer: ImportModel

    private var project: Project? { importer.projectID.flatMap { store.project($0) } }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(back: "Room", title: "", onBack: {
                importer.cancel()
                path.removeAll()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(importer.stage == .done ? "Imported" : (importer.stage == .failed ? "Import failed" : "Importing"))
                        .font(.display(28, .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(importer.fileLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .padding(.top, 2)

                    ZStack {
                        Theme.player
                        if let url = importer.mediaURL {
                            Thumb(url: url, time: 1, fill: false)
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 14)

                    if importer.stage == .failed {
                        failure
                    } else {
                        ring.frame(maxWidth: .infinity).padding(.top, 18)
                        steps.padding(.top, 14)
                        if let note = importer.note {
                            Label(note, systemImage: "exclamationmark.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.ink2)
                                .padding(.top, 12)
                        }
                        if importer.stage == .done, let project, !project.applied.isEmpty {
                            applied(project).padding(.top, 20)
                        }
                        Text("Your original video is never changed.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 18)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 110)
            }

            if importer.stage != .failed {
                Button {
                    if let id = importer.projectID { path = [.editor(id)] }
                } label: {
                    HStack(spacing: 6) { Text("Open first cut"); Image(systemName: "arrow.right") }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: importer.stage == .done))
                .disabled(importer.stage != .done)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .accessibilityIdentifier("openFirstCut")
            }
        }
        .background(Theme.cream.ignoresSafeArea())
    }

    private var ring: some View {
        let total = max(1, importer.stage >= .marking ? importer.beatsFound : 0)
        let fraction: Double = {
            switch importer.stage {
            case .copying: return 0.06
            case .listening: return 0.16
            case .transcribing: return 0.2 + 0.6 * importer.transcribeProgress
            case .marking: return 0.9
            case .done: return 1
            case .failed: return 0
            }
        }()
        return ZStack {
            Circle().stroke(Theme.line, lineWidth: 7)
            Circle().trim(from: 0, to: fraction)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: fraction)
            VStack(spacing: 2) {
                Text(importer.stage >= .marking ? String(format: "%02d", total) : "--")
                    .font(.display(40, .semibold))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                Text(total == 1 && importer.stage >= .marking ? "beat found" : "beats found").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
        }
        .frame(width: 124, height: 124)
        .accessibilityElement(children: .combine)
    }

    private var steps: some View {
        VStack(spacing: 0) {
            step("Copying the video", done: importer.stage > .copying, active: importer.stage == .copying, detail: nil)
            Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 44)
            step("Transcribing every word", done: importer.stage > .transcribing, active: importer.stage == .listening || importer.stage == .transcribing,
                 detail: importer.stage == .transcribing ? "\(Int(importer.transcribeProgress * 100))%" : nil)
            Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 44)
            step("Marking pauses and retakes", done: importer.stage > .marking, active: importer.stage == .marking, detail: nil)
        }
        .card(radius: 14)
    }

    private func step(_ title: String, done: Bool, active: Bool, detail: String?) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if done {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.kept)
                } else if active {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().strokeBorder(Theme.ink3.opacity(0.6), lineWidth: 1.5).frame(width: 17, height: 17)
                }
            }
            .frame(width: 20)
            Text(title).font(.system(size: 16)).foregroundStyle(done || active ? Theme.ink : Theme.ink3)
            Spacer()
            if let detail { Text(detail).font(.system(size: 14)).monospacedDigit().foregroundStyle(Theme.ink3) }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    private func applied(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Applied from your style").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Label("Style applied", systemImage: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.kept)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Theme.keptSoft, in: Capsule())
            }
            VStack(spacing: 0) {
                ForEach(Array(project.applied.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.kept)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 15)).foregroundStyle(Theme.ink)
                            Text(item.detail).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .overlay(alignment: .bottom) {
                        if index < project.applied.count - 1 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 44) }
                    }
                }
            }
            .card(radius: 14)
        }
    }

    private var failure: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(importer.error ?? "Something went wrong.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink)
            Button("Back to Room") { path.removeAll() }
                .font(.system(size: 15, weight: .semibold))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 14)
        .padding(.top, 18)
    }
}
