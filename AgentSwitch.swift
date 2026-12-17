import SwiftUI

@main struct AgentSwitch: App {
    @StateObject private var profiles = Profiles()
    private let gemini = GeminiStore()
    var menuTitle: String {
        if profiles.recoveryRequired { return "AgentSwitch ⚠︎" }
        let name = profiles.shared ? String(profiles.selected.name.prefix(12)) : "Default"
        return "◉ " + name + "  " + (profiles.usage.map { $0 + " left" } ?? "—")
    }
    var body: some Scene {
        MenuBarExtra {
            Panel(profiles: profiles, gemini: gemini)
        } label: {
            Text(menuTitle)
        }.menuBarExtraStyle(.window)
    }
}

struct Panel: View {
    @ObservedObject var profiles: Profiles
    @ObservedObject var gemini: GeminiStore
    @State private var pending: Profile?
    @State private var consent = false
    @State private var removing: Profile?

    private func editProfile(_ profile: Profile? = nil) {
        // Wait for the menu action to finish before giving the dialog keyboard focus.
        DispatchQueue.main.async { [profiles] in
            guard profiles.busy == nil, !profiles.recoveryRequired,
                  let item = ProfileNameDialog.prompt(for: profile, existing: profiles.all) else { return }
            if profile != nil {
                profiles.save(profiles.saved.map { $0.id == item.id ? item : $0 })
            } else {
                profiles.save(profiles.saved + [item])
                Task { await profiles.launch(item, setup: true) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("AgentSwitch", systemImage: "square.stack.3d.up.fill").font(.headline)
            if profiles.recoveryRequired {
                Text(profiles.message ?? "Could not verify the active account.").foregroundStyle(.orange)
                HStack {
                    Button("Retry recovery") { profiles.reloadSelection() }
                    Spacer()
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                }
            } else {
                controls
            }
        }.padding(16).frame(width: 365).onAppear { profiles.refresh() }
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(profiles.reading ? "ChatGPT · Refreshing…" : "ChatGPT · Remaining usage")
                    .font(.subheadline.monospacedDigit())
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await profiles.updateUsage() }
                }.labelStyle(.iconOnly).disabled(profiles.reading)
            }
            Toggle("Share local history and Dock login", isOn: Binding(get: { profiles.shared }, set: { enabled in
                if enabled { consent = true }
                else if profiles.active == Profile.original.id {
                    profiles.shared = false
                    UserDefaults.standard.set(false, forKey: "sharedLibrary")
                } else { profiles.message = "Switch to Default before turning sharing off." }
            })).toggleStyle(.switch).disabled(profiles.busy != nil)
            Text(profiles.shared ? "Quit ChatGPT and close Codex sessions before changing accounts. Both use the same local projects." : "Separate libraries. The Dock opens Default.")
                .font(.caption).foregroundStyle(.secondary)
                .alert("Share this Mac’s local Codex library?", isPresented: $consent) {
                    Button("Enable sharing") {
                        profiles.shared = true
                        UserDefaults.standard.set(true, forKey: "sharedLibrary")
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Switching exchanges local login files. ChatGPT, CLI and IDE will use the selected login. Continuing a local chat can send earlier content to the selected account. Cloud chats and existing private histories stay separate. Close all Codex clients before switching. Return to Default before signing out or removing AgentSwitch.")
                }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(profiles.all) { item in
                        HStack {
                            Button {
                                if profiles.needsSignIn(item) {
                                    Task { await profiles.launch(item, setup: true) }
                                } else if profiles.shared && profiles.active != item.id && profiles.desktopOpen {
                                    pending = item
                                } else { Task { await profiles.launch(item) } }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.isDefault ? "house.fill" : "person.fill")
                                        .foregroundStyle(item.isDefault ? Color.indigo : Color.teal)
                                        .frame(width: 32, height: 32)
                                        .background(.quaternary, in: Circle())
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).lineLimit(1).fontWeight(.medium)
                                        Text(profiles.needsSignIn(item) ? "Finish signing in" : (profiles.remaining[item.id].map { $0 + " left" } ?? (profiles.reading ? "Checking…" : "Usage unavailable")))
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if profiles.busy == item.id { ProgressView().controlSize(.small) }
                                    else if profiles.shared && profiles.active == item.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    } else if !profiles.shared && profiles.running[item.id] != nil {
                                        Text("Open").foregroundStyle(.green).font(.caption)
                                    } else { Image(systemName: "arrow.up.right").foregroundStyle(.secondary) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(profiles.busy != nil)
                            if !item.isDefault {
                                Menu {
                                    Button("Rename") { editProfile(item) }.disabled(profiles.busy != nil)
                                    Button("Remove from list", role: .destructive) { removing = item }
                                        .disabled(profiles.active == item.id || profiles.busy != nil)
                                } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel("Options for " + item.name)
                            }
                        }.padding(9).background(.background.opacity(0.55), in: .rect(cornerRadius: 10))
                    }
                }
            }.frame(height: min(196, CGFloat(profiles.all.count) * 64))
            if let message = profiles.message { Text(message).foregroundStyle(.orange) }
            Divider()
            GeminiSection(gemini: gemini)
            Divider()
            HStack {
                Button("Add profile", systemImage: "plus") { editProfile() }
                    .buttonStyle(.borderedProminent)
                    .disabled(profiles.busy != nil)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .alert("Quit ChatGPT and switch accounts?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button("Quit and switch") { Task { await profiles.launch(item, quitFirst: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Save your work and close Codex CLI and IDE sessions first. All ChatGPT instances will quit and ChatGPT will reopen with " + item.name + ".")
        }
        .alert("Remove profile from list?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { profiles.save(profiles.saved.filter { $0.id != removing.id }) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Local files and sign-in stay on disk. Sign out in the profile first if needed. Reusing the name creates a fresh profile.") }
    }
}
