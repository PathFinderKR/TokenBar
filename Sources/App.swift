import AppKit
import ServiceManagement
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.contains("--claude-statusline") {
            Claude.ingest(FileHandle.standardInput.readDataToEndOfFile())
        } else if CommandLine.arguments.contains("--check") {
            print("ChatGPT: \(Codex.read())")
            let (state, limits) = UsageStore.readClaude()
            print("Claude: \(state) \(limits.map { "\($0)" } ?? "")")
        } else {
            TokenBarApp.main()
        }
    }
}

struct TokenBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            Panel(store: store)
        } label: {
            Image(nsImage: ringIcon(outer: store.codexWeeklyLeft, inner: store.claudeWeeklyLeft))
                .accessibilityLabel("TokenBar usage limits")
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Colors (each service always keeps its own)

enum Brand {
    static let chatGPT = NSColor(srgbRed: 0x5C / 255.0, green: 0xD6 / 255.0, blue: 0x71 / 255.0, alpha: 1)
    static let chatGPTBar = NSColor(srgbRed: 0x3F / 255.0, green: 0x9C / 255.0, blue: 0x56 / 255.0, alpha: 1)
    static let claude = NSColor(srgbRed: 0xF8 / 255.0, green: 0xA2 / 255.0, blue: 0x47 / 255.0, alpha: 1)
}

// MARK: - State

enum ClaudeState: Equatable { case loading, notInstalled, signedOut, notConnected, ready }

@MainActor
final class UsageStore: ObservableObject {
    @Published var codex: CodexResult?
    @Published var codexLimits: Limits?
    @Published var codexPlan: String?
    @Published var claude: ClaudeState = .loading
    @Published var claudeLimits: Limits?
    @Published var refreshing = false
    @Published var copied = false

    private var timer: Timer?
    private var lastRefresh = Date.distantPast
    private var activity: NSObjectProtocol?

    init() {
        // Start at login. If it is switched off in System Settings, macOS keeps it off.
        let service = SMAppService.mainApp
        if service.status == .notRegistered || service.status == .notFound { try? service.register() }

        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Refresh usage every 5 minutes")
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        refresh()
    }

    var codexWeeklyLeft: Int? { codex == .signedOut ? nil : codexLimits?.weekly?.left() }
    var claudeWeeklyLeft: Int? { claude == .ready ? claudeLimits?.weekly?.left() : nil }

    func panelOpened() {
        if Date().timeIntervalSince(lastRefresh) > 15 { refresh() }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        lastRefresh = Date()
        let codexTask = Task.detached { Codex.read() }
        let claudeTask = Task.detached { UsageStore.readClaude() }
        Task {
            let (state, limits) = await claudeTask.value
            claude = state
            claudeLimits = limits
            let result = await codexTask.value
            codex = result
            if case let .ok(plan, limits) = result {
                codexPlan = plan
                codexLimits = limits
            }
            refreshing = false
        }
    }

    nonisolated static func readClaude() -> (ClaudeState, Limits?) {
        guard let tool = Shell.find("claude") else { return (.notInstalled, nil) }
        if Claude.signedIn(tool) == false { return (.signedOut, nil) }
        guard let limits = Claude.load() else { return (.notConnected, nil) }
        return (.ready, limits)
    }

    func copyClaudeSetup() {
        let binary = Bundle.main.executablePath ?? CommandLine.arguments[0]
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(Claude.setupLine(binary: binary), forType: .string)
    }

    /// Runs the tool's own sign-in in Terminal. TokenBar never sees the credentials.
    func signIn(_ tool: String, _ arguments: String) {
        guard let path = Shell.find(tool) else { return }
        let file = Claude.folder.appendingPathComponent("sign-in-\(tool).command")
        let script = "#!/bin/sh\nexport PATH=\(Shell.quote(Shell.path))\ncd ~\nexec \(Shell.quote(path)) \(arguments)\n"
        do {
            try FileManager.default.createDirectory(at: Claude.folder, withIntermediateDirectories: true)
            try Data(script.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            NSSound.beep()
        }
    }
}

// MARK: - Menu bar icon (outer ring: ChatGPT, inner ring: Claude, both weekly)

func ringIcon(outer: Int?, inner: Int?) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        drawRing(radius: 7.6, left: outer, color: Brand.chatGPT)
        drawRing(radius: 4.2, left: inner, color: Brand.claude)
        return true
    }
    image.isTemplate = false
    return image
}

private func drawRing(radius: CGFloat, left: Int?, color: NSColor) {
    let circle = NSRect(x: 9 - radius, y: 9 - radius, width: radius * 2, height: radius * 2)
    let track = NSBezierPath(ovalIn: circle)
    track.lineWidth = 2.4
    NSColor.systemGray.withAlphaComponent(0.55).setStroke()
    track.stroke()
    guard let left, left > 0 else { return }
    let arc: NSBezierPath
    if left >= 100 {
        arc = NSBezierPath(ovalIn: circle)
    } else {
        arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: radius, startAngle: 90,
                      endAngle: 90 - 3.6 * CGFloat(left), clockwise: true)
    }
    arc.lineWidth = 2.4
    color.setStroke()
    arc.stroke()
}

// MARK: - Panel

struct Panel: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .frame(width: 356)
        .onAppear { store.panelOpened() }
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Usage Limits").font(.system(size: 18, weight: .bold))
                    Text("Remaining subscription capacity").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { store.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(store.refreshing ? 0.4 : 1)
                .disabled(store.refreshing)
                .accessibilityLabel("Refresh")
            }
            codexCard(now)
            claudeCard(now)
            Divider()
            HStack {
                Text("Refreshes every 5 minutes").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .padding(14)
    }

    private var codexError: String? {
        if case let .failed(reason)? = store.codex { return reason }
        return nil
    }

    private var codexDetail: String {
        guard let plan = store.codexPlan, !plan.isEmpty else { return "Codex" }
        return "Codex · \(plan.prefix(1).uppercased())\(plan.dropFirst())"
    }

    private func claudeDetail(_ now: Date) -> String {
        guard store.claude == .ready, let limits = store.claudeLimits else { return "Claude Code" }
        let age = now.timeIntervalSince(limits.updatedAt)
        return age < 300 ? "Claude Code" : "Claude Code · \(shortDuration(age)) ago"
    }

    private func codexCard(_ now: Date) -> some View {
        Card(name: "ChatGPT", detail: codexDetail, color: Color(nsColor: Brand.chatGPT),
             link: "https://chatgpt.com/codex/settings/usage") {
            if store.codex == .signedOut {
                InfoRow(text: "ChatGPT sign-in needs refreshing", action: "Sign in") { store.signIn("codex", "login") }
            } else if store.codex == .notInstalled {
                InfoRow(text: "Codex CLI not found")
            } else if let limits = store.codexLimits {
                LimitRows(limits: limits, now: now, color: Color(nsColor: Brand.chatGPTBar))
                if codexError != nil {
                    InfoRow(text: "Couldn't refresh · updated \(shortDuration(now.timeIntervalSince(limits.updatedAt))) ago")
                }
            } else {
                InfoRow(text: codexError ?? "Loading usage…")
            }
        }
    }

    private func claudeCard(_ now: Date) -> some View {
        Card(name: "Claude", detail: claudeDetail(now), color: Color(nsColor: Brand.claude),
             link: "https://claude.ai/settings/usage") {
            switch store.claude {
            case .loading:
                InfoRow(text: "Loading usage…")
            case .notInstalled:
                InfoRow(text: "Claude Code not found")
            case .signedOut:
                InfoRow(text: "Claude sign-in needs refreshing", action: "Sign in") { store.signIn("claude", "auth login") }
            case .notConnected:
                InfoRow(text: store.copied ? "Copied. Paste into ~/.claude/settings.json" : "Claude Code isn't connected yet",
                        action: store.copied ? nil : "Copy setup") { store.copyClaudeSetup() }
            case .ready:
                if let limits = store.claudeLimits { LimitRows(limits: limits, now: now, color: Color(nsColor: Brand.claude)) }
            }
        }
    }
}

struct Card<Content: View>: View {
    let name: String
    let detail: String
    let color: Color
    let link: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(name).font(.system(size: 14, weight: .bold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button { open() } label: {
                    HStack(spacing: 3) {
                        Text("Usage")
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(name) usage page")
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func open() {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

struct LimitRows: View {
    let limits: Limits
    let now: Date
    let color: Color

    var body: some View {
        VStack(spacing: 16) {
            if let window = limits.fiveHour { LimitRow(title: "5-hour window", window: window, now: now, color: color) }
            if let window = limits.weekly { LimitRow(title: "Weekly window", window: window, now: now, color: color) }
        }
    }
}

struct LimitRow: View {
    let title: String
    let window: UsageWindow
    let now: Date
    let color: Color

    private var left: Int { window.left(at: now) }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                Text(title)
                Spacer()
                Text("\(left)% left").fontWeight(.semibold)
                if let reset = window.resetText(at: now) {
                    Text("· \(reset)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11).monospacedDigit())
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.18))
                    Capsule().fill(color)
                        .frame(width: geometry.size.width * CGFloat(left) / 100)
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

struct InfoRow: View {
    let text: String
    var action: String? = nil
    var perform: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
            Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer()
            if let action {
                Button(action) { perform() }.controlSize(.small)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}
