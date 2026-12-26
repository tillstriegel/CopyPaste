import AppKit
import SwiftUI

// SwiftUI's single item provider loses all but the first file in a group.
@MainActor
final class ClipDrag: NSObject, NSDraggingSource {
    static let marker = NSPasteboard.PasteboardType("local.till.copypaste.clips")
    private(set) var ids: [UUID] = []
    #if DEBUG
    var inspect: (([UUID], [NSDraggingItem]) -> Void)?
    #endif

    func begin(_ selection: [UUID], history: History, panel: ShelfPanel) {
        guard ids.isEmpty, let view = panel.contentView, let event = NSApp.currentEvent,
              event.window == panel, event.type == .leftMouseDragged else { return }
        do {
            let point = view.convert(event.locationInWindow, from: nil)
            let items = try history.dragItems(selection, at: point)
            #if DEBUG
            if let inspect { inspect(selection, items); return }
            #endif
            ids = selection
            let session = view.beginDraggingSession(with: items, event: event, source: self)
            session.draggingFormation = .pile
        } catch { history.notice = error.localizedDescription }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        ids = []
    }
}

extension History {
    func dropIntoProject(_ ids: [UUID], project: UUID, before: UUID?) -> Bool {
        // A clipboard change can expire part of a drag before the user releases the mouse.
        guard !ids.isEmpty, ids.allSatisfy({ library.clips[$0] != nil }),
              let destination = library.projects.first(where: { $0.id == project }),
              before.map(destination.members.contains) ?? true else {
            notice = "The selection or project changed. Drag the items again."
            return false
        }
        notice = nil
        return change { $0.pin(ids, to: project, before: before) }
    }

    func dragItems(_ ids: [UUID], at point: NSPoint) throws -> [NSDraggingItem] {
        let output = try Payload.output(capturesForOutput(ids.map(PasteItem.clip), plain: false), plain: false)
        guard let id = ids.first, let clip = library.clips[id], !output.isEmpty else {
            throw AppError("Select an item first.")
        }
        let count = max(ids.count, output.count)
        let title = count > 1 ? "\(count) items" : clip.label
        let symbol = count > 1 ? "square.stack.3d.up" : clip.kind.symbol
        let size = NSSize(width: 156, height: 38)
        let preview = NSImage(size: size, flipped: false) { rect in
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .draw(in: NSRect(x: 10, y: 10, width: 18, height: 18))
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(in: NSRect(x: 36, y: 10, width: 110, height: 18),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                 .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            return true
        }
        let frame = NSRect(x: point.x - 18, y: point.y - size.height / 2, width: size.width, height: size.height)
        return try output.map { object in
            // Project drops use the in-process selection. Never send library IDs to other apps.
            guard object.setData(Data(), forType: ClipDrag.marker) else {
                throw AppError("Could not start the drag. Try copying the selection.")
            }
            let item = NSDraggingItem(pasteboardWriter: object)
            item.setDraggingFrame(frame, contents: preview)
            return item
        }
    }
}

struct ProjectDrop: DropDelegate {
    let app: AppController
    let project: UUID?
    let before: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        project != nil && !app.drag.ids.isEmpty && info.hasItemsConforming(to: [ClipDrag.marker.rawValue])
    }

    func performDrop(info: DropInfo) -> Bool {
        guard validateDrop(info: info), let project else { return false }
        return app.history.dropIntoProject(app.drag.ids, project: project, before: before)
    }
}
