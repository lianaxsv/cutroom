import Foundation
import Observation

struct Toast: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var message: String
}

/// Projects and the creator's style, saved as JSON in Documents.
@MainActor
@Observable
final class Store {
    var projects: [Project] = []
    var style = Style()
    var toast: Toast?
    /// Style settings changed by a correction in this session. Shown with a green outline.
    var learned: Set<String> = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var keptPauses = 0

    private struct Snapshot: Codable {
        var projects: [Project]
        var style: Style
        var seededSample: Bool
    }

    @ObservationIgnored private var seededSample = false

    nonisolated static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    nonisolated static var mediaFolder: URL {
        let url = documents.appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init(fileURL: URL = Store.documents.appendingPathComponent("cutroom.json")) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            projects = snapshot.projects
            style = snapshot.style
            seededSample = snapshot.seededSample
            // Freeze legacy projects at their last saved defaults before future learning.
            for index in projects.indices where projects[index].style == nil { projects[index].style = style }
            saveNow()
        }
    }

    /// Adds the built-in project the first time the app runs.
    func seedSampleIfNeeded() async {
        guard !seededSample else { return }
        seededSample = true
        await addSample()
    }

    // MARK: Persistence

    func save() {
        saveTask?.cancel()
        let snapshot = Snapshot(projects: projects, style: style, seededSample: seededSample)
        let url = fileURL
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }

    func saveNow() {
        saveTask?.cancel()
        let snapshot = Snapshot(projects: projects, style: style, seededSample: seededSample)
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Projects

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Project) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        change(&projects[index])
        save()
    }

    func add(_ project: Project) {
        var project = project
        if project.style == nil { project.style = style }
        projects.insert(project, at: 0)
        save()
    }

    func delete(_ id: UUID) {
        guard let project = project(id) else { return }
        if case .file(let name) = project.media {
            try? FileManager.default.removeItem(at: Store.mediaFolder.appendingPathComponent(name))
        }
        projects.removeAll { $0.id == id }
        save()
    }

    @discardableResult
    func addSample() async -> UUID? {
        guard var project = await SampleProject.build() else { return nil }
        Analyzer.applyStyle(style, to: &project)
        add(project)
        return project.id
    }

    func mediaURL(for project: Project) -> URL? {
        switch project.media {
        case .bundled(let name):
            let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
            return Bundle.main.url(forResource: parts.first, withExtension: parts.count > 1 ? parts[1] : nil)
        case .file(let name):
            let url = Store.mediaFolder.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    // MARK: Edits that teach the style

    /// Records a keep or cut and updates the style when the choice goes against its default.
    func decide(_ segment: Segment, _ decision: Decision, in id: UUID) {
        let wasDefault = EditEngine.defaultDecision(for: segment, style: project(id)?.style ?? style)
        update(id) { $0.decisions[segment.id] = decision }

        switch segment.kind {
        case .aside:
            if decision == .keep, style.asides == .trim {
                style.asides = .keep
                learn("asides", "Asides: Keep", "Future asides will be suggested as keep.")
            } else if decision == .cut, style.asides == .keep {
                style.asides = .trim
                learn("asides", "Asides: Trim", "Future asides will be suggested as cut.")
            }
        case .pause:
            if decision == .cut, wasDefault == .keep, style.pauses != .tightest {
                style.pauses = segment.duration >= Style.Pauses.tight.threshold ? .tight : .tightest
                learn("pauses", "Pauses: \(style.pauses.label)",
                      "Silences over \(String(format: "%.2g", style.pauses.threshold))s will be cut by default.")
            } else if decision == .keep, wasDefault == .cut {
                keptPauses += 1
                if keptPauses >= 2, style.pauses != .natural {
                    keptPauses = 0
                    style.pauses = style.pauses == .tightest ? .tight : .natural
                    learn("pauses", "Pauses: \(style.pauses.label)",
                          "Only silences over \(String(format: "%.2g", style.pauses.threshold))s will be cut by default.")
                }
            }
        default:
            break
        }
        save()
    }

    func setStyle(_ value: Style, in id: UUID) {
        update(id) { project in
            let previous = project.style ?? style
            var proposed = project
            proposed.pace = [:]
            proposed.order = proposed.originalOrder
            Analyzer.applyStyle(value, to: &proposed)
            if previous.pace != value.pace { project.pace = proposed.pace }
            if previous.order != value.order { project.order = proposed.order }
            project.style = value
        }
    }

    /// Changes words/captions only; source times, cuts, ordering and rates remain intact.
    func correctTranscript(_ segmentID: String, text: String, in id: UUID) {
        let corrected = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !corrected.isEmpty else { return }
        update(id) { project in
            for b in project.beats.indices {
                if let s = project.beats[b].segments.firstIndex(where: { $0.id == segmentID && $0.kind != .pause }) {
                    project.beats[b].segments[s].text = corrected
                }
            }
            if var opener = project.openerCandidate {
                var pieces: [String] = []
                for beat in project.beats {
                    for segment in beat.segments {
                        if segment.kind != .pause && segment.start >= opener.start - 0.001 && segment.end <= opener.end + 0.001 {
                            pieces.append(segment.text)
                        }
                    }
                }
                opener.text = pieces.joined(separator: " ")
                project.openerCandidate = opener
            }
        }
    }

    func clearDecision(_ segmentID: String, in id: UUID) {
        update(id) { $0.decisions[segmentID] = nil }
    }

    func move(beat beatID: String, to index: Int, in id: UUID) {
        guard let project = project(id), let from = project.order.firstIndex(of: beatID), from != index else { return }
        update(id) {
            $0.order.remove(at: from)
            $0.order.insert(beatID, at: min(max(0, index), $0.order.count))
        }
        if index < from, style.order == .asShot {
            style.order = .yourWay
            learn("order", "Order: Your way", "Payoff beats will be suggested earlier.")
        }
    }

    func setPace(_ rate: Double, beat beatID: String, in id: UUID) {
        update(id) { $0.pace[beatID] = abs(rate - 1) < 0.005 ? nil : rate }
    }

    /// Called when a pacing drag ends.
    func paceEdited(in id: UUID) {
        guard let project = project(id) else { return }
        let faster = project.pace.values.filter { $0 > 1.04 }.count
        if faster >= 2, style.pace == .natural {
            style.pace = .brisk
            learn("pace", "Pace: Brisk", "Slow beats will be sped up by default.")
        }
    }

    private func learn(_ key: String, _ title: String, _ message: String) {
        learned.insert(key)
        toast = Toast(title: title, message: message)
        save()
    }

    func show(_ title: String, _ message: String) {
        toast = Toast(title: title, message: message)
    }
}

