import AppKit
import SwiftUI

/// Fixed composer/completion state used only by `--snapshot`.
struct ChatDemo {
    var composerText = ""
    var attachments: [Attachment] = []
    var completions: [CompletionItem] = []
    var highlighted = 0
}

/// How much of the machinery the transcript shows.
enum TranscriptDensity: String {
    /// Thinking, tool calls, timings — everything.
    case detailed
    /// Just the conversation: what you asked and what came back.
    case compact
}

struct ChatView: View {
    @ObservedObject var session: ClaudeSession
    var demo: ChatDemo?
    @AppStorage("transcriptDensity") private var density = TranscriptDensity.detailed
    @ObservedObject private var index = SessionIndex.shared
    @ObservedObject private var sync = SyncEngine.shared
    @State private var showModelPicker = false
    @State private var showEffortPicker = false
    @State private var showHistory = false
    @State private var historyQuery = ""
    @StateObject private var composer = ComposerModel()
    @StateObject private var completion = CompletionEngine()
    @StateObject private var selection = SelectionStore()
    @State private var composerHeight: CGFloat = 20

    var body: some View {
        VStack(spacing: 4) {
            windowBar
            HStack(alignment: .bottom, spacing: 8) {
                sessionRail
                VStack(spacing: 8) {
                    transcript
                    bottomCard
                }
            }
        }
        .padding(10)
        .padding(.top, 2)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            if let demo {
                composer.text = demo.composerText
                composer.attachments = demo.attachments
                composer.highlighted = demo.highlighted
                completion.seed(demo.completions)
                UserDefaults.standard.set(completion.results.count, forKey: "seededCount")
                return
            }
            completion.prepare(directory: session.workingDirectory)
            composer.focus()
        }
        .onChange(of: session.workingDirectory) { _, directory in
            completion.prepare(directory: directory)
        }
        .onChange(of: composer.query) { _, query in
            completion.search(query)
        }
    }

    // MARK: - Window bar

    /// A slim top bar: a centered grip that signals the panel is draggable, and a
    /// hide button. Hiding leaves the app in the menu bar to reopen from.
    private var windowBar: some View {
        ZStack {
            // Drag affordance. The panel is movable by its background, so this
            // capsule is purely a visual hint sitting in that draggable area.
            Capsule()
                .fill(Color.primary.opacity(0.18))
                .frame(width: 38, height: 4)

            HStack(spacing: 8) {
                Spacer()
                Button {
                    PanelActions.hide()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("הסתר — פתיחה מחדש מהאייקון בשורת התפריטים (\(UserDefaults.standard.string(forKey: "activeHotKey") ?? "⌃⌥⌘C"))")
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 4)
    }

    // MARK: - Session rail

    /// Vertical tabs on the panel's edge: the current chat plus recent sessions
    /// from every client. Live sessions carry an orange dot.
    private var sessionRail: some View {
        VStack(spacing: 6) {
            RailChip(symbol: "plus", label: "שיחה חדשה", isCurrent: false, isLive: false) {
                session.reset()
            }

            ForEach(Array(index.sessions.prefix(8))) { discovered in
                RailChip(
                    symbol: nil,
                    initial: railInitial(for: discovered),
                    label: discovered.title.isEmpty
                        ? (discovered.cwd as NSString).lastPathComponent
                        : discovered.title,
                    isCurrent: discovered.id == session.info.sessionID,
                    isLive: discovered.liveIn != nil,
                    isSynced: sync.syncedSessionIDs.contains(discovered.id)
                ) {
                    guard discovered.id != session.info.sessionID else { return }
                    session.adopt(discovered)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .glassSurface(cornerRadius: 20, shadowRadius: 8)
        .onAppear { index.refresh() }
    }

    private func railInitial(for discovered: DiscoveredSession) -> String {
        let folder = (discovered.cwd as NSString).lastPathComponent
        let source = folder.isEmpty ? discovered.title : folder
        return String(source.prefix(2)).uppercased()
    }

    // MARK: - Input card

    /// Everything the user types into or configures, in one glass card:
    /// completions, quoted selection, attachments, the input, and the status bar.
    private var bottomCard: some View {
        VStack(spacing: 0) {
            if !completion.results.isEmpty {
                completionPopup
                Divider().opacity(0.25)
            }
            quoteBar
            attachmentStrip
            composerRow
            Divider().opacity(0.2).padding(.horizontal, 10)
            statusRow
        }
        .glassSurface(cornerRadius: 18, shadowRadius: 10)
    }

    // MARK: - Status bar

    private var statusRow: some View {
        HStack(spacing: 6) {
            Button(action: chooseFolder) {
                pill(icon: "folder",
                     text: session.workingDirectory.lastPathComponent,
                     maxTextWidth: 84)
            }
            .buttonStyle(.plain)
            .help(session.workingDirectory.path)

            // SwiftUI `Menu` does not open reliably inside a non-activating
            // NSPanel — every picker here is a popover instead.
            Button {
                showModelPicker.toggle()
            } label: {
                pill(icon: "cpu",
                     text: session.info.displayModel.isEmpty
                        ? ModelSpec.label(for: session.modelSpec)
                        : session.info.displayModel)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showModelPicker, arrowEdge: .top) {
                ModelPicker(current: session.modelSpec) { value in
                    session.modelSpec = value
                    showModelPicker = false
                }
            }

            Button {
                showEffortPicker.toggle()
            } label: {
                pill(icon: "gauge.with.dots.needle.50percent", text: session.effort.label)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showEffortPicker, arrowEdge: .top) {
                PopoverList(items: EffortLevel.allCases,
                            label: \.label,
                            isSelected: { $0 == session.effort }) { level in
                    session.effort = level
                    showEffortPicker = false
                }
            }

            if session.info.fastMode == "on" {
                pill(icon: "bolt.fill", text: "מהיר", tint: .orange)
            }

            if session.rateLimit?.isConstrained == true {
                pill(icon: "exclamationmark.triangle.fill", text: "מגבלה", tint: .orange)
                    .help(rateLimitHelp)
            }

            Spacer(minLength: 2)

            if density == .detailed, !session.lastTurnFooter.isEmpty {
                Text(session.lastTurnFooter)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            contextMeter

            Circle()
                .fill(session.isConnected ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 6, height: 6)
                .help(connectionHelp)

            Button {
                density = density == .detailed ? .compact : .detailed
            } label: {
                Image(systemName: density == .detailed
                      ? "list.bullet.rectangle" : "text.alignright")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(density == .detailed
                  ? "תצוגה מפורטת — לחץ למצומצמת"
                  : "תצוגה מצומצמת — לחץ למפורטת")

            historyMenu
            settingsMenu

            Button(action: session.reset) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("שיחה חדשה")
        }
        .padding(.horizontal, 11)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// Recent sessions from every Claude Code client on this machine (and, via
    /// sync, from other machines).
    private var historyMenu: some View {
        Button {
            index.refresh()
            showHistory.toggle()
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("שיחות אחרונות — מכל הקליינטים ומכל המחשבים")
        .popover(isPresented: $showHistory, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("חיפוש בשם, תיקייה, תאריך או בתוכן…", text: $historyQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if index.isSearching {
                        ProgressView().controlSize(.small).scaleEffect(0.6)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                Divider().opacity(0.3)

                let filtered = filteredSessions
                if filtered.isEmpty {
                    Text(historyQuery.isEmpty ? "אין שיחות אחרונות"
                         : index.isSearching ? "מחפש…" : "אין תוצאות ל־\"\(historyQuery)\"")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(12)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered) { discovered in
                            SessionRow(discovered: discovered,
                                       isSynced: sync.syncedSessionIDs.contains(discovered.id),
                                       highlight: contentNeedle) {
                                session.adopt(discovered)
                                showHistory = false
                            }
                        }
                    }
                }
                .frame(maxHeight: 340)
            }
            .frame(width: 380)
            .environment(\.layoutDirection, .rightToLeft)
            .onChange(of: historyQuery) { _, query in index.searchContent(query) }
            .onDisappear { index.clearContentSearch() }
        }
    }

    private var contentNeedle: String {
        historyQuery.trimmingCharacters(in: .whitespaces)
    }

    /// Matches against title, folder, path, id and formatted date/time (so "28.7"
    /// or "15:0" narrows by time) — OR against message content (async, via the
    /// index's content search). Metadata hits carry no snippet; content hits do.
    private var filteredSessions: [DiscoveredSession] {
        let needle = historyQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return index.sessions }

        return index.sessions.compactMap { discovered in
            let haystack = [
                discovered.title, discovered.cwd, discovered.id,
                Self.dateFormatter.string(from: discovered.modifiedAt),
            ].joined(separator: " ").lowercased()
            let metaHit = needle.split(separator: " ").allSatisfy { haystack.contains($0) }

            if metaHit { return discovered }
            if let snippet = index.contentMatches[discovered.id] {
                var withSnippet = discovered
                withSnippet.snippet = snippet
                return withSnippet
            }
            return nil
        }
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d.M.yyyy HH:mm"
        return formatter
    }()

    /// Opens the full settings window (always-on-top, sync, updates, about).
    private var settingsMenu: some View {
        Button {
            SettingsWindowController.shared.show()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("הגדרות")
    }

    private var connectionHelp: String {
        guard session.isConnected else { return "לא מחובר — התהליך לא רץ" }
        return session.info.version.isEmpty
            ? "מחובר · מריץ מקומית דרך ה-CLI והמנוי שלך"
            : "מחובר · Claude Code \(session.info.version) מקומי"
    }

    private var contextMeter: some View {
        let fraction = session.contextFraction
        let tint: Color = fraction > 0.85 ? .red : (fraction > 0.6 ? .orange : .secondary)

        return HStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)

            Text("\(Int(fraction * 100))%")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .help(contextHelp)
    }

    private var contextHelp: String {
        guard let usage = session.usage else { return "ניצול חלון הקונטקסט" }
        let window = session.info.contextWindow / 1000
        return "קונטקסט: \(usage.contextTokens.formatted()) מתוך \(window)K טוקנים"
    }

    private var rateLimitHelp: String {
        guard let limit = session.rateLimit else { return "" }
        guard let resets = limit.resetsAt else { return limit.status }
        return "\(limit.status) · מתאפס ב-\(resets.formatted(date: .omitted, time: .shortened))"
    }

    /// `maxTextWidth` is only set for the folder pill — every other pill keeps its
    /// full label rather than being squeezed to a single character.
    private func pill(icon: String, text: String, tint: Color = .secondary,
                      prominent: Bool = false, maxTextWidth: CGFloat? = nil) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9, weight: .medium))
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: maxTextWidth.map { min(44, $0) },
                       maxWidth: maxTextWidth,
                       alignment: .leading)
                .fixedSize(horizontal: maxTextWidth == nil, vertical: false)
        }
        .foregroundStyle(tint)
        .softPill(tint: tint, prominent: prominent)
    }

    // MARK: - Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if session.items.isEmpty { emptyState }
                    ForEach(visibleItems) { item in
                        MessageRow(item: item, selection: selection) { quoted in
                            composer.quote(quoted)
                        }
                        .id(item.id)
                    }
                    if session.isBusy { activityRow.id("busy") }
                }
                // Generous inset so each bubble's shadow has room to render
                // instead of being clipped at the ScrollView's edges.
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
            .scrollContentBackground(.hidden)
            .onChange(of: session.items.count) { _, _ in scroll(proxy) }
            .onChange(of: session.items.last?.text) { _, _ in scroll(proxy) }
            .onChange(of: session.isBusy) { _, _ in scroll(proxy) }
        }
    }

    /// In compact mode the transcript is only the conversation — the thinking,
    /// tool calls and status notes are hidden.
    private var visibleItems: [ChatItem] {
        guard density == .compact else { return session.items }
        return session.items.filter { item in
            switch item.kind {
            case .thinking, .tool, .system: return false
            case .user, .assistant, .error: return true
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        if session.isBusy {
            proxy.scrollTo("busy", anchor: .bottom)
        } else if let last = visibleItems.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Space.md) {
            Circle()
                .fill(LinearGradient(colors: [Theme.secondary, Theme.primary],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 22)).foregroundStyle(.white))
                .shadow(color: Theme.primary.opacity(0.3), radius: 8, y: 3)

            VStack(spacing: 3) {
                Text("Claude Bro")
                    .font(Theme.Font.heading(17, .bold))
                Text("עובד בתיקייה \(session.workingDirectory.lastPathComponent)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                hintChip("@", "קבצים")
                hintChip("/", "סקילים")
                hintChip("⌘V", "תמונות")
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }

    private func hintChip(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.tint)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .softPill(tint: Theme.tint)
    }

    private var activityRow: some View {
        HStack(spacing: 8) {
            TypingDots()
            Text(session.activity.isEmpty ? "עובד…" : session.activity)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04),
                    in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Quote & attachments

    @ViewBuilder
    private var quoteBar: some View {
        if !selection.selectedText.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "text.quote").font(.system(size: 10))
                Text(selection.selectedText.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Button("צטט") {
                    composer.quote(selection.selectedText)
                    selection.clear()
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(Theme.tint)

                Button {
                    selection.clear()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Theme.tint.opacity(0.08))
        }
    }

    @ViewBuilder
    private var attachmentStrip: some View {
        if !composer.attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(composer.attachments) { attachment in
                        AttachmentChip(attachment: attachment) {
                            composer.remove(attachment)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .frame(height: 56)
        }
    }

    // MARK: - Completion popup

    private var completionPopup: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(completion.results.enumerated()), id: \.element.id) { index, item in
                        CompletionRow(item: item, isHighlighted: index == composer.highlighted)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture { composer.accept(item) }
                    }
                }
            }
            // An explicit height is required: a ScrollView has no ideal height, so
            // next to the transcript's ScrollView this one would collapse to zero.
            .frame(height: min(CGFloat(completion.results.count) * 27 + 8, 180))
            .scrollContentBackground(.hidden)
            .onChange(of: composer.highlighted) { _, index in
                proxy.scrollTo(index, anchor: .center)
            }
        }
        // Skill names, commands and file paths are all Latin script — the list
        // reads left-to-right even though the rest of the panel is RTL.
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: - Composer

    private var composerRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button(action: attachFiles) {
                Image(systemName: "paperclip")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("צרף קבצים או תמונות")

            ZStack(alignment: .topLeading) {
                if composer.text.isEmpty {
                    Text("מה נעשה?")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .padding(.top, 2)
                }
                GeometryReader { geometry in
                    ComposerView(
                        model: composer,
                        height: $composerHeight,
                        width: geometry.size.width,
                        onSend: submit,
                        onCompletionKey: handleCompletionKey
                    )
                }
                .frame(height: min(max(composerHeight, 20), 140))
            }

            Button(action: session.isBusy ? session.stop : submit) {
                Image(systemName: session.isBusy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(session.isBusy
                            ? AnyShapeStyle(Color.orange)
                            : composer.isEmpty
                                ? AnyShapeStyle(Color.secondary.opacity(0.3))
                                : AnyShapeStyle(LinearGradient(
                                    colors: [Theme.secondary, Theme.primary],
                                    startPoint: .top, endPoint: .bottom))))
                    .foregroundStyle(.white)
                    .shadow(color: composer.isEmpty ? .clear : Theme.primary.opacity(0.3),
                            radius: 3, y: 1)
            }
            .buttonStyle(.plain)
            .disabled(!session.isBusy && composer.isEmpty)
            .animation(.easeOut(duration: 0.15), value: composer.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Actions

    private func submit() {
        guard !session.isBusy, !composer.isEmpty else { return }
        session.send(composer.text, attachments: composer.attachments)
        composer.clear()
        completion.clear()
    }

    private func handleCompletionKey(_ key: CompletionKey) -> Bool {
        guard !completion.results.isEmpty else { return false }

        switch key {
        case .up:
            composer.highlighted = max(0, composer.highlighted - 1)
        case .down:
            composer.highlighted = min(completion.results.count - 1, composer.highlighted + 1)
        case .accept:
            let index = min(composer.highlighted, completion.results.count - 1)
            composer.accept(completion.results[index])
            completion.clear()
        case .dismiss:
            composer.query = nil
            completion.clear()
        }
        return true
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = session.workingDirectory
        panel.prompt = "בחר"
        panel.message = "בחר את תיקיית הפרויקט לשיחה"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.workingDirectory = url
        AppSettings.lastWorkingDirectory = url
    }

    private func attachFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = session.workingDirectory
        panel.prompt = "צרף"

        guard panel.runModal() == .OK else { return }
        composer.add(panel.urls.compactMap(Attachment.from(url:)))
        composer.focus()
    }
}

// MARK: - Rows

private struct MessageRow: View {
    let item: ChatItem
    let selection: SelectionStore
    let onQuote: (String) -> Void

    var body: some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .leading, spacing: 6) {
                    if !item.images.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(item.images) { image in
                                if let thumbnail = image.thumbnail {
                                    Image(nsImage: thumbnail)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 54, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                }
                            }
                        }
                    }
                    if !item.text.isEmpty {
                        AutoSizingText(attributed: Markdown.render(item.text),
                                       store: selection, onQuote: onQuote)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .frame(maxWidth: 330, alignment: .leading)
                .glassSurface(cornerRadius: Theme.Radius.bubble, shadowRadius: 5, tinted: true)
            }

        case .assistant:
            HStack(alignment: .top, spacing: 8) {
                assistantMark
                AutoSizingText(attributed: Markdown.render(item.text),
                               store: selection, onQuote: onQuote)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Theme.Radius.bubble, shadowRadius: 5)

        case .thinking:
            Label {
                Text(item.text)
                    .font(.system(size: 11))
                    .italic()
                    .lineLimit(item.isStreaming ? 3 : 8)
            } icon: {
                Image(systemName: "sparkles").font(.system(size: 10))
            }
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)

        case let .tool(name, detail):
            HStack(spacing: 7) {
                Image(systemName: toolIcon(name))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tint)
                Text(name).font(.system(size: 11, weight: .semibold))
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .leading)

        case .system:
            Text(item.text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)

        case .error:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                AutoSizingText(attributed: Markdown.render(item.text),
                               store: selection, onQuote: onQuote)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.25), lineWidth: 0.5))
        }
    }

    /// Small brand mark beside assistant replies.
    private var assistantMark: some View {
        Circle()
            .fill(LinearGradient(colors: [Theme.secondary, Theme.primary],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 16, height: 16)
            .overlay(
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.white))
            .padding(.top, 1)
    }

    private func toolIcon(_ name: String) -> String {
        switch name {
        case "Bash": return "terminal"
        case "Read": return "doc.text"
        case "Edit", "Write", "MultiEdit": return "square.and.pencil"
        case "Grep", "Glob": return "magnifyingglass"
        case "WebFetch", "WebSearch": return "globe"
        case "Task": return "person.2"
        default: return "wrench.and.screwdriver"
        }
    }
}

/// Three-dot typing indicator with a staggered bounce.
private struct TypingDots: View {
    @State private var phase = 0.0
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(Theme.tint)
                    .frame(width: 5, height: 5)
                    .opacity(0.35 + 0.65 * abs(sin(phase + Double(i) * 0.7)))
                    .scaleEffect(0.8 + 0.3 * abs(sin(phase + Double(i) * 0.7)))
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                phase = .pi * 2
            }
        }
    }
}

/// One tab in the session rail.
private struct RailChip: View {
    var symbol: String?
    var initial: String = ""
    var label: String
    var isCurrent: Bool
    var isLive: Bool
    var isSynced: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(isCurrent ? Theme.tint.opacity(0.85)
                                    : Color.primary.opacity(0.10))
                    .frame(width: 32, height: 32)
                    .overlay {
                        if let symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isCurrent ? .white : .secondary)
                        } else {
                            Text(initial)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isCurrent ? .white : .secondary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                if isLive {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 1))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSynced {
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.teal)
                        .background(Circle().fill(.background).padding(-1))
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label
              + (isLive ? " · פתוח בקליינט אחר" : "")
              + (isSynced ? " · מסונכרנת" : ""))
    }
}

/// Model picker: presets plus a free-text field for any full model name
/// (e.g. claude-opus-4-8 to pin a specific version).
private struct ModelPicker: View {
    let current: String
    let onSelect: (String) -> Void
    @State private var custom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(ModelSpec.presets, id: \.value) { preset in
                Button {
                    onSelect(preset.value)
                } label: {
                    HStack {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(current == preset.value ? 1 : 0)
                        Text(preset.label).font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.vertical, 4)

            Text("שם מודל מלא:")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            HStack(spacing: 6) {
                TextField("claude-opus-4-8", text: $custom)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11).monospaced())
                    .environment(\.layoutDirection, .leftToRight)
                    .onSubmit(applyCustom)
                Button("החל", action: applyCustom)
                    .font(.system(size: 11))
                    .disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 8)
        }
        .padding(8)
        .frame(width: 230)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            if !ModelSpec.presets.contains(where: { $0.value == current }) { custom = current }
        }
    }

    private func applyCustom() {
        let value = custom.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        onSelect(value)
    }
}

/// A simple selectable list for the model/effort popovers.
private struct PopoverList<Item: Identifiable>: View {
    let items: [Item]
    let label: KeyPath<Item, String>
    let isSelected: (Item) -> Bool
    let onSelect: (Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                Button {
                    onSelect(item)
                } label: {
                    HStack {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(isSelected(item) ? 1 : 0)
                        Text(item[keyPath: label]).font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(width: 150)
    }
}

private struct SessionRow: View {
    let discovered: DiscoveredSession
    var isSynced = false
    var highlight = ""
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(discovered.title.isEmpty
                         ? String(discovered.id.prefix(8)) : discovered.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if isSynced {
                        Image(systemName: "checkmark.icloud")
                            .font(.system(size: 10))
                            .foregroundStyle(.teal)
                            .help("מסונכרנת בין המחשבים שלך")
                    }
                    if let live = discovered.liveIn {
                        Text("פתוח ב-\(live)")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.2), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                // Snippet of the matching message when this row is a content hit.
                if let snippet = discovered.snippet {
                    HStack(spacing: 4) {
                        Image(systemName: "text.quote").font(.system(size: 9))
                            .foregroundStyle(Theme.tint)
                        Text(highlighted(snippet))
                            .font(.system(size: 10))
                            .lineLimit(2)
                    }
                    .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text((discovered.cwd as NSString).lastPathComponent)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(discovered.modifiedAt.formatted(.relative(presentation: .named)))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    Text(ChatView.dateFormatter.string(from: discovered.modifiedAt))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
    }

    /// Bolds the matched term inside the snippet.
    private func highlighted(_ snippet: String) -> AttributedString {
        var attributed = AttributedString(snippet)
        guard !highlight.isEmpty,
              let range = attributed.range(of: highlight, options: .caseInsensitive)
        else { return attributed }
        attributed[range].font = .system(size: 10, weight: .bold)
        attributed[range].foregroundColor = Theme.primary
        return attributed
    }
}

private struct CompletionRow: View {
    let item: CompletionItem
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14)

            Text(item.label)
                .font(.system(size: 12))
                .lineLimit(1)

            if !item.detail.isEmpty {
                Text(item.detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(isHighlighted ? Theme.tint.opacity(0.22) : .clear)
    }
}

private struct AttachmentChip: View {
    let attachment: Attachment
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let thumbnail = attachment.thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            Text(attachment.name)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 110)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
