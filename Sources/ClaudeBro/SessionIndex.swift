import Foundation

/// A Claude Code session discovered in `~/.claude/projects`, regardless of which
/// client created it (CLI, VS Code, desktop app — they all share that store).
struct DiscoveredSession: Identifiable {
    let id: String            // session uuid (file basename)
    var fileURL: URL
    var title: String
    var cwd: String
    var modifiedAt: Date
    /// Entrypoint of the client that currently holds the session open, if any.
    var liveIn: String?
    /// A snippet of matching message text, set by content search.
    var snippet: String?
}

/// Scans the shared Claude Code session store. Refreshed on launch and whenever
/// the app regains focus — no live file watching, per the product decision.
@MainActor
final class SessionIndex: ObservableObject {
    static let shared = SessionIndex()

    @Published private(set) var sessions: [DiscoveredSession] = []
    /// Content-search hits, keyed by session id → matched snippet. Populated by
    /// `searchContent`; empty when the query is blank.
    @Published private(set) var contentMatches: [String: String] = [:]
    @Published private(set) var isSearching = false

    private var searchToken = 0

    nonisolated static let projectsRoot = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/projects")
    nonisolated static let liveRoot = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/sessions")

    func refresh() {
        Task.detached(priority: .userInitiated) {
            let found = Self.scan()
            await MainActor.run { self.sessions = found }
        }
    }

    /// Synchronous scan for the `--list-sessions` diagnostic.
    nonisolated static func debugScan() -> [DiscoveredSession] { scan() }

    // MARK: - Content search

    /// Full-text search across the message bodies of the indexed sessions. Runs
    /// off the main thread; results land in `contentMatches` (id → snippet).
    /// Superseded searches are dropped via a token so only the latest wins.
    func searchContent(_ query: String) {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 2 else {
            contentMatches = [:]
            isSearching = false
            return
        }

        searchToken += 1
        let token = searchToken
        let files = sessions.map { ($0.id, $0.fileURL) }
        isSearching = true

        Task.detached(priority: .userInitiated) {
            var found: [String: String] = [:]
            for (id, url) in files {
                if let snippet = Self.snippet(in: url, needle: needle) {
                    found[id] = snippet
                }
            }
            let matches = found
            await MainActor.run {
                guard token == self.searchToken else { return }  // a newer search won
                self.contentMatches = matches
                self.isSearching = false
            }
        }
    }

    func clearContentSearch() {
        searchToken += 1
        contentMatches = [:]
        isSearching = false
    }

    /// Finds the first user/assistant message text containing `needle` and
    /// returns a trimmed snippet centered on the match.
    nonisolated private static func snippet(in url: URL, needle: String) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Fast reject: the needle must appear somewhere in the raw file.
        guard let raw = String(data: data, encoding: .utf8),
              raw.lowercased().contains(needle) else { return nil }

        for line in raw.split(separator: "\n") {
            guard line.contains("\"") else { continue }
            guard let obj = parse(line),
                  let type = obj["type"] as? String,
                  type == "user" || type == "assistant",
                  let message = obj["message"] as? [String: Any]
            else { continue }

            let text = messageText(message)
            guard !text.isEmpty else { continue }
            let lower = text.lowercased()
            guard let range = lower.range(of: needle) else { continue }
            return excerpt(text, around: range, in: lower)
        }
        return nil
    }

    nonisolated private static func messageText(_ message: [String: Any]) -> String {
        if let text = message["content"] as? String { return text }
        guard let blocks = message["content"] as? [[String: Any]] else { return "" }
        return blocks.compactMap { block -> String? in
            switch block["type"] as? String {
            case "text": return block["text"] as? String
            case "tool_result": return flattenResult(block["content"])
            default: return nil
            }
        }.joined(separator: " ")
    }

    nonisolated private static func flattenResult(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let blocks = value as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        return nil
    }

    nonisolated private static func excerpt(_ text: String, around range: Range<String.Index>,
                                            in lower: String) -> String {
        let window = 60
        let start = lower.index(range.lowerBound, offsetBy: -window,
                                limitedBy: lower.startIndex) ?? lower.startIndex
        let end = lower.index(range.upperBound, offsetBy: window,
                              limitedBy: lower.endIndex) ?? lower.endIndex
        // Map the lowercased indices back onto the original-cased text (same length).
        let s = text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: start))
        let e = text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: end))
        var snippet = String(text[s..<e]).replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if s > text.startIndex { snippet = "…" + snippet }
        if e < text.endIndex { snippet += "…" }
        return snippet
    }

    // MARK: - Scanning

    /// Everything from the last week, but never fewer than `minimum` sessions
    /// (quiet weeks still get history) and never more than `maximum` (a huge
    /// store stays fast — search covers the rest).
    nonisolated private static func scan(days: Int = 7,
                                         minimum: Int = 30,
                                         maximum: Int = 300) -> [DiscoveredSession] {
        let manager = FileManager.default
        let live = liveSessions()

        guard let projects = try? manager.contentsOfDirectory(
            at: projectsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }

        var candidates: [(URL, Date)] = []
        for project in projects {
            guard let files = try? manager.contentsOfDirectory(
                at: project, includingPropertiesForKeys: [.contentModificationDateKey]
            ) else { continue }
            for file in files where file.pathExtension == "jsonl" {
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                candidates.append((file, modified))
            }
        }
        candidates.sort { $0.1 > $1.1 }

        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        let inWindow = candidates.prefix { $0.1 >= cutoff }.count
        let limit = min(max(inWindow, minimum), maximum)

        return candidates.prefix(limit).compactMap { file, modified in
            guard let meta = peek(file: file) else { return nil }
            let id = file.deletingPathExtension().lastPathComponent
            return DiscoveredSession(
                id: id, fileURL: file,
                title: meta.title, cwd: meta.cwd,
                modifiedAt: modified, liveIn: live[id]
            )
        }
    }

    /// Reads the head and tail of the transcript — enough for cwd and a title —
    /// without parsing what can be a multi-megabyte file.
    nonisolated private static func peek(file: URL) -> (title: String, cwd: String)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }

        let head = (try? handle.read(upToCount: 64_000)) ?? Data()
        let size = (try? handle.seekToEnd()) ?? 0
        let tailStart = size > 64_000 ? size - 64_000 : 0
        try? handle.seek(toOffset: tailStart)
        let tail = (try? handle.readToEnd()) ?? Data()

        var cwd = ""
        var firstUserText = ""
        for line in String(decoding: head, as: UTF8.self).split(separator: "\n") {
            guard let obj = parse(line) else { continue }
            if cwd.isEmpty, let value = obj["cwd"] as? String { cwd = value }
            if firstUserText.isEmpty, obj["type"] as? String == "user",
               let message = obj["message"] as? [String: Any] {
                firstUserText = plainText(of: message)
            }
            if !cwd.isEmpty, !firstUserText.isEmpty { break }
        }

        // Titles are appended late and can repeat — the last one in the tail wins.
        var title = ""
        for line in String(decoding: tail, as: UTF8.self).split(separator: "\n") {
            guard let obj = parse(line) else { continue }
            if let custom = obj["customTitle"] as? String { title = custom }
            else if let ai = obj["aiTitle"] as? String, title.isEmpty || obj["type"] as? String == "ai-title" {
                if (obj["type"] as? String) == "ai-title" { title = ai }
            }
        }
        if title.isEmpty { title = firstUserText }
        guard !cwd.isEmpty || !title.isEmpty else { return nil }
        return (String(title.prefix(80)), cwd)
    }

    /// `~/.claude/sessions/<pid>.json` — one file per running client.
    nonisolated private static func liveSessions() -> [String: String] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: liveRoot, includingPropertiesForKeys: nil
        ) else { return [:] }

        var result: [String: String] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sessionID = obj["sessionId"] as? String,
                  let pid = obj["pid"] as? Int,
                  kill(pid_t(pid), 0) == 0  // stale registry files linger after crashes
            else { continue }
            result[sessionID] = obj["entrypoint"] as? String ?? "client"
        }
        return result
    }

    // MARK: - Transcript loading

    /// Rebuilds the conversation for display. The file is a *tree* (concurrent
    /// clients fork it), so this walks parent links back from the newest leaf
    /// rather than reading lines in order.
    nonisolated static func loadTranscript(file: URL) -> [ChatItem] {
        guard let data = try? Data(contentsOf: file) else { return [] }

        struct Node {
            var parent: String?
            var type: String
            var message: [String: Any]
        }
        var nodes: [String: Node] = [:]
        var leaf: String?

        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let obj = parse(line), let type = obj["type"] as? String else { continue }
            switch type {
            case "user", "assistant":
                guard let uuid = obj["uuid"] as? String,
                      let message = obj["message"] as? [String: Any] else { continue }
                nodes[uuid] = Node(parent: obj["parentUuid"] as? String,
                                   type: type, message: message)
                leaf = uuid  // fallback: newest message line
            case "last-prompt":
                if let pointer = obj["leafUuid"] as? String { leaf = pointer }
            default:
                break
            }
        }

        var chain: [Node] = []
        var cursor = leaf
        while let current = cursor, let node = nodes[current], chain.count < 400 {
            chain.append(node)
            cursor = node.parent
        }

        return chain.reversed().flatMap { node -> [ChatItem] in
            items(for: node.type, message: node.message)
        }
    }

    nonisolated private static func items(for type: String,
                                          message: [String: Any]) -> [ChatItem] {
        if let text = message["content"] as? String {
            return text.isEmpty ? [] : [ChatItem(kind: type == "user" ? .user : .assistant,
                                                 text: text)]
        }
        guard let blocks = message["content"] as? [[String: Any]] else { return [] }

        return blocks.compactMap { block in
            switch block["type"] as? String {
            case "text":
                let text = block["text"] as? String ?? ""
                guard !text.isEmpty else { return nil }
                return ChatItem(kind: type == "user" ? .user : .assistant, text: text)
            case "tool_use":
                return ChatItem(kind: .tool(
                    name: block["name"] as? String ?? "tool",
                    detail: summarize(tool: block["name"] as? String ?? "",
                                      input: block["input"] as? [String: Any] ?? [:])
                ), text: "")
            default:
                return nil  // tool_result, thinking, images — skip for history view
            }
        }
    }

    nonisolated private static func parse(_ line: Substring) -> [String: Any]? {
        guard line.hasPrefix("{"), let data = line.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    nonisolated private static func plainText(of message: [String: Any]) -> String {
        if let text = message["content"] as? String { return text }
        guard let blocks = message["content"] as? [[String: Any]] else { return "" }
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: " ")
    }
}
