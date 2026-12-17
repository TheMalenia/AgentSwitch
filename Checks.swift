import Foundation
@main struct Checks {
 static func main() throws {
    let a = Profile(id: UUID(), name: "Work")
    let b = Profile(id: UUID(), name: "Work")
    precondition(a.home != b.home && a.dataPath != b.dataPath)
    precondition(a.matches(a.arguments[0]) && !b.matches(a.arguments[0]))
    precondition(!Profile.original.matches(a.arguments[0]) && Profile.original.arguments.isEmpty)
    let restored = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(a))
    precondition(restored.home == a.home)
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let slots = LoginSlots(main: folder.appending(path: "main"), record: folder.appending(path: "state"))
    let fm = FileManager.default
    let base = Profile.original.id
    let first = slots.slot(a.id)
    let second = slots.slot(b.id)
    precondition(b.needsSignIn(active: a.id, slots: slots))
    precondition(b.needsSignIn(active: Profile.original.id, slots: slots))
    precondition(!a.needsSignIn(active: a.id, slots: slots))
    precondition(!Profile.original.needsSignIn(active: a.id, slots: slots))
    let files = [slots.main, first, second]
    for (url, name) in zip(files, ["Default", "A", "B"]) {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        precondition(fm.createFile(atPath: url.path, contents: Data(name.utf8), attributes: [.posixPermissions: 0o600]))
    }
    precondition(!b.needsSignIn(active: a.id, slots: slots))
    func verify(_ id: UUID, _ expected: [String]) throws {
        let restarted = LoginSlots(main: slots.main, record: slots.record)
        let current = try restarted.current()
        let names = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        precondition(current == id && names == expected)
        let state = try JSONDecoder().decode(LoginSlots.State.self, from: Data(contentsOf: slots.record))
        precondition(state.pending == nil && state.active == id)
    }
    func mustFail(_ work: () throws -> UUID) {
        do { _ = try work(); fatalError("Unexpected switch success") } catch {}
    }
    let initial = ["Default","A","B"]
    let onA = ["A","Default","B"]
    let onB = ["B","A","Default"]
    let original = try slots.current()
    precondition(original == base)
    // Old-format records, both sides of the atomic file swap.
    let legacy = LoginSlots.State(active: base, pending: a.id, inode: try slots.number(first))
    try slots.save(legacy)
    try verify(base, initial)
    try slots.save(legacy)
    try slots.swap(slots.main, first)
    try verify(a.id, onA)

    // Missing target, insecure permissions and duplicate files must fail before staging.
    let backup = folder.appending(path: "backup")
    try fm.moveItem(at: second, to: backup)
    mustFail { try slots.select(from: a.id, to: b.id) }
    try fm.linkItem(at: first, to: second)
    mustFail { try slots.select(from: a.id, to: b.id) }
    try fm.removeItem(at: second)
    try fm.createSymbolicLink(at: second, withDestinationURL: backup)
    mustFail { try slots.select(from: a.id, to: b.id) }
    try fm.removeItem(at: second)
    try fm.moveItem(at: backup, to: second)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: second.path)
    mustFail { try slots.select(from: a.id, to: b.id) }
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: second.path)
    try verify(a.id, onA)
    mustFail { try slots.select(from: base, to: b.id) }
    // Fail each swap in turn, then fail rollback itself and retry after a restart.
    for failures in [[1], [2], [2,3]] {
        var test = slots
        var calls = 0
        test.swap = { left, right in
            calls += 1
            let activeText = try String(contentsOf: slots.main, encoding: .utf8)
            precondition(activeText == "A")
            if failures.contains(calls) { throw SwitchError("Injected swap failure") }
            try LoginSlots.swapFiles(left, right)
        }
        mustFail { try test.select(from: a.id, to: b.id) }
        precondition(calls == (failures == [1] ? 1 : 3))
        try verify(a.id, onA)
    }
    // Simulate process death before staging, after staging, and after committing.
    let before = try files.map(slots.number)
    let transaction = LoginSlots.State(active: a.id, pending: b.id, inode: before.last, before: before)
    // External replacement of main during staging must not strand the
    // two private files or convince us that the replacement belongs to A.
    try slots.save(transaction)
    try slots.swap(first, second)
    try fm.moveItem(at: slots.main, to: backup)
    precondition(fm.createFile(atPath: slots.main.path, contents: Data("external".utf8), attributes: [.posixPermissions: 0o600]))
    mustFail { try slots.current() }
    let privateNames = try [first,second].map { try String(contentsOf: $0, encoding: .utf8) }
    precondition(privateNames == ["Default","B"])
    try fm.removeItem(at: slots.main)
    try fm.moveItem(at: backup, to: slots.main)
    try verify(a.id, onA)
    try slots.save(transaction)
    try verify(a.id, onA)
    try slots.save(transaction)
    try slots.swap(first, second)
    try verify(a.id, onA)
    try slots.save(transaction)
    try slots.swap(first, second)
    try slots.swap(slots.main, first)
    try verify(b.id, onB)

    // Single-swap interruption and unexpected external replacement.
    let toDefault = LoginSlots.State(active: b.id, pending: base, inode: try slots.number(second),
                                     before: try [slots.main, second].map(slots.number))
    try slots.save(toDefault)
    try verify(b.id, onB)
    try slots.save(toDefault)
    try fm.moveItem(at: slots.main, to: backup)
    precondition(fm.createFile(atPath: slots.main.path, contents: Data("unknown".utf8), attributes: [.posixPermissions: 0o600]))
    let pending = try Data(contentsOf: slots.record)
    mustFail { try slots.current() }
    let unchanged = try Data(contentsOf: slots.record)
    precondition(unchanged == pending)
    try fm.removeItem(at: slots.main)
    try fm.moveItem(at: backup, to: slots.main)
    try slots.swap(slots.main, second)
    try verify(base, initial)

    for (old, next, layout) in [(base, a.id, onA), (a.id, b.id, onB), (b.id, a.id, onA),
                               (a.id, a.id, onA), (a.id, base, initial)] {
        let selected = try slots.select(from: old, to: next)
        precondition(selected == next)
        try verify(next, layout)
    }
    let sample = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":27,"windowDurationMins":300},"secondary":{"usedPercent":4,"windowMinutes":10080}}}}"#
    precondition(Usage.format(Data(sample.utf8)) == "5h 73% · 7d 96%")
    print("Profile, transaction, crash recovery, rollback, legacy and usage checks passed")
 }
}
