import AppKit

struct Profile: Codable, Identifiable {
    let id: UUID
    var name: String
    static let original = Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, name: "Default")
    var isDefault: Bool { id == Self.original.id }
    var folder: URL {
        URL.applicationSupportDirectory.appending(path: "MultiCodex/Profiles/\(id.uuidString)")
    }
    var dataPath: String { folder.appending(path: "Desktop").path }
    var home: String { folder.appending(path: "Home").path }
    var arguments: [String] { isDefault ? [] : ["--user-data-dir=" + dataPath] }
    // The active profile's private folder can hold Default's login.
    // Only an inactive profile with an empty slot is eligible for setup.
    func needsSignIn(active: UUID, slots: LoginSlots) -> Bool {
        guard !isDefault, id != active else { return false }
        return !FileManager.default.fileExists(atPath: slots.slot(id).path)
    }

    func matches(_ command: String) -> Bool {
        isDefault ? !command.contains("--user-data-dir=") : command.contains(arguments[0])
    }
    func configure(_ config: NSWorkspace.OpenConfiguration) throws {
        config.createsNewApplicationInstance = true
        guard !isDefault else { return }
        for path in [folder.path, home, dataPath] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        config.environment = ["CODEX_HOME": home, "CODEX_ELECTRON_USER_DATA_PATH": dataPath]
        config.arguments = arguments
    }
}

@MainActor final class Profiles: ObservableObject {
    private let key = "desktopProfiles"
    @Published var saved: [Profile] = []
    @Published var running: [UUID: NSRunningApplication] = [:]
    @Published var busy: UUID?
    @Published var message: String?
    var all: [Profile] { [.original] + saved }
    @Published var active = Profile.original.id
    @Published var remaining: [UUID:String] = [:]
    var usage: String? { remaining[active] }
    var desktopOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty }
    @Published var reading = false
    @Published var recoveryRequired = false
    @Published var shared = UserDefaults.standard.bool(forKey: "sharedLibrary")
    var selected: Profile { all.first { $0.id == active } ?? .original }
    let slots = LoginSlots(main: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/auth.json"),
                           record: URL.applicationSupportDirectory.appending(path: "MultiCodex/selection.json"))
    func updateUsage() async {
        guard !recoveryRequired, !reading, busy == nil else { return }
        reading = true
        await withTaskGroup(of: (UUID, String?).self) { group in
            for profile in all {
                let path = profile.id == active ? slots.main.deletingLastPathComponent().path :
                    (profile.isDefault ? selected.home : profile.home)
                group.addTask { (profile.id, Usage.read(home: path)) }
            }
            for await (id, value) in group where !recoveryRequired { remaining[id] = value }
        }
        reading = false
    }
    func switchLogin(to profile: Profile) throws {
        guard !reading else { throw SwitchError("Usage is refreshing. Try again in a moment.") }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty else {
            throw SwitchError("Quit all ChatGPT windows with ⌘Q and close Codex CLI and IDE sessions before switching.")
        }
        do {
            active = try slots.select(from: active, to: profile.id)
        } catch {
            reloadSelection()
            throw error
        }
    }

    func reloadSelection() {
        do {
            if let data = UserDefaults.standard.data(forKey: key) {
                saved = try JSONDecoder().decode([Profile].self, from: data)
            }
            let id = try slots.current()
            guard all.contains(where: { $0.id == id }) else {
                throw SwitchError("The selected account is missing from the profile list.")
            }
            if id != active { remaining = [:] }
            active = id
            if id != Profile.original.id { shared = true }
            recoveryRequired = false
            message = nil
        } catch {
            remaining = [:]
            recoveryRequired = true
            message = error.localizedDescription
        }
    }

    init() {
        reloadSelection()
        poll()
    }
    private var polling: Task<Void, Never>?
    func poll() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.updateUsage()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }
    func save(_ items: [Profile]) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(items), forKey: key)
            saved = items
        } catch { message = error.localizedDescription }
    }
    func refresh() {
        running = running.filter { !$0.value.isTerminated }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex") {
            guard !running.values.contains(app) else { continue }
            let task = Process(), pipe = Pipe()
            task.executableURL = URL(filePath: "/bin/ps")
            task.arguments = ["-p", String(app.processIdentifier), "-ww", "-o", "command="]
            task.standardOutput = pipe
            guard (try? task.run()) != nil else { continue }
            let command = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            if !command.isEmpty, let profile = all.first(where: { $0.matches(command) }) {
                running[profile.id] = app
            }
        }
    }
    func needsSignIn(_ profile: Profile) -> Bool {
        profile.needsSignIn(active: active, slots: slots)
    }

    func launch(_ target: Profile, setup: Bool = false, quitFirst: Bool = false) async {
        guard !recoveryRequired, busy == nil else { return }
        busy = target.id
        let previous = active
        defer {
            busy = nil
            if previous != active { Task { await self.updateUsage() } }
        }
        message = nil
        refresh()
        do {
            reloadSelection()
            guard !recoveryRequired, previous == active else {
                if !recoveryRequired { message = "Selection changed. Retry the switch." }
                return
            }
            guard all.contains(where: { $0.id == target.id }) else {
                throw SwitchError("Profile could not be found. Try adding it again.")
            }
            if setup && !needsSignIn(target) {
                throw SwitchError("Profile status changed. Select the profile again.")
            }
            let profile = shared && !setup ? Profile.original : target
            if shared && !setup && active != target.id {
                guard quitFirst || !desktopOpen else {
                    throw SwitchError("Select the account again to confirm switching.")
                }
                guard !needsSignIn(target) else {
                    throw SwitchError("Select the profile again to finish signing in.")
                }
                if quitFirst {
                    message = "Waiting for ChatGPT to quit…"
                    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex") {
                        _ = app.terminate()
                    }
                    for _ in 0..<150 where desktopOpen { try await Task.sleep(for: .milliseconds(200)) }
                    refresh()
                }
                if reading {
                    message = "Finishing usage check before switching…"
                    for _ in 0..<120 where reading { try await Task.sleep(for: .milliseconds(100)) }
                }
                message = nil
                try switchLogin(to: target)
                running.removeAll()
            }
            if let app = running[profile.id] {
                if app.activate(options: [.activateAllWindows]) { return }
                message = "Could not focus this window. Try opening it from the Dock."
                return
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else {
                message = "Install ChatGPT or Codex desktop in Applications first."
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            try profile.configure(config)
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            running[profile.id] = app
        } catch { if !recoveryRequired { message = error.localizedDescription } }
    }
}
