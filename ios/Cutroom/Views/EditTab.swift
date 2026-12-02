import SwiftUI

/// The Edit tab. One list of cuts, two ways to look at it: read the transcript, or go through the suggestions one card
/// at a time. Both change the same decisions.
struct EditTab: View {
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    @AppStorage("editMode") private var mode = Mode.transcript.rawValue

    enum Mode: String, CaseIterable {
        case transcript, cards
        var label: String { self == .transcript ? "Transcript" : "One by one" }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .accessibilityIdentifier("editMode")

            if mode == Mode.cards.rawValue {
                ReviewDeck(project: project, clips: clips, editor: editor)
            } else {
                TranscriptTab(project: project, clips: clips, editor: editor)
            }
        }
    }
}
