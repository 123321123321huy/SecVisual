import Foundation

@main
enum TouchGestureCheck {
    static func main() {
        var touch = TouchGestureState()
        precondition(touch.began(point: (0.2, 0.3), activeTouches: 1).isEmpty)
        precondition(touch.began(point: (0.4, 0.5), activeTouches: 2).isEmpty)
        precondition(touch.moved(point: (0.5, 0.6), activeTouches: 2).isEmpty)
        precondition(touch.ended(point: (0.4, 0.5), remainingTouches: 1).isEmpty)
        precondition(touch.ended(point: (0.2, 0.3), remainingTouches: 0).isEmpty)

        precondition(touch.began(point: (0.2, 0.3), activeTouches: 1).isEmpty)
        precondition(touch.ended(point: (0.2, 0.3), remainingTouches: 0).map(\.kind) == ["down", "up"])

        precondition(touch.began(point: (0.2, 0.3), activeTouches: 1).isEmpty)
        precondition(touch.moved(point: (0.3, 0.4), activeTouches: 1).map(\.kind) == ["down", "pointer"])
        precondition(touch.moved(point: (0.5, 0.6), activeTouches: 2).map(\.kind) == ["up"])
        precondition(touch.moved(point: (0.5, 0.6), activeTouches: 2).isEmpty)
        precondition(touch.ended(point: nil, remainingTouches: 0).isEmpty)
        precondition(touch.began(point: (0.2, 0.3), activeTouches: 1).isEmpty)
        precondition(touch.ended(point: nil, remainingTouches: 0).map(\.kind) == ["down", "up"])

        precondition(touch.began(point: (0.2, 0.3), activeTouches: 1).isEmpty)
        precondition(touch.moved(point: (0.3, 0.4), activeTouches: 1).map(\.kind) == ["down", "pointer"])
        precondition(touch.cancelled().map(\.kind) == ["up"])
        print("TouchGestureCheck PASS: scroll, tap, drag, cancel")
    }
}
