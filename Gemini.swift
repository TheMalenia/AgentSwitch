import SwiftUI

struct GeminiStatus: Decodable, Sendable {
    let email: String?
    let quota: String?
    let models: [String]
    let error: String?

    static func load(script: URL) throws -> Self {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(filePath: "/opt/homebrew/bin/python3")
        task.arguments = [script.path, "--status"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        task.currentDirectoryURL = FileManager.default.temporaryDirectory
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

@MainActor final class GeminiStore: ObservableObject {
    private let preference = URL.applicationSupportDirectory.appending(path: "MultiCodex/gemini-model.txt")
    @Published var selected: String
    @Published var status: GeminiStatus?
    @Published var busy = false
    @Published var error: String?
    @Published var showProgress = false
    private var polling: Task<Void, Never>?
    init() {
        selected = (try? String(contentsOf: preference, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? "gemini-4-neon-low"
        polling = Task { [weak self] in
            while !Task.isCancelled {
                let next = ContinuousClock.now.advanced(by: .seconds(60))
                guard self != nil else { return }
                await self?.refresh()
                do { try await Task.sleep(until: next, clock: .continuous) }
                catch { return }
            }
        }
    }
    deinit { polling?.cancel() }

    func choose(_ id: String) {
        guard status?.models.contains(id) == true else { return }
        do {
            try id.write(to: preference, atomically: true, encoding: .utf8)
            selected = id
            error = nil
        } catch { self.error = "Could not save the Gemini preference." }
    }

    func refresh(manual: Bool = false) async {
        guard !busy else { return }
        busy = true
        showProgress = manual || status == nil
        defer { busy = false; showProgress = false }
        do {
            guard let script = Bundle.main.url(forResource: "gemini_tool", withExtension: "py")
            else { throw CocoaError(.fileNoSuchFile) }
            let result = try await Task.detached { try GeminiStatus.load(script: script) }.value
            status = result
            error = result.error
            if !result.models.isEmpty && !result.models.contains(selected) {
                error = "Saved model unavailable. Choose a model."
            }
        } catch {
            status = nil
            self.error = "Could not load Antigravity status."
        }
    }
}

struct GeminiSection: View {
    @ObservedObject var gemini: GeminiStore

    private func title(_ id: String) -> String {
        id.replacingOccurrences(of: "gemini-4-", with: "").replacingOccurrences(of: "-", with: " · ")
            .capitalized.replacingOccurrences(of: "Xhigh", with: "XHigh")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Gemini · Antigravity", systemImage: "sparkles").font(.headline)
                Spacer()
                if gemini.showProgress { ProgressView().controlSize(.small) }
                Button("Refresh Gemini", systemImage: "arrow.clockwise") {
                    Task { await gemini.refresh(manual: true) }
                }.labelStyle(.iconOnly).disabled(gemini.busy)
            }
            if let account = gemini.status?.email {
                Text(verbatim: account).lineLimit(1).truncationMode(.middle)
                Text(gemini.status?.quota.map { $0 + " left" } ?? "Usage unavailable")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack {
                    Text("Ask Gemini").foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(gemini.status?.models ?? [], id: \.self) { model in
                            Button {
                                gemini.choose(model)
                            } label: {
                                if model == gemini.selected { Label(title(model), systemImage: "checkmark") }
                                else { Text(title(model)) }
                            }
                        }
                    } label: { Text(title(gemini.selected)) }
                    .fixedSize().disabled(gemini.status?.models.isEmpty != false)
                }
                Text("Used when you ask Gemini without naming a model.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = gemini.error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }
}
