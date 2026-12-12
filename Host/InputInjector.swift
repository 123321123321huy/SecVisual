import ApplicationServices
import CoreGraphics
import Foundation

final class InputInjector {
    private let displayID: CGDirectDisplayID
    private var buttonDown = false
    private var pressedKeys = Set<CGKeyCode>()

    init(displayID: CGDirectDisplayID) { self.displayID = displayID }

    func handle(_ data: Data) {
        guard AXIsProcessTrusted(),
              let message = try? JSONDecoder().decode(InputMessage.self, from: data) else { return }
        let bounds = CGDisplayBounds(displayID)
        switch message.kind {
        case "rightClick":
            guard !buttonDown, let x = message.x, let y = message.y,
                  x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return }
            let point = CGPoint(x: bounds.minX + bounds.width * x,
                                y: bounds.minY + bounds.height * y)
            guard let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown,
                                     mouseCursorPosition: point, mouseButton: .right),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp,
                                   mouseCursorPosition: point, mouseButton: .right) else { return }
            down.flags = flags(message.modifiers ?? 0)
            up.flags = down.flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        case "pointer", "down", "up":
            guard let x = message.x, let y = message.y,
                  x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return }
            let point = CGPoint(x: bounds.minX + bounds.width * x,
                                y: bounds.minY + bounds.height * y)
            let type: CGEventType = message.kind == "down" ? .leftMouseDown
                : message.kind == "up" ? .leftMouseUp
                : buttonDown ? .leftMouseDragged : .mouseMoved
            if message.kind == "down" { buttonDown = true }
            if message.kind == "up" { buttonDown = false }
            let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                mouseCursorPosition: point, mouseButton: .left)
            event?.flags = flags(message.modifiers ?? 0)
            event?.post(tap: .cghidEventTap)
        case "scroll":
            guard let delta = message.delta, delta.isFinite, abs(delta) <= 500 else { return }
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: Int32(delta), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        case "text":
            guard let text = message.text, !text.isEmpty, text.utf16.count <= 64 else { return }
            var characters = Array(text.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: &characters)
                event.flags = flags(message.modifiers ?? 0)
                event.post(tap: .cghidEventTap)
            }
        case "keyDown", "keyUp":
            guard let name = message.text, let key = keyCode(name) else { return }
            let down = message.kind == "keyDown"
            if down { pressedKeys.insert(key) } else { pressedKeys.remove(key) }
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = flags(message.modifiers ?? 0)
            event?.post(tap: .cghidEventTap)
        default: break
        }
    }

    func releaseAll() {
        if buttonDown {
            let point = CGEvent(source: nil)?.location ?? .zero
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                    mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            buttonDown = false
        }
        for key in pressedKeys {
            CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)?.post(tap: .cghidEventTap)
        }
        pressedKeys.removeAll()
    }

    private func flags(_ bits: Int) -> CGEventFlags {
        var result: CGEventFlags = []
        if bits & 1 != 0 { result.insert(.maskShift) }
        if bits & 2 != 0 { result.insert(.maskControl) }
        if bits & 4 != 0 { result.insert(.maskAlternate) }
        if bits & 8 != 0 { result.insert(.maskCommand) }
        return result
    }

    private func keyCode(_ name: String) -> CGKeyCode? {
        switch name {
        case "backspace": return 51
        case "return": return 36
        case "tab": return 48
        case "escape": return 53
        case "left": return 123
        case "right": return 124
        case "down": return 125
        case "up": return 126
        default:
            let letters: [Character: CGKeyCode] = [
                "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
                "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
                "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
                "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
                "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
                "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40,
                ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
                ".": 47, "`": 50
            ]
            guard name.count == 1, let character = name.first else { return nil }
            return letters[character]
        }
    }
}
