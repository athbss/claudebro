import AppKit
import SwiftUI

/// Tracks the most recent text selection anywhere in the transcript so the
/// composer can offer "quote and ask about this".
@MainActor
final class SelectionStore: ObservableObject {
    @Published var selectedText = ""

    func clear() { selectedText = "" }
}

/// A read-only, selectable text view that renders an `NSAttributedString`,
/// reports selections, and sizes itself to its content.
///
/// SwiftUI's `Text` can select but never tells us *what* was selected, which is
/// why the transcript is built on `NSTextView`.
struct SelectableText: NSViewRepresentable {
    let attributed: NSAttributedString
    let width: CGFloat
    @Binding var height: CGFloat
    var onQuote: (String) -> Void
    var store: SelectionStore

    func makeNSView(context: Context) -> TranscriptTextView {
        let view = TranscriptTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        view.onQuote = onQuote
        view.baseWritingDirection = .natural
        view.alignment = .natural
        view.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .cursor: NSCursor.pointingHand,
        ]
        return view
    }

    func updateNSView(_ view: TranscriptTextView, context: Context) {
        context.coordinator.store = store
        view.onQuote = onQuote

        if view.textStorage?.isEqual(to: attributed) != true {
            view.textStorage?.setAttributedString(attributed)
        }
        view.setFrameSize(NSSize(width: width, height: view.frame.height))
        view.textContainer?.containerSize = NSSize(width: width,
                                                   height: .greatestFiniteMagnitude)

        guard let layoutManager = view.layoutManager, let container = view.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let measured = ceil(layoutManager.usedRect(for: container).height)

        if abs(measured - height) > 0.5 {
            DispatchQueue.main.async { height = measured }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var store: SelectionStore

        init(store: SelectionStore) { self.store = store }

        // AppKit delivers this on the main thread.
        nonisolated func textViewDidChangeSelection(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let view = notification.object as? NSTextView else { return }
                let selected = (view.string as NSString)
                    .substring(with: view.selectedRange())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !selected.isEmpty else { return }
                store.selectedText = selected
            }
        }
    }
}

/// Adds a "quote this" item to the standard selection context menu.
final class TranscriptTextView: NSTextView {
    var onQuote: ((String) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard selectedRange().length > 0 else { return menu }

        let item = NSMenuItem(title: "צטט ושאל על זה",
                              action: #selector(quoteSelection), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func quoteSelection() {
        let text = (string as NSString).substring(with: selectedRange())
        guard !text.isEmpty else { return }
        onQuote?(text)
    }
}

/// Wraps `SelectableText` with the geometry it needs and owns its height state.
struct AutoSizingText: View {
    let attributed: NSAttributedString
    var store: SelectionStore
    var onQuote: (String) -> Void

    @State private var height: CGFloat = 18

    var body: some View {
        GeometryReader { geometry in
            SelectableText(
                attributed: attributed,
                width: geometry.size.width,
                height: $height,
                onQuote: onQuote,
                store: store
            )
        }
        .frame(height: max(height, 16))
    }
}
