//
//  ClaudeActivityManager.swift
//  boringNotch
//
//  Shows which Claude sessions (Claude Code CLI and the Claude desktop app's Code tab)
//  are running right now and how much of each session's context window is left.
//
//  Everything is derived from the transcripts Claude Code keeps in ~/.claude/projects.
//  Nothing is sent over the network and no credentials are read.
//
//  Sampling only runs while the Claude tab is visible (see `start()` / `stop()`).
//

import AppKit
import Combine
import Foundation

// MARK: - Model

struct ClaudeSession: Identifiable, Equatable {
    let id: String
    var title: String
    var project: String
    var model: String
    var isRunning: Bool
    var lastActivity: Date
    /// Tokens currently held in the context window (input + cache read + cache creation).
    var contextTokens: Int
    var contextLimit: Int
    /// Claude is stopped, waiting on the user (permission prompt, question, dialog).
    var needsYou: Bool = false
    /// Claude Code's own reason, e.g. "input needed" (may be nil).
    var waitingFor: String?
    /// Claude desktop app session ("local_…"), when this transcript belongs to one.
    var desktopSessionID: String?
    /// Process of a Claude Code CLI that is still running (terminal / IDE).
    var pid: Int32?

    /// Whether clicking the card can take the user somewhere.
    var canOpen: Bool { desktopSessionID != nil || pid != nil }

    var usedFraction: Double {
        guard contextLimit > 0 else { return 0 }
        return min(1, Double(contextTokens) / Double(contextLimit))
    }

    var remainingFraction: Double { 1 - usedFraction }
}

/// The Claude desktop app (chat + Code tab). Chats live on Anthropic's servers, so only
/// whether the app is open / in front is known locally, not token usage.
enum ClaudeAppState: Equatable {
    case notRunning
    case open
    case inUse(since: Date)

    var isRunning: Bool { self != .notRunning }
}

// MARK: - Manager

@MainActor
final class ClaudeActivityManager: ObservableObject {
    static let shared = ClaudeActivityManager()

    /// A turn that has not finished is only "running" if the transcript moved within this window.
    private nonisolated static let staleAfter: TimeInterval = 300
    private nonisolated static let maxSessions = 3

    @Published private(set) var sessions: [ClaudeSession] = []
    @Published private(set) var hasLoaded = false
    @Published private(set) var appState: ClaudeAppState = .notRunning
    /// The chat most recently opened in the Claude app (from its local cache).
    @Published private(set) var currentChat: ClaudeChat?

    nonisolated static let claudeAppBundleID = "com.anthropic.claudefordesktop"
    private var workspaceObservers: [NSObjectProtocol] = []

    var runningCount: Int { sessions.filter(\.isRunning).count }
    var needsYouCount: Int { sessions.filter(\.needsYou).count }

    private var timer: Timer?
    private var consumers = 0
    private var scanInFlight = false

    private init() {}

    // MARK: Lifecycle

    func start() {
        consumers += 1
        guard timer == nil else { return }
        observeClaudeApp()
        refresh()
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        consumers = max(0, consumers - 1)
        guard consumers == 0 else { return }
        timer?.invalidate()
        timer = nil
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        workspaceObservers.removeAll()
    }

    // MARK: Opening a session

    /// Takes the user to the session: the Claude app's Code tab for desktop sessions,
    /// otherwise the app (Terminal, VS Code, …) that runs the Claude Code process.
    func open(_ session: ClaudeSession) {
        if let local = session.desktopSessionID,
            let url = URL(string: "claude://code/continue?session=\(local)")
        {
            NSWorkspace.shared.open(url)
            return
        }
        if let pid = session.pid, let app = Self.hostingApp(of: pid) {
            app.activate()
        }
    }

    func openClaudeApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeAppBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Walks up the parent processes until one is a regular app (Terminal, iTerm, VS Code, …).
    private static func hostingApp(of pid: Int32) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<12 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                return app
            }
            guard let parent = parentPID(of: current), parent > 1, parent != current else { return nil }
            current = parent
        }
        return nil
    }

    private static func parentPID(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    // MARK: Claude desktop app

    /// Event driven: launch / quit / activation notifications, no polling.
    private func observeClaudeApp() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
        ]
        workspaceObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateAppState() }
            }
        }
        updateAppState()
    }

    private func updateAppState() {
        let workspace = NSWorkspace.shared
        let running = workspace.runningApplications.contains {
            $0.bundleIdentifier == Self.claudeAppBundleID
        }
        let next: ClaudeAppState
        if !running {
            next = .notRunning
        } else if workspace.frontmostApplication?.bundleIdentifier == Self.claudeAppBundleID {
            if case .inUse(let since) = appState { next = .inUse(since: since) } else { next = .inUse(since: Date()) }
        } else {
            next = .open
        }
        if next != appState { appState = next }
    }

    // MARK: Scanning

    private func refresh() {
        guard !scanInFlight else { return }
        scanInFlight = true
        Task.detached(priority: .utility) {
            let found = Self.scan()
            let chat = ClaudeChatReader.latest()
            await MainActor.run {
                if self.currentChat != chat { self.currentChat = chat }
                self.sessions = found
                self.hasLoaded = true
                self.scanInFlight = false
            }
        }
    }

    /// Real home directory (the sandbox container's `NSHomeDirectory()` is not the user's home).
    nonisolated static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }

    private nonisolated static func scan() -> [ClaudeSession] {
        let fm = FileManager.default
        let projects = URL(fileURLWithPath: realHome).appendingPathComponent(".claude/projects")
        guard
            let projectDirs = try? fm.contentsOfDirectory(
                at: projects, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])
        else { return [] }

        let now = Date()
        var candidates: [(url: URL, modified: Date)] = []
        for dir in projectDirs {
            guard
                let files = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles])
            else { continue }
            for file in files where file.pathExtension == "jsonl" {
                guard
                    let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                        .contentModificationDate
                else { continue }
                candidates.append((file, modified))
            }
        }

        // Live status of running Claude Code processes (~/.claude/sessions/<pid>.json).
        let live = liveStatuses()
        let desktopIDs = desktopSessionIDs()
        candidates.sort { $0.modified > $1.modified }
        // A session that is waiting on the user always makes the list.
        candidates.sort { a, b in
            let wa = live[a.url.deletingPathExtension().lastPathComponent]?.status == "waiting"
            let wb = live[b.url.deletingPathExtension().lastPathComponent]?.status == "waiting"
            return wa && !wb
        }
        let settings = contextSettings()
        return candidates.prefix(maxSessions).compactMap { candidate -> ClaudeSession? in
            // Re-parse a transcript only when its modification date changed.
            let parsed: ParsedSession
            if let hit = parseCache.value(for: candidate.url.path), hit.modified == candidate.modified {
                parsed = hit
            } else if let fresh = parse(
                candidate.url, modified: candidate.modified)
            {
                parseCache.store(fresh, for: candidate.url.path)
                parsed = fresh
            } else {
                return nil
            }
            // "Running" depends on the clock, so it is evaluated on every scan.
            var session = parsed.session
            // The limit depends on settings.json, which can change without the transcript changing.
            session.contextLimit = settings.limit(model: parsed.modelID, tokens: session.contextTokens)
            let age = now.timeIntervalSince(candidate.modified)
            if let status = live[session.id] {
                // Claude Code says what it is doing: trust that over the transcript heuristics.
                session.isRunning = status.status == "busy"
                session.needsYou = status.status == "waiting"
                session.waitingFor = status.waitingFor
                session.pid = status.pid
                session.desktopSessionID = status.hostSessionID
            } else {
                session.isRunning = age < 5 || (parsed.turnFinished == false && age < staleAfter)
            }
            session.desktopSessionID = session.desktopSessionID ?? desktopIDs[session.id]
            // A question / plan approval the transcript is still waiting on also needs the user.
            if parsed.awaitingUserTool, age > 2, age < staleAfter, !session.needsYou {
                session.needsYou = true
                session.isRunning = false
                session.waitingFor = session.waitingFor ?? "your answer"
            }
            return session
        }
    }

    private struct ParsedSession {
        var modified: Date
        var turnFinished: Bool?
        var modelID: String?
        /// The last assistant turn ended on a tool that waits for the user (question, plan approval).
        var awaitingUserTool = false
        var session: ClaudeSession
    }

    private struct LiveStatus {
        var status: String
        var waitingFor: String?
        var pid: Int32
        var hostSessionID: String?
    }

    /// cliSessionId -> "local_…" for sessions started from the Claude desktop app's Code tab.
    private nonisolated static func desktopSessionIDs() -> [String: String] {
        let root = URL(fileURLWithPath: realHome)
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return [:] }
        var map: [String: String] = [:]
        for case let file as URL in enumerator
        where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("local_") {
            guard let data = try? Data(contentsOf: file),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let local = json["sessionId"] as? String,
                let cli = json["cliSessionId"] as? String
            else { continue }
            map[cli] = local
        }
        return map
    }

    /// Reads ~/.claude/sessions/<pid>.json, written by every running Claude Code process
    /// (status: "busy" / "waiting" / "idle"). Files of processes that have exited are skipped.
    private nonisolated static func liveStatuses() -> [String: LiveStatus] {
        let dir = URL(fileURLWithPath: realHome).appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [:] }
        var result: [String: LiveStatus] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let sessionID = json["sessionId"] as? String,
                let status = json["status"] as? String,
                let pid = (json["pid"] as? NSNumber)?.int32Value,
                processIsAlive(pid)
            else { continue }
            result[sessionID] = LiveStatus(
                status: status, waitingFor: json["waitingFor"] as? String, pid: pid,
                hostSessionID: json["hostSessionId"] as? String)
        }
        return result
    }

    private nonisolated static func processIsAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM  // exists, just not ours to signal (sandbox)
    }

    private final class ParseCache: @unchecked Sendable {
        private var storage: [String: ParsedSession] = [:]
        private let lock = NSLock()

        func value(for path: String) -> ParsedSession? {
            lock.lock(); defer { lock.unlock() }
            return storage[path]
        }

        func store(_ value: ParsedSession, for path: String) {
            lock.lock(); defer { lock.unlock() }
            storage[path] = value
        }
    }

    private nonisolated static let parseCache = ParseCache()

    /// Context-window hints from `~/.claude/settings.json`:
    /// - `modelSettings.<model id>.autoCompactWindow` (e.g. 1000000) is the window chosen for that model;
    /// - a `model` value ending in "[1m]" marks the default model as 1M.
    private struct ContextSettings {
        var windowByModel: [String: Int] = [:]
        var defaultModelIs1M = false

        func limit(model: String?, tokens: Int) -> Int {
            if let model, let window = windowByModel[model], window > 0 {
                return max(window, tokens)
            }
            return (defaultModelIs1M || tokens > 200_000) ? 1_000_000 : 200_000
        }
    }

    private nonisolated static func contextSettings() -> ContextSettings {
        var result = ContextSettings()
        let url = URL(fileURLWithPath: realHome).appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return result }
        if let model = json["model"] as? String {
            result.defaultModelIs1M = model.lowercased().contains("[1m]")
        }
        if let perModel = json["modelSettings"] as? [String: Any] {
            for (id, value) in perModel {
                if let window = ((value as? [String: Any])?["autoCompactWindow"] as? NSNumber)?.intValue {
                    result.windowByModel[id] = window
                }
            }
        }
        return result
    }

    // MARK: Transcript parsing

    private nonisolated static func parse(
        _ url: URL, modified: Date
    ) -> ParsedSession? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Only the tail matters; transcripts can be many MB.
        let window: UInt64 = 768 * 1024
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > window ? size - window : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }

        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty { lines.removeFirst() }  // first line is cut off

        var title: String?
        var lastPrompt: String?
        var cwd: String?
        var model: String?
        var turnFinished: Bool?
        var contextTokens: Int?
        var awaitingUserTool = false

        for line in lines.reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            else { continue }
            let type = obj["type"] as? String

            if title == nil, type == "custom-title", let t = obj["customTitle"] as? String {
                title = t
            }
            if lastPrompt == nil, type == "last-prompt", let p = obj["lastPrompt"] as? String {
                lastPrompt = p
            }
            if cwd == nil, let c = obj["cwd"] as? String { cwd = c }

            guard (type == "assistant" || type == "user"),
                (obj["isSidechain"] as? Bool) != true
            else { continue }
            let message = obj["message"] as? [String: Any]

            if turnFinished == nil {
                if type == "assistant" {
                    let stop = message?["stop_reason"] as? String
                    if stop == "tool_use", let parts = message?["content"] as? [[String: Any]] {
                        let names = parts.compactMap { $0["type"] as? String == "tool_use" ? $0["name"] as? String : nil }
                        awaitingUserTool = names.contains { userTools.contains($0) }
                    }
                    turnFinished = stop == "end_turn" || stop == "stop_sequence" || stop == "max_tokens"
                } else {
                    // A user entry (prompt or tool result) means Claude owes a reply,
                    // unless the user interrupted.
                    turnFinished = isInterruption(message)
                }
            }

            if contextTokens == nil, type == "assistant", let usage = message?["usage"] as? [String: Any] {
                func n(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
                let total = n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens")
                if total > 0 {
                    contextTokens = total
                    model = message?["model"] as? String
                }
            }

            if title != nil, cwd != nil, turnFinished != nil, contextTokens != nil { break }
        }

        let tokens = contextTokens ?? 0
        let session = ClaudeSession(
            id: url.deletingPathExtension().lastPathComponent,
            title: displayTitle(title: title, prompt: lastPrompt),
            project: cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude",
            model: prettyModel(model),
            isRunning: false,
            lastActivity: modified,
            contextTokens: tokens,
            contextLimit: 0)  // filled in by scan() from settings
        return ParsedSession(
            modified: modified, turnFinished: turnFinished, modelID: model,
            awaitingUserTool: awaitingUserTool, session: session)
    }

    /// Tools that stop and wait for the user to answer.
    private nonisolated static let userTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    private nonisolated static func isInterruption(_ message: [String: Any]?) -> Bool {
        let content = message?["content"]
        var text = ""
        if let s = content as? String {
            text = s
        } else if let parts = content as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }
        return text.hasPrefix("[Request interrupted")
    }

    private nonisolated static func displayTitle(title: String?, prompt: String?) -> String {
        if let title, !title.isEmpty { return title }
        if let prompt {
            let oneLine = prompt.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            if !oneLine.isEmpty { return String(oneLine.prefix(60)) }
        }
        return "Untitled session"
    }

    /// "claude-sonnet-5-5" -> "Sonnet 5.5", "claude-opus-4-20250514" -> "Opus 4"
    private nonisolated static func prettyModel(_ id: String?) -> String {
        guard var id, !id.isEmpty else { return "" }
        if id.hasPrefix("claude-") { id.removeFirst("claude-".count) }
        let parts = id.split(separator: "-").map(String.init)
        guard let family = parts.first else { return "" }
        let numbers = parts.dropFirst().filter { $0.count <= 2 && Int($0) != nil }
        let version = numbers.joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }
}

// MARK: - Plan limits and token usage (notchmac)

/// One rate-limit window as Claude Code reports it to status line scripts.
struct ClaudeRateWindow: Equatable {
    var label: String
    var usedPercent: Double
    var resetsAt: Date?
    /// When these numbers were measured (not when the file was last touched).
    var asOf: Date?
    /// Where they came from: "Claude Code" or "Claude app".
    var source = "Claude Code"

    /// A window whose reset time has passed starts again from zero.
    func remainingPercent(at now: Date = Date()) -> Double {
        if let resetsAt, resetsAt <= now { return 100 }
        return max(0, min(100, 100 - usedPercent))
    }
}

struct ClaudeUsage: Equatable {
    var fiveHour: ClaudeRateWindow?
    var week: ClaudeRateWindow?
    /// Model-specific weekly windows (e.g. Opus), when Claude Code reports them.
    var otherWindows: [ClaudeRateWindow] = []
    var limitsUpdated: Date?

    var currentModel = ""
    var modelTokens5h = 0
    var modelTokensWeek = 0
    var allTokens5h = 0
    var allTokensWeek = 0
    var tokensScanned = false
}

/// Plan limits come from Claude Code's status line input (`rate_limits`, the same numbers as `/usage`),
/// which notchmac's status line script copies to ~/.claude/notchmac/statusline.json.
/// Token counts are added up from the transcripts in ~/.claude/projects. No credentials are read.
@MainActor
final class ClaudeUsageManager: ObservableObject {
    static let shared = ClaudeUsageManager()

    @Published private(set) var usage = ClaudeUsage()
    @Published private(set) var isConnected = false
    @Published private(set) var connectError: String?
    /// True while Claude Code's `/usage` is being asked for fresh numbers.
    @Published private(set) var isFetching = false
    @Published private(set) var fetchError: String?

    private var timer: Timer?
    private var refreshing = false
    private var lastLiveFetch: Date?
    /// While the Claude tab is open, ask for fresh numbers this often.
    private let liveInterval: TimeInterval = 5 * 60

    /// The real ~/.claude (in a sandboxed build the home directory APIs return the app container).
    nonisolated static var claudeDir: URL { URL(fileURLWithPath: ClaudeActivityManager.realHome).appendingPathComponent(".claude") }
    nonisolated static var bridgeDir: URL { claudeDir.appendingPathComponent("notchmac") }
    nonisolated static var scriptURL: URL { bridgeDir.appendingPathComponent("statusline.sh") }
    nonisolated static var dumpURL: URL { bridgeDir.appendingPathComponent("statusline.json") }
    nonisolated static var settingsURL: URL { claudeDir.appendingPathComponent("settings.json") }
    static let scriptCommand = "~/.claude/notchmac/statusline.sh"

    func start() {
        guard timer == nil else { return }
        refresh()
        fetchLiveIfStale()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                self?.fetchLiveIfStale()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func fetchLiveIfStale() {
        let newest = usage.limitsUpdated ?? .distantPast
        let last = max(newest, lastLiveFetch ?? .distantPast)
        if Date().timeIntervalSince(last) > liveInterval { fetchLive() }
    }

    /// Asks Claude Code for the current numbers: `claude -p /usage` is a local command
    /// (no model call, no tokens) that fetches the plan usage and caches it in ~/.claude.json.
    func fetchLive() {
        guard !isFetching else { return }
        guard let binary = Self.claudeBinary() else {
            fetchError = "Claude Code CLI not found"
            return
        }
        isFetching = true
        fetchError = nil
        lastLiveFetch = Date()
        Task.detached(priority: .utility) {
            let ok = Self.runUsage(binary)
            await MainActor.run {
                self.isFetching = false
                if !ok { self.fetchError = "Couldn't reach Claude Code" }
                self.refresh()
            }
        }
    }

    nonisolated private static func runUsage(_ binary: URL) -> Bool {
        let p = Process()
        p.executableURL = binary
        p.arguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence"]
        try? FileManager.default.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
        p.currentDirectoryURL = bridgeDir
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = ClaudeActivityManager.realHome
        p.environment = env
        do { try p.run() } catch { return false }
        let deadline = Date().addingTimeInterval(45)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning { p.terminate(); return false }
        return p.terminationStatus == 0
    }

    /// The Claude Code CLI: the native installer's, Homebrew's or npm's, else the newest one
    /// bundled with the VS Code / Cursor extension.
    nonisolated static func claudeBinary() -> URL? {
        let fm = FileManager.default
        let home = ClaudeActivityManager.realHome
        for path in ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                     "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        var best: (Date, URL)?
        for base in ["\(home)/.vscode/extensions", "\(home)/.cursor/extensions"] {
            for name in (try? fm.contentsOfDirectory(atPath: base)) ?? [] where name.hasPrefix("anthropic.claude-code-") {
                let path = "\(base)/\(name)/resources/native-binary/claude"
                guard fm.isExecutableFile(atPath: path) else { continue }
                let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
                if date > best?.0 ?? .distantPast { best = (date, URL(fileURLWithPath: path)) }
            }
        }
        return best?.1
    }

    /// What `/usage` last fetched, from ~/.claude.json (`cachedUsageUtilization`).
    nonisolated private static func cachedUsage() -> (fiveHour: ClaudeRateWindow?, week: ClaudeRateWindow?) {
        let url = URL(fileURLWithPath: ClaudeActivityManager.realHome).appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = obj["cachedUsageUtilization"] as? [String: Any],
              let fetched = (cache["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let util = cache["utilization"] as? [String: Any] else { return (nil, nil) }
        let asOf = Date(timeIntervalSince1970: fetched / 1000)
        func window(_ key: String, _ label: String) -> ClaudeRateWindow? {
            guard let w = util[key] as? [String: Any],
                  let used = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            var resets: Date?
            if let s = w["resets_at"] as? String {
                // "2026-12-01T10:30:00.018832+00:00": drop the fraction, the formatter takes 3 digits at most.
                let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
                resets = ISO8601DateFormatter().date(from: plain)
            }
            return ClaudeRateWindow(label: label, usedPercent: used, resetsAt: resets, asOf: asOf, source: "Claude Code")
        }
        return (window("five_hour", "5-hour"), window("seven_day", "Week"))
    }

    nonisolated private static func newer(_ a: ClaudeRateWindow?, _ b: ClaudeRateWindow?) -> ClaudeRateWindow? {
        guard let a else { return b }
        guard let b else { return a }
        return (b.asOf ?? .distantPast) > (a.asOf ?? .distantPast) ? b : a
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task.detached(priority: .utility) {
            let connected = Self.statusLineIsOurs()
            var next = Self.readLimits()
            // The Claude app keeps its own latest 5-hour reading; prefer it when it's newer
            // (the status line only knows what Claude Code saw at its last reply).
            // Each window takes the newest of: the status line, `/usage`'s cache, the Claude app.
            let cached = Self.cachedUsage()
            next.fiveHour = Self.newer(Self.newer(next.fiveHour, cached.fiveHour), ClaudeChatReader.appFiveHour())
            next.week = Self.newer(next.week, cached.week)
            // The header shows the oldest of the numbers shown, so it never looks fresher than it is.
            next.limitsUpdated = ([next.fiveHour, next.week].compactMap { $0?.asOf }).min() ?? next.limitsUpdated
            let tokens = Self.scanTokens()
            next.currentModel = tokens.currentModel
            next.modelTokens5h = tokens.model5h
            next.modelTokensWeek = tokens.modelWeek
            next.allTokens5h = tokens.all5h
            next.allTokensWeek = tokens.allWeek
            next.tokensScanned = true
            await MainActor.run {
                self.isConnected = connected
                if self.usage != next { self.usage = next }
                self.refreshing = false
            }
        }
    }

    // MARK: Status line bridge

    /// The script Claude Code runs as its status line: it saves the JSON input for notchmac
    /// and prints a short line (model, 5-hour and weekly usage) in the terminal.
    nonisolated static let scriptBody = """
    #!/bin/sh
    # notchmac status line: saves Claude Code's status line input (model, context, rate_limits)
    # so the notch can show plan limits, then prints a short status line.
    dir="$HOME/.claude/notchmac"
    mkdir -p "$dir"
    tmp="$dir/statusline.json.$$"
    cat > "$tmp" && mv -f "$tmp" "$dir/statusline.json"
    f="$dir/statusline.json"
    get() { /usr/bin/plutil -extract "$1" raw -o - "$f" 2>/dev/null; }
    out=$(get model.display_name)
    h=$(get rate_limits.five_hour.used_percentage)
    w=$(get rate_limits.seven_day.used_percentage)
    [ -n "$h" ] && out="$out · 5h ${h%.*}% used"
    [ -n "$w" ] && out="$out · week ${w%.*}% used"
    printf '%s' "$out"

    """

    /// Installs the script and points Claude Code's `statusLine` setting at it.
    /// Keeps a copy of the previous settings file next to it.
    func connect() {
        connectError = nil
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: Self.bridgeDir, withIntermediateDirectories: true)
            try Self.scriptBody.write(to: Self.scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Self.scriptURL.path)

            var settings: [String: Any] = [:]
            if let data = try? Data(contentsOf: Self.settingsURL), !data.isEmpty {
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw NSError(domain: "notchmac", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json isn't a JSON object"])
                }
                settings = obj
                if let existing = settings["statusLine"] as? [String: Any],
                   let cmd = existing["command"] as? String, !cmd.contains("notchmac/statusline.sh") {
                    throw NSError(domain: "notchmac", code: 2, userInfo: [NSLocalizedDescriptionKey:
                        "You already have a status line (\(cmd)). notchmac left it alone."])
                }
                try data.write(to: Self.settingsURL.appendingPathExtension("notchmac-backup"))
            }
            settings["statusLine"] = ["type": "command", "command": Self.scriptCommand, "refreshInterval": 60]
            let out = try JSONSerialization.data(withJSONObject: settings,
                                                 options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
            try out.write(to: Self.settingsURL, options: .atomic)
        } catch {
            connectError = error.localizedDescription
        }
        refresh()
    }

    nonisolated private static func statusLineIsOurs() -> Bool {
        guard let data = try? Data(contentsOf: settingsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = obj["statusLine"] as? [String: Any],
              let cmd = line["command"] as? String else { return false }
        return cmd.contains("notchmac/statusline.sh")
    }

    nonisolated private static func readLimits() -> ClaudeUsage {
        var result = ClaudeUsage()
        guard let data = try? Data(contentsOf: dumpURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return result }
        let fileTime = (try? FileManager.default.attributesOfItem(atPath: dumpURL.path))?[.modificationDate] as? Date
        // With refreshInterval Claude Code re-runs the script every minute with the limits from its
        // last reply, so the file's time says nothing about how old the numbers are.
        // The transcript is written at each reply: its time is when the numbers were reported.
        var measured = fileTime
        if let t = obj["transcript_path"] as? String,
           let tt = (try? FileManager.default.attributesOfItem(atPath: t))?[.modificationDate] as? Date {
            measured = min(tt, fileTime ?? tt)
        }
        result.limitsUpdated = measured
        guard let limits = obj["rate_limits"] as? [String: Any] else { return result }

        func date(_ v: Any?) -> Date? {
            if let n = v as? NSNumber {
                let s = n.doubleValue
                return Date(timeIntervalSince1970: s > 10_000_000_000 ? s / 1000 : s)
            }
            if let s = v as? String {
                let f = ISO8601DateFormatter()
                f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let d = f.date(from: s) { return d }
                f.formatOptions = [.withInternetDateTime]
                return f.date(from: s)
            }
            return nil
        }
        func label(_ key: String) -> String {
            switch key {
            case "five_hour": return "5-hour"
            case "seven_day": return "Week"
            default:
                let rest = key.replacingOccurrences(of: "seven_day_", with: "")
                    .replacingOccurrences(of: "_", with: " ").capitalized
                return key.hasPrefix("seven_day_") ? "Week · \(rest)" : rest
            }
        }
        for (key, value) in limits.sorted(by: { $0.key < $1.key }) {
            guard let w = value as? [String: Any],
                  let used = (w["used_percentage"] as? NSNumber)?.doubleValue ?? (w["utilization"] as? NSNumber)?.doubleValue
            else { continue }
            let window = ClaudeRateWindow(label: label(key), usedPercent: used, resetsAt: date(w["resets_at"]), asOf: measured)
            switch key {
            case "five_hour": result.fiveHour = window
            case "seven_day": result.week = window
            default: result.otherWindows.append(window)
            }
        }
        return result
    }

    // MARK: Token counting

    struct TokenTotals {
        var currentModel = ""
        var model5h = 0, modelWeek = 0, all5h = 0, allWeek = 0
    }

    private struct Entry { let time: Date; let model: String; let tokens: Int }

    /// Parsed entries per transcript, reused while the file is unchanged.
    nonisolated(unsafe) private static var cache: [String: (size: Int, mtime: Date, entries: [Entry])] = [:]
    private static let cacheLock = NSLock()

    /// Input + cache creation + output tokens of every assistant reply in the last 7 days
    /// (cache reads are left out: they're cheap re-reads of context that's already there).
    nonisolated static func scanTokens(now: Date = Date()) -> TokenTotals {
        let fm = FileManager.default
        let projects = claudeDir.appendingPathComponent("projects")
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        let fiveAgo = now.addingTimeInterval(-5 * 3600)
        var all: [Entry] = []

        cacheLock.lock()
        defer { cacheLock.unlock() }
        var seen = Set<String>()
        if let walker = fm.enumerator(at: projects, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) {
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = v.contentModificationDate, mtime >= weekAgo else { continue }
                let size = v.fileSize ?? 0
                seen.insert(url.path)
                if let hit = cache[url.path], hit.size == size, hit.mtime == mtime {
                    all.append(contentsOf: hit.entries)
                    continue
                }
                let entries = parseEntries(url)
                cache[url.path] = (size, mtime, entries)
                all.append(contentsOf: entries)
            }
        }
        cache = cache.filter { seen.contains($0.key) }

        var totals = TokenTotals()
        let latest = all.max { $0.time < $1.time }
        let current = latest?.model ?? ""
        totals.currentModel = prettyModelName(current)
        for e in all where e.time >= weekAgo {
            totals.allWeek += e.tokens
            if e.time >= fiveAgo { totals.all5h += e.tokens }
            if e.model == current {
                totals.modelWeek += e.tokens
                if e.time >= fiveAgo { totals.model5h += e.tokens }
            }
        }
        return totals
    }

    nonisolated private static func parseEntries(_ url: URL) -> [Entry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var byID: [String: Entry] = [:]
        var anonymous: [Entry] = []
        text.enumerateLines { line, _ in
            guard line.contains("\"usage\""), line.contains("\"assistant\""),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let model = message["model"] as? String, model.hasPrefix("claude"),
                  let stamp = obj["timestamp"] as? String, let time = iso.date(from: stamp) else { return }
            func n(_ k: String) -> Int { (usage[k] as? NSNumber)?.intValue ?? 0 }
            let entry = Entry(time: time, model: model,
                              tokens: n("input_tokens") + n("cache_creation_input_tokens") + n("output_tokens"))
            // Streaming writes the same reply several times; keep the last copy of each message.
            if let id = message["id"] as? String { byID[id] = entry } else { anonymous.append(entry) }
        }
        return Array(byID.values) + anonymous
    }

    /// "claude-opus-5-5" -> "Opus 5.5"
    nonisolated static func prettyModelName(_ id: String) -> String {
        var id = id
        if id.hasPrefix("claude-") { id.removeFirst("claude-".count) }
        let parts = id.split(separator: "-").map(String.init)
        guard let family = parts.first else { return "" }
        let numbers = parts.dropFirst().filter { $0.count <= 2 && Int($0) != nil }
        let version = numbers.joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }
}

// MARK: - Current Claude app chat (notchmac)

/// The chat most recently opened in the Claude app.
struct ClaudeChat: Equatable {
    var id: String
    /// Your first message in the chat (chat names aren't kept on the Mac).
    var title: String
    /// Your latest message.
    var lastMessage: String?
    var messageCount: Int?
    var lastOpened: Date
    var updated: Date?
}

/// Reads the Claude app's own cache of open chats (Chromium IndexedDB, claude-conversation-store).
/// Only the write-ahead log is read: it holds what changed recently, which is the chat in use.
/// Read-only and local; nothing leaves the Mac.
enum ClaudeChatReader {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (size: Int, mtime: Date, chat: ClaudeChat?)?

    static var dbDir: URL {
        URL(fileURLWithPath: ClaudeActivityManager.realHome)
            .appendingPathComponent("Library/Application Support/Claude/IndexedDB/https_claude.ai_0.indexeddb.leveldb")
    }

    static var localStorageDir: URL {
        URL(fileURLWithPath: ClaudeActivityManager.realHome)
            .appendingPathComponent("Library/Application Support/Claude/Local Storage/leveldb")
    }

    /// The Claude app's own latest 5-hour reading. It keeps it in its local storage under a
    /// per-organization key, as JSON {"resetsAt", "utilization" (0...1), "observedAt", ...}.
    static func appFiveHour() -> ClaudeRateWindow? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: localStorageDir, includingPropertiesForKeys: nil) else { return nil }
        var best: (observed: Double, used: Double, resets: Double)?
        func consider(_ value: [UInt8]) {
            guard value.first == 1, value.count < 4096 else { return }
            let body = value.dropFirst()
            guard body.first == UInt8(ascii: "{"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any],
                  let u = (obj["utilization"] as? NSNumber)?.doubleValue,
                  let r = (obj["resetsAt"] as? NSNumber)?.doubleValue,
                  let o = (obj["observedAt"] as? NSNumber)?.doubleValue else { return }
            let observed = o > 10_000_000_000 ? o / 1000 : o
            if observed > (best?.observed ?? 0) { best = (observed, u, r) }
        }
        let needle = Array(".ochre_heron_tide.".utf8)
        for url in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            let bytes = [UInt8](data)
            switch url.pathExtension {
            case "ldb": for (k, v) in tableEntries(bytes) where find(needle, in: k) != nil { consider(v) }
            case "log": for (k, v) in batchEntries(bytes) where find(needle, in: k) != nil { consider(v) }
            default: break
            }
        }
        guard let best else { return nil }
        let resets = best.resets > 10_000_000_000 ? best.resets / 1000 : best.resets
        return ClaudeRateWindow(label: "5-hour", usedPercent: best.used <= 1 ? best.used * 100 : best.used,
                                resetsAt: Date(timeIntervalSince1970: resets),
                                asOf: Date(timeIntervalSince1970: best.observed), source: "Claude app")
    }

    /// Key/value pairs of a LevelDB table file (.ldb): footer → index block → data blocks.
    private static func tableEntries(_ f: [UInt8]) -> [([UInt8], [UInt8])] {
        guard f.count >= 48 else { return [] }
        var i = f.count - 48
        guard varint(f, &i) != nil, varint(f, &i) != nil,
              let io = varint(f, &i), let isz = varint(f, &i),
              let index = tableBlock(f, Int(io), Int(isz)) else { return [] }
        var out: [([UInt8], [UInt8])] = []
        for (_, handle) in blockEntries(index) {
            var j = 0
            guard let bo = varint(handle, &j), let bs = varint(handle, &j),
                  let blk = tableBlock(f, Int(bo), Int(bs)) else { continue }
            for (k, v) in blockEntries(blk) where k.count >= 8 { out.append((Array(k.dropLast(8)), v)) }
        }
        return out
    }

    private static func tableBlock(_ f: [UInt8], _ off: Int, _ size: Int) -> [UInt8]? {
        guard off >= 0, size >= 0, off + size < f.count else { return nil }
        let raw = Array(f[off..<(off + size)])
        return f[off + size] == 1 ? snappy(raw) : raw
    }

    private static func blockEntries(_ b: [UInt8]) -> [([UInt8], [UInt8])] {
        guard b.count >= 4 else { return [] }
        let n = Int(b[b.count - 4]) | Int(b[b.count - 3]) << 8 | Int(b[b.count - 2]) << 16 | Int(b[b.count - 1]) << 24
        let end = b.count - 4 - 4 * n
        guard end >= 0 else { return [] }
        var out: [([UInt8], [UInt8])] = []
        var i = 0, key: [UInt8] = []
        while i < end {
            guard let sh = varint(b, &i), let ns = varint(b, &i), let vl = varint(b, &i),
                  Int(sh) <= key.count, i + Int(ns) + Int(vl) <= end else { break }
            key = Array(key[0..<Int(sh)]) + b[i..<(i + Int(ns))]; i += Int(ns)
            out.append((key, Array(b[i..<(i + Int(vl))]))); i += Int(vl)
        }
        return out
    }

    /// Puts of the write batches in a LevelDB log (.log): seq (8) | count (4) | (tag | key | value)*.
    private static func batchEntries(_ d: [UInt8]) -> [([UInt8], [UInt8])] {
        var out: [([UInt8], [UInt8])] = []
        for r in records(d) where r.count > 12 {
            var i = 12
            while i < r.count {
                let tag = r[i]; i += 1
                guard let kl = varint(r, &i), i + Int(kl) <= r.count else { break }
                let key = Array(r[i..<(i + Int(kl))]); i += Int(kl)
                if tag == 1 {
                    guard let vl = varint(r, &i), i + Int(vl) <= r.count else { break }
                    out.append((key, Array(r[i..<(i + Int(vl))]))); i += Int(vl)
                } else if tag != 0 { break }
            }
        }
        return out
    }

    static func latest() -> ClaudeChat? {
        let fm = FileManager.default
        guard let logs = try? fm.contentsOfDirectory(at: dbDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
            .filter({ $0.pathExtension == "log" }),
              let log = logs.max(by: { modDate($0) < modDate($1) }) else { return nil }
        let size = (try? log.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let mtime = modDate(log)
        lock.lock(); defer { lock.unlock() }
        if let c = cached, c.size == size, c.mtime == mtime { return c.chat }
        guard let data = try? Data(contentsOf: log) else { return nil }
        let chat = parse([UInt8](data))
        cached = (size, mtime, chat)
        return chat
    }

    private static func modDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    // MARK: Parsing

    static func parse(_ bytes: [UInt8]) -> ClaudeChat? {
        let payloads = records(bytes).map { rec -> [UInt8] in
            if let j = find([0xFF, 0x11, 0x02], in: rec), let raw = snappy(Array(rec[(j + 3)...])) { return raw }
            return rec
        }
        // 1. Newest "lastOpenedAt" among conversation records.
        let uuidKey: [UInt8] = [0x22, 0x10] + Array("conversationUuid".utf8) + [0x22, 0x24]
        let openedKey: [UInt8] = [0x22, 0x0C] + Array("lastOpenedAtN".utf8)
        let updatedKey: [UInt8] = [0x22, 0x15] + Array("conversationUpdatedAtN".utf8)
        let countKey: [UInt8] = [0x22, 0x0C] + Array("messageCountI".utf8)
        var best: (opened: Double, id: String, updated: Double?, count: Int?)?
        for p in payloads {
            var from = 0
            while let at = find(uuidKey, in: p, from: from) {
                from = at + uuidKey.count
                guard at + uuidKey.count + 36 <= p.count,
                      let id = String(bytes: p[(at + uuidKey.count)..<(at + uuidKey.count + 36)], encoding: .ascii)
                else { continue }
                let window = Array(p[at..<min(p.count, at + 900)])
                guard let o = find(openedKey, in: window), let opened = double(window, o + openedKey.count),
                      opened > 1.6e12, opened < 2.2e12 else { continue }
                if best == nil || opened > best!.opened {
                    var updated: Double?
                    if let u = find(updatedKey, in: window) { updated = double(window, u + updatedKey.count) }
                    var count: Int?
                    if let c = find(countKey, in: window) {
                        var i = c + countKey.count
                        if let z = varint(window, &i) { count = Int(z >> 1) ^ -Int(z & 1) }
                    }
                    best = (opened, id, updated, count)
                }
            }
        }
        guard let best else { return nil }

        // 2. The newest copy of that chat's transcript: your first and latest messages.
        let idBytes = Array(best.id.utf8)
        let humanKey: [UInt8] = [0x22, 0x06] + Array("sender".utf8) + [0x22, 0x05] + Array("human".utf8)
        let typeText: [UInt8] = [0x22, 0x04] + Array("type".utf8) + [0x22, 0x04] + Array("text".utf8)
        let textKey: [UInt8] = [0x22, 0x04] + Array("text".utf8)
        var transcript: [UInt8]?
        for p in payloads where find(humanKey, in: p) != nil && find(idBytes, in: p) != nil { transcript = p }
        var messages: [String] = []
        if let t = transcript {
            var from = 0
            while let h = find(humanKey, in: t, from: from) {
                from = h + humanKey.count
                let window = Array(t[h..<min(t.count, h + 8000)])
                guard let a = find(typeText, in: window),
                      let k = find(textKey, in: window, from: a + typeText.count),
                      let text = v8String(window, k + textKey.count) else { continue }
                let clean = text.split(whereSeparator: \.isNewline).joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { messages.append(clean) }
            }
        }
        return ClaudeChat(
            id: best.id,
            title: messages.first.map { String($0.prefix(80)) } ?? "Chat",
            lastMessage: messages.count > 1 ? messages.last.map { String($0.prefix(120)) } : nil,
            messageCount: best.count,
            lastOpened: Date(timeIntervalSince1970: best.opened / 1000),
            updated: best.updated.map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    /// LevelDB log: 32 KB blocks of [crc32 (4) | length (2) | type (1) | data] fragments.
    private static func records(_ d: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = []
        var pos = 0
        var buf: [UInt8] = []
        let block = 32768
        while pos + 7 <= d.count {
            let left = block - pos % block
            if left < 7 { pos += left; continue }
            let len = Int(d[pos + 4]) | Int(d[pos + 5]) << 8
            let type = d[pos + 6]
            let start = pos + 7
            let end = min(d.count, start + len)
            pos = end
            if type == 0 && len == 0 { let r = pos % block; if r != 0 { pos += block - r }; continue }
            let frag = Array(d[start..<end])
            switch type {
            case 1: out.append(frag)
            case 2: buf = frag
            case 3: buf += frag
            case 4: buf += frag; out.append(buf); buf = []
            default: break
            }
        }
        return out
    }

    /// Raw Snappy (what Chromium uses for large IndexedDB values).
    private static func snappy(_ b: [UInt8]) -> [UInt8]? {
        var i = 0
        guard let n = varint(b, &i), n < 64 << 20 else { return nil }
        var out = [UInt8](); out.reserveCapacity(Int(n))
        while i < b.count && out.count < Int(n) {
            let tag = b[i]; i += 1
            if tag & 3 == 0 {
                var len = Int(tag >> 2)
                if len >= 60 {
                    let nb = len - 59
                    guard i + nb <= b.count else { return nil }
                    len = 0
                    for k in 0..<nb { len |= Int(b[i + k]) << (8 * k) }
                    i += nb
                }
                len += 1
                guard i + len <= b.count else { return nil }
                out += b[i..<(i + len)]; i += len
                continue
            }
            var len: Int, off: Int
            switch tag & 3 {
            case 1:
                guard i < b.count else { return nil }
                len = Int((tag >> 2) & 7) + 4; off = Int(tag >> 5) << 8 | Int(b[i]); i += 1
            case 2:
                guard i + 2 <= b.count else { return nil }
                len = Int(tag >> 2) + 1; off = Int(b[i]) | Int(b[i + 1]) << 8; i += 2
            default:
                guard i + 4 <= b.count else { return nil }
                len = Int(tag >> 2) + 1
                off = Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24; i += 4
            }
            guard off > 0, off <= out.count else { return nil }
            for _ in 0..<len { out.append(out[out.count - off]) }
        }
        return out
    }

    private static func varint(_ b: [UInt8], _ i: inout Int) -> UInt64? {
        var r: UInt64 = 0, s: UInt64 = 0
        while i < b.count, s < 64 {
            let c = b[i]; i += 1
            r |= UInt64(c & 0x7F) << s
            if c < 0x80 { return r }
            s += 7
        }
        return nil
    }

    private static func double(_ b: [UInt8], _ at: Int) -> Double? {
        guard at + 8 <= b.count else { return nil }
        var bits: UInt64 = 0
        for k in 0..<8 { bits |= UInt64(b[at + k]) << (8 * k) }
        return Double(bitPattern: bits)
    }

    /// A V8-serialized string: one-byte ("), two-byte (c) or UTF-8 (S), maybe after padding.
    private static func v8String(_ b: [UInt8], _ at: Int) -> String? {
        var i = at
        while i < b.count && b[i] == 0 { i += 1 }
        guard i < b.count else { return nil }
        let tag = b[i]; i += 1
        guard let len = varint(b, &i), i + Int(len) <= b.count else { return nil }
        let slice = Array(b[i..<(i + Int(len))])
        switch tag {
        case 0x22: return String(bytes: slice, encoding: .isoLatin1)
        case 0x63: return String(bytes: slice, encoding: .utf16LittleEndian)
        case 0x53: return String(bytes: slice, encoding: .utf8)
        default: return nil
        }
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8], from: Int = 0) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count, from <= hay.count - needle.count else { return nil }
        let first = needle[0]
        let last = hay.count - needle.count
        return hay.withUnsafeBufferPointer { h -> Int? in
            var i = from
            while i <= last {
                if h[i] == first {
                    var ok = true
                    for k in 1..<needle.count where h[i + k] != needle[k] { ok = false; break }
                    if ok { return i }
                }
                i += 1
            }
            return nil
        }
    }
}
