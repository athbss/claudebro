import AppKit
import SwiftUI

/// `ClaudeBro --snapshot <path.png> [--light]` renders the panel with a demo
/// transcript and writes it to disk. Used to review the UI without needing
/// screen-recording permission.
enum Snapshot {
    static func requestedPath() -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count else {
            return nil
        }
        return args[index + 1]
    }

    @MainActor
    static func run(path: String) {
        SnapshotMode.isActive = true
        let light = ProcessInfo.processInfo.arguments.contains("--light")

        if ProcessInfo.processInfo.arguments.contains("--settings") {
            renderSettings(path: path, light: light)
            return
        }
        let session = ClaudeSession(workingDirectory: URL(fileURLWithPath: FileManager.default
            .currentDirectoryPath))
        session.loadDemoTranscript()

        let size = NSSize(width: 530, height: 680)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        window.backgroundColor = light ? NSColor.white : NSColor(white: 0.13, alpha: 1)
        window.isOpaque = true

        // Stand-in for the desktop so the transparency and glass are visible.
        let backdrop = LinearGradient(
            colors: light
                ? [Color(red: 0.85, green: 0.89, blue: 0.97), Color(red: 0.97, green: 0.93, blue: 0.88)]
                : [Color(red: 0.10, green: 0.14, blue: 0.26), Color(red: 0.28, green: 0.13, blue: 0.24)],
            startPoint: .topTrailing,
            endPoint: .bottomLeading
        )

        let features = ProcessInfo.processInfo.arguments.contains("--features")
        if features { session.trimDemoForFeatureShot() }

        UserDefaults.standard.set(
            ProcessInfo.processInfo.arguments.contains("--compact") ? "compact" : "detailed",
            forKey: "transcriptDensity"
        )

        let root = ZStack {
            backdrop.ignoresSafeArea()
            ChatView(session: session, demo: features ? featureDemo() : nil)
        }
        .frame(width: size.width, height: size.height)

        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting

        // Glass and vibrancy are composited by the window server, so an offscreen
        // `cacheDisplay` would come back empty. The window is shown for real and
        // captured by window id instead. Its own gradient backdrop is opaque, so
        // nothing from the user's desktop ends up in the image.
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.frame.maxX - size.width - 40,
                                          y: screen.visibleFrame.minY + 40))
        }
        // Kept off the visible area — nothing flashes on screen and nothing from
        // the user's desktop can end up in the image.
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        window.orderFront(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            hosting.layoutSubtreeIfNeeded()
            capture(view: hosting, to: path)
            NSApp.terminate(nil)
        }
    }

    /// Composer mid-`/` completion, with an image and a folder already attached.
    private static func featureDemo() -> ChatDemo {
        let swatch = NSImage(size: NSSize(width: 80, height: 80), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            NSColor.white.setFill()
            NSRect(x: 14, y: 30, width: 52, height: 20).fill()
            return true
        }
        let png = swatch.tiffRepresentation
            .flatMap { NSBitmapImageRep(data: $0) }
            .flatMap { $0.representation(using: .png, properties: [:]) } ?? Data()

        return ChatDemo(
            composerText: "/hebrew",
            attachments: [
                Attachment.image(from: png, suggestedName: "צילום-מסך.png"),
                Attachment(kind: .file(url: URL(fileURLWithPath: "/x/Sources"), isDirectory: true),
                           name: "Sources"),
            ].compactMap { $0 },
            completions: [
                CompletionItem(kind: .skill, value: "/hebrew-rtl-best-practices",
                               label: "/hebrew-rtl-best-practices", detail: "skill"),
                CompletionItem(kind: .skill, value: "/hebrew-i18n",
                               label: "/hebrew-i18n", detail: "skill"),
                CompletionItem(kind: .skill, value: "/hebrew-tailwind-preset",
                               label: "/hebrew-tailwind-preset", detail: "skill"),
                CompletionItem(kind: .skill, value: "/hebrew-nlp-toolkit",
                               label: "/hebrew-nlp-toolkit", detail: "skill"),
                CompletionItem(kind: .command, value: "/review", label: "/review", detail: "command"),
                CompletionItem(kind: .agent, value: "/agents Explore", label: "Explore", detail: "agent"),
            ],
            highlighted: 1
        )
    }

    /// Renders the settings window offscreen. Standard AppKit controls (no glass)
    /// capture fine via cacheDisplay.
    @MainActor
    private static func renderSettings(path: String, light: Bool) {
        let size = NSSize(width: 640, height: 460)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let hosting = NSHostingView(rootView: SettingsView())
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        window.orderFront(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            hosting.layoutSubtreeIfNeeded()
            capture(view: hosting, to: path)
            NSApp.terminate(nil)
        }
    }

    private static func capture(view: NSView, to path: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

extension ClaudeSession {
    /// Seeds a representative conversation for `--snapshot`.
    func loadDemoTranscript() {
        applyDemo(
            info: SessionInfo(
                sessionID: "demo",
                model: "claude-opus-4-8[1m]",
                fastMode: "on",
                permissionMode: "auto",
                version: "2.1.212"
            ),
            usage: UsageInfo(inputTokens: 1_200, cacheReadTokens: 84_000,
                             cacheCreationTokens: 12_400, outputTokens: 2_100),
            footer: "8.4s · $0.112",
            items: [
                ChatItem(kind: .user,
                         text: "תסתכל על @Sources/ClaudeBro/Composer.swift ותגיד לי אם יש שם דליפת זיכרון"),
                ChatItem(kind: .thinking,
                         text: "בודק את מחזור החיים של ה-closures ב-ComposerTextView…"),
                ChatItem(kind: .tool(name: "Read", detail: "Sources/ClaudeBro/Composer.swift"), text: ""),
                ChatItem(kind: .tool(name: "Grep", detail: "weak self"), text: ""),
                ChatItem(kind: .assistant, text: """
                מצאתי **מקום אחד** שדורש תשומת לב, והשאר תקין.

                `ComposerView.makeNSView` שומר את ה-closure `onAttachments` שמחזיק את `model`:

                ```swift
                view.onAttachments = { [weak model] items in
                    model?.add(items)
                }
                ```

                כאן `[weak model]` כבר קיים — אז אין מחזור. לעומת זאת `onSend` ו-`onCompletionKey`
                מגיעים מ-`ChatView` ומרפרנסים `self` של ה-View (struct), ולכן גם הם בטוחים.

                1. `model.textView` הוא `weak` ✅
                2. `readabilityHandler` ב-`ClaudeSession` משתמש ב-`[weak self]` ✅
                3. שים לב: צריך לאפס `readabilityHandler` ל-`nil` ב-`terminate()`
                """),
                ChatItem(kind: .user, text: "תקן את 3 ותריץ build"),
                ChatItem(kind: .tool(name: "Edit", detail: "Sources/ClaudeBro/ClaudeSession.swift"), text: ""),
                ChatItem(kind: .tool(name: "Bash", detail: "swift build -c release"), text: ""),
                ChatItem(kind: .assistant, text: "תוקן ונבנה בהצלחה — `Build complete! (3.4s)`"),
            ]
        )
    }
}
