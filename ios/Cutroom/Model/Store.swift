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
    /// Style settings a correction changed in this session, per project. Shown with a green outline in that project's editor.
    var learned: [UUID: Set<String>] = [:]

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

    /// The style a project's defaults come from: its own copy, or the shared one for documents saved before projects had one.
    func style(for id: UUID) -> Style { project(id)?.style ?? style }

    /// Records a keep or cut. When the choice goes against the default, the style learns from it: the project being edited
    /// and future imports change, other existing projects keep the style they were cut with.
    func decide(_ segment: Segment, _ decision: Decision, in id: UUID) {
        let current = style(for: id)
        let wasDefault = EditEngine.defaultDecision(for: segment, style: current)
        var lesson: Lesson?

        switch segment.kind {
        case .aside:
            if decision == .keep, current.asides == .trim {
                lesson = Lesson(key: "asides", title: "Asides: Keep", message: "Future asides will be suggested as keep.") { $0.asides = .keep }
            } else if decision == .cut, current.asides == .keep {
                lesson = Lesson(key: "asides", title: "Asides: Trim", message: "Future asides will be suggested as cut.") { $0.asides = .trim }
            }
        case .pause:
            if decision == .cut, wasDefault == .keep, current.pauses != .tightest {
                let next: Style.Pauses = segment.duration >= Style.Pauses.tight.threshold ? .tight : .tightest
                lesson = Lesson(key: "pauses", title: "Pauses: \(next.label)",
                                message: "Silences over \(String(format: "%.2g", next.threshold))s will be cut by default.") { $0.pauses = next }
            } else if decision == .keep, wasDefault == .cut {
                keptPauses += 1
                if keptPauses >= 2, current.pauses != .natural {
                    keptPauses = 0
                    let next: Style.Pauses = current.pauses == .tightest ? .tight : .natural
                    lesson = Lesson(key: "pauses", title: "Pauses: \(next.label)",
                                    message: "Only silences over \(String(format: "%.2g", next.threshold))s will be cut by default.") { $0.pauses = next }
                }
            }
        default:
            break
        }
        apply(lesson, in: id) { $0.decisions[segment.id] = decision }
    }

    /// Something a correction teaches the style.
    private struct Lesson {
        var key: String
        var title: String
        var message: String
        var change: (inout Style) -> Void
    }

    /// Makes an edit and, in the same step so Undo takes both back together, applies what it taught.
    private func apply(_ lesson: Lesson?, in id: UUID, edit: (inout Project) -> Void) {
        let base = style(for: id)
        update(id) { project in
            edit(&project)
            if let lesson {
                var own = project.style ?? base
                lesson.change(&own)
                project.style = own
            }
        }
        guard let lesson else { return }
        lesson.change(&style)
        learned[id, default: []].insert(lesson.key)
        toast = Toast(title: lesson.title, message: lesson.message)
        save()
    }

    func setStyle(_ value: Style, in id: UUID) {
        update(id) { project in
            let previous = project.style ?? style
            var proposed = project
            proposed.pace = [:]
            proposed.order = proposed.originalOrder
            Analyzer.applyStyle(value, to: &proposed)
            if previous.pace != value.pace { project.pace = [:]; project.pauseRetention = nil }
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
        var lesson: Lesson?
        if index < from, style(for: id).order == .asShot {
            lesson = Lesson(key: "order", title: "Order: Your way", message: "Payoff beats will be suggested earlier.") { $0.order = .yourWay }
        }
        apply(lesson, in: id) {
            $0.order.remove(at: from)
            $0.order.insert(beatID, at: min(max(0, index), $0.order.count))
        }
    }

    /// Pair two recordings from the same video. A donor belongs to exactly one pair.
    func linkTake(_ donorID: String, to beatID: String, in id: UUID) {
        guard let project = project(id), donorID != beatID, project.beat(donorID) != nil, project.beat(beatID) != nil,
              project.alternateTakes?[beatID] == nil, project.alternateTakes?[donorID] == nil,
              !(project.alternateTakes ?? [:]).values.contains(donorID), !(project.alternateTakes ?? [:]).values.contains(beatID) else { return }
        update(id) {
            if $0.alternateTakes == nil { $0.alternateTakes = [:] }
            $0.alternateTakes?[beatID] = donorID
            // A cold open must not reintroduce footage from the unselected recording.
            $0.useOpener = false
        }
    }

    func selectTake(_ alternate: Bool, beat beatID: String, in id: UUID) {
        guard project(id)?.alternateTakes?[beatID] != nil else { return }
        update(id) {
            if $0.selectedAlternates == nil { $0.selectedAlternates = [] }
            if alternate { $0.selectedAlternates?.insert(beatID) } else { $0.selectedAlternates?.remove(beatID) }
            $0.useOpener = false
        }
    }

    func unlinkTake(_ beatID: String, in id: UUID) {
        update(id) { $0.alternateTakes?[beatID] = nil; $0.selectedAlternates?.remove(beatID) }
    }

    /// A new graph gesture replaces pause decisions for this beat; subsequent review choices override it.
    func setPauseRetention(_ fraction: Double, beat beatID: String, in id: UUID) {
        guard fraction.isFinite, let beat = project(id)?.activeBeat(beatID), beat.segments.contains(where: { $0.kind == .pause }) else { return }
        update(id) {
            if $0.pauseRetention == nil { $0.pauseRetention = [:] }
            $0.pauseRetention?[beatID] = min(1, max(0, fraction))
            for pause in beat.segments where pause.kind == .pause { $0.decisions[pause.id] = nil }
        }
    }

    func show(_ title: String, _ message: String) {
        toast = Toast(title: title, message: message)
    }
}


