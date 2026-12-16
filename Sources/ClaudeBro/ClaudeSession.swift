import Foundation

/// Resolves the user's real login-shell environment. An app bundle launched from
/// Finder inherits a minimal PATH, which would keep `claude` (and the node it
/// needs) from being found.
enum ShellEnvironment {
    static let shared = resolve()

    struct Resolved {
        var claudePath: String?
        var environment: [String: String]
    }

    private static func resolve() -> Resolved {
        var env = ProcessInfo.processInfo.environment
        var path = env["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        var discovered: String?

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "printf '%s\\n' \"$PATH\"; command -v claude || true"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        if (try? process.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let lines = (String(data: data, encoding: .utf8) ?? "")
                .split(separator: "\n").map(String.init)
            if let first = lines.first, !first.isEmpty { path = first }
            if lines.count > 1 { discovered = lines[1] }
        }

        // The native installer lives in ~/.local/bin and is usually newer than a
        // Homebrew cask earlier on PATH, so prefer it. A `claudePath` default wins.
        let manager = FileManager.default
        var claudePath = discovered
        if let override = UserDefaults.standard.string(forKey: "claudePath"),
           manager.isExecutableFile(atPath: override) {
            claudePath = override
        } else {
            let native = NSHomeDirectory() + "/.local/bin/claude"
            if manager.isExecutableFile(atPath: native) {
                claudePath = native
            } else if claudePath == nil {
                claudePath = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
                    .first { manager.isExecutableFile(atPath: $0) }
            }
        }

        env["PATH"] = path
        return Resolved(claudePath: claudePath, environment: env)
    }
}

enum EffortLevel: String, CaseIterable, Identifiable {
    case low, medium, high, xhigh, max
    var id: String { rawValue }
    var label: String { rawValue }
}

/// What gets passed to `--model`. Aliases (opus, sonnet…) resolve to the latest
/// of that family; a full name (claude-opus-4-8) pins a specific version.
struct ModelSpec {
    static let presets: [(label: String, value: String)] = [
        ("ברירת מחדל", ""),
        ("fable (העדכני)", "fable"),
        ("opus (העדכני)", "opus"),
        ("sonnet (העדכני)", "sonnet"),
        ("haiku (העדכני)", "haiku"),
        ("Opus 4.8", "claude-opus-4-8"),
        ("Opus 4.7", "claude-opus-4-7"),
    ]

    static func label(for value: String) -> String {
        presets.first { $0.value == value }?.label ?? value
    }
}

/// Drives one Claude Code conversation via the `claude` CLI in stream-json mode.
///
/// The process is kept alive across turns. If it exits — on its own, or because
/// the model/effort changed — the next message relaunches it with
/// `--resume <session_id>`, so context is never lost.
@MainActor
final class ClaudeSession: ObservableObject {
    @Published private(set) var items: [ChatItem] = []
    @Published private(set) var isBusy = false
    @Published private(set) var activity = ""
    @Published private(set) var info = SessionInfo()
    @Published private(set) var usage: UsageInfo?
    @Published private(set) var rateLimit: RateLimitInfo?
    @Published private(set) var lastTurnFooter = ""
    @Published private(set) var isConnected = false

    /// Empty = CLI default; alias or full model name otherwise.
    @Published var modelSpec: String = "" { didSet { restartForSettingsChange(oldValue != modelSpec) } }
    @Published var effort: EffortLevel = .medium { didSet { restartForSettingsChange(oldValue != effort) } }

    @Published var workingDirectory: URL {
        didSet {
            guard oldValue != workingDirectory, !isAdopting else { return }
            reset()
        }
    }

    private var isAdopting = false
    /// Set when adopting a session another client holds open: the next launch
    /// adds `--fork-session` so we branch instead of interleaving into its file.
    private var forkOnNextLaunch = false

    /// Fraction of the context window currently in use (0…1).
    var contextFraction: Double {
        guard let usage, info.contextWindow > 0 else { return 0 }
        return min(1, Double(usage.contextTokens) / Double(info.contextWindow))
    }

    var onTurnFinished: ((_ summary: String, _ isError: Bool) -> Void)?
    var onCatalog: ((SessionInfo) -> Void)?

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutBuffer = Data()
    private var stderrText = ""
    private var sawResultThisTurn = false
    /// The current turn's input, kept for one automatic retry when a resume
    /// fails (e.g. the session was stopped before it was ever persisted).
    private var lastPrompt = ""
    private var lastImages: [Attachment] = []
    private var didAutoRetry = false
    private var suppressNextEcho = false

    /// Appends to ~/Library/Logs/ClaudeBro.log — the place to look when a turn
    /// fails without a useful message in the UI.
    nonisolated static func log(_ message: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ClaudeBro.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
    /// Index of the item currently receiving text deltas.
    private var streamingIndex: Int?
    private var streamedThisMessage = false

    init(workingDirectory: URL) {
        self.workingDirectory = workingDirectory
        modelSpec = UserDefaults.standard.string(forKey: "modelSpec") ?? ""
        effort = EffortLevel(rawValue: UserDefaults.standard.string(forKey: "effort") ?? "") ?? .medium
    }

    // MARK: - Sending

    func send(_ text: String, attachments: [Attachment] = []) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, !(trimmed.isEmpty && attachments.isEmpty) else { return }

        // Files and folders become `@path` mentions so Claude Code opens them itself.
        let mentions = attachments.compactMap { attachment -> String? in
            guard case let .file(url, _) = attachment.kind else { return nil }
            return "@" + relativePath(for: url)
        }
        let images = attachments.filter(\.isImage)

        var prompt = trimmed
        if !mentions.isEmpty {
            prompt = (prompt.isEmpty ? "" : prompt + "\n\n") + mentions.joined(separator: " ")
        }

        if suppressNextEcho {
            suppressNextEcho = false  // auto-retry: the bubble is already shown
        } else {
            items.append(ChatItem(kind: .user, text: prompt, images: images))
        }
        isBusy = true
        sawResultThisTurn = false
        streamingIndex = nil
        activity = "מתחבר…"
        lastPrompt = prompt
        lastImages = images
        didAutoRetry = false

        if process?.isRunning != true, !launchProcess() { return }
        write(prompt: prompt, images: images)
    }

    /// Continues a session discovered in the shared store — possibly one that was
    /// started in another client or synced from another machine.
    func adopt(_ discovered: DiscoveredSession) {
        terminate()

        isAdopting = true
        workingDirectory = URL(fileURLWithPath: discovered.cwd.isEmpty
                               ? NSHomeDirectory() : discovered.cwd)
        isAdopting = false
        AppSettings.lastWorkingDirectory = workingDirectory

        info = SessionInfo(sessionID: discovered.id)
        usage = nil
        lastTurnFooter = ""
        isBusy = false
        activity = ""
        isConnected = false
        forkOnNextLaunch = discovered.liveIn != nil

        items = [ChatItem(kind: .system, text: "טוען שיחה…")]

        // Bring the project's files up to date before the user continues here.
        SyncEngine.shared.pullProject(cwd: workingDirectory)

        var isDir: ObjCBool = false
        if !discovered.cwd.isEmpty,
           !FileManager.default.fileExists(atPath: discovered.cwd, isDirectory: &isDir)
            || !isDir.boolValue {
            items.append(ChatItem(
                kind: .error,
                text: "תיקיית הפרויקט \(discovered.cwd) לא קיימת במחשב הזה — "
                    + "אפשר לקרוא את השיחה, אבל המשך שלה ייכשל עד שהתיקייה תסונכרן."))
        }
        let file = discovered.fileURL
        Task.detached(priority: .userInitiated) {
            let loaded = SessionIndex.loadTranscript(file: file)
            await MainActor.run {
                self.items = loaded
                if discovered.liveIn != nil {
                    self.items.append(ChatItem(
                        kind: .system,
                        text: "השיחה פתוחה כרגע ב-\(discovered.liveIn!) — הודעה מכאן תפצל לענף חדש"))
                }
            }
        }
    }

    func reset() {
        terminate()
        items.removeAll()
        info = SessionInfo()
        usage = nil
        lastTurnFooter = ""
        isBusy = false
        activity = ""
        isConnected = false
    }

    func stop() {
        guard isBusy else { return }
        terminate()
        isBusy = false
        activity = ""
        items.append(ChatItem(kind: .system, text: "הופסק על ידי המשתמש"))
    }

    func terminate() {
        process?.terminationHandler = nil
        if process?.isRunning == true { process?.terminate() }
        try? stdinPipe?.fileHandleForWriting.close()
        process = nil
        stdinPipe = nil
        stdoutBuffer = Data()
        stderrText = ""
    }

    /// Model and effort are launch flags, so applying them means relaunching.
    /// `--resume` keeps the conversation intact.
    private func restartForSettingsChange(_ changed: Bool) {
        UserDefaults.standard.set(modelSpec, forKey: "modelSpec")
        UserDefaults.standard.set(effort.rawValue, forKey: "effort")
        guard changed, !isBusy, process != nil else { return }
        terminate()
        items.append(ChatItem(kind: .system,
                              text: "עודכן: \(ModelSpec.label(for: modelSpec)) · effort \(effort.label)"))
    }

    // MARK: - Process

    private func launchProcess() -> Bool {
        guard let claudePath = ShellEnvironment.shared.claudePath else {
            fail("לא נמצא ה-CLI של claude. התקן אותו, או הגדר נתיב במפתח claudePath.")
            return false
        }

        var args = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--effort", effort.rawValue,
        ]
        if !modelSpec.isEmpty { args += ["--model", modelSpec] }

        // Own the session id up front rather than scraping it from the `init`
        // event: if the process dies before init arrives we would otherwise have
        // no id to resume with, and the conversation would be lost.
        if info.sessionID.isEmpty {
            info.sessionID = UUID().uuidString.lowercased()
            args += ["--session-id", info.sessionID]
        } else {
            args += ["--resume", info.sessionID]
            if forkOnNextLaunch {
                args += ["--fork-session"]
                forkOnNextLaunch = false
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: claudePath)
        proc.arguments = args
        proc.currentDirectoryURL = workingDirectory
        proc.environment = ShellEnvironment.shared.environment

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            Task { @MainActor in self?.consume(chunk) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8) else { return }
            Task { @MainActor in self?.stderrText += text }
        }
        proc.terminationHandler = { [weak self] p in
            Task { @MainActor in self?.processDidExit(status: p.terminationStatus) }
        }

        do {
            try proc.run()
        } catch {
            fail("הרצת claude נכשלה: \(error.localizedDescription)")
            return false
        }

        process = proc
        stdinPipe = inPipe
        return true
    }

    private func processDidExit(status: Int32) {
        process = nil
        stdinPipe = nil
        isConnected = false

        guard isBusy else { stderrText = ""; return }
        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        stderrText = ""

        if !sawResultThisTurn {
            Self.log("process exited mid-turn, status \(status): \(detail.prefix(400))")

            // A resume of a session that was never persisted (stopped before its
            // first result) fails hard. Recover once with a fresh session.
            if detail.contains("No conversation found"), !didAutoRetry, !lastPrompt.isEmpty {
                didAutoRetry = true
                isBusy = false
                info.sessionID = ""
                items.append(ChatItem(kind: .system,
                                      text: "השיחה הקודמת לא נשמרה — מתחיל שיחה חדשה"))
                suppressNextEcho = true
                send(lastPrompt, attachments: lastImages)
                return
            }

            isBusy = false
            fail(detail.isEmpty ? "התהליך נסגר (קוד \(status))" : String(detail.prefix(500)))
        } else {
            isBusy = false
        }
    }

    private func write(prompt: String, images: [Attachment]) {
        var blocks: [[String: Any]] = images.compactMap { attachment in
            guard case let .image(data, mediaType) = attachment.kind else { return nil }
            return [
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": mediaType,
                    "data": data.base64EncodedString(),
                ],
            ]
        }
        blocks.append(["type": "text", "text": prompt.isEmpty ? "מה רואים כאן?" : prompt])

        let payload: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": blocks],
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let handle = stdinPipe?.fileHandleForWriting
        else { return }

        var line = data
        line.append(0x0A)
        do {
            try handle.write(contentsOf: line)
        } catch {
            fail("שליחת ההודעה נכשלה: \(error.localizedDescription)")
        }
    }

    private func relativePath(for url: URL) -> String {
        let base = workingDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { return path }
        return String(path.dropFirst(base.count + 1))
    }

    // MARK: - Output

    private func consume(_ chunk: Data) {
        stdoutBuffer.append(chunk)
        while let newline = stdoutBuffer.firstIndex(of: 0x0A) {
            let lineData = stdoutBuffer[stdoutBuffer.startIndex..<newline]
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            StreamEvent.parse(line: line).forEach(handle)
        }
    }

    private func handle(_ event: StreamEvent) {
        switch event {
        case let .initialized(newInfo):
            info = newInfo
            isConnected = true
            activity = "חושב…"
            onCatalog?(newInfo)

        case .textBlockStarted:
            streamedThisMessage = true
            items.append(ChatItem(kind: .assistant, text: "", isStreaming: true))
            streamingIndex = items.count - 1
            activity = "כותב…"

        case .thinkingBlockStarted:
            streamedThisMessage = true
            items.append(ChatItem(kind: .thinking, text: "", isStreaming: true))
            streamingIndex = items.count - 1
            activity = "חושב…"

        case let .textDelta(text), let .thinkingDelta(text):
            guard let index = streamingIndex, items.indices.contains(index) else { return }
            items[index].text += text

        case let .assistantMessage(texts, tools):
            finishStreamingItem()
            // With partial streaming on, text already arrived as deltas.
            if !streamedThisMessage {
                for text in texts {
                    items.append(ChatItem(kind: .assistant, text: text))
                }
            }
            for tool in tools {
                items.append(ChatItem(
                    kind: .tool(name: tool.name, detail: summarize(tool: tool.name, input: tool.input)),
                    text: ""
                ))
                activity = "מריץ \(tool.name)…"
            }
            streamedThisMessage = false

        case let .toolResult(text, isError):
            guard isError, !text.isEmpty else { return }
            items.append(ChatItem(kind: .error, text: String(text.prefix(600))))

        case let .result(result):
            finishStreamingItem()
            sawResultThisTurn = true
            isBusy = false
            activity = ""
            if let resultUsage = result.usage { usage = resultUsage }

            if result.isError {
                Self.log("error result: \(result.text.prefix(400))")
                items.append(ChatItem(
                    kind: .error,
                    text: result.text.isEmpty
                        ? "הבקשה נכשלה — פרטים ב-~/Library/Logs/ClaudeBro.log"
                        : result.text))
            } else if !result.text.isEmpty, lastAssistantText().isEmpty {
                items.append(ChatItem(kind: .assistant, text: result.text))
            }

            lastTurnFooter = footer(cost: result.costUSD, duration: result.durationMS)
            onTurnFinished?(String(lastAssistantText().prefix(240)), result.isError)

            // The turn may have changed project files — push them (and the
            // transcript) to the sync target right away.
            SyncEngine.shared.pushProject(cwd: workingDirectory)
            SyncEngine.shared.syncNow()

        case let .rateLimit(info):
            rateLimit = info

        case let .status(status):
            guard isBusy else { return }
            activity = status == "requesting" ? "שולח…" : status

        case .unknown:
            break
        }
    }

    private func finishStreamingItem() {
        guard let index = streamingIndex, items.indices.contains(index) else {
            streamingIndex = nil
            return
        }
        items[index].isStreaming = false
        if items[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.remove(at: index)
        }
        streamingIndex = nil
    }

    private func lastAssistantText() -> String {
        items.last { $0.kind == .assistant }?.text ?? ""
    }

    private func footer(cost: Double?, duration: Int?) -> String {
        var parts: [String] = []
        if let duration { parts.append(String(format: "%.1fs", Double(duration) / 1000)) }
        if let cost, cost > 0 { parts.append(String(format: "$%.3f", cost)) }
        return parts.joined(separator: " · ")
    }

    /// Keeps only the opening exchange, so the feature snapshot has room for the
    /// completion list. Only used by `--snapshot`.
    func trimDemoForFeatureShot() {
        items = Array(items.prefix(5))
    }

    /// Injects a fixed transcript. Only used by `--snapshot`.
    func applyDemo(info: SessionInfo, usage: UsageInfo, footer: String, items: [ChatItem]) {
        self.info = info
        self.usage = usage
        self.items = items
        lastTurnFooter = footer
        isConnected = true
    }

    private func fail(_ message: String) {
        isBusy = false
        activity = ""
        items.append(ChatItem(kind: .error, text: message))
        onTurnFinished?(message, true)
    }
}
