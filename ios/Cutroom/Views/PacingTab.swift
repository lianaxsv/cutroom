import SwiftUI

/// Speed per beat. Drag a handle up to play that beat faster; the timeline underneath shrinks with it.
struct PacingTab: View {
    @Environment(Store.self) private var store
    var project: Project
    var clips: [Clip]
    var editor: EditorModel

    /// Speeds while a handle is being dragged. Committed to the project when the drag ends.
    @State private var live: [String: Double] = [:]
    @State private var active: String?

    static let range = 0.75...1.5

    private func rate(_ id: String) -> Double { live[id] ?? project.rate(id) }

    /// Beat length at the live speed.
    private func length(_ id: String) -> Double {
        EditEngine.beatDuration(id, in: clips) * project.rate(id) / rate(id)
    }

    var body: some View {
        let beats = project.orderedBeats
        let total = beats.reduce(0) { $0 + length($1.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TabHeader(title: "Pacing", trailing: total.clock)
                Text("Drag a handle up to speed that beat up, down to slow it. Pitch stays natural. Silences are handled separately, under Pauses.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)

                chart(beats)
                    .frame(height: 178)
                    .card(radius: 16)
                    .padding(.top, 12)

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

                if beats.contains(where: { abs(project.rate($0.id) - 1) > 0.005 }) {
                    Button {
                        store.update(project.id) { $0.pace = [:] }
                    } label: {
                        Label("Reset every beat to 1×", systemImage: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold))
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
                Path { p in p.move(to: CGPoint(x: 12, y: y(1))); p.addLine(to: CGPoint(x: w - 12, y: y(1))) }
                    .stroke(Theme.ink3.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Text("1×").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3).position(x: w - 18, y: y(1) + 24)
                Text("FASTER").font(.system(size: 10, weight: .semibold)).kerning(0.8).foregroundStyle(Theme.ink3).padding(.leading, 12).padding(.top, 10)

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
                    let changed = abs(value - 1) > 0.005 || active == beat.id
                    // With many beats the names collide, so number them and name the one being dragged.
                    Text(beats.count > 6 ? (active == beat.id ? beat.title : "\(index + 1)") : beat.title)
                        .font(.system(size: 10.5, weight: active == beat.id ? .semibold : .regular))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .fixedSize(horizontal: beats.count > 6, vertical: false)
                        .frame(width: beats.count > 6 ? nil : max(40, (w - 40) / CGFloat(max(1, beats.count))))
                        .position(x: xs[index], y: h - 14)
                    if changed {
                        Text(String(format: "%.2f×", value))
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
                        .accessibilityElement()
                        .accessibilityLabel("\(beat.title) speed")
                        .accessibilityValue(String(format: "%.2f times", value))
                        .accessibilityAdjustableAction { direction in
                            let next = min(Self.range.upperBound, max(Self.range.lowerBound, project.rate(beat.id) + (direction == .increment ? 0.05 : -0.05)))
                            store.setPace(next, beat: beat.id, in: project.id)
                            store.paceEdited(in: project.id)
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
                let start = project.rate(beat.id)
                let perPoint = (Self.range.upperBound - Self.range.lowerBound) / Double(bottom - top)
                var next = start - Double(value.translation.height) * perPoint
                next = min(Self.range.upperBound, max(Self.range.lowerBound, next))
                next = (next * 20).rounded() / 20
                if abs(next - 1) < 0.026 { next = 1 }
                live[beat.id] = next
            }
            .onEnded { _ in
                if let value = live[beat.id] {
                    store.setPace(value, beat: beat.id, in: project.id)
                    store.paceEdited(in: project.id)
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
