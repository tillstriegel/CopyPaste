import AppKit

extension NSTextView {
    // A busy event loop can put typing and the next command in the same group.
    func separateUndoStep() {
        guard let undoManager, undoManager.groupsByEvent, undoManager.groupingLevel == 1,
              !undoManager.isUndoing, !undoManager.isRedoing else { return }
        undoManager.endUndoGrouping()
        undoManager.beginUndoGrouping()
    }
}

// Use the same transient clipboard writes for keyboard and context menu selections.
final class ClipTextView: NSTextView {
    var focusWhenAttached = false
    var copyText: ((String) -> Bool)?
    var copyAllParts: (() -> Bool)?
    private var allPartsSelected = false
    var moveMatch: ((Bool) -> Void)?
    private var pendingRange: NSRange?
    private var match: NSRange?
    private var previewSize = NSSize.zero
    private var separateEdit = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !isEditable { (window as? ShelfPanel)?.textPreview = self }
        // SwiftUI can attach a draft after the next turn of the main queue.
        if focusWhenAttached, let window {
            focusWhenAttached = false
            window.makeFirstResponder(self)
        }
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

    override func selectAll(_ sender: Any?) {
        super.selectAll(sender)
        allPartsSelected = copyAllParts != nil
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        allPartsSelected = false
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
    }

    override func cut(_ sender: Any?) {
        if isEditable && copySelection() { applyDraftEdit("", in: selectedRange()) }
    }

    func applyDraftEdit(_ text: String, in range: NSRange) {
        breakUndoCoalescing()
        separateEdit = true
        insertText(text, replacementRange: range)
        breakUndoCoalescing()
        separateEdit = true
    }

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        // Split only at the next actual change, so Undo never gets an empty step.
        if separateEdit {
            separateEdit = false
            separateUndoStep()
        }
        return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
    }

    func copySelection() -> Bool {
        let range = selectedRange()
        guard range.length > 0 else { return false }
        if allPartsSelected, let copyAllParts, range.location == 0, range.length == textStorage?.length {
            return copyAllParts()
        }
        return copyText?((string as NSString).substring(with: range)) == true
    }
}
