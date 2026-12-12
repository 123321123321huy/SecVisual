import AppKit
import CoreGraphics

func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}

func pump(_ seconds: TimeInterval) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if let event = NSApp.nextEvent(matching: .any,
                                       until: Date().addingTimeInterval(0.01),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }
}

let mainID = CGMainDisplayID()
guard let main = NSScreen.screens.first(where: { displayID($0) == mainID }),
      let virtual = NSScreen.screens.first(where: { displayID($0) != mainID && CGDisplayIsBuiltin(displayID($0)) == 0 }) else {
    fputs("FAIL: fresh AppKit process cannot see a secondary display\n", stderr)
    exit(1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let initial = NSRect(x: main.frame.midX - 120, y: main.frame.midY - 60, width: 240, height: 120)
let window = NSWindow(contentRect: initial, styleMask: [.titled], backing: .buffered, defer: false)
window.title = "SecVisual movement check"
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
pump(0.5)
print("initialWindowDisplay=\(displayID(window.screen ?? main))")

let userPointer = CGEvent(source: nil)?.location
let dragStart = CGPoint(x: window.frame.midX, y: main.frame.maxY - window.frame.maxY + 12)
let dragEnd = CGPoint(x: virtual.frame.midX, y: dragStart.y)
_ = CGWarpMouseCursorPosition(dragStart)
pump(0.1)
CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
        mouseCursorPosition: dragStart, mouseButton: .left)?.post(tap: .cghidEventTap)
for step in 1...40 {
    let point = CGPoint(x: dragStart.x + (dragEnd.x - dragStart.x) * CGFloat(step) / 40,
                        y: dragStart.y)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged,
            mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    pump(0.01)
}
CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
        mouseCursorPosition: dragEnd, mouseButton: .left)?.post(tap: .cghidEventTap)
pump(0.4)
let dragged = displayID(window.screen ?? main) == displayID(virtual)
print("windowDraggedToVirtual=\(dragged) finalFrame=\(window.frame)")
window.setFrameOrigin(initial.origin)
if let userPointer { _ = CGWarpMouseCursorPosition(userPointer) }
pump(0.2)

window.setFrameOrigin(NSPoint(x: virtual.frame.midX - 120, y: virtual.frame.midY - 60))
pump(0.5)
let windowMoved = displayID(window.screen ?? main) == displayID(virtual)
print("virtualDisplay=\(displayID(virtual)) windowOnVirtual=\(windowMoved)")

let pointerBefore = CGEvent(source: nil)?.location
let target = CGPoint(x: CGDisplayBounds(displayID(virtual)).midX,
                     y: CGDisplayBounds(displayID(virtual)).midY)
let warpError = CGWarpMouseCursorPosition(target)
pump(0.2)
let pointerAfter = CGEvent(source: nil)?.location
let pointerMoved = pointerAfter.map { CGDisplayBounds(displayID(virtual)).contains($0) } ?? false
print("pointerWarpError=\(warpError.rawValue) pointerOnVirtual=\(pointerMoved)")
if let pointerBefore { _ = CGWarpMouseCursorPosition(pointerBefore) }
fflush(stdout)

pump(4)
window.setFrameOrigin(initial.origin)
pump(0.3)
let returned = displayID(window.screen ?? main) == mainID
print("windowReturnedToMain=\(returned)")
window.close()
exit(dragged && windowMoved && pointerMoved && returned ? 0 : 1)
