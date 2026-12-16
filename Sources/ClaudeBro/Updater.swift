import AppKit
import Foundation

enum AppInfo {
    static let name = "Claude Bro"
    static let version = Bundle.main
        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"
    static let credit = "Built by Amit Trabelsi Digital"
    static let website = URL(string: "https://claudebro.amiteam.io")!
}

/// Self-update over the sync server: `release.sh` uploads a zipped build, the
/// app compares versions, downloads, swaps the bundle in /Applications and
/// relaunches. This is how a second machine stays current without touching it.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case downloading
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private var updateBase: URL {
        URL(string: UserDefaults.standard.string(forKey: "syncServerURL")
            ?? AppInfo.website.absoluteString)!
    }

    /// Daily automatic check; `interactive` also surfaces "up to date".
    func check(interactive: Bool) {
        if !interactive {
            let last = UserDefaults.standard.double(forKey: "lastUpdateCheck")
            guard Date().timeIntervalSince1970 - last > 20 * 3600 else { return }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")

        state = .checking
        let base = updateBase
        Task.detached(priority: .utility) {
            guard let url = URL(string: "v1/public/app/latest", relativeTo: base),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let latest = obj["version"] as? String
            else {
                await MainActor.run { self.state = interactive ? .failed("בדיקת העדכון נכשלה") : .idle }
                return
            }

            let newer = Self.isNewer(latest, than: AppInfo.version)
            await MainActor.run {
                self.state = newer ? .available(latest) : (interactive ? .upToDate : .idle)
            }
        }
    }

    func installAvailableUpdate() {
        guard case let .available(version) = state else { return }
        state = .downloading
        let base = updateBase

        Task.detached(priority: .userInitiated) {
            do {
                guard let url = URL(string: "v1/public/app/download", relativeTo: base) else {
                    throw URLError(.badURL)
                }
                let (zipURL, _) = try await URLSession.shared.download(from: url)

                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("claudebro-update-\(version)")
                try? FileManager.default.removeItem(at: staging)
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-x", "-k", zipURL.path, staging.path]
                try unzip.run()
                unzip.waitUntilExit()
                guard unzip.terminationStatus == 0 else { throw URLError(.cannotDecodeContentData) }

                guard let app = try FileManager.default
                    .contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
                    .first(where: { $0.pathExtension == "app" })
                else { throw URLError(.cannotDecodeContentData) }

                // Swap after this process exits, then relaunch.
                let script = """
                sleep 1
                rm -rf "/Applications/Claude Bro.app"
                ditto "\(app.path)" "/Applications/Claude Bro.app"
                codesign --force --deep --sign - "/Applications/Claude Bro.app" 2>/dev/null
                open "/Applications/Claude Bro.app"
                """
                let swap = Process()
                swap.executableURL = URL(fileURLWithPath: "/bin/bash")
                swap.arguments = ["-c", script]
                try swap.run()

                await MainActor.run { NSApp.terminate(nil) }
            } catch {
                await MainActor.run { self.state = .failed("העדכון נכשל: \(error.localizedDescription)") }
            }
        }
    }

    /// Numeric semver comparison; non-numeric parts compare as 0.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
