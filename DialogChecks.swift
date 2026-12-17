import AppKit

@main @MainActor
struct DialogChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let second = Profile(id: UUID(), name: "Second")
        let existing = [Profile.original, second]
        for original in [nil, Optional(second)] {
            let text = original == nil ? "Third Account 123" : "Work 2026"
            // Drive only this test process's native field editor, one character at a time.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard let window = NSApp.modalWindow,
                      let editor = window.firstResponder as? NSTextView else {
                    fatalError("Name field did not receive focus")
                }
                editor.selectAll(nil)
                for character in text {
                    editor.insertText(String(character), replacementRange: editor.selectedRange())
                    try? await Task.sleep(for: .milliseconds(30))
                    precondition(window.firstResponder === editor)
                }
                precondition(editor.string == text)
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
            let result = ProfileNameDialog.prompt(for: original, existing: existing)
            precondition(result?.name == text)
            if let original { precondition(result?.id == original.id) }
        }
        print("Third profile and rename input passed")
    }
}
