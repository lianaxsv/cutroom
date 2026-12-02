import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Home: projects in progress, the creator's style, and New cut.
struct RoomView: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]
    var importer: ImportModel

    @State private var showSources = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showStyle = false
    @State private var picked: PhotosPickerItem?
    @State private var renaming: Project?
    @State private var deleting: Project?
    @State private var newTitle = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "scissors").font(.system(size: 20, weight: .semibold))
                        Text("cutroom").font(.display(24, .bold)).kerning(-0.5)
                        Spacer()
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 18)

                    sectionTitle(store.projects.isEmpty ? "No projects yet" : "In progress")
                    if store.projects.isEmpty {
                        emptyState
                    } else {
                        VStack(spacing: 12) {
                            ForEach(Array(store.projects.enumerated()), id: \.element.id) { index, project in
                                if index == 0 { hero(project) } else { row(project) }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    sectionTitle("Style").padding(.top, 26)
                    StyleRows(showStyle: $showStyle)
                        .padding(.horizontal, 16)
                    Text("Updated from your keeps, cuts, reorders and pacing. Applied to each new cut.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                }
                .padding(.bottom, 120)
            }

            Button {
                showSources = true
            } label: {
                Label("New cut", systemImage: "plus")
            }
            .buttonStyle(PrimaryButtonStyle())
            .confirmationDialog("New cut", isPresented: $showSources, titleVisibility: .visible) {
                Button("Choose from Photos") { showPhotos = true }
                Button("Choose from Files") { showFiles = true }
                Button("Add the sample project") {
                    Task { if let id = await store.addSample() { path.append(.editor(id)) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Pick a video of someone talking.")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .padding(.top, 28)
            .frame(maxWidth: .infinity)
            // Content scrolling underneath fades out instead of showing through around the button.
            .background(LinearGradient(stops: [.init(color: Theme.cream.opacity(0), location: 0), .init(color: Theme.cream, location: 0.38)],
                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom).allowsHitTesting(false))
            .accessibilityIdentifier("newCut")
        }
        .background(Theme.cream.ignoresSafeArea())
        .photosPicker(isPresented: $showPhotos, selection: $picked, matching: .videos, preferredItemEncoding: .current)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie]) { result in
            if case .success(let url) = result { begin(url, name: url.lastPathComponent) }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            // Go to the import screen now. Photos can take several seconds to hand over a large video.
            importer.prepare()
            path.append(.importing)
            Task {
                do {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                        importer.fail("Photos couldn’t hand over that video. Try another one, or use Files.")
                        return
                    }
                    // The creator may have backed out while waiting.
                    guard path.last == .importing else { try? FileManager.default.removeItem(at: movie.url); return }
                    importer.start(source: movie.url, name: nil, store: store)
                } catch {
                    importer.fail(error.localizedDescription)
                }
            }
        }
        .sheet(isPresented: $showStyle) { StyleSheet() }
        .confirmationDialog("Delete this project?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let deleting { store.delete(deleting.id) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("The copy inside cutroom and its edit are removed. The original in Photos or Files is not touched.")
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Save") {
                if let renaming, !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    store.update(renaming.id) { $0.title = newTitle.trimmingCharacters(in: .whitespaces) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func begin(_ url: URL, name: String?) {
        importer.start(source: url, name: name, store: store)
        path.append(.importing)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
    }

    private func summary(_ project: Project) -> String {
        let cuts = EditEngine.cutCount(in: project, style: store.style)
        let state = project.exportedAt != nil ? "exported" : (project.decisions.isEmpty ? "ready to edit" : "\(cuts) cuts so far")
        return "\(project.duration.clock) raw · \(project.beats.count) \(project.beats.count == 1 ? "beat" : "beats") · \(state)"
    }

    private func hero(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Thumb(url: store.mediaURL(for: project), time: min(3, project.duration / 2), fill: false)
                .frame(height: 196)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.title)
                        .font(.display(20, .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(summary(project)).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                }
                Spacer(minLength: 0)
                Text("Open")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(Theme.accent, in: Capsule())
            }
            .padding(14)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .shadow(color: Color(hex: 0x321E0F, alpha: 0.12), radius: 16, y: 10)
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .onTapGesture { path.append(.editor(project.id)) }
        .contextMenu { menu(project) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("project-\(project.title)")
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 12) {
            Thumb(url: store.mediaURL(for: project), time: min(3, project.duration / 2))
                .frame(width: 48, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(project.title).font(.display(16, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(summary(project)).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
        }
        .padding(10)
        .card(radius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { path.append(.editor(project.id)) }
        .contextMenu { menu(project) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func menu(_ project: Project) -> some View {
        Button { newTitle = project.title; renaming = project } label: { Label("Rename", systemImage: "pencil") }
        Button {
            store.update(project.id) { p in
                p.decisions = [:]; p.pace = [:]; p.order = p.originalOrder; p.useOpener = false
            }
        } label: { Label("Reset the edit", systemImage: "arrow.counterclockwise") }
        Button(role: .destructive) { deleting = project } label: { Label("Delete", systemImage: "trash") }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film").font(.system(size: 28)).foregroundStyle(Theme.ink3)
            Text("Import a talking video to get a first cut.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .card()
        .padding(.horizontal, 16)
    }
}

/// The four style settings as a tappable list.
struct StyleRows: View {
    @Environment(Store.self) private var store
    @Binding var showStyle: Bool

    var body: some View {
        VStack(spacing: 0) {
            row("hare.fill", Theme.accent, "Pace", store.style.pace.label, last: false)
            row("timer", CutKind.pause.color, "Pauses", store.style.pauses.label, last: false)
            row("quote.bubble.fill", CutKind.aside.color, "Asides", store.style.asides.label, last: false)
            row("arrow.up.arrow.down", Theme.kept, "Order", store.style.order.label, last: true)
        }
        .card(radius: 14)
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ value: String, last: Bool) -> some View {
        Button { showStyle = true } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title).font(.system(size: 16)).foregroundStyle(Theme.ink)
                Spacer()
                Text(value).font(.system(size: 16)).foregroundStyle(Theme.ink3)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 55) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
    }
}

/// Edit the saved style directly.
struct StyleSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var projectID: UUID? = nil
    private var settings: Binding<Style> {
        Binding(get: { projectID.flatMap { store.project($0)?.style } ?? store.style }, set: { value in
            if let projectID { store.setStyle(value, in: projectID) }
            else { store.style = value; store.save() }
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Pace", selection: settings.pace) {
                        ForEach(Style.Pace.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text(projectID == nil
                         ? (settings.wrappedValue.pace == .brisk ? "On a new cut, kept pauses retain 25% of their length. Spoken words stay at normal speed." : "New cuts play every beat at the speed it was recorded.")
                         : "Brisk shortens kept pauses to 25%; Natural preserves them. Speech stays at normal speed. Switching resets graph adjustments; explicit keep/cut choices remain.")
                }
                Section {
                    Picker("Pauses", selection: settings.pauses) {
                        ForEach(Style.Pauses.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("Silences of \(String(format: "%.2g", settings.wrappedValue.pauses.threshold))s or longer are cut unless you keep them.")
                }
                Section {
                    Picker("Asides", selection: settings.asides) {
                        ForEach(Style.Asides.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text(settings.wrappedValue.asides == .keep ? "Tangents are suggested as keep." : "Tangents are suggested as cut.")
                }
                Section {
                    Picker("Order", selection: settings.order) {
                        ForEach(Style.Order.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text(projectID == nil
                         ? (settings.wrappedValue.order == .yourWay ? "On a new cut, the beat with the strongest line is moved to second." : "New cuts keep the order you recorded.")
                         : "Your way moves the beat with the strongest line to second. As shot restores the recorded order. Switching replaces an order you set in Story.")
                }
            }
            .pickerStyle(.segmented)
            .navigationTitle(projectID == nil ? "Style for new cuts" : "This cut’s style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: store.style) { _, _ in store.save() }
        }
        .presentationDetents([.medium, .large])
    }
}


