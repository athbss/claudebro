import AppKit
import Carbon.HIToolbox
import SwiftUI

enum AppSettings {
    private static let lastDirectoryKey = "lastWorkingDirectory"

    static var lastWorkingDirectory: URL {
        get {
            if let path = UserDefaults.standard.string(forKey: lastDirectoryKey),
               FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
            return FileManager.default.homeDirectoryForCurrentUser
        }
        set { UserDefaults.standard.set(newValue.path, forKey: lastDirectoryKey) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panelController: PanelController?
    private var hotKey: HotKey?
    private var session: ClaudeSession?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if let path = Snapshot.requestedPath() {
            Snapshot.run(path: path)
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--list-sessions") {
            for session in SessionIndex.debugScan() {
                print("\(session.id.prefix(8)) | \(session.liveIn ?? "-") | "
                      + "\(session.title.prefix(40)) | \(session.cwd)")
            }
            exit(0)
        }

        // One-time: drop any previously autosaved frame so the panel opens in the
        // corner. After this, autosave remembers wherever the user drags it.
        if !UserDefaults.standard.bool(forKey: "didMigrateCornerV1") {
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame ClaudeBroPanel")
            UserDefaults.standard.set(true, forKey: "didMigrateCornerV1")
        }

        let session = ClaudeSession(workingDirectory: AppSettings.lastWorkingDirectory)
        self.session = session

        panelController = PanelController { ChatView(session: session) }
        PanelActions.hide = { [weak self] in self?.panelController?.hide() }

        session.onTurnFinished = { [weak self] summary, isError in
            guard let self, self.panelController?.isVisible != true || !NSApp.isActive else { return }
            NotificationCenterBridge.shared.post(
                title: isError ? "Claude Code — שגיאה" : "Claude Code סיים",
                body: summary,
                isError: isError
            )
        }

        // The panel, the hotkey and the menu bar item must come up before anything
        // that can fail: an exception inside notification setup would otherwise
        // abort the rest of launch and leave the app running with no UI at all.
        registerHotKey()   // before the status item, whose tooltip shows the result
        setUpStatusItem()
        panelController?.show()

        NotificationCenterBridge.shared.onActivate = { [weak self] in self?.panelController?.show() }
        NotificationCenterBridge.shared.requestAuthorization()

        // Settings window plumbing + apply the saved window level.
        SettingsWindowController.shared.onAlwaysOnTopChange = { [weak self] enabled in
            self?.panelController?.setAlwaysOnTop(enabled)
        }
        if UserDefaults.standard.object(forKey: "alwaysOnTop") != nil {
            panelController?.setAlwaysOnTop(UserDefaults.standard.bool(forKey: "alwaysOnTop"))
        }

        Updater.shared.check(interactive: false)

        // Cross-client and cross-machine freshness: pull in sessions and run a
        // sync pass now and whenever the app regains focus. No live watching.
        SyncEngine.shared.syncNow()
        SessionIndex.shared.refresh()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                SyncEngine.shared.syncNow()
                if let cwd = self.session?.workingDirectory {
                    SyncEngine.shared.pullProject(cwd: cwd)
                }
                SessionIndex.shared.refresh()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        session?.terminate()
    }

    /// Claims the first shortcut that is actually free, so an existing binding in
    /// another app is never silently overridden.
    private func registerHotKey() {
        let candidates = HotKey.Combination.fromUserDefaults().map { [$0] }
            ?? HotKey.Combination.togglePanelCandidates

        hotKey = HotKey.registerFirstAvailable(candidates) { [weak self] in
            self?.panelController?.toggle()
        }

        // Recorded so the bound shortcut is visible outside the UI too:
        //   defaults read si.trabel.claudebro activeHotKey
        UserDefaults.standard.set(hotKeyLabel, forKey: "activeHotKey")

        if hotKey == nil {
            NotificationCenterBridge.shared.post(
                title: "ClaudeBro",
                body: "כל צירופי המקשים המועמדים תפוסים. פתח מהאייקון בשורת התפריטים, "
                    + "או הגדר צירוף משלך במפתח hotKey.",
                isError: true
            )
        }
    }

    private var hotKeyLabel: String { hotKey?.combination.label ?? "לא נקבע" }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "ClaudeBro")
        item.button?.toolTip = "ClaudeBro — \(hotKeyLabel)"
        item.button?.action = #selector(statusItemClicked)
        item.button?.target = self
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp {
            let menu = NSMenu()
            let titleItem = NSMenuItem(title: "\(AppInfo.name) · v\(AppInfo.version)",
                                       action: nil, keyEquivalent: "")
            titleItem.isEnabled = false
            menu.addItem(titleItem)
            menu.addItem(.separator())
            menu.addItem(withTitle: "הצג / הסתר  (\(hotKeyLabel))",
                         action: #selector(togglePanel), keyEquivalent: "").target = self
            menu.addItem(withTitle: "מקם בפינה",
                         action: #selector(placeInCorner), keyEquivalent: "").target = self
            menu.addItem(withTitle: "שיחה חדשה",
                         action: #selector(newChat), keyEquivalent: "").target = self
            menu.addItem(withTitle: "הגדרות…",
                         action: #selector(openSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "יציאה",
                         action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            togglePanel()
        }
    }

    @objc private func togglePanel() { panelController?.toggle() }

    @objc private func placeInCorner() {
        panelController?.resetToCorner()
        panelController?.show()
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }

    @objc private func newChat() {
        session?.reset()
        panelController?.show()
    }
}

// Top-level code runs on the main thread but is `nonisolated`, so hop explicitly.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // The delegate is only weakly held by NSApplication.
    objc_setAssociatedObject(app, "ClaudeBroDelegate", delegate, .OBJC_ASSOCIATION_RETAIN)
    app.run()
}
