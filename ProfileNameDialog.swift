import AppKit

@MainActor
enum ProfileNameDialog {
    static func prompt(for profile: Profile?, existing: [Profile]) -> Profile? {
        let dialog = NSAlert()
        dialog.messageText = profile == nil ? "Add profile" : "Rename profile"
        dialog.informativeText = "Enter a name for this ChatGPT account."
        let field = NSTextField(string: profile?.name ?? "")
        field.placeholderString = "Profile name"
        field.setAccessibilityLabel("Profile name")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        dialog.accessoryView = field
        dialog.addButton(withTitle: profile == nil ? "Create and open" : "Save")
        dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        dialog.window.initialFirstResponder = field
        NSApp.activate()
        while dialog.runModal() == .alertFirstButtonReturn {
            let input = field.currentEditor()?.string ?? field.stringValue
            let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                dialog.informativeText = "Enter a profile name."
            } else if existing.contains(where: {
                $0.id != profile?.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
            }) {
                dialog.informativeText = "That name is already in use. Choose another."
            } else {
                return Profile(id: profile?.id ?? UUID(), name: name)
            }
        }
        return nil
    }
}
