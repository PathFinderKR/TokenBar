import Foundation

// MARK: - Model

struct UsageWindow: Codable, Equatable {
    var usedPercent: Double
    var resetsAt: Date?

    /// A window whose reset time has passed is full again.
    func left(at now: Date = Date()) -> Int {
        if let resetsAt, resetsAt <= now { return 100 }
        return Int(max(0, min(100, 100 - usedPercent)).rounded())
    }

    func resetText(at now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let seconds = resetsAt.timeIntervalSince(now)
        return seconds <= 0 ? "window reset" : "resets in \(shortDuration(seconds))"
    }
}

struct Limits: Codable, Equatable {
    var fiveHour: UsageWindow?
    var weekly: UsageWindow?
    var updatedAt: Date

    var isEmpty: Bool { fiveHour == nil && weekly == nil }
}

func shortDuration(_ seconds: TimeInterval) -> String {
    let minutes = max(1, Int(seconds / 60))
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 48 * 60 { return "\(minutes / 60)h" }
    return "\(minutes / 1440)d"
}

func number(_ value: Any?) -> Double? {
    (value as? NSNumber)?.doubleValue
}

func date(_ value: Any?) -> Date? {
    number(value).map { Date(timeIntervalSince1970: $0) }
}

// MARK: - Running command-line tools

enum Shell {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// Apps opened from Finder get a minimal PATH, so ask the login shell for the real one (nvm, Homebrew…).
    static let path: String = {
        var dirs: [String] = []
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let result = run(shell, ["-lic", "printf '\\n@@PATH@@%s\\n' \"$PATH\""], path: nil, timeout: 10)
        if let line = result?.output.components(separatedBy: "\n").last(where: { $0.hasPrefix("@@PATH@@") }) {
            dirs = line.dropFirst("@@PATH@@".count).split(separator: ":").map(String.init)
        }
        dirs += ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                 "/Applications/Codex.app/Contents/Resources", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        return dirs.filter { seen.insert($0).inserted }.joined(separator: ":")
    }()

    static func findAll(_ tool: String) -> [String] {
        path.split(separator: ":").map { "\($0)/\(tool)" }
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func find(_ tool: String) -> String? { findAll(tool).first }

    static func environment(path: String?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let path { env["PATH"] = path }
        return env
    }

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Output goes to a file, so background jobs started by a shell profile can't keep us waiting on a pipe.
    static func run(_ tool: String, _ args: [String], path: String?, timeout: TimeInterval) -> (status: Int32, output: String)? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tokenbar-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let out = try? FileHandle(forWritingTo: file) else { return nil }
        defer {
            try? out.close()
            try? FileManager.default.removeItem(at: file)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.environment = environment(path: path)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        let data = (try? Data(contentsOf: file)) ?? Data()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

// MARK: - Codex (documented `codex app-server` protocol; Codex keeps its own sign-in)

enum CodexResult: Equatable {
    case ok(plan: String?, limits: Limits)
    case signedOut
    case notInstalled
    case failed(String)
}

enum Codex {
    /// Several copies of Codex can be installed and an old one may not support this, so try each.
    static func read() -> CodexResult {
        var first: CodexResult?
        for tool in Shell.findAll("codex").prefix(4) {
            let result = read(tool: tool, timeout: 25)
            if case .ok = result { return result }
            if first == nil { first = result }
        }
        return first ?? .notInstalled
    }

    private static func read(tool: String, timeout: TimeInterval) -> CodexResult {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["app-server"]
        process.environment = Shell.environment(path: Shell.path)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failed("Codex couldn't start") }

        // Stopping the process ends its output, which also ends a pending read below.
        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }

        var buffer = Data()
        func send(_ message: [String: Any]) {
            guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
            data.append(10)
            try? input.fileHandleForWriting.write(contentsOf: data)
        }
        /// Waits for the reply with this id, skipping notifications.
        func reply(_ id: Int) -> [String: Any]? {
            while true {
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[buffer.startIndex..<end])
                    buffer = Data(buffer[buffer.index(after: end)...])
                    guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                          object["method"] == nil,
                          let replyID = number(object["id"]), Int(replyID) == id else { continue }
                    return object
                }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { return nil }
                buffer.append(chunk)
            }
        }

        let client: [String: Any] = ["name": "tokenbar", "title": "TokenBar", "version": "1.0.0"]
        send(["method": "initialize", "id": 1, "params": ["clientInfo": client]])
        guard let hello = reply(1) else { return .failed("Codex stopped or didn't answer") }
        guard hello["result"] != nil else { return .failed(message(hello)) }
        send(["method": "initialized", "params": [String: Any]()])

        send(["method": "account/read", "id": 2, "params": ["refreshToken": false]])
        guard let accountReply = reply(2) else { return .failed("No account reply from Codex") }
        guard let account = accountReply["result"] as? [String: Any] else { return .failed(message(accountReply)) }
        guard let info = account["account"] as? [String: Any],
              info["type"] as? String == "chatgpt" else { return .signedOut }

        send(["method": "account/rateLimits/read", "id": 3])
        guard let answer = reply(3) else { return .failed("No usage reply from Codex") }
        if answer["error"] != nil {
            let text = message(answer).lowercased()
            let signs = ["401", "unauthorized", "authentication required", "token_invalidated", "log in", "sign in"]
            return signs.contains(where: { text.contains($0) }) ? .signedOut : .failed(message(answer))
        }
        guard let result = answer["result"] as? [String: Any], let limits = parse(result) else {
            return .failed("Codex returned no usage windows")
        }
        return .ok(plan: info["planType"] as? String, limits: limits)
    }

    private static func message(_ reply: [String: Any]) -> String {
        let error = reply["error"] as? [String: Any]
        return error?["message"] as? String ?? "Unknown Codex error"
    }

    static func parse(_ result: [String: Any], now: Date = Date()) -> Limits? {
        let buckets = result["rateLimitsByLimitId"] as? [String: Any]
        guard let bucket = (buckets?["codex"] as? [String: Any]) ?? (result["rateLimits"] as? [String: Any]) else { return nil }
        var limits = Limits(fiveHour: nil, weekly: nil, updatedAt: now)
        // Go by each window's length: which one is "primary" can differ between plans.
        for key in ["primary", "secondary"] {
            guard let entry = bucket[key] as? [String: Any], let used = number(entry["usedPercent"]) else { continue }
            let window = UsageWindow(usedPercent: used, resetsAt: date(entry["resetsAt"]))
            let minutes = number(entry["windowDurationMins"]) ?? (key == "primary" ? 300 : 10080)
            if minutes <= 1440 { limits.fiveHour = window } else { limits.weekly = window }
        }
        return limits.isEmpty ? nil : limits
    }
}

// MARK: - Claude Code (documented status line data; Claude Code keeps its own sign-in)

enum Claude {
    static let folder = URL(fileURLWithPath: Shell.home).appendingPathComponent(".tokenbar")
    static var dataFile: URL { folder.appendingPathComponent("claude.json") }

    static func load() -> Limits? {
        guard let data = try? Data(contentsOf: dataFile),
              let limits = try? JSONDecoder().decode(Limits.self, from: data), !limits.isEmpty else { return nil }
        return limits
    }

    /// Takes what Claude Code passes to its status line and keeps only the two usage windows.
    static func ingest(_ input: Data, now: Date = Date()) {
        guard let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              let rates = object["rate_limits"] as? [String: Any] else { return }
        func window(_ key: String) -> UsageWindow? {
            guard let entry = rates[key] as? [String: Any], let used = number(entry["used_percentage"]) else { return nil }
            return UsageWindow(usedPercent: used, resetsAt: date(entry["resets_at"]))
        }
        // An idle session can still report an earlier window, so never step back to one.
        func newer(_ new: UsageWindow?, _ old: UsageWindow?) -> UsageWindow? {
            guard let new else { return old }
            if let a = new.resetsAt, let b = old?.resetsAt, a < b.addingTimeInterval(-60) { return old }
            return new
        }
        let five = window("five_hour")
        let week = window("seven_day")
        guard five != nil || week != nil else { return }
        let old = load()
        let merged = Limits(fiveHour: newer(five, old?.fiveHour), weekly: newer(week, old?.weekly), updatedAt: now)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(merged) {
            try? data.write(to: dataFile, options: .atomic)
        }
    }

    /// nil when it can't tell.
    static func signedIn(_ tool: String) -> Bool? {
        guard let result = Shell.run(tool, ["auth", "status"], path: Shell.path, timeout: 20),
              let start = result.output.firstIndex(of: "{") else { return nil }
        let json = Data(result.output[start...].utf8)
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        return object["loggedIn"] as? Bool
    }

    /// The line the person adds to ~/.claude/settings.json themselves. TokenBar never edits that file.
    static func setupLine(binary: String) -> String {
        "\"statusLine\": { \"type\": \"command\", \"command\": \"\(Shell.quote(binary)) --claude-statusline\" }"
    }
}
