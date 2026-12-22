import AppKit
import SwiftUI

extension AppController {
    func showStackPanel() {
        guard history.collecting, !panel.isVisible, !dialogOpen, preferences?.isVisible != true,
              let frame = ShelfPanel.display()?.visibleFrame else {
            stackPanel?.orderOut(nil)
            return
        }
        if stackPanel == nil {
            let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: StackView(history: history, app: self))
            window.sharingType = .none
            stackPanel = window
        }
        guard let window = stackPanel else { return }
        let height = CGFloat(88 + min(history.stack.count, 6) * 44)
        let corner = window.isVisible ? NSPoint(x: window.frame.minX, y: window.frame.maxY) :
            NSPoint(x: frame.maxX - 314, y: frame.maxY - 20)
        window.setFrame(NSRect(x: corner.x, y: max(frame.minY, corner.y - height),
                               width: 294, height: height), display: true)
        window.orderFrontRegardless()
    }
}

struct StackView: View {
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Label("Stack", systemImage: "square.stack.3d.up").bold()
                Spacer()
                if !history.stack.isEmpty {
                    Button(DirectPaste.enabled ? "Paste All" : "Copy All") { app.pasteStack(at: nil) }
                }
                Button { app.toggleStack() } label: { Image(systemName: "xmark.circle.fill") }.help("End stack")
            }
            if !history.stack.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(history.stack.indices, id: \.self) { i in
                            if let clip = history.library.clips[history.stack[i]] {
                                HStack {
                                    Text("\(i + 1)").foregroundStyle(.secondary)
                                    Image(systemName: clip.kind.symbol)
                                    Text(clip.title.isEmpty ? (clip.text.isEmpty ? clip.label : clip.text) : clip.title)
                                        .lineLimit(1)
                                    Spacer()
                                    if i > 0 {
                                        Button { history.stack.swapAt(i, i - 1) } label: { Image(systemName: "arrow.up") }
                                    }
                                    Button { history.stack.remove(at: i) } label: { Image(systemName: "xmark") }
                                }.padding(.horizontal, 9).frame(height: 40)
                                .background(.primary.opacity(i == 0 ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle()).onTapGesture(count: 2) { app.pasteStack(at: i) }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(history.stack.isEmpty ? "Copy items to add them here." :
                    (DirectPaste.enabled ? "⌘V pastes the next item" : "Double-click to copy an item"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(13).buttonStyle(.plain).background(Glass()).clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
