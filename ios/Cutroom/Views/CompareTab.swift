import SwiftUI

/// The original next to the edit, and a short read-only list of what changed. Nothing is decided here.
struct CompareTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    var body: some View {
        let edited = EditEngine.duration(of: clips)
        let rows = EditEngine.overview(of: project, style: store.style)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if editor.media?.isPortrait ?? true {
                        HStack(alignment: .top, spacing: 10) {
                            side("Original", project.duration.clock, player: editor.original, strong: false, portrait: true)
                            Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3).padding(.top, 120)
                            side("Edited", edited.clock, player: editor.player, strong: true, portrait: true)
                        }
                    } else {
                        // Landscape video reads better stacked.
                        VStack(spacing: 10) {
                            side("Original", project.duration.clock, player: editor.original, strong: false, portrait: false)
                            side("Edited", edited.clock, player: editor.player, strong: true, portrait: false)
                        }
                    }
                }
                .padding(.top, 4)

                Text(headline(edited))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 14)
                    .accessibilityIdentifier("compareSummary")

                // A read-only overview. Decisions are made in Edit, Story and Pacing; this only reports them.
                if !rows.isEmpty {
                    Text("What changed").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).padding(.top, 20)
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            HStack(alignment: .top, spacing: 12) {
                                Circle().fill(row.kind?.color ?? Theme.ink3).frame(width: 9, height: 9).padding(.top, 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                                    Text(row.detail).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .overlay(alignment: .bottom) {
                                if index < rows.count - 1 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 35) }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("overview-\(row.id)")
                        }
                    }
                    .card(radius: 14)
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func headline(_ edited: Double) -> String {
        let saved = project.duration - edited
        if saved > 0.05 { return "\(saved.seconds1) shorter than the original" }
        if saved < -0.05 { return "\((-saved).seconds1) longer than the original" }
        return "Same length as the original"
    }

    private func side(_ label: String, _ time: String, player: PlayerModel, strong: Bool, portrait: Bool) -> some View {
        VStack(spacing: 6) {
            PlayerCard(player: player, label: label, compact: true, gravity: portrait ? .fill : .fit)
                .aspectRatio(portrait ? 9.0 / 14.0 : 16.0 / 9.0, contentMode: .fit)
            Text(time)
                .font(.system(size: 13, weight: strong ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(strong ? Theme.ink : Theme.ink2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("compare-\(label)")
    }
}
