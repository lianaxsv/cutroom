import SwiftUI

/// Adjust source silence per beat; spoken words always play at their original speed.
struct PacingTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    /// Speeds while a handle is being dragged. Committed to the project when the drag ends.
    @State private var live: [String: Double] = [:]
    @State private var active: String?

    static let range = 0.0...1.0

    private func rate(_ id: String) -> Double {
        guard let beat = project.activeBeat(id) else { return 0 }
        return live[id] ?? (1 - EditEngine.pauseFraction(beat, in: project, style: store.style))
    }

    /// Beat length at the live speed.
    private func length(_ id: String) -> Double {
        var proposed = project
        if let amount = live[id], let beat = proposed.activeBeat(id) {
            if proposed.pauseRetention == nil { proposed.pauseRetention = [:] }
            proposed.pauseRetention?[id] = 1 - amount
            for segment in beat.segments where segment.kind == .pause { proposed.decisions[segment.id] = nil }
        }
        return EditEngine.beatDuration(id, in: EditEngine.clips(for: proposed, style: store.style))
    }

    var body: some View {
        let beats = project.orderedBeats
        let total = beats.reduce(0) { $0 + length($1.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TabHeader(title: "Pacing", trailing: total.clock)
                Text("Drag up to shorten pauses, down to preserve them. Speech stays at normal speed. Release to update the preview. A new adjustment replaces this beat’s pause choices.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)

                chart(beats)
                    .frame(height: 178)
                    .card(radius: 16)
                    .padding(.top, 12)

                if !beats.contains(where: { $0.segments.contains(where: { $0.kind == .pause }) }) {
                    Text("No detected pauses in these beats. There is no silence to shorten; speech will stay unchanged.")
                        .font(.system(size: 13)).foregroundStyle(Theme.ink2).padding(.top, 10)
                }
                timeline(beats, total: total).padding(.top, 12)
                HStack {
                    Text("0:00")
                    Spacer()
                    Text("\(total.clock) of \(project.duration.clock)")
                }
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(Theme.ink3)
                .padding(.top, 4)

                if !(project.pauseRetention ?? [:]).isEmpty {
                    Button {
                        store.update(project.id) { $0.pauseRetention = nil }
                    } label: {
                        Label("Reset to pause preferences", systemImage: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.top, 14)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func chart(_ beats: [Beat]) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let top: CGFloat = 34, bottom: CGFloat = h - 46
            let xs: [CGFloat] = beats.indices.map { beats.count == 1 ? w / 2 : 30 + CGFloat($0) * (w - 60) / CGFloat(beats.count - 1) }
            let y: (Double) -> CGFloat = { rate in
                let t = (rate - Self.range.lowerBound) / (Self.range.upperBound - Self.range.lowerBound)
                return bottom - CGFloat(t) * (bottom - top)
            }
            let points = beats.indices.map { CGPoint(x: xs[$0], y: y(rate(beats[$0].id))) }

            ZStack(alignment: .topLeading) {
                // 1× guide
                Path { p in p.move(to: CGPoint(x: 12, y: y(0))); p.addLine(to: CGPoint(x: w - 12, y: y(0))) }
                    .stroke(Theme.ink3.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Text("Keep").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3).position(x: w - 18, y: y(0) + 24)
                Text("SHORTER PAUSES").font(.system(size: 10, weight: .semibold)).kerning(0.8).foregroundStyle(Theme.ink3).padding(.leading, 12).padding(.top, 10)

                if points.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: points[0].x, y: bottom + 14))
                        for point in points { p.addLine(to: point) }
                        p.addLine(to: CGPoint(x: points[points.count - 1].x, y: bottom + 14))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.22), Theme.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: points[0])
                        for point in points.dropFirst() { p.addLine(to: point) }
                    }
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }

                ForEach(Array(beats.enumerated()), id: \.element.id) { index, beat in
                    let value = rate(beat.id)
                    let changed = value > 0.005 || active == beat.id
                    // With many beats the names collide, so number them and name the one being dragged.
                    Text(beats.count > 6 ? (active == beat.id ? beat.title : "\(index + 1)") : beat.title)
                        .font(.system(size: 10.5, weight: active == beat.id ? .semibold : .regular))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .fixedSize(horizontal: beats.count > 6, vertical: false)
                        .frame(width: beats.count > 6 ? nil : max(40, (w - 40) / CGFloat(max(1, beats.count))))
                        .position(x: xs[index], y: h - 14)
                    if changed {
                        Text("\(Int((value * 100).rounded()))% cut")
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).frame(height: 19)
                            .background(Theme.accent, in: Capsule())
                            .position(x: min(max(26, xs[index]), w - 26), y: max(12, points[index].y - 24))
                    }
                    Circle()
                        .fill(Theme.card)
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 3))
                        .frame(width: 26, height: 26)
                        .scaleEffect(active == beat.id ? 1.2 : 1)
                        .frame(width: 48, height: 60)
                        .contentShape(Rectangle())
                        .position(points[index])
                        .highPriorityGesture(handleDrag(beat, top: top, bottom: bottom))
                        .allowsHitTesting(beat.segments.contains { $0.kind == .pause })
                        .disabled(!beat.segments.contains { $0.kind == .pause })
                        .opacity(beat.segments.contains { $0.kind == .pause } ? 1 : 0.35)
                        .accessibilityElement()
                        .accessibilityLabel("\(beat.title) pause pacing")
                        .accessibilityValue("\(Int((value * 100).rounded())) percent of pauses removed")
                        .accessibilityAdjustableAction { direction in
                            let next = min(Self.range.upperBound, max(Self.range.lowerBound, rate(beat.id) + (direction == .increment ? 0.05 : -0.05)))
                            store.setPauseRetention(1 - next, beat: beat.id, in: project.id)
                        }
                        .accessibilityIdentifier("pace-\(beat.id)")
                }
            }
        }
    }

    private func handleDrag(_ beat: Beat, top: CGFloat, bottom: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                active = beat.id
                let start = 1 - EditEngine.pauseFraction(beat, in: project, style: store.style)
                let perPoint = (Self.range.upperBound - Self.range.lowerBound) / Double(bottom - top)
                var next = start - Double(value.translation.height) * perPoint
                next = min(Self.range.upperBound, max(Self.range.lowerBound, next))
                next = (next * 20).rounded() / 20
                if abs(next - 1) < 0.026 { next = 1 }
                live[beat.id] = next
            }
            .onEnded { _ in
                if let value = live[beat.id] {
                    store.setPauseRetention(1 - value, beat: beat.id, in: project.id)
                }
                live[beat.id] = nil
                active = nil
            }
    }

    private func timeline(_ beats: [Beat], total: Double) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(beats.enumerated()), id: \.element.id) { index, beat in
                    let d = length(beat.id)
                    let colorIndex = project.originalOrder.firstIndex(of: beat.id) ?? index
                    ZStack {
                        Theme.beatColors[colorIndex % Theme.beatColors.count]
                        if d / max(project.duration, 0.1) * geo.size.width > 34 {
                            Text(d.seconds1).font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                        }
                    }
                    .frame(width: max(0, d / max(project.duration, 0.1) * geo.size.width))
                }
                Color(hex: 0x211A16, alpha: 0.08)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: total)
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Timeline, \(total.clock) of \(project.duration.clock)")
    }
}

