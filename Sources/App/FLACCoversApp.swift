import SwiftUI
import UniformTypeIdentifiers

@main
struct FLACCoversApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("FLAC Covers", id: "main") { ContentView() }
            .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class Model: ObservableObject {
    enum Phase: Equatable { case empty, scanning, ready, working }

    @Published var phase = Phase.empty
    @Published var folder: URL?
    @Published var total = 0
    @Published var toDo: [URL] = []
    @Published var done: [URL] = []
    @Published var noCover = 0
    @Published var foreign = 0
    @Published var problems: [String] = []
    @Published var progress = 0
    @Published var progressTotal = 0
    @Published var summary: String?
    private var task: Task<Void, Never>?

    var isBusy: Bool { phase == .scanning || phase == .working }

    func open(_ url: URL) {
        guard !isBusy else { return }
        folder = url
        summary = nil
        problems = []
        task = Task { await scan() }
    }

    func add() { run(toDo, action: CoverTool.addCover) { "Covers added: \($0)" } }
    func remove() { run(done, action: CoverTool.removeCover) { "Tags removed: \($0)" } }
    func cancel() { task?.cancel() }

    private func scan() async {
        guard let folder else { return }
        phase = .scanning
        (progress, progressTotal, toDo, done, noCover, foreign) = (0, 0, [], [], 0, 0)
        let files = await Task.detached { CoverTool.findFLACs(in: folder) }.value
        total = files.count
        progressTotal = files.count
        for file in files {
            if Task.isCancelled { break }
            switch await Task.detached(operation: { CoverTool.state(of: file) }).value {
            case .needsCover: toDo.append(file)
            case .done: done.append(file)
            case .noCover: noCover += 1
            case .foreignTag: foreign += 1
            case .failed(let error): report(file, error)
            }
            progress += 1
        }
        phase = .ready
    }

    private func run(_ files: [URL], action: @escaping @Sendable (URL) throws -> Bool, message: @escaping (Int) -> String) {
        guard !isBusy else { return }
        phase = .working
        (progress, progressTotal, summary, problems) = (0, files.count, nil, [])
        task = Task {
            var changed = 0
            for file in files {
                if Task.isCancelled { break }
                // The current file always finishes; cancelling stops before the next one.
                switch await Task.detached(operation: { Result { try action(file) } }).value {
                case .success(true): changed += 1
                case .success(false): break
                case .failure(let error): report(file, error)
                }
                progress += 1
            }
            let failures = problems
            summary = message(changed)
            task = Task {
                problems = []
                await scan()
                problems = failures + problems.filter { !failures.contains($0) }
            }
        }
    }

    private func report(_ file: URL, _ error: Error) {
        problems.append("\(file.lastPathComponent): \(error.localizedDescription)")
    }
}

struct ContentView: View {
    @StateObject private var model = Model()
    @State private var confirmRemoval = false
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            folderRow
            if model.isBusy { progress } else if model.phase == .ready { results }
        }
        .padding(24)
        .frame(width: 460)
        .background(isTargeted ? Color.accentColor.opacity(0.12) : .clear)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.hasDirectoryPath) else { return false }
            model.open(url)
            return true
        } isTargeted: { isTargeted = $0 }
        .confirmationDialog(
            "Remove the added tags from \(model.done.count) files?",
            isPresented: $confirmRemoval
        ) {
            Button("Remove Tags", role: .destructive) { model.remove() }
        } message: {
            Text("The files return to how they were, and Finder shows the note icon again.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("FLAC covers in Finder").font(.title2.bold())
            Text("Adds an ID3 tag with the cover each FLAC file already contains. The audio does not change.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var folderRow: some View {
        HStack {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text(model.folder?.path(percentEncoded: false) ?? "Choose a folder or drag it here")
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Choose Folder…", action: chooseFolder).disabled(model.isBusy)
        }
    }

    private var progress: some View {
        HStack {
            ProgressView(value: Double(model.progress), total: Double(max(model.progressTotal, 1))) {
                Text(model.phase == .scanning ? "Checking files…" : "Writing files…")
            } currentValueLabel: {
                Text("\(model.progress) / \(model.progressTotal)").monospacedDigit()
            }
            Button("Stop") { model.cancel() }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary = model.summary {
                Label(summary, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if model.total == 0 {
                Text("There are no FLAC files in this folder.")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    row("To do", model.toDo.count)
                    row("Done", model.done.count)
                    if model.noCover > 0 { row("No cover inside", model.noCover) }
                    if model.foreign > 0 { row("ID3 tag from another app, skipped", model.foreign) }
                }
            }
            if !model.problems.isEmpty {
                Text("Problems (\(model.problems.count))").bold()
                ScrollView {
                    Text(model.problems.joined(separator: "\n"))
                        .font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 90)
            }
            HStack {
                Button("Remove Added Tags…") { confirmRemoval = true }
                    .disabled(model.done.isEmpty)
                Spacer()
                Button("Add Covers") { model.add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.toDo.isEmpty)
            }
        }
    }

    private func row(_ title: String, _ count: Int) -> some View {
        GridRow {
            Text(title)
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { model.open(url) }
    }
}
