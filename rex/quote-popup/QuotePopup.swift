// rex-quote-popup: a small text box that opens at the mouse cursor.
//
//   rex-quote-popup [--enter-sends] [PREVIEW]
//
// PREVIEW (optional) is shown above the field, e.g. the text being quoted.
// Enter prints the typed text to stdout and exits 0.
// Cmd+Enter prints it and exits 2, so the caller can do the opposite of Enter
// (--enter-sends only changes the hint text to say which one sends).
// Shift+Enter inserts a newline. Esc, or clicking away, exits 1 with no output.
// Focus goes back to the app that was frontmost before the popup opened.
//
// Build: ./build.sh  (or let rex/init.lua build it on first use)

import AppKit

final class Panel: NSPanel {
    var onCommandReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Cmd+Return arrives as a key equivalent, not as insertNewline.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let returnKeys: Set<UInt16> = [36, 76] // Return, keypad Enter
        if returnKeys.contains(event.keyCode) && event.modifierFlags.contains(.command) {
            onCommandReturn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class Popup: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSWindowDelegate {
    let preview: String
    let enterSends: Bool
    let previousApp = NSWorkspace.shared.frontmostApplication
    var panel: Panel!
    var field: NSTextField!
    var finished = false

    init(preview: String, enterSends: Bool) {
        self.preview = preview
        self.enterSends = enterSends
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        let width: CGFloat = 440
        let pad: CGFloat = 10
        let fieldHeight: CGFloat = 54

        var y = pad
        let content = NSView()

        field = NSTextField(frame: NSRect(x: pad, y: y, width: width - 2 * pad, height: fieldHeight))
        field.placeholderString = enterSends
            ? "Comment… Enter: send · ⌘Enter: insert only · ⇧Enter: newline · Esc: cancel"
            : "Comment… Enter: insert · ⌘Enter: insert & send · ⇧Enter: newline · Esc: cancel"
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.font = NSFont.systemFont(ofSize: 13)
        field.focusRingType = .none
        field.delegate = self
        content.addSubview(field)
        y += fieldHeight + 6

        if !preview.isEmpty {
            let label = NSTextField(wrappingLabelWithString: preview)
            label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.maximumNumberOfLines = 4
            label.lineBreakMode = .byTruncatingTail
            label.preferredMaxLayoutWidth = width - 2 * pad
            let h = min(label.fittingSize.height, 64)
            label.frame = NSRect(x: pad, y: y, width: width - 2 * pad, height: h)
            content.addSubview(label)
            y += h + 6
        }

        let height = y + pad - 6 + 4
        let size = NSSize(width: width, height: height)

        // Top-left corner at the mouse, kept on the screen that holds the mouse.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        var origin = NSPoint(x: mouse.x + 4, y: mouse.y - size.height - 4)
        if let vf = screen?.visibleFrame {
            origin.x = max(vf.minX, min(origin.x, vf.maxX - size.width))
            origin.y = max(vf.minY, min(origin.y, vf.maxY - size.height))
        }

        panel = Panel(contentRect: NSRect(origin: origin, size: size),
                      styleMask: [.titled, .fullSizeContentView],
                      backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.onCommandReturn = { [unowned self] in self.finish(self.field.stringValue, code: 2) }
        content.frame = NSRect(origin: .zero, size: size)
        panel.contentView = content

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    // Enter submits, Shift+Enter (or Option+Enter) adds a newline, Esc cancels.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.command) {
                finish(field.stringValue, code: 2)
            } else if flags.contains(.shift) || flags.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                finish(field.stringValue)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(nil)
            return true
        default:
            return false
        }
    }

    // Clicking away cancels, like a popover.
    func windowDidResignKey(_ note: Notification) { finish(nil) }

    func finish(_ text: String?, code: Int32 = 0) {
        if finished { return }
        finished = true
        panel.orderOut(nil)
        previousApp?.activate()
        if let text = text {
            FileHandle.standardOutput.write(text.data(using: .utf8)!)
            exit(code)
        }
        exit(1)
    }
}

var args = Array(CommandLine.arguments.dropFirst())
let enterSends = args.first == "--enter-sends"
if enterSends { args.removeFirst() }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Popup(preview: args.first ?? "", enterSends: enterSends)
app.delegate = delegate
app.run()
