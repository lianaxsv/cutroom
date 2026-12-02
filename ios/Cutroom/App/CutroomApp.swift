import SwiftUI

@main
struct CutroomApp: App {
    @State private var store = CutroomApp.makeStore()
    @Environment(\.scenePhase) private var phase

    init() {
        AudioSession.activate()
    }

    /// UI tests run against their own save file so they never touch real projects.
    private static func makeStore() -> Store {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-uitest") {
            let url = Store.documents.appendingPathComponent("cutroom-uitest.json")
            if arguments.contains("-reset") { try? FileManager.default.removeItem(at: url) }
            return Store(fileURL: url)
        }
        #endif
        return Store()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-milestones") { MilestoneView() }
                else { RootView() }
                #else
                RootView()
                #endif
            }
                .environment(store)
                .tint(Theme.accent)
                .preferredColorScheme(.light)
                .task { await store.seedSampleIfNeeded() }
        }
        .onChange(of: phase) { _, new in
            if new != .active { store.saveNow() }
        }
    }
}

enum Route: Hashable {
    case importing
    case editor(UUID)
    case export(UUID)
}

struct RootView: View {
    @Environment(Store.self) private var store
    @State private var path: [Route] = []
    @State private var importer = ImportModel()

    var body: some View {
        NavigationStack(path: $path) {
            RoomView(path: $path, importer: importer)
                .navigationDestination(for: Route.self) { route in
                    Group {
                        switch route {
                        case .importing:
                            ImportView(path: $path, importer: importer)
                        case .editor(let id):
                            EditorView(projectID: id, path: $path)
                        case .export(let id):
                            ExportView(projectID: id, path: $path)
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
                .toolbar(.hidden, for: .navigationBar)
        }
        .overlay(alignment: .top) { toastLayer }
        #if DEBUG
        .task {
            // UI tests hand a video straight to the importer: `-importPath /path/to/video.mp4`.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-importPath"), index + 1 < arguments.count, path.isEmpty {
                let url = URL(fileURLWithPath: arguments[index + 1])
                importer.start(source: url, name: url.lastPathComponent, store: store)
                path = [.importing]
            }
        }
        #endif
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: store.toast)
    }

    @ViewBuilder private var toastLayer: some View {
        if let toast = store.toast {
            ToastView(toast: toast)
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { store.toast = nil }
                .task(id: toast.id) {
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    if store.toast?.id == toast.id { store.toast = nil }
                }
                .zIndex(10)
        }
    }
}


#if DEBUG
private struct MilestoneView: View {
    @State private var tab: EditorTab = .edit
    @State private var showStyle = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Hello World").font(.display(30, .bold)).accessibilityIdentifier("helloWorld")
            Text("Cutroom · Hello Styles").font(.display(22, .semibold))
            Text("Funnel Display headings · System body text").font(.system(size: 14))
            HStack {
                ForEach(CutKind.allCases, id: \.self) { kind in
                    Text(kind.label).font(.system(size: 13, weight: .semibold))
                        .padding(8).foregroundStyle(kind.textColor).background(kind.color.opacity(0.18), in: Capsule())
                }
            }
            Text("Editing card").font(.display(20, .semibold))
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(radius: 16)
            Button("Review cuts") { tab = .review }.buttonStyle(.borderedProminent)
            StyleChips(showStyle: $showStyle)
            Spacer()
            TabBar(tab: $tab)
        }
        .padding(16).background(Theme.cream.ignoresSafeArea())
        .sheet(isPresented: $showStyle) { StyleSheet() }
    }
}
#endif
