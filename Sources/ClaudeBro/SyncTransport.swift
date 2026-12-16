import Foundation

struct RemoteFile {
    var path: String     // relative, "/"-separated
    var mtime: Date
    var size: Int
}

/// The three verbs the sync engines need. Two implementations:
/// a plain folder (any file-sync service can carry it) and the Claude Bro
/// sync server (per-user isolated storage over HTTPS).
protocol SyncTransport: Sendable {
    func list(prefix: String) -> [RemoteFile]
    func read(path: String) -> (data: Data, mtime: Date)?
    @discardableResult
    func write(path: String, data: Data, mtime: Date) -> Bool
}

// MARK: - Folder

struct FolderTransport: SyncTransport {
    let root: URL

    func list(prefix: String) -> [RemoteFile] {
        let manager = FileManager.default
        let base = root.appendingPathComponent(prefix)
        guard let enumerator = manager.enumerator(
            at: base, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        ) else { return [] }

        var results: [RemoteFile] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys:
                [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            let rootPath = root.standardizedFileURL.path
            var relative = url.standardizedFileURL.path
            guard relative.hasPrefix(rootPath + "/") else { continue }
            relative = String(relative.dropFirst(rootPath.count + 1))
            results.append(RemoteFile(path: relative,
                                      mtime: values.contentModificationDate ?? .distantPast,
                                      size: values.fileSize ?? 0))
        }
        return results
    }

    func read(path: String) -> (data: Data, mtime: Date)? {
        let url = root.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? Date()
        return (data, mtime)
    }

    @discardableResult
    func write(path: String, data: Data, mtime: Date) -> Bool {
        let url = root.appendingPathComponent(path)
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(),
                                     withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
            try manager.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Server

/// Synchronous HTTP client for the sync server. All engine work already runs on
/// detached background tasks, so blocking here is fine.
struct ServerTransport: SyncTransport {
    let baseURL: URL
    let token: String

    static func configured() -> ServerTransport? {
        guard let urlString = UserDefaults.standard.string(forKey: "syncServerURL"),
              let url = URL(string: urlString),
              let token = UserDefaults.standard.string(forKey: "syncServerToken"),
              !token.isEmpty
        else { return nil }
        return ServerTransport(baseURL: url, token: token)
    }

    private func request(_ pathAndQuery: String, method: String = "GET",
                         body: Data? = nil) -> (Data, HTTPURLResponse)? {
        guard let url = URL(string: pathAndQuery, relativeTo: baseURL) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (Data, HTTPURLResponse)?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let data, let http = response as? HTTPURLResponse { result = (data, http) }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 60)
        return result
    }

    private func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    func list(prefix: String) -> [RemoteFile] {
        guard let (data, response) = request("v1/list?prefix=\(encode(prefix))"),
              response.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = obj["files"] as? [[String: Any]]
        else { return [] }

        return files.compactMap { file in
            guard let path = file["path"] as? String,
                  let mtime = file["mtime"] as? Double,
                  let size = file["size"] as? Int else { return nil }
            return RemoteFile(path: path,
                              mtime: Date(timeIntervalSince1970: mtime / 1000),
                              size: size)
        }
    }

    func read(path: String) -> (data: Data, mtime: Date)? {
        guard let (data, response) = request("v1/file?path=\(encode(path))"),
              response.statusCode == 200 else { return nil }
        let mtimeMS = response.value(forHTTPHeaderField: "X-Mtime").flatMap(Double.init)
            ?? Date().timeIntervalSince1970 * 1000
        return (data, Date(timeIntervalSince1970: mtimeMS / 1000))
    }

    @discardableResult
    func write(path: String, data: Data, mtime: Date) -> Bool {
        let mtimeMS = Int(mtime.timeIntervalSince1970 * 1000)
        guard let (_, response) = request(
            "v1/file?path=\(encode(path))&mtime=\(mtimeMS)", method: "PUT", body: data
        ) else { return false }
        return response.statusCode == 200
    }
}
