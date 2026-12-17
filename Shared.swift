import Foundation
import Darwin

struct SwitchError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// The selected login lives in the normal desktop home. Its private slot
// holds the original login until we switch back. Never parse token contents.
struct LoginSlots {
    let main: URL
    let record: URL
    struct State: Codable {
        let active: UUID
        var pending: UUID?
        var inode: UInt64?
        var before: [UInt64]?
    }
    func number(_ url: URL) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let n = attrs[.systemFileNumber] as? NSNumber,
              let permissions = attrs[.posixPermissions] as? NSNumber,
              permissions.intValue & 0o077 == 0 else {
            throw SwitchError("Expected a private, regular login file.")
        }
        return n.uint64Value
    }
    func save(_ state: State) throws {
        try JSONEncoder().encode(state).write(to: record, options: .atomic)
    }
    // The record's directory also owns Profiles/. Only derive paths from IDs,
    // never from strings supplied by a recovery record.
    func slot(_ id: UUID) -> URL {
        record.deletingLastPathComponent().appending(path: "Profiles/\(id.uuidString)/Home/auth.json")
    }

    private func files(from old: UUID, to next: UUID) -> [URL] {
        [main] + [old, next].filter { $0 != Profile.original.id }.map(slot)
    }

    private func locked(_ body: () throws -> UUID) throws -> UUID {
        try FileManager.default.createDirectory(at: record.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(record.path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw SwitchError("Another switch is in progress.") }
        return try body()
    }

    static func swapFiles(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
    var swap: (URL, URL) throws -> Void = LoginSlots.swapFiles

    func current() throws -> UUID {
        try locked { try recover() }
    }

    private func recover() throws -> UUID {
        let state: State
        do { state = try JSONDecoder().decode(State.self, from: Data(contentsOf: record)) }
        catch CocoaError.fileReadNoSuchFile { return Profile.original.id }
        guard let next = state.pending else { return state.active }
        let unknown = SwitchError("Could not verify the active login after an interruption. Close Codex clients and check the account files before retrying.")
        guard next != state.active else { throw unknown }
        let paths = files(from: state.active, to: next)
        let live = try paths.map(number)
        guard Set(live).count == live.count else { throw unknown }
        var result = state.active
        if let before = state.before {
            guard before.count == paths.count, Set(before).count == before.count else { throw unknown }
            var staged = before
            if paths.count == 3 { staged.swapAt(1, 2) }
            var final = staged
            final.swapAt(0, 1)
            if live == final {
                result = next
            } else if live != before {
                // Undo a proven private-slot swap even if another client
                // replaced main. Never infer who owns a replacement login.
                guard paths.count == 3, live.dropFirst() == staged.dropFirst() else { throw unknown }
                try swap(paths[1], paths[2])
                guard try paths.map(number) == before else { throw unknown }
            }
        } else {
            // Legacy single swap recorded only the incoming file's inode.
            guard paths.count == 2, let incoming = state.inode else { throw unknown }
            if live[0] == incoming { result = next }
            else if live[1] != incoming { throw unknown }
        }
        try save(State(active: result))
        return result
    }

    func select(from old: UUID, to next: UUID) throws -> UUID {
        try locked {
            guard try recover() == old else { throw SwitchError("Account changed. Retry the switch.") }
            if next == old { return old }
            let paths = files(from: old, to: next)
            let before = try paths.map(number)
            guard Set(before).count == paths.count else { throw SwitchError("Duplicate login files.") }
            try save(State(active: old, pending: next, inode: before.last, before: before))
            do {
                // [A, Default, B] -> [A, B, Default] -> [B, A, Default].
                // Staging touches only private slots. The last swap commits the selection.
                var expected = before
                if paths.count == 3 {
                    try swap(paths[1], paths[2])
                    expected.swapAt(1, 2)
                }
                guard try paths.map(number) == expected else { throw SwitchError("Login changed during switch.") }
                try swap(paths[0], paths[1])
            } catch {
                let restored = try recover()
                if restored == next { return next }
                throw error
            }
            return try recover()
        }
    }
}

enum Usage {
    static func format(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              object["id"] as? Int == 2, let result = object["result"] as? [String:Any],
              let limits = result["rateLimits"] as? [String:Any] else { return nil }
        let parts = ["primary","secondary"].compactMap { key -> String? in
            guard let window = limits[key] as? [String:Any], let used = window["usedPercent"] as? NSNumber else { return nil }
            let m = (window["windowDurationMins"] ?? window["windowMinutes"]) as? Int ?? 0
            let label = m == 0 ? key : m % 1440 == 0 ? "\(m/1440)d" : m % 60 == 0 ? "\(m/60)h" : "\(m)m"
            return "\(label) \(max(0, min(100, 100 - used.intValue)))%"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func read(home: String) -> String? {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: "/opt/homebrew/bin/codex")
        process.arguments = ["app-server"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = home
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            defer { try? input.fileHandleForWriting.close(); if process.isRunning { process.terminate() }; process.waitUntilExit() }
            DispatchQueue.global().asyncAfter(deadline: .now()+10) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
            let request = """
            {"method":"initialize","id":1,"params":{"clientInfo":{"name":"agentswitch","version":"1.0"}}}
            {"method":"initialized"}
            {"method":"account/rateLimits/read","id":2}

            """
            try input.fileHandleForWriting.write(contentsOf: Data(request.utf8))
            var buffer = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    if let obj = try? JSONSerialization.jsonObject(with: line) as? [String:Any], obj["id"] as? Int == 2 { return format(line) }
                }
            }
        } catch { return nil }
        return nil
    }
}
