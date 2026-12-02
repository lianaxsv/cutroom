import SwiftUI

/// The original next to the edit, and every change with a switch to undo it.
struct CompareTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    var body: some View {
        let changes = EditEngine.changes(in: project, style: store.style)
        let edited = EditEngine.duration(of: clips)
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

                Text(summary(edited))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 10)

                Text("Changes").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).padding(.top, 20)
                if changes.isEmpty {
                    Text("Nothing is changed yet.").font(.system(size: 14)).foregroundStyle(Theme.ink2).padding(.top, 8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(changes.enumerated()), id: \.element.id) { index, change in
                            ChangeRow(change: change, last: index == changes.count - 1) { toggle(change) }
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

    private func summary(_ edited: Double) -> String {
        let saved = project.duration - edited
        if abs(saved) < 0.05 { return "Same length as the original." }
        let percent = Int((abs(saved) / max(project.duration, 0.1) * 100).rounded())
        return saved > 0 ? "\(saved.seconds1) shorter, \(percent)% tighter." : "\((-saved).seconds1) longer than the original."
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

    private func toggle(_ change: Change) {
        switch change.kind {
        case .segment(let segment, _):
            if change.isOn {
                if segment.kind == nil { store.clearDecision(segment.id, in: project.id) } else { store.decide(segment, .keep, in: project.id) }
            } else {
                store.decide(segment, .cut, in: project.id)
            }
        case .opener:
            store.update(project.id) { $0.useOpener.toggle() }
        case .order:
            store.update(project.id) { $0.order = $0.originalOrder }
        case .pace:
            store.update(project.id) { $0.pauseRetention = nil }
        case .take(let beatID):
            store.selectTake(!change.isOn, beat: beatID, in: project.id)
        }
    }
}

private struct ChangeRow: View {
    var change: Change
    var last: Bool
    var toggle: () -> Void

    private var tagColor: Color {
        if case .segment(let segment, _) = change.kind, let kind = segment.kind { return kind.textColor }
        return Theme.ink2
    }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: change.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(change.isOn ? Theme.accent : Theme.ink3)
                    .opacity(change.canToggle ? 1 : 0.4)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(change.title).font(.system(size: 15)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Text(change.tag).font(.system(size: 12, weight: .semibold)).foregroundStyle(tagColor)
                    }
                    Text(change.detail).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 46) }
            }
        }
        .buttonStyle(.plain)
        .disabled(!change.canToggle)
        .accessibilityLabel("\(change.title), \(change.detail)")
        .accessibilityAddTraits(change.isOn ? .isSelected : [])
        .accessibilityIdentifier("change-\(change.id)")
    }
}

