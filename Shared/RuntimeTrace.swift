import Foundation
import OSLog

// OSLog supplies the timestamp. Only fixed event names and random session tags are logged.
enum RuntimeTrace {
    enum Event: String {
        case hostListenerReady, hostListenerWaiting, hostListenerFailed
        case hostAccepted, hostPaired, hostCodeExpired, hostLinkClosed
        case hostCaptureStarted, hostCaptureFailed, hostCaptureStopped
        case receiverBrowserReady, receiverBrowserWaiting, receiverBrowserFailed
        case receiverConnect, receiverPaired, receiverLinkClosed
        case receiverInactive, receiverBackground
        case linkReady, linkClosed
    }

    enum Detail: String {
        case none, stopped, connectionFailed, connectionEnded, authenticationFailed
        case protocolFailure, sendFailed, capturePermission, captureOther
    }

    private static let logger = Logger(subsystem: "tech.huyluux.SecVisual", category: "runtime")

    static func event(_ event: Event, session: String = "none", detail: Detail = .none) {
        logger.info("event=\(event.rawValue, privacy: .public) session=\(session, privacy: .public) detail=\(detail.rawValue, privacy: .public)")
    }
}
