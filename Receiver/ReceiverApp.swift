import AVFoundation
import Network
import os
import SwiftUI
import UIKit

@main
struct SecVisualReceiverApp: App {
    @StateObject private var model = ReceiverModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ReceiverDashboard(model: model)
            .onAppear { model.browse() }
            .onChange(of: scenePhase) { _, phase in
                model.handleScenePhase(phase)
            }
        }
    }
}

@MainActor
final class ReceiverModel: ObservableObject {
    @Published var status = "Searching for a SecVisual Mac…"
    @Published var enteredCode = ""
    @Published var selectedEndpoint: NWEndpoint?
    @Published var connecting = false
    @Published var mode: SessionMode?
    @Published var hosts = [NWBrowser.Result]()
    @Published var ready = false
    @Published private(set) var stoppingMode = false
    @Published var frameCount = 0
    private var lastFrameCountUpdate = 0.0
    let renderer = VideoRenderer()
    private let uiLog = Logger(subsystem: "tech.huyluux.SecVisualReceiver", category: "UIState")
    private var browser: NWBrowser?
    private var link: SecureLink?
    private var pendingStopMode: SessionMode?
    private var stopRequestID: UUID?
    var observeControl: ((SessionControl) -> Void)?
    private let uiPreviewState = ProcessInfo.processInfo.arguments.first {
        $0 == "-uiTestingLoading" || $0 == "-uiTestingError" ||
        $0 == "-uiTestingSeccondScreen"
    }

    private func logError(_ context: String, _ error: Error) {
        let code = (error as NSError).code
        uiLog.error("\(context, privacy: .public): code \(code)")
    }

    init() {
        if uiPreviewState == "-uiTestingLoading" {
            connecting = true
            status = "Authenticating the code with your Mac…"
        } else if uiPreviewState == "-uiTestingError" {
            status = "Could not find a Mac: preview error"
        } else if uiPreviewState == "-uiTestingSeccondScreen" {
            ready = true
            mode = .seccondScreen
            status = "Waiting for video from your Mac…"
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .inactive {
            RuntimeTrace.event(.receiverInactive, session: link?.diagnosticID ?? "none")
        } else if phase == .background {
            RuntimeTrace.event(.receiverBackground, session: link?.diagnosticID ?? "none")
            disconnect(message: "The app moved to the background. Pair again with a new code.")
        }
    }

    func browse() {
        guard uiPreviewState == nil else { return }
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_secvisual._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.browser === browser else { return }
                self.hosts = Array(results)
                if results.isEmpty { self.status = "Searching for Macs with Bonjour…" }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.browser === browser else { return }
                switch state {
                case .ready:
                    RuntimeTrace.event(.receiverBrowserReady)
                    self.status = "Choose your Mac and enter the code shown there."
                case .waiting(let error):
                    RuntimeTrace.event(.receiverBrowserWaiting)
                    self.logError("Browser waiting", error)
                    self.status = "Waiting for Local Network access."
                case .failed(let error):
                    RuntimeTrace.event(.receiverBrowserFailed)
                    self.logError("Browser failed", error)
                    self.status = "Could not find a Mac."
                default: break
                }
            }
        }
        browser.start(queue: DispatchQueue(label: "SecVisual.Browser"))
        self.browser = browser
    }

    func retryBrowse() {
        browser?.cancel()
        browser = nil
        hosts = []
        selectedEndpoint = nil
        status = "Searching for Macs again…"
        browse()
    }

    func connect() {
        guard link == nil, let endpoint = selectedEndpoint,
              enteredCode.count == 6, enteredCode.allSatisfy(\.isNumber) else { return }
        connecting = true
        status = "Authenticating the code with your Mac…"
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let link = SecureLink(connection: NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp)),
                              role: .receiver, pairingCode: enteredCode)
        RuntimeTrace.event(.receiverConnect, session: link.diagnosticID)
        self.link = link
        link.onReady = { [weak self, weak link] in
            Task { @MainActor in
                guard let self, self.link === link else { return }
                self.ready = true
                RuntimeTrace.event(.receiverPaired, session: link?.diagnosticID ?? "none")
                self.connecting = false
                self.enteredCode = ""
                self.status = "Paired. Choose a mode on your Mac."
                let info = SessionControl(kind: .device, deviceName: UIDevice.current.name,
                    deviceType: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
                if let data = try? JSONEncoder().encode(info) {
                    link?.send(Data([Packet.control.rawValue]) + data)
                }
            }
        }
        link.onMessage = { [weak self, weak link] data in
            Task { @MainActor in
                guard let self, self.link === link else { return }
                if data.first == Packet.control.rawValue,
                   let control = try? JSONDecoder().decode(SessionControl.self, from: Data(data.dropFirst())) {
                    self.applyControl(control)
                } else if self.mode == .seccondScreen {
                    self.renderer.receive(data)
                    let now = ProcessInfo.processInfo.systemUptime
                    if self.frameCount == 0 || now - self.lastFrameCountUpdate >= 0.5 {
                        self.frameCount = self.renderer.frames
                        self.lastFrameCountUpdate = now
                    }
                }
            }
        }
        link.onClose = { [weak self, weak link] _ in
            Task { @MainActor in
                guard let self, self.link === link else { return }
                RuntimeTrace.event(.receiverLinkClosed, session: link?.diagnosticID ?? "none")
                self.disconnect(message: self.ready
                    ? "Connection lost. Pair again with a new code."
                    : "The code was invalid or expired, or the Mac disconnected. Check the new code and try again.")
            }
        }
        link.start()
        Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, self.link === link, !self.ready else { return }
            self.disconnect(message: "Pairing timed out. Check the new code on your Mac.")
        }
    }

    func sendInput(_ message: InputMessage) {
        guard ready, mode == .seccondScreen, let data = try? JSONEncoder().encode(message) else { return }
        link?.send(Data([Packet.input.rawValue]) + data)
    }

    func stopMode() {
        guard ready, let oldMode = mode, !stoppingMode else { return }
        stoppingMode = true
        pendingStopMode = oldMode
        let requestID = UUID()
        stopRequestID = requestID
        sendControl(SessionControl(kind: .stopped, mode: oldMode))
        mode = nil
        renderer.reset()
        frameCount = 0
        lastFrameCountUpdate = 0
        status = "Stopping the mode on the Mac…"
        if link == nil {
            stoppingMode = false
            pendingStopMode = nil
            stopRequestID = nil
        } else {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.stopRequestID == requestID, self.stoppingMode else { return }
                self.stoppingMode = false
                self.pendingStopMode = nil
                self.stopRequestID = nil
                if self.ready { self.status = "The Mac has not confirmed the stop. Check its status." }
            }
        }
    }

    func applyControl(_ control: SessionControl) {
        if control.kind == .mode {
            stoppingMode = false
            pendingStopMode = nil
            stopRequestID = nil
            mode = control.mode
        } else if control.kind == .stopped {
            if let expected = control.mode,
               expected != mode && expected != pendingStopMode { return }
            mode = nil
            renderer.reset()
            frameCount = 0
            lastFrameCountUpdate = 0
            stoppingMode = false
            pendingStopMode = nil
            stopRequestID = nil
            if ready { status = "Mode stopped. Waiting for the Mac to choose another mode." }
        }
    }

    func disconnect(message: String? = nil) {
        stoppingMode = false
        pendingStopMode = nil
        stopRequestID = nil
        ready = false
        connecting = false
        enteredCode = ""
        selectedEndpoint = nil
        mode = nil
        renderer.reset()
        frameCount = 0
        lastFrameCountUpdate = 0
        link?.stop()
        link = nil
        status = message ?? "Disconnected. Choose your Mac and enter a new code."
    }

    private func sendControl(_ control: SessionControl) {
        guard let data = try? JSONEncoder().encode(control) else { return }
        observeControl?(control)
        link?.send(Data([Packet.control.rawValue]) + data)
    }
}

final class DisplaySurface: UIView, UIKeyInput {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var videoLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    var send: ((InputMessage) -> Void)?
    private var modifiers = 0
    private var touchState = TouchGestureState()
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        videoLayer.videoGravity = .resizeAspect
        isMultipleTouchEnabled = true
        let keyboard = UITapGestureRecognizer(target: self, action: #selector(showKeyboard))
        keyboard.numberOfTapsRequired = 2
        addGestureRecognizer(keyboard)
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrollGesture(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        addGestureRecognizer(scroll)
        // A connected mouse or trackpad sends hover events, not UITouch moves.
        // Without this, the Mac pointer only jumps when the user clicks.
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoverGesture(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    @objc private func showKeyboard() { becomeFirstResponder() }

    private func normalized(_ touch: UITouch) -> (Double, Double)? {
        normalized(touch.location(in: self))
    }

    private func normalized(_ p: CGPoint) -> (Double, Double)? {
        let width = min(bounds.width, bounds.height * 16 / 9)
        let height = width * 9 / 16
        let rect = CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2,
                          width: width, height: height)
        guard rect.contains(p) else { return nil }
        return (Double((p.x - rect.minX) / rect.width), Double((p.y - rect.minY) / rect.height))
    }

    @objc private func hoverGesture(_ gesture: UIHoverGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed,
              let point = normalized(gesture.location(in: self)) else { return }
        send?(InputMessage(kind: "pointer", x: point.0, y: point.1, modifiers: modifiers))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit(touchState.began(active: activeContacts(event, changed: touches),
                              at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime))
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit(touchState.moved(active: activeContacts(event, changed: touches),
                              at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit(touchState.ended(active: activeContacts(event, changed: touches),
                              ended: contacts(touches),
                              at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime))
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit(touchState.cancelled())
    }
    @objc private func scrollGesture(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        if gesture.state == .began { emit(touchState.suppressForMultipleTouches()) }
        if gesture.state == .changed {
            send?(InputMessage(kind: "scroll", delta: Double(-translation.y)))
            gesture.setTranslation(.zero, in: self)
        }
    }

    private func contacts(_ touches: Set<UITouch>) -> [TouchContact] {
        touches.filter { $0.view === self }
            .map { TouchContact(id: ObjectIdentifier($0).hashValue, point: normalized($0)) }
    }

    private func activeContacts(_ event: UIEvent?, changed: Set<UITouch>) -> [TouchContact] {
        let all = event?.allTouches ?? changed
        return contacts(Set(all.filter { $0.phase != .ended && $0.phase != .cancelled }))
    }

    private func emit(_ messages: [InputMessage]) {
        for var message in messages {
            message.modifiers = modifiers
            send?(message)
        }
    }

    func insertText(_ text: String) { send?(InputMessage(kind: "text", text: text, modifiers: modifiers)) }
    func deleteBackward() {
        send?(InputMessage(kind: "keyDown", text: "backspace"))
        send?(InputMessage(kind: "keyUp", text: "backspace"))
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            guard let key = press.key else { continue }
            modifiers = modifierBits(key.modifierFlags)
            if let name = keyName(key), name.count > 1 || modifiers & 14 != 0 {
                send?(InputMessage(kind: "keyDown", text: name, modifiers: modifiers))
            }
        }
        super.pressesBegan(presses, with: event)
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            guard let key = press.key else { continue }
            if let name = keyName(key), name.count > 1 || modifiers & 14 != 0 {
                send?(InputMessage(kind: "keyUp", text: name, modifiers: modifiers))
            }
            modifiers = modifierBits(key.modifierFlags)
        }
        super.pressesEnded(presses, with: event)
    }
    private func modifierBits(_ flags: UIKeyModifierFlags) -> Int {
        (flags.contains(.shift) ? 1 : 0) | (flags.contains(.control) ? 2 : 0)
        | (flags.contains(.alternate) ? 4 : 0) | (flags.contains(.command) ? 8 : 0)
    }
    private func keyName(_ key: UIKey) -> String? {
        switch key.charactersIgnoringModifiers {
        case UIKeyCommand.inputLeftArrow: return "left"
        case UIKeyCommand.inputRightArrow: return "right"
        case UIKeyCommand.inputUpArrow: return "up"
        case UIKeyCommand.inputDownArrow: return "down"
        case "\r": return "return"
        case "\t": return "tab"
        case "\u{1B}": return "escape"
        default: return key.charactersIgnoringModifiers.lowercased()
        }
    }
}

struct DisplayView: UIViewRepresentable {
    let renderer: VideoRenderer
    let send: (InputMessage) -> Void
    func makeUIView(context: Context) -> DisplaySurface {
        let view = DisplaySurface()
        view.send = send
        renderer.layer = view.videoLayer
        return view
    }
    func updateUIView(_ view: DisplaySurface, context: Context) {
        view.send = send
        renderer.layer = view.videoLayer
    }
}
