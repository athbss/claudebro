import Foundation

/// Cross-machine continuation for Claude Code work — both the transcripts and
/// the project files themselves.
///
/// Everything goes through a `SyncTransport`: either a plain folder (carried by
/// any file-sync service) or the Claude Bro sync server (per-user isolated
/// storage — the product path). Sync is entirely optional: with neither
/// configured the engine is inert.
///
/// Remote layout (identical for both transports):
///   <machine-id>/manifest.json                  { home, machineName, updatedAt }
///   <machine-id>/projects/<enc-cwd>/<id>.jsonl  transcript mirrors, per machine
///   project-files/<key>/…                       project files, shared across machines
///   project-files/<key>/.claudebro-project.json { canonicalCwd }
///   path-mappings.json                          learned path translations
///
/// Project keys are canonical (`~`-relative) so two machines with different
/// home directories converge on the same remote tree.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published private(set) var lastSync: Date?
    @Published private(set) var lastSummary = ""
    /// Session IDs whose transcript exists on the sync target — i.e. available
    /// to (or arrived from) the user's other machines.
    @Published private(set) var syncedSessionIDs: Set<String> = []

    nonisolated static let syncFolderKey = "syncFolder"

    var syncRoot: URL? {
        get {
            UserDefaults.standard.string(forKey: Self.syncFolderKey)
                .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        }
        set { UserDefaults.standard.set(newValue?.path, forKey: Self.syncFolderKey) }
    }

    var isConfigured: Bool { Self.currentTransport() != nil }

    var transportLabel: String {
        if ServerTransport.configured() != nil { return "שרת" }
        if syncRoot != nil { return syncRoot!.lastPathComponent }
        return ""
    }

    /// The server wins when both are configured — it is the product path.
    nonisolated static func currentTransport() -> SyncTransport? {
        if let server = ServerTransport.configured() { return server }
        if let path = UserDefaults.standard.string(forKey: syncFolderKey) {
            return FolderTransport(root: URL(
                fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        return nil
    }

    nonisolated static let machineID: String = {
        let key = "machineID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let name = Host.current().localizedName ?? "mac"
        let sanitized = name.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { if !($0.hasSuffix("-") && $1 == "-") { $0.append($1) } }
        let id = "\(sanitized)-\(UUID().uuidString.prefix(8).lowercased())"
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    // MARK: - Entry points

    /// Full pass: transcripts out+in. Called on launch and focus.
    func syncNow() {
        guard let transport = Self.currentTransport() else { return }
        Task.detached(priority: .utility) {
            let (summary, synced) = Self.syncTranscripts(transport)
            await MainActor.run {
                self.lastSync = Date()
                self.lastSummary = summary
                self.syncedSessionIDs = synced
            }
        }
    }

    /// Push the project's files after a turn finishes.
    func pushProject(cwd: URL) {
        guard let transport = Self.currentTransport() else { return }
        Task.detached(priority: .utility) {
            let pushed = Self.pushProjectFiles(transport, cwd: cwd)
            if pushed > 0 {
                await MainActor.run { self.lastSummary = "נדחפו \(pushed) קבצים" }
            }
        }
    }

    /// Pull the project's files before working on it (focus / adopt).
    func pullProject(cwd: URL, completion: (@MainActor (Int) -> Void)? = nil) {
        guard let transport = Self.currentTransport() else { return }
        Task.detached(priority: .userInitiated) {
            let pulled = Self.pullProjectFiles(transport, cwd: cwd)
            await MainActor.run {
                if pulled > 0 { self.lastSummary = "נמשכו \(pulled) קבצים" }
                completion?(pulled)
            }
        }
    }

    // MARK: - Transcripts

    nonisolated private static func syncTranscripts(_ transport: SyncTransport)
        -> (summary: String, synced: Set<String>) {
        let manager = FileManager.default
        let home = NSHomeDirectory()
        var exported = 0, imported = 0

        // Remote state, one round trip.
        var remote: [String: RemoteFile] = [:]
        for file in transport.list(prefix: "") { remote[file.path] = file }

        // --- Export local transcripts newer than their mirror ----------------
        let minePrefix = machineID + "/projects/"
        if let projects = try? manager.contentsOfDirectory(at: SessionIndex.projectsRoot,
                                                           includingPropertiesForKeys: nil) {
            for project in projects {
                guard let files = try? manager.contentsOfDirectory(
                    at: project, includingPropertiesForKeys: [.contentModificationDateKey]
                ) else { continue }

                for file in files where file.pathExtension == "jsonl" {
                    let remotePath = minePrefix + project.lastPathComponent
                        + "/" + file.lastPathComponent
                    let localMtime = (try? file.resourceValues(
                        forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    guard localMtime > (remote[remotePath]?.mtime ?? .distantPast) + 1 else { continue }
                    guard let data = try? Data(contentsOf: file) else { continue }
                    if transport.write(path: remotePath, data: data, mtime: localMtime) {
                        exported += 1
                    }
                }
            }
        }

        let manifest: [String: Any] = [
            "home": home,
            "machineName": Host.current().localizedName ?? "",
            "updatedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: manifest) {
            transport.write(path: machineID + "/manifest.json", data: data, mtime: Date())
        }

        // --- Import transcripts from other machines --------------------------
        var manifests: [String: String] = [:]  // machine dir -> remote home
        for file in remote.values where file.path.hasSuffix("/manifest.json") {
            let machine = String(file.path.dropLast("/manifest.json".count))
            guard machine != machineID,
                  let (data, _) = transport.read(path: file.path),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let remoteHome = obj["home"] as? String else { continue }
            manifests[machine] = remoteHome
        }

        let live = liveLocalSessionIDs()
        for file in remote.values where file.path.hasSuffix(".jsonl") {
            let parts = file.path.split(separator: "/").map(String.init)
            guard parts.count == 4, parts[1] == "projects",
                  let remoteHome = manifests[parts[0]] else { continue }

            let sessionID = (parts[3] as NSString).deletingPathExtension
            guard !live.contains(sessionID) else { continue }

            if importTranscript(transport, remotePath: file.path, remoteMtime: file.mtime,
                                remoteHome: remoteHome, localHome: home) {
                imported += 1
            }
        }

        // Everything with a .jsonl mirror on the target (from any machine,
        // including files we just exported) counts as synced.
        var synced: Set<String> = []
        for file in transport.list(prefix: "") where file.path.hasSuffix(".jsonl") {
            let name = (file.path as NSString).lastPathComponent
            synced.insert((name as NSString).deletingPathExtension)
        }

        return ("יוצאו \(exported) · יובאו \(imported)", synced)
    }

    nonisolated private static func importTranscript(_ transport: SyncTransport,
                                                     remotePath: String,
                                                     remoteMtime: Date,
                                                     remoteHome: String,
                                                     localHome: String) -> Bool {
        guard let (data, _) = transport.read(path: remotePath),
              var content = String(data: data, encoding: .utf8),
              let remoteCwd = firstCwd(in: content)
        else { return false }

        let (localCwd, mapping) = resolve(remoteCwd: remoteCwd, remoteHome: remoteHome,
                                          localHome: localHome, transport: transport)

        let fileName = (remotePath as NSString).lastPathComponent
        let target = SessionIndex.projectsRoot
            .appendingPathComponent(encode(path: localCwd))
            .appendingPathComponent(fileName)

        let localMtime = (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
        guard remoteMtime > localMtime + 1 else { return false }

        if let mapping { content = content.replacingOccurrences(of: mapping.from, with: mapping.to) }
        if remoteHome != localHome {
            content = content.replacingOccurrences(of: remoteHome, with: localHome)
        }

        let manager = FileManager.default
        try? manager.createDirectory(at: target.deletingLastPathComponent(),
                                     withIntermediateDirectories: true)
        do {
            try content.write(to: target, atomically: true, encoding: .utf8)
            try? manager.setAttributes([.modificationDate: remoteMtime], ofItemAtPath: target.path)
            return true
        } catch {
            return false
        }
    }

    nonisolated private static func firstCwd(in content: String) -> String? {
        for line in content.split(separator: "\n").prefix(50) {
            guard line.hasPrefix("{"), let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cwd = obj["cwd"] as? String, !cwd.isEmpty else { continue }
            return cwd
        }
        return nil
    }

    // MARK: - Project files

    /// Directories and files never worth syncing. Same spirit as the completion
    /// index; heavy build output is rebuilt, not transferred.
    nonisolated private static let excludedDirectories: Set<String> = [
        ".git", "node_modules", ".build", "build", "dist", ".next", "Pods",
        "vendor", ".venv", "venv", "__pycache__", "DerivedData", ".gradle",
        "target", ".cache", ".claude-worktrees",
    ]
    nonisolated private static let maxProjectFileBytes = 10 * 1024 * 1024

    /// A machine-independent remote key for a working directory: `~`-relative
    /// when under home, then the usual lossy encoding.
    nonisolated private static func projectKey(for cwd: URL) -> String {
        var path = cwd.standardizedFileURL.path
        let home = NSHomeDirectory()
        if path.hasPrefix(home) { path = "~" + path.dropFirst(home.count) }
        return encode(path: path)
    }

    nonisolated private static func scanProject(cwd: URL) -> [String: (URL, Date, Int)] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: cwd,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey,
                                         .isRegularFileKey, .isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else { return [:] }

        var results: [String: (URL, Date, Int)] = [:]
        let base = cwd.standardizedFileURL.path

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys:
                [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isDirectoryKey])

            if values?.isDirectory == true {
                if excludedDirectories.contains(name) { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true, name != ".DS_Store" else { continue }
            let size = values?.fileSize ?? 0
            guard size <= maxProjectFileBytes else { continue }

            var relative = url.standardizedFileURL.path
            guard relative.hasPrefix(base + "/") else { continue }
            relative = String(relative.dropFirst(base.count + 1))
            results[relative] = (url, values?.contentModificationDate ?? .distantPast, size)
        }
        return results
    }

    nonisolated private static func pushProjectFiles(_ transport: SyncTransport,
                                                     cwd: URL) -> Int {
        let key = projectKey(for: cwd)
        let prefix = "project-files/\(key)/"

        var remote: [String: RemoteFile] = [:]
        for file in transport.list(prefix: "project-files/" + key) {
            guard file.path.hasPrefix(prefix) else { continue }
            remote[String(file.path.dropFirst(prefix.count))] = file
        }

        var pushed = 0
        for (relative, (url, mtime, _)) in scanProject(cwd: cwd) {
            guard mtime > (remote[relative]?.mtime ?? .distantPast) + 1 else { continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            if transport.write(path: prefix + relative, data: data, mtime: mtime) { pushed += 1 }
        }

        if pushed > 0 {
            var canonical = cwd.standardizedFileURL.path
            let home = NSHomeDirectory()
            if canonical.hasPrefix(home) { canonical = "~" + canonical.dropFirst(home.count) }
            let meta = try? JSONSerialization.data(withJSONObject: ["canonicalCwd": canonical])
            if let meta {
                transport.write(path: prefix + ".claudebro-project.json", data: meta, mtime: Date())
            }
        }
        return pushed
    }

    nonisolated private static func pullProjectFiles(_ transport: SyncTransport,
                                                     cwd: URL) -> Int {
        let key = projectKey(for: cwd)
        let prefix = "project-files/\(key)/"
        let local = scanProject(cwd: cwd)
        let manager = FileManager.default

        var pulled = 0
        for file in transport.list(prefix: "project-files/" + key) {
            guard file.path.hasPrefix(prefix) else { continue }
            let relative = String(file.path.dropFirst(prefix.count))
            guard relative != ".claudebro-project.json" else { continue }
            guard file.mtime > (local[relative]?.1 ?? .distantPast) + 1 else { continue }
            guard let (data, mtime) = transport.read(path: file.path) else { continue }

            let target = cwd.appendingPathComponent(relative)
            try? manager.createDirectory(at: target.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
            if (try? data.write(to: target, options: .atomic)) != nil {
                try? manager.setAttributes([.modificationDate: mtime], ofItemAtPath: target.path)
                pulled += 1
            }
        }
        return pulled
    }

    // MARK: - Path resolution

    struct PathMapping: Codable, Equatable {
        var from: String
        var to: String
    }

    nonisolated private static func resolve(remoteCwd: String,
                                            remoteHome: String,
                                            localHome: String,
                                            transport: SyncTransport)
        -> (cwd: String, applied: PathMapping?) {
        let manager = FileManager.default
        var isDir: ObjCBool = false

        func directoryExists(_ path: String) -> Bool {
            manager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }

        // 1. Saved mappings, longest prefix first.
        for mapping in loadMappings(transport).sorted(by: { $0.from.count > $1.from.count })
        where remoteCwd.hasPrefix(mapping.from) {
            let candidate = mapping.to + remoteCwd.dropFirst(mapping.from.count)
            if directoryExists(candidate) { return (candidate, mapping) }
        }

        // 2. Plain home swap.
        let homeSwapped = remoteCwd.hasPrefix(remoteHome)
            ? localHome + remoteCwd.dropFirst(remoteHome.count)
            : remoteCwd
        if directoryExists(homeSwapped) {
            return (homeSwapped, PathMapping(from: remoteHome, to: localHome))
        }

        // 3. Auto-discovery by longest path tail under known roots.
        let roots = [
            localHome + "/Library/CloudStorage/Dropbox",
            localHome + "/Dropbox",
            localHome + "/Library/Mobile Documents/com~apple~CloudDocs",
            localHome,
        ].filter(directoryExists)

        let components = remoteCwd.split(separator: "/").map(String.init)
        for tailLength in stride(from: components.count - 1, through: 1, by: -1) {
            let tail = components.suffix(tailLength).joined(separator: "/")
            for root in roots {
                let candidate = root + "/" + tail
                guard directoryExists(candidate) else { continue }
                let mapping = PathMapping(
                    from: "/" + components.prefix(components.count - tailLength)
                        .joined(separator: "/"),
                    to: root
                )
                save(mapping: mapping, transport: transport)
                return (candidate, mapping)
            }
        }

        return (homeSwapped, remoteHome == localHome
                ? nil : PathMapping(from: remoteHome, to: localHome))
    }

    nonisolated private static func loadMappings(_ transport: SyncTransport) -> [PathMapping] {
        guard let (data, _) = transport.read(path: "path-mappings.json") else { return [] }
        return (try? JSONDecoder().decode([PathMapping].self, from: data)) ?? []
    }

    nonisolated private static func save(mapping: PathMapping, transport: SyncTransport) {
        var mappings = loadMappings(transport)
        guard !mappings.contains(mapping) else { return }
        mappings.append(mapping)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(mappings) {
            transport.write(path: "path-mappings.json", data: data, mtime: Date())
        }
    }

    // MARK: - Shared helpers

    /// The same lossy encoding Claude Code uses for project folder names.
    nonisolated static func encode(path: String) -> String {
        path.map { "/._".contains($0) ? "-" : $0 }.reduce(into: "") { $0.append($1) }
    }

    nonisolated private static func liveLocalSessionIDs() -> Set<String> {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: SessionIndex.liveRoot, includingPropertiesForKeys: nil
        ) else { return [] }

        var ids: Set<String> = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = obj["pid"] as? Int, kill(pid_t(pid), 0) == 0,
                  let sessionID = obj["sessionId"] as? String
            else { continue }
            ids.insert(sessionID)
        }
        return ids
    }
}
