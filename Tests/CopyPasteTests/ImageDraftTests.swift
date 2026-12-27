import Foundation
import Testing
@testable import CopyPaste

@Test func imageSelectionCoversWholePixelsInEveryDragDirection() {
    let area = ImageGeometry(pixels: CGSize(width: 4_000, height: 2_000), display: CGSize(width: 800, height: 400))
    let start = CGPoint(x: 10.1, y: 30.1)
    let end = CGPoint(x: 150.25, y: 210.75)
    let expected = CGRect(x: 50, y: 150, width: 702, height: 904)
    #expect(area.rectangle(from: start, to: end, crop: nil) == expected)
    #expect(area.rectangle(from: end, to: start, crop: nil) == expected)
    #expect(area.rectangle(from: start, to: start, crop: nil) == nil)
    #expect(area.rectangle(from: end, to: CGPoint(x: -10, y: 900), crop: nil) ==
            CGRect(x: 0, y: 1053, width: 752, height: 947))
    let resized = ImageGeometry(pixels: area.pixels, display: CGSize(width: 1_000, height: 500))
    #expect(resized.frame(for: expected) == CGRect(x: 12.5, y: 37.5, width: 175.5, height: 226))
}

@Test func imageSelectionMovesAndResizesWithoutLeavingTheSource() {
    let area = ImageGeometry(pixels: CGSize(width: 600, height: 400), display: CGSize(width: 300, height: 200))
    let crop = CGRect(x: 100, y: 50, width: 300, height: 200)
    let corner = CGPoint(x: 51, y: 26)
    let inside = CGPoint(x: 120, y: 65)
    #expect(area.rectangle(from: corner, to: .zero, crop: crop) == CGRect(x: 0, y: 0, width: 400, height: 250))
    #expect(area.rectangle(from: inside, to: CGPoint(x: 300, y: 200), crop: crop) ==
            CGRect(x: 300, y: 200, width: 300, height: 200))
    #expect(area.rectangle(from: inside, to: CGPoint(x: -50, y: -20), crop: crop) ==
            CGRect(x: 0, y: 0, width: 300, height: 200))
    #expect(area.rectangle(from: .zero, to: CGPoint(x: 8, y: 5), crop: crop) ==
            CGRect(x: 0, y: 0, width: 16, height: 10))
}

@Test func keyboardImageEditsCanBeAdjustedUndoneAndReset() {
    var draft = ImageDraft(size: CGSize(width: 60, height: 40))
    draft.addCenteredArea()
    #expect(draft.edits.crop == CGRect(x: 15, y: 10, width: 30, height: 20))
    draft.adjust(dx: 100, dy: -100, resize: false)
    #expect(draft.edits.crop == CGRect(x: 30, y: 0, width: 30, height: 20))
    draft.tool = .cover
    draft.addCenteredArea()
    #expect(draft.selection == CGRect(x: 37, y: 5, width: 15, height: 10))
    draft.adjust(dx: 200, dy: -100, resize: true)
    #expect(draft.selection == CGRect(x: 37, y: 5, width: 23, height: 1))
    draft.addCenteredArea()
    #expect(draft.edits.covers.count == 2)
    let before = draft.edits
    draft.apply(ImageEdits())
    #expect(draft.edits.isEmpty)
    draft.undo()
    #expect(draft.edits == before && draft.canRedo)
    draft.redo()
    #expect(draft.edits.isEmpty)
    draft.undo()
    draft.undo()
    draft.adjust(dx: -1, dy: 0, resize: false)
    #expect(!draft.canRedo && draft.edits.covers.count == 1)
    #expect(draft.edits.crop == before.crop)
}
