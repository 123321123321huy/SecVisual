import CoreGraphics
import XCTest
@testable import SecVisualHost

@MainActor
final class HostLifecycleTests: XCTestCase {
    func testPermissionGateAppearsOnlyAfterIntroAndDoesNotCompleteWithoutAccess() {
        let suite = "tech.huyluux.SecVisual.OnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostModel(startListener: false, settings: defaults,
                             screenPermission: { false }, accessibilityPermission: { false })
        XCTAssertFalse(host.permissionGateVisible)
        host.finishIntro()
        XCTAssertTrue(host.permissionGateVisible)
        XCTAssertNil(host.code)
        host.completePermissionSetup()
        XCTAssertFalse(host.permissionSetupWasCompleted)
        XCTAssertFalse(host.permissionRestartRequested)

        defaults.set(true, forKey: "permissions.onboardingCompleted")
        let granted = HostModel(startListener: false, settings: defaults,
                                screenPermission: { true }, accessibilityPermission: { true })
        granted.finishIntro()
        XCTAssertFalse(granted.permissionGateVisible)
    }

    func testReceiverStopKeepsPairingAndClearsSeccondScreen() async throws {
        func displayCount() -> UInt32 {
            var count: UInt32 = 0
            CGGetActiveDisplayList(0, nil, &count)
            return count
        }
        let baseline = displayCount()
        var sent = [SessionControl]()
        let host = HostModel(startListener: false, observeControl: { sent.append($0) })
        host.start()
        XCTAssertTrue(host.running)
        host.paired = true
        host.activeMode = .seccondScreen
        host.handleStoppedFromReceiver(SessionControl(kind: .stopped, mode: .seccondScreen))
        for _ in 0..<100 where host.stopping {
            try await Task.sleep(for: .milliseconds(50))
        }
        for _ in 0..<100 where displayCount() != baseline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(host.running)
        XCTAssertFalse(host.stopping)
        XCTAssertNil(host.activeMode)
        XCTAssertTrue(host.paired)
        XCTAssertEqual(displayCount(), baseline)
        XCTAssertEqual(sent.last?.kind, .stopped)

        let count = sent.count
        host.handleStoppedFromReceiver(SessionControl(kind: .stopped, mode: .seccondScreen))
        XCTAssertEqual(sent.count, count + 1)
        XCTAssertEqual(sent.last?.kind, .stopped)
    }

    func testDisplayCreationFailureSendsStopped() {
        var controls = [SessionControl.Kind]()
        let host = HostModel(startListener: false, createDisplay: { nil },
                             observeControl: { controls.append($0.kind) })
        host.activeMode = .seccondScreen

        host.start()

        XCTAssertFalse(host.running)
        XCTAssertFalse(host.stopping)
        XCTAssertNil(host.activeMode)
        XCTAssertEqual(controls, [.stopped])
    }

    func testRapidRestartWaitsForDisplayCleanup() async throws {
        func displayCount() -> UInt32 {
            var count: UInt32 = 0
            CGGetActiveDisplayList(0, nil, &count)
            return count
        }
        func waitForCount(_ expected: UInt32) async throws {
            for _ in 0..<100 {
                if displayCount() == expected { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(displayCount(), expected, "Display registration did not settle")
        }

        let baseline = displayCount()
        let host = HostModel(startListener: false)
        host.start()
        XCTAssertTrue(host.running, host.status)
        try await waitForCount(baseline + 1)

        host.stop()
        XCTAssertTrue(host.stopping)
        host.start() // A rapid click must not create another virtual display.
        XCTAssertFalse(host.running)
        XCTAssertEqual(displayCount(), baseline + 1)

        for _ in 0..<100 where host.stopping {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(host.stopping, host.status)
        try await waitForCount(baseline)

        host.start()
        XCTAssertTrue(host.running, host.status)
        try await waitForCount(baseline + 1)
        host.stop()
        for _ in 0..<100 where host.stopping {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await waitForCount(baseline)
    }
}
