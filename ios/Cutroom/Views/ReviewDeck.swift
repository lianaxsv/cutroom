import SwiftUI

/// The same suggested cuts the transcript shows, one card at a time. Swipe left to cut, right to keep.
/// It is a second view of the Edit tab, not a separate step: a choice made here shows in the transcript and the other way round.
struct ReviewDeck: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    @State private var drag: CGSize = .zero
    /// Also show the short pauses the style would keep anyway.
    @State private var includeMinor = false

    private var everything: [(beat: Beat, segment: Segment)] {
        EditEngine.suggestions(in: project).filter { !EditEngine.isBorrowed($0.segment, in: project) }
    }

    /// Pauses under the style's threshold. They stay in unless the creator says otherwise, so they are not worth a card each
    /// in a long video.
    private var minor: [(beat: Beat, segment: Segment)] {
        everything.filter {
            $0.segment.kind == .pause && project.decisions[$0.segment.id] == nil
                && EditEngine.defaultDecision(for: $0.segment, style: project.style ?? store.style) == .keep
        }
    }

    private var all: [(beat: Beat, segment: Segment)] {
        let minor = minor
        if includeMinor || minor.count <= 6 { return everything }
        let hidden = Set(minor.map(\.segment.id))
        return everything.filter { !hidden.contains($0.segment.id) }
    }
    private var queue: [(beat: Beat, segment: Segment)] { all.filter { project.decisions[$0.segment.id] == nil } }

    var body: some View {
        let queue = queue
        VStack(spacing: 0) {
            TabHeader(title: "Suggested cuts", trailing: queue.isEmpty ? "Done" : "\(all.count - queue.count + 1) of \(all.count)")
                .padding(.horizontal, 16)
                .padding(.top, 8)

            if all.isEmpty {
                empty("No suggested cuts in this video.", detail: "Switch to Transcript to cut any line yourself: press and hold it.")
            } else if let top = queue.first {
                ZStack {
                    if queue.count > 1 {
                        ReviewCard(project: project, item: queue[1], editor: editor)
                            .scaleEffect(0.94)
                            .offset(y: 16)
                            .opacity(0.6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    ReviewCard(project: project, item: top, editor: editor, stamp: stamp)
                        .offset(x: drag.width, y: drag.height * 0.15)
                        .rotationEffect(.degrees(Double(drag.width) / 22))
                        .gesture(swipe(top.segment))
                        .id(top.segment.id)
                        .accessibilityAction(named: "Cut") { decide(top.segment, .cut) }
                        .accessibilityAction(named: "Keep") { decide(top.segment, .keep) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .frame(maxHeight: .infinity)

                HStack(spacing: 28) {
                    round("trash", CutKind.retake.color, "Swipe left", id: "reviewCut") { fling(top.segment, .cut) }
                    round("checkmark", Theme.kept, "Swipe right", id: "reviewKeep") { fling(top.segment, .keep) }
                }
                .padding(.top, 10)
                .padding(.bottom, 10)
            } else {
                done
            }
        }
    }

    private var stamp: Decision? {
        if drag.width > 28 { return .keep }
        if drag.width < -28 { return .cut }
        return nil
    }

    private func swipe(_ segment: Segment) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                if value.translation.width > 90 || value.predictedEndTranslation.width > 220 {
                    fling(segment, .keep)
                } else if value.translation.width < -90 || value.predictedEndTranslation.width < -220 {
                    fling(segment, .cut)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { drag = .zero }
                }
            }
    }

    private func fling(_ segment: Segment, _ decision: Decision) {
        withAnimation(.easeIn(duration: 0.18)) { drag = CGSize(width: decision == .keep ? 520 : -520, height: 20) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { decide(segment, decision) }
    }

    private func decide(_ segment: Segment, _ decision: Decision) {
        store.decide(segment, decision, in: project.id)
        drag = .zero
    }

    private func round(_ icon: String, _ color: Color, _ caption: String, id: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 5) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 58, height: 58)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                    .shadow(color: Color(hex: 0x321E0F, alpha: 0.16), radius: 10, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(icon == "trash" ? "Cut" : "Keep")
            .accessibilityIdentifier(id)
            Text(caption).font(.system(size: 11)).foregroundStyle(Theme.ink2)
        }
    }

    private var done: some View {
        let cut = all.filter { EditEngine.isCut($0.segment, in: project, style: store.style) }.count
        return VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.kept)
            Text(all.count == 1 ? "The one suggestion is reviewed." : "All \(all.count) suggestions reviewed.")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
            Text("\(cut) cut, \(all.count - cut) kept. Edited length \(EditEngine.duration(of: clips).clock).")
                .font(.system(size: 14)).foregroundStyle(Theme.ink2)
            if all.count < everything.count {
                Button("Review \(everything.count - all.count) shorter pauses too") { includeMinor = true }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.top, 6)
                Text("They are kept for now.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
            }
            Button("Review again") {
                store.update(project.id) { p in for item in all { p.decisions[item.segment.id] = nil } }
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func empty(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.stack").font(.system(size: 28)).foregroundStyle(Theme.ink3)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ReviewCard: View {
    @Environment(Store.self) private var store
    var project: Project
    var item: (beat: Beat, segment: Segment)
    var editor: EditorModel
    var stamp: Decision?

    var body: some View {
        let segment = item.segment
        let kind = segment.kind ?? .pause
        let suggested = EditEngine.defaultDecision(for: segment, style: project.style ?? store.style)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Thumb(url: store.mediaURL(for: project), time: segment.start)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                Button {
                    editor.player.preview(source: max(0, segment.start - 1.5)...min(project.duration, segment.end + 1))
                } label: {
                    Label("Hear it", systemImage: "play.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(.black.opacity(0.55), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityIdentifier("hearIt")
            }
            .frame(minHeight: 70, maxHeight: 210)
            .clipped()

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(kind.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(kind.textColor)
                        .padding(.horizontal, 8).frame(height: 21)
                        .background(kind.soft, in: Capsule())
                    Text(suggested == .cut ? "Suggested: cut" : "Suggested: keep")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                }
                Group {
                    if segment.kind == .pause {
                        Text("\(segment.duration.seconds1) of silence").foregroundStyle(Theme.ink2)
                    } else {
                        Text("“\(segment.text)”").foregroundStyle(Theme.ink)
                    }
                }
                .font(.system(size: 17))
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Beat \((project.order.firstIndex(of: item.beat.id) ?? 0) + 1) · \(item.beat.title)")
                    Spacer()
                    Text(segment.duration.seconds1).monospacedDigit()
                }
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink2)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .shadow(color: Color(hex: 0x321E0F, alpha: 0.18), radius: 16, y: 10)
        .overlay(alignment: .topLeading) { if stamp == .keep { stampView("KEEP", Theme.kept, 8).padding(16) } }
        .overlay(alignment: .topTrailing) { if stamp == .cut { stampView("CUT", CutKind.retake.color, -8).padding(16) } }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reviewCard")
    }

    private func stampView(_ text: String, _ color: Color, _ angle: Double) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color, lineWidth: 2.5))
            .rotationEffect(.degrees(angle))
    }
}

