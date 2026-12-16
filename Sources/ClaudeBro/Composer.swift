import AppKit
import SwiftUI

/// Editing state for the input box, shared between SwiftUI and the `NSTextView`.
@MainActor
final class ComposerModel: ObservableObject {
    @Published var text = ""
    @Published var attachments: [Attachment] = []
    @Published var query: CompletionQuery?
    @Published var highlighted = 0

    fileprivate weak var textView: NSTextView?

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty
    }

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    func clear() {
        text = ""
        attachments = []
        query = nil
        textView?.string = ""
    }

    func add(_ newAttachments: [Attachment]) {
        guard !newAttachments.isEmpty else { return }
        attachments.append(contentsOf: newAttachments)
    }

    func remove(_ attachment: Attachment) {
        attachments.removeAll { $0.id == attachment.id }
    }

    /// Replaces the token under the caret with the chosen completion.
    func accept(_ item: CompletionItem) {
        guard let query, let textView else { return }
        let replacement = item.value + " "
        if textView.shouldChangeText(in: query.range, replacementString: replacement) {
            textView.replaceCharacters(in: query.range, with: replacement)
            textView.didChangeText()
        }
        self.query = nil
        highlighted = 0
    }

    /// Inserts a Markdown blockquote of the selected transcript text.
    func quote(_ selection: String) {
        let quoted = selection
            .components(separatedBy: .newlines)
            .map { "> " + $0 }
            .joined(separator: "\n")

        let prefix = text.isEmpty ? "" : "\n"
        let insertion = prefix + quoted + "\n\n"
        let end = NSRange(location: (text as NSString).length, length: 0)

        guard let textView else {
            text += insertion
            return
        }
        if textView.shouldChangeText(in: end, replacementString: insertion) {
            textView.replaceCharacters(in: end, with: insertion)
            textView.didChangeText()
        }
        focus()
    }
}

/// Multiline input backed by `NSTextView` — needed for caret-aware completions,
/// image paste, drag & drop, and per-paragraph natural writing direction.
struct ComposerView: NSViewRepresentable {
    @ObservedObject var model: ComposerModel
    @Binding var height: CGFloat
    let width: CGFloat
    var onSend: () -> Void
    var onCompletionKey: (CompletionKey) -> Bool

    func makeNSView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.drawsBackground = false
        view.font = NSFont.systemFont(ofSize: 13)
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.baseWritingDirection = .natural
        view.alignment = .natural
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false

        view.onSend = onSend
        view.onCompletionKey = onCompletionKey
        view.onAttachments = { [weak model] items in model?.add(items) }
        view.registerForDraggedTypes(AttachmentIntake.dragTypes)

        model.textView = view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: ComposerTextView, context: Context) {
        view.onSend = onSend
        view.onCompletionKey = onCompletionKey

        if view.string != model.text { view.string = model.text }

        view.setFrameSize(NSSize(width: width, height: view.frame.height))
        view.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)

        guard let layoutManager = view.layoutManager, let container = view.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let measured = ceil(layoutManager.usedRect(for: container).height) + 4

        if abs(measured - height) > 0.5 {
            DispatchQueue.main.async { height = measured }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: ComposerModel

        init(model: ComposerModel) { self.model = model }

        // AppKit delivers both of these on the main thread.
        nonisolated func textDidChange(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let view = notification.object as? NSTextView else { return }
                model.text = view.string
                model.query = CompletionParser.query(in: view.string,
                                                     caret: view.selectedRange().location)
                model.highlighted = 0
            }
        }

        nonisolated func textViewDidChangeSelection(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let view = notification.object as? NSTextView else { return }
                model.query = CompletionParser.query(in: view.string,
                                                     caret: view.selectedRange().location)
            }
        }
    }
}

enum CompletionKey { case up, down, accept, dismiss }

/// `NSTextView` with chat-style key handling and attachment intake.
final class ComposerTextView: NSTextView {
    var onSend: (() -> Void)?
    /// Returns true when the completion popup consumed the key.
    var onCompletionKey: ((CompletionKey) -> Bool)?
    var onAttachments: (([Attachment]) -> Void)?

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)):
            // Shift+Return inserts a line break; plain Return sends.
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                super.doCommand(by: selector)
                return
            }
            if onCompletionKey?(.accept) == true { return }
            onSend?()
            return

        case #selector(insertTab(_:)):
            if onCompletionKey?(.accept) == true { return }

        case #selector(moveUp(_:)):
            if onCompletionKey?(.up) == true { return }

        case #selector(moveDown(_:)):
            if onCompletionKey?(.down) == true { return }

        case #selector(cancelOperation(_:)):
            if onCompletionKey?(.dismiss) == true { return }

        default:
            break
        }
        super.doCommand(by: selector)
    }

    // MARK: - Paste & drop

    override func paste(_ sender: Any?) {
        let items = AttachmentIntake.attachments(from: .general)
        if items.isEmpty {
            super.pasteAsPlainText(sender)
        } else {
            onAttachments?(items)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        AttachmentIntake.attachments(from: sender.draggingPasteboard).isEmpty
            ? super.draggingEntered(sender)
            : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        AttachmentIntake.attachments(from: sender.draggingPasteboard).isEmpty
            ? super.draggingUpdated(sender)
            : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let items = AttachmentIntake.attachments(from: sender.draggingPasteboard)
        guard !items.isEmpty else { return super.performDragOperation(sender) }
        onAttachments?(items)
        return true
    }
}
