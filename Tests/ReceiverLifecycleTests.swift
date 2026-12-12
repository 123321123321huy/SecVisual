import SwiftUI
import XCTest
@testable import SecVisualReceiver

@MainActor
final class ReceiverLifecycleTests: XCTestCase {
    func testTwoFingerRightClickAndGestureExclusions() {
        func c(_ id: Int, _ x: Double?, _ y: Double?) -> TouchContact {
            TouchContact(id: id, point: x.flatMap { x in y.map { (x, $0) } })
        }
        let a = c(1, 0.2, 0.3), b = c(2, 0.4, 0.3)
        var touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a], at: 1).isEmpty)
        XCTAssertTrue(touch.began(active: [a, b], at: 1.08).isEmpty)
        XCTAssertTrue(touch.ended(active: [b], ended: [a], at: 1.14).isEmpty)
        let right = touch.ended(active: [], ended: [b], at: 1.19)
        XCTAssertEqual(right.map(\.kind), ["rightClick"])
        XCTAssertEqual(right[0].x ?? -1, 0.3, accuracy: 0.001)
        XCTAssertEqual(right[0].y ?? -1, 0.3, accuracy: 0.001)

        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [b, a], at: 2).isEmpty)
        XCTAssertTrue(touch.ended(active: [a], ended: [b], at: 2.1).isEmpty)
        XCTAssertEqual(touch.ended(active: [], ended: [a], at: 2.2).map(\.kind), ["rightClick"])

        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a, b], at: 3).isEmpty)
        XCTAssertTrue(touch.moved(active: [c(1, 0.3, 0.3), b], at: 3.1).isEmpty)
        XCTAssertTrue(touch.ended(active: [], ended: [a, b], at: 3.2).isEmpty)

        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a], at: 4).isEmpty)
        XCTAssertEqual(touch.moved(active: [c(1, 0.25, 0.3)], at: 4.1).map(\.kind), ["down", "pointer"])
        XCTAssertEqual(touch.began(active: [c(1, 0.25, 0.3), b], at: 4.15).map(\.kind), ["up"])
        XCTAssertTrue(touch.ended(active: [], ended: [a, b], at: 4.2).isEmpty)

        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a], at: 5).isEmpty)
        XCTAssertEqual(touch.ended(active: [], ended: [a], at: 5.1).map(\.kind), ["down", "up"])
        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a, c(2, nil, nil)], at: 6).isEmpty)
        XCTAssertTrue(touch.ended(active: [], ended: [a, c(2, nil, nil)], at: 6.1).isEmpty)
        touch = TouchGestureState()
        XCTAssertTrue(touch.began(active: [a, b], at: 7).isEmpty)
        XCTAssertTrue(touch.cancelled().isEmpty)
        XCTAssertTrue(touch.ended(active: [], ended: [a, b], at: 7.1).isEmpty)
    }
    func testStopKeepsPairingAndCanSelectModeAgain() {
        let receiver = ReceiverModel()
        var sent = [SessionControl]()
        receiver.observeControl = { sent.append($0) }
        receiver.ready = true
        receiver.applyControl(SessionControl(kind: .mode, mode: .seccondScreen))
        receiver.stopMode()
        XCTAssertTrue(receiver.ready)
        XCTAssertNil(receiver.mode)
        XCTAssertEqual(sent.map(\.kind), [.stopped])
        XCTAssertEqual(sent.first?.mode, .seccondScreen)
        receiver.applyControl(SessionControl(kind: .stopped, mode: .seccondScreen))
        XCTAssertFalse(receiver.stoppingMode)
        receiver.applyControl(SessionControl(kind: .mode, mode: .seccondScreen))
        XCTAssertEqual(receiver.mode, .seccondScreen)
        XCTAssertTrue(receiver.ready)
        receiver.disconnect()
        XCTAssertFalse(receiver.ready)
    }

    func testTransientInactiveDoesNotDropPairingButBackgroundDoes() {
        let receiver = ReceiverModel()
        receiver.ready = true
        receiver.connecting = false
        receiver.handleScenePhase(.inactive)
        XCTAssertTrue(receiver.ready)
        receiver.handleScenePhase(.active)
        XCTAssertTrue(receiver.ready)
        receiver.handleScenePhase(.background)
        XCTAssertFalse(receiver.ready)
        XCTAssertNil(receiver.mode)
    }
}
