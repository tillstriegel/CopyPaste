import AppKit

// Use the same transient clipboard writes for keyboard and context menu selections.
final class ClipTextView: NSTextView {
    var copyText: ((String) -> Bool)?
    var moveMatch: ((Bool) -> Void)?
    private var pendingRange: NSRange?
    private var match: NSRange?
    private var previewSize = NSSize.zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !isEditable { (window as? ShelfPanel)?.textPreview = self }
    }

    func revealWhenVisible(_ range: NSRange) {
        match = range.length == 0 ? nil : range
        pendingRange = range
        needsDisplay = true
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        // Wrapping changes when a preview is resized. Keep the active match in
        // view unless the reader has selected another passage.
        if let match, let size = enclosingScrollView?.contentSize, size != previewSize {
            previewSize = size
            if selectedRange().length == 0 { pendingRange = match }
        }
        // SwiftUI can install a document before its scroll view has a window or a size.
        guard let range = pendingRange, !visibleRect.isEmpty else { return }
        pendingRange = nil
        layoutManager?.ensureLayout(forCharacterRange: range)
        scrollRangeToVisible(range)
    }

    override func copy(_ sender: Any?) { _ = copySelection() }

    override func cut(_ sender: Any?) {
        if isEditable && copySelection() { insertText("", replacementRange: selectedRange()) }
    }

    func copySelection() -> Bool {
        let range = selectedRange()
        guard range.length > 0 else { return false }
        return copyText?((string as NSString).substring(with: range)) == true
    }
}
