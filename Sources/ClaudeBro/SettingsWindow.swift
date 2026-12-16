import AppKit
import SwiftUI

/// The full settings screen: a brand header, a sidebar of sections, and a
/// detail pane. Opened from the gear button or the menu bar.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general = "כללי"
        case sync = "סנכרון"
        case updates = "עדכונים"
        case about = "אודות"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .sync: return "arrow.triangle.2.circlepath"
            case .updates: return "arrow.down.circle"
            case .about: return "info.circle"
            }
        }
    }

    @ObservedObject private var sync = SyncEngine.shared
    @ObservedObject private var updater = Updater.shared
    @AppStorage("alwaysOnTop") private var alwaysOnTop = true
    @AppStorage("syncServerURL") private var serverURL = ""
    @AppStorage("syncServerToken") private var serverToken = ""
    @State private var selection: Section = .general

    var onAlwaysOnTopChange: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                detail
                    .padding(Theme.Space.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 640, height: 460)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                brandMark(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppInfo.name).font(Theme.Font.heading(15, .bold))
                    Text("v\(AppInfo.version)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(Theme.Space.lg)

            ForEach(Section.allCases) { section in
                Button {
                    selection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.icon)
                            .font(.system(size: 13))
                            .frame(width: 20)
                        Text(section.rawValue).font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, Theme.Space.md)
                    .padding(.vertical, 8)
                    .foregroundStyle(selection == section ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selection == section ? Theme.primary : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Theme.Space.sm)
            }

            Spacer()
        }
        .frame(width: 190)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .general: generalPane
        case .sync: syncPane
        case .updates: updatesPane
        case .about: aboutPane
        }
    }

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            paneTitle("כללי")
            card {
                Toggle(isOn: $alwaysOnTop) {
                    settingLabel("תמיד עליון", "הפאנל צף מעל כל החלונות")
                }
                .toggleStyle(.switch)
                .tint(Theme.secondary)
                .onChange(of: alwaysOnTop) { _, value in onAlwaysOnTopChange(value) }

                Divider()

                HStack {
                    settingLabel("קיצור מקלדת", "פותח וסוגר את הפאנל")
                    Spacer()
                    Text(UserDefaults.standard.string(forKey: "activeHotKey") ?? "—")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .softPill()
                }
                Text("לשינוי: defaults write si.trabel.claudebro hotKey \"ctrl+opt+space\"")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var syncPane: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            paneTitle("סנכרון בין מחשבים")
            card {
                HStack(spacing: 8) {
                    Circle().fill(sync.isConfigured ? Theme.secondary : Color.secondary.opacity(0.4))
                        .frame(width: 8, height: 8)
                    Text(sync.isConfigured ? "פעיל · \(sync.transportLabel)" : "כבוי")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    if !sync.lastSummary.isEmpty {
                        Text(sync.lastSummary).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }

                Divider()

                settingLabel("שרת סנכרון", "אחסון מבודד לחשבון שלך")
                TextField("https://sync.example.com", text: $serverURL)
                    .textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection, .leftToRight)
                SecureField("טוקן אישי", text: $serverToken)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Button("בחר תיקיית סנכרון…") { chooseSyncFolder() }
                    if let root = sync.syncRoot {
                        Text(root.lastPathComponent).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        sync.syncNow()
                    } label: {
                        Label("סנכרן עכשיו", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(!sync.isConfigured)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.primary)
                }
            }
            Text("תיקייה מסונכרנת (Dropbox, iCloud וכו׳) היא חלופה לשרת. הנתונים מבודדים לחשבון שלך בלבד.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var updatesPane: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            paneTitle("עדכונים")
            card {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("גרסה נוכחית: \(AppInfo.version)")
                            .font(.system(size: 13, weight: .semibold))
                        updateStatusText
                    }
                    Spacer()
                    updateButton
                }
            }
            Text("האפליקציה בודקת עדכונים אוטומטית פעם ביום.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var updateStatusText: some View {
        switch updater.state {
        case .available(let v): Text("גרסה \(v) זמינה").font(.system(size: 11)).foregroundStyle(Theme.brew)
        case .upToDate: Text("מעודכן").font(.system(size: 11)).foregroundStyle(.secondary)
        case .downloading: Text("מוריד ומתקין…").font(.system(size: 11)).foregroundStyle(.secondary)
        case .failed(let m): Text(m).font(.system(size: 11)).foregroundStyle(.red)
        default: Text("מקומי · חתימה ad-hoc").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var updateButton: some View {
        switch updater.state {
        case .checking, .downloading:
            ProgressView().controlSize(.small)
        case .available:
            Button("התקן") { updater.installAvailableUpdate() }
                .buttonStyle(.borderedProminent).tint(Theme.primary)
        default:
            Button("בדוק עדכונים") { updater.check(interactive: true) }
        }
    }

    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            paneTitle("אודות")
            HStack(spacing: Theme.Space.lg) {
                brandMark(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(AppInfo.name).font(Theme.Font.heading(20, .bold))
                    Text("גרסה \(AppInfo.version)").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(AppInfo.credit).font(.system(size: 12)).foregroundStyle(.secondary)
                    Link("דף המוצר", destination: AppInfo.website).font(.system(size: 12))
                }
            }
            card {
                Text("קלוד קוד, בחלון צף, בעברית. נשמע כמו קולד ברו — וזה בדיוק הרעיון.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Text("Claude Bro אינו מוצר רשמי של Anthropic.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            Button("יציאה מ-\(AppInfo.name)") { NSApp.terminate(nil) }
        }
    }

    // MARK: Building blocks

    private func paneTitle(_ text: String) -> some View {
        Text(text).font(Theme.Font.heading(18, .bold))
    }

    private func settingLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 13, weight: .medium))
            Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) { content() }
            .padding(Theme.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Color.primary.opacity(0.04)))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
    }

    private func brandMark(size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Theme.primary)
            .frame(width: size, height: size)
            .overlay(Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(Theme.secondary))
    }

    private func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "בחר"
        panel.message = "בחר תיקייה שמסתנכרנת בין המחשבים"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sync.syncRoot = url
        sync.syncNow()
    }
}

/// Hosts SettingsView in a regular window (activates the app, unlike the panel).
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    var onAlwaysOnTopChange: (Bool) -> Void = { _ in }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = SettingsView(onAlwaysOnTopChange: { [weak self] value in
            self?.onAlwaysOnTopChange(value)
        })
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "\(AppInfo.name) — הגדרות"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
