import AppKit
import SwiftUI

/// The transcript editor. A plain SwiftUI `TextEditor` can't be used here:
/// its NSTextView accepts file drops itself and would paste the file's path
/// into the text, which hides drag-and-drop over most of the window.
struct TranscriptTextView: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool
    /// Scroll to the newest line as text streams in.
    var followsEnd: Bool
    var onDropTargeted: (Bool) -> Void
    var onDropFiles: ([URL]) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = MediaDropTextView()
        textView.delegate = context.coordinator
        textView.textStorage?.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: 18, height: 16)
        textView.drawsBackground = false
        textView.textColor = .textColor
        textView.font = Self.font
        textView.defaultParagraphStyle = Self.paragraphStyle
        textView.typingAttributes = Self.attributes

        // Standard recipe for a vertically scrolling, width-tracking text view.
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MediaDropTextView else { return }
        context.coordinator.text = $text
        textView.onDropTargeted = onDropTargeted
        textView.onDropFiles = onDropFiles
        textView.isEditable = isEditable
        textView.isSelectable = true

        guard let storage = textView.textStorage, textView.string != text else { return }
        let current = textView.string
        // Streaming only ever appends, so add just the new lines instead of
        // re-laying out (and restyling) an hours-long transcript each time.
        if !current.isEmpty, text.hasPrefix(current) {
            let suffix = String(text[current.endIndex...])
            storage.append(NSAttributedString(string: suffix, attributes: Self.attributes))
        } else {
            storage.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
        }
        if followsEnd {
            textView.scrollToEndOfDocument(nil)
        }
    }

    static let font = NSFont.systemFont(ofSize: 14)
    static let timestampFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)

    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 5
        return style
    }()

    static var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .paragraphStyle: paragraphStyle, .foregroundColor: NSColor.textColor]
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }

        // Restyles only the paragraphs touched by an edit, which covers typing,
        // streaming appends and full replacements alike.
        func textStorage(
            _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange, changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            let string = textStorage.string as NSString
            let range = string.paragraphRange(for: editedRange)
            TimestampStyler.style(textStorage, in: range)
        }
    }
}

/// Makes `[01:23]` prefixes read as a quiet margin: smaller monospaced digits
/// in a muted accent color, with wrapped lines indented past them.
enum TimestampStyler {
    private static let pattern = try! NSRegularExpression(pattern: #"^\[(?:\d+:)?\d{2}:\d{2}\] "#)

    static func style(_ storage: NSTextStorage, in range: NSRange) {
        let text = storage.string
        let string = text as NSString
        storage.setAttributes(TranscriptTextView.attributes, range: range)
        string.enumerateSubstrings(in: range, options: [.byParagraphs, .substringNotRequired]) {
            _, paragraph, _, _ in
            guard let match = pattern.firstMatch(in: text, range: paragraph) else { return }
            let prefix = match.range
            let stampAttributes: [NSAttributedString.Key: Any] = [
                .font: TranscriptTextView.timestampFont,
                .foregroundColor: NSColor.systemIndigo,
            ]
            storage.addAttributes(stampAttributes, range: prefix)
            let width = (string.substring(with: prefix) as NSString).size(withAttributes: stampAttributes).width
            let style = TranscriptTextView.paragraphStyle.mutableCopy() as! NSMutableParagraphStyle
            style.headIndent = ceil(width)
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        }
    }
}

/// Hands dragged media files to the app instead of inserting their paths;
/// any other drag (e.g. text) keeps NSTextView's normal behavior.
final class MediaDropTextView: NSTextView {
    var onDropTargeted: ((Bool) -> Void)?
    var onDropFiles: (([URL]) -> Bool)?

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        let objects = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (objects as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(sender).isEmpty else { return super.draggingEntered(sender) }
        onDropTargeted?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(sender).isEmpty else { return super.draggingUpdated(sender) }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargeted?(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !fileURLs(sender).isEmpty else { return super.prepareForDragOperation(sender) }
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropTargeted?(false)
        return onDropFiles?(urls) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDropTargeted?(false)
        if let sender, !fileURLs(sender).isEmpty { return }
        super.concludeDragOperation(sender)
    }
}
