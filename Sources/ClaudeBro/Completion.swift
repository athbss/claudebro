import Foundation

struct CompletionItem: Identifiable, Equatable {
    enum Kind: String {
        case file, folder, skill, command, agent

        var symbol: String {
            switch self {
            case .file:    return "doc"
            case .folder:  return "folder"
            case .skill:   return "sparkles"
            case .command: return "chevron.forward.square"
            case .agent:   return "person.2"
            }
        }
    }

    let id = UUID()
    var kind: Kind
    /// What gets inserted into the composer.
    var value: String
    var label: String
    var detail: String = ""

    static func == (a: CompletionItem, b: CompletionItem) -> Bool { a.id == b.id }
}

/// The token under the caret that we are completing.
struct CompletionQuery: Equatable {
    enum Trigger: Equatable { case mention, command }

    var trigger: Trigger
    var text: String
    /// Range of the whole token (including the `@` / `/`) in the composer string.
    var range: NSRange
}

/// Supplies `@file` and `/skill` completions.
///
/// Slash commands, skills and agents come from the CLI's own `init` event, so
/// the list always matches what this machine can actually run. It is cached in
/// `UserDefaults` so completions work before the first turn of a new launch.
@MainActor
final class CompletionEngine: ObservableObject {
    @Published private(set) var results: [CompletionItem] = []

    private var fileIndex: [String] = []
    private var indexedDirectory: URL?
    private var indexing = false

    private var commands: [String] = []
    private var skills: [String] = []
    private var agents: [String] = []

    private static let cacheKey = "catalogCache"

    init() { loadCache() }

    // MARK: - Catalog

    func update(from info: SessionInfo) {
        guard !info.slashCommands.isEmpty || !info.skills.isEmpty else { return }
        commands = info.slashCommands
        skills = info.skills
        agents = info.agents
        UserDefaults.standard.set(
            ["commands": commands, "skills": skills, "agents": agents],
            forKey: Self.cacheKey
        )
    }

    private func loadCache() {
        guard let cache = UserDefaults.standard.dictionary(forKey: Self.cacheKey) else { return }
        commands = cache["commands"] as? [String] ?? []
        skills = cache["skills"] as? [String] ?? []
        agents = cache["agents"] as? [String] ?? []
    }

    // MARK: - File index

    func prepare(directory: URL) {
        // The authoritative catalog arrives with the CLI's `init` event, but that
        // only happens after the first turn. Until then, fall back to scanning the
        // skill and command directories so `/` works on a fresh launch.
        if commands.isEmpty {
            let scanned = Self.scanCatalog(projectDirectory: directory)
            skills = scanned.skills
            commands = scanned.skills + scanned.commands
        }

        guard indexedDirectory != directory, !indexing else { return }
        indexing = true
        indexedDirectory = directory

        Task.detached(priority: .utility) {
            let paths = CompletionEngine.scan(directory: directory)
            await MainActor.run {
                self.fileIndex = paths
                self.indexing = false
            }
        }
    }

    /// Skills are directories containing SKILL.md; commands are plain .md files.
    nonisolated private static func scanCatalog(projectDirectory: URL)
        -> (skills: [String], commands: [String]) {
        let manager = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory())
        var skills: Set<String> = []
        var commands: Set<String> = []

        for root in [home.appendingPathComponent(".claude"),
                     projectDirectory.appendingPathComponent(".claude")] {
            let skillsDir = root.appendingPathComponent("skills")
            if let entries = try? manager.contentsOfDirectory(atPath: skillsDir.path) {
                for entry in entries
                where manager.fileExists(atPath: skillsDir
                    .appendingPathComponent(entry)
                    .appendingPathComponent("SKILL.md").path) {
                    skills.insert(entry)
                }
            }

            let commandsDir = root.appendingPathComponent("commands")
            if let entries = try? manager.contentsOfDirectory(atPath: commandsDir.path) {
                for entry in entries where entry.hasSuffix(".md") {
                    commands.insert(String(entry.dropLast(3)))
                }
            }
        }

        return (skills.sorted(), commands.sorted())
    }

    nonisolated private static func scan(directory: URL, limit: Int = 15_000) -> [String] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var results: [String] = []
        let base = directory.standardizedFileURL.path

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if skippedDirectories.contains(name) {
                enumerator.skipDescendants()
                continue
            }

            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            var relative = url.standardizedFileURL.path
            if relative.hasPrefix(base) {
                relative = String(relative.dropFirst(base.count)).trimmingCharacters(in: ["/"])
            }
            guard !relative.isEmpty else { continue }

            results.append(isDirectory ? relative + "/" : relative)
            if results.count >= limit { break }
        }
        return results
    }

    // MARK: - Querying

    func search(_ query: CompletionQuery?) {
        guard !SnapshotMode.isActive else { return }  // keep the seeded demo list
        guard let query, !(query.trigger == .mention && query.text.isEmpty && fileIndex.isEmpty) else {
            results = []
            return
        }

        switch query.trigger {
        case .command:
            results = Array(commandItems(matching: query.text).prefix(50))
        case .mention:
            results = Array(fileItems(matching: query.text).prefix(50))
        }
    }

    func clear() { results = [] }

    /// Injects a fixed result list. Only used by `--snapshot`.
    func seed(_ items: [CompletionItem]) { results = items }

    private func commandItems(matching needle: String) -> [CompletionItem] {
        let skillSet = Set(skills)
        var items = commands.map { name in
            CompletionItem(
                kind: skillSet.contains(name) ? .skill : .command,
                value: "/" + name,
                label: "/" + name,
                detail: skillSet.contains(name) ? "skill" : "command"
            )
        }
        items += agents.map {
            CompletionItem(kind: .agent, value: "/agents " + $0, label: $0, detail: "agent")
        }
        return rank(items, needle: needle)
    }

    private func fileItems(matching needle: String) -> [CompletionItem] {
        let items = fileIndex.map { path -> CompletionItem in
            let isDirectory = path.hasSuffix("/")
            let trimmed = isDirectory ? String(path.dropLast()) : path
            return CompletionItem(
                kind: isDirectory ? .folder : .file,
                value: "@" + trimmed,
                label: (trimmed as NSString).lastPathComponent,
                detail: (trimmed as NSString).deletingLastPathComponent
            )
        }
        return rank(items, needle: needle)
    }

    /// Subsequence match, scored so prefix and basename hits float to the top.
    private func rank(_ items: [CompletionItem], needle: String) -> [CompletionItem] {
        guard !needle.isEmpty else {
            return Array(items.sorted { $0.label.count < $1.label.count })
        }
        let lowered = needle.lowercased()

        return items.compactMap { item -> (CompletionItem, Int)? in
            let haystack = (item.label + " " + item.detail).lowercased()
            guard let score = Self.score(haystack: haystack,
                                         label: item.label.lowercased(),
                                         needle: lowered) else { return nil }
            return (item, score)
        }
        .sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.label.count < rhs.0.label.count : lhs.1 > rhs.1
        }
        .map(\.0)
    }

    private static func score(haystack: String, label: String, needle: String) -> Int? {
        if label.hasPrefix(needle) { return 1000 - label.count }
        if label.contains(needle) { return 700 - label.count }
        if haystack.contains(needle) { return 400 - label.count }

        // Fuzzy: every needle character in order somewhere in the haystack.
        var index = haystack.startIndex
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else { return nil }
            index = haystack.index(after: found)
        }
        return 100 - label.count
    }
}

/// Directories never worth indexing for `@` completions.
private let skippedDirectories: Set<String> = [
    ".git", "node_modules", ".build", "build", "dist", ".next", "Pods",
    "vendor", ".venv", "venv", "__pycache__", "DerivedData", ".gradle",
    "target", ".cache",
]

// MARK: - Token detection

enum CompletionParser {
    /// Finds the `@…` or `/…` token the caret currently sits in.
    static func query(in text: String, caret: Int) -> CompletionQuery? {
        let ns = text as NSString
        guard caret <= ns.length else { return nil }

        var start = caret
        while start > 0 {
            let character = ns.substring(with: NSRange(location: start - 1, length: 1))
            if character == " " || character == "\n" || character == "\t" { break }
            start -= 1
        }
        guard start < caret else { return nil }

        let token = ns.substring(with: NSRange(location: start, length: caret - start))
        let range = NSRange(location: start, length: caret - start)

        if token.hasPrefix("@") {
            return CompletionQuery(trigger: .mention, text: String(token.dropFirst()), range: range)
        }
        // Slash commands are only valid as the first token of the message.
        if token.hasPrefix("/"), start == 0 {
            return CompletionQuery(trigger: .command, text: String(token.dropFirst()), range: range)
        }
        return nil
    }
}
