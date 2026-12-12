import ApplicationServices
import AppKit
import CoreGraphics
import Foundation
import Network
import os
import SwiftUI

@main
struct SecVisualHostApp: App {
    @StateObject private var model = HostModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        Window("SecVisual Host", id: "dashboard") {
            HostDashboard(model: model)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.refreshPermissions() }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: HostModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Seccond Screen Settings").font(.headline)
            Picker("Quality", selection: Binding(get: { model.preset }, set: { model.setPreset($0) })) {
                ForEach(StreamPreset.allCases) { preset in Text(preset.displayName).tag(preset) }
            }
            Text("H.264 · \(model.preset.width)×\(model.preset.height) · up to \(model.preset.fps) fps · \(model.preset.bitRate / 1_000_000) Mbps")
            Text("Changes apply to the next stream. Stop and restart Seccond Screen to change quality.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Restore Defaults") { model.setPreset(.standard) }
            Button("Support Development") { model.openDonationDetails() }
                .accessibilityIdentifier("openDonationDetailsButton")
        }
    }
}

@MainActor
final class HostModel: ObservableObject {
    @Published var status = "Starting Bonjour…"
    @Published var code: String?
    @Published var paired = false
    @Published var deviceName = "Device"
    @Published var deviceType = "iPhone/iPad"
    @Published var activeMode: SessionMode?
    @Published var running = false
    @Published private(set) var stopping = false
    @Published private(set) var preset: StreamPreset = .standard
    @Published private(set) var permissionGateVisible = false
    @Published private(set) var permissionRestartRequested = false
    @Published private(set) var screenRecordingGranted = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var accessibilityPromptPending = false
    @Published private(set) var bonjourPermissionStatus = "Local Network access not checked"
    @Published private(set) var listenerReady = false
    @Published var donationPromptVisible = false
    @Published var donationDetailsVisible = false
    var permissionSetupWasCompleted: Bool {
        settings.bool(forKey: "permissions.onboardingCompleted")
    }
    private let donationStore: DonationStore
    private let settings: UserDefaults
    private let screenPermissionProbe: () -> Bool
    private let accessibilityPermissionProbe: () -> Bool
    private let uiLog = Logger(subsystem: "tech.huyluux.SecVisualHost", category: "UIState")

    private var display: UnsafeMutableRawPointer?
    private var displayID: CGDirectDisplayID = 0
    private var listener: NWListener?
    private var link: SecureLink?
    private var capture: VideoCapture?
    private var captureStartTask: Task<Void, Never>?
    private var input: InputInjector?
    private var pairingCode: PairingCode?
    private var lastPairingCodeValue: String?
    private var acceptingAfter = Date.distantPast
    private var introFinished = false
    private var lastStoppedMode: SessionMode?
    private var activeUsePending = false
    private let startListenerAfterIntro: Bool
    private let createDisplay: () -> UnsafeMutableRawPointer?
    private let observeControl: ((SessionControl) -> Void)?

    private func logError(_ context: String, _ error: Error) {
        let code = (error as NSError).code
        uiLog.error("\(context, privacy: .public): code \(code)")
    }

    init(startListener: Bool = true,
         createDisplay: @escaping () -> UnsafeMutableRawPointer? = { SecVisualCreateDisplay() },
         observeControl: ((SessionControl) -> Void)? = nil,
         settings: UserDefaults = .standard,
         screenPermission: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() },
         accessibilityPermission: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.createDisplay = createDisplay
        self.observeControl = observeControl
        self.startListenerAfterIntro = startListener
        self.settings = settings
        self.donationStore = DonationStore(defaults: settings)
        self.screenPermissionProbe = screenPermission
        self.accessibilityPermissionProbe = accessibilityPermission
        if ProcessInfo.processInfo.arguments.contains("-uiTestingBonjourError") {
            status = "Bonjour error: preview state"
        } else if ProcessInfo.processInfo.arguments.contains("-uiTestingPaired") {
            paired = true
            deviceName = "Preview device"
            deviceType = "iPad"
            status = "Paired. Choose a mode on your Mac."
        }
    }

    func finishIntro() {
        guard !introFinished else { return }
        introFinished = true
        refreshPermissions()
        guard !ProcessInfo.processInfo.arguments.contains("-uiTestingBonjourError"),
              !ProcessInfo.processInfo.arguments.contains("-uiTestingPaired") else { return }
        if permissionSetupWasCompleted && screenRecordingGranted && accessibilityGranted {
            permissionGateVisible = false
            if startListenerAfterIntro { advertise() }
        } else {
            permissionGateVisible = true
        }
    }

    func refreshPermissions() {
        if ProcessInfo.processInfo.arguments.contains("-uiTestingPaired") ||
           ProcessInfo.processInfo.arguments.contains("-uiTestingBonjourError") { return }
        screenRecordingGranted = screenPermissionProbe()
        accessibilityGranted = accessibilityPermissionProbe()
        if accessibilityGranted { accessibilityPromptPending = false }
        guard introFinished, permissionSetupWasCompleted, !permissionRestartRequested else { return }
        if screenRecordingGranted && accessibilityGranted {
            permissionGateVisible = false
            if listener == nil && startListenerAfterIntro { advertise() }
        } else {
            permissionGateVisible = true
            if paired { disconnect(reason: "Permissions changed. Check System Settings.") }
            listener?.cancel()
            listener = nil
            listenerReady = false
            pairingCode = nil
            code = nil
        }
    }

    func requestScreenRecording() {
        Task.detached { [weak self] in
            _ = CGRequestScreenCaptureAccess()
            await self?.refreshPermissions()
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        accessibilityPromptPending = true
    }

    func beginBonjourPermissionCheck() {
        bonjourPermissionStatus = "Checking Bonjour access…"
        retryAdvertise()
    }

    func openSystemSettings() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    func completePermissionSetup() {
        refreshPermissions()
        guard !permissionSetupWasCompleted, screenRecordingGranted,
              accessibilityGranted, listenerReady, !permissionRestartRequested else { return }
        settings.set(true, forKey: "permissions.onboardingCompleted")
        permissionRestartRequested = true
        if running { stop() }
        link?.stop()
        link = nil
        listener?.cancel()
        listener = nil
        listenerReady = false
        pairingCode = nil
        code = nil
        paired = false
        activeMode = nil
        status = "Restarting SecVisual Host…"
        Task {
            while stopping { try? await Task.sleep(for: .milliseconds(50)) }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.activates = true
            do {
                let relaunched = try await NSWorkspace.shared.openApplication(
                    at: Bundle.main.bundleURL, configuration: configuration)
                guard relaunched.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    throw NSError(domain: "SecVisual.Restart", code: 1)
                }
                NSApp.terminate(nil)
            } catch {
                logError("Relaunch failed", error)
                status = "Automatic relaunch failed. Choose Quit Now, then reopen this copy of SecVisual Host."
            }
        }
    }

    func quitForManualRestart() {
        guard permissionRestartRequested else { return }
        Task {
            while stopping { try? await Task.sleep(for: .milliseconds(50)) }
            NSApp.terminate(nil)
        }
    }

    func retryAdvertise() {
        guard !paired else { return }
        listener?.cancel()
        listener = nil
        listenerReady = false
        pairingCode = nil
        code = nil
        status = "Retrying Bonjour…"
        advertise()
    }

    private func advertise() {
        guard listener == nil else { return }
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let listener = try NWListener(using: NWParameters(tls: nil, tcp: tcp))
            listener.service = NWListener.Service(name: ProcessInfo.processInfo.hostName, type: "_secvisual._tcp")
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, self.listener === listener else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        RuntimeTrace.event(.hostListenerReady)
                        self.listenerReady = true
                        self.bonjourPermissionStatus = "Bonjour is ready. Confirm that your iPad can find this Mac."
                        if !self.paired && !self.permissionGateVisible { self.rotatePairingCode() }
                    case .failed(let error):
                        RuntimeTrace.event(.hostListenerFailed)
                        self.logError("Bonjour failed", error)
                        self.listenerReady = false
                        self.bonjourPermissionStatus = "Bonjour failed. Check Local Network access in System Settings."
                        self.code = nil
                        self.pairingCode = nil
                        self.status = "Bonjour failed to start."
                        listener?.cancel()
                        self.listener = nil
                    case .waiting(let error):
                        RuntimeTrace.event(.hostListenerWaiting)
                        self.logError("Bonjour waiting", error)
                        self.listenerReady = false
                        self.bonjourPermissionStatus = "Bonjour is waiting for the network or Local Network access."
                        self.code = nil
                        self.status = "Bonjour is waiting for the network."
                    default: break
                    }
                }
            }
            self.listener = listener
            listener.start(queue: DispatchQueue(label: "SecVisual.Listener"))
        } catch {
            logError("Bonjour setup failed", error)
            status = "Could not start Bonjour."
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listenerReady, !permissionGateVisible, !paired, link == nil, Date() >= acceptingAfter,
              let pairingCode, !pairingCode.isExpired() else {
            connection.cancel()
            return
        }
        let link = SecureLink(connection: connection, role: .host, pairingCode: pairingCode.value)
        RuntimeTrace.event(.hostAccepted, session: link.diagnosticID)
        self.link = link
        status = "The device is authenticating its code…"
        link.onReady = { [weak self, weak link] in
            Task { @MainActor in
                guard let self, self.link === link else { return }
                guard let code = self.pairingCode, !code.isExpired() else {
                    self.disconnect(reason: "The code expired. Enter the new code.")
                    return
                }
                self.paired = true
                RuntimeTrace.event(.hostPaired, session: link?.diagnosticID ?? "none")
                self.code = nil
                self.pairingCode = nil
                self.status = "Paired. Choose a mode on your Mac."
            }
        }
        link.onMessage = { [weak self, weak link] data in
            Task { @MainActor in
                guard let self, self.link === link, let kind = data.first else { return }
                if kind == Packet.input.rawValue, self.running {
                    self.input?.handle(Data(data.dropFirst()))
                } else if kind == Packet.control.rawValue,
                          let message = try? JSONDecoder().decode(SessionControl.self, from: Data(data.dropFirst())) {
                    if message.kind == .device {
                        self.deviceName = message.deviceName ?? "Device"
                        self.deviceType = message.deviceType ?? "iPhone/iPad"
                        self.loadPreset()
                    } else if message.kind == .stopped {
                        self.handleStoppedFromReceiver(message)
                    }
                }
            }
        }
        link.onClose = { [weak self, weak link] _ in
            Task { @MainActor in
                guard let self, self.link === link else { return }
                RuntimeTrace.event(.hostLinkClosed, session: link?.diagnosticID ?? "none")
                self.disconnect(reason: "Connection ended. Pair again with a new code.")
            }
        }
        link.start()
        Task { [weak self, weak link] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, self.link === link, !self.paired else { return }
            self.disconnect(reason: "Authentication timed out. Use a new code.")
        }
    }

    private func rotatePairingCode() {
        guard listenerReady, !paired else { return }
        var next = PairingCode()
        while next.value == lastPairingCodeValue { next = PairingCode() }
        lastPairingCodeValue = next.value
        pairingCode = next
        code = next.value
        status = "Mac ready. Choose this Mac on your iPhone or iPad and enter the code within two minutes."
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(PairingCode.lifetime))
            guard let self, self.pairingCode?.value == next.value,
                  self.pairingCode?.createdAt == next.createdAt, !self.paired else { return }
            self.link?.stop()
            self.link = nil
            RuntimeTrace.event(.hostCodeExpired)
            self.rotatePairingCode()
        }
    }

    private func sendControl(_ control: SessionControl) {
        guard let data = try? JSONEncoder().encode(control) else { return }
        observeControl?(control)
        link?.send(Data([Packet.control.rawValue]) + data)
    }

    func switchMode(_ mode: SessionMode) {
        guard paired else { return }
        Task {
            stopMode(offerDonation: false)
            while stopping { try? await Task.sleep(for: .milliseconds(50)) }
            guard paired else { return }
            lastStoppedMode = nil
            activeMode = mode
            sendControl(SessionControl(kind: .mode, mode: mode))
            start()
        }
    }

    func stopMode(offerDonation: Bool = true) {
        let oldMode = activeMode
        if let oldMode { lastStoppedMode = oldMode }
        if running { stop(offerDonation: offerDonation) }
        else {
            activeMode = nil
            if let oldMode { sendControl(SessionControl(kind: .stopped, mode: oldMode)) }
            finishActiveUse(offerDonation: offerDonation)
        }
    }

    func handleStoppedFromReceiver(_ message: SessionControl) {
        guard paired, message.kind == .stopped else { return }
        guard let currentMode = activeMode else {
            if message.mode != nil && message.mode == lastStoppedMode {
                sendControl(SessionControl(kind: .stopped, mode: lastStoppedMode))
            }
            return
        }
        guard message.mode == currentMode else { return }
        stopMode()
    }

    // The UI calls this only after pairing. The lifecycle test can exercise the display alone.
    func start() {
        guard !running, !stopping else { return }
        guard !paired || CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            status = "Seccond Screen needs Screen & System Audio Recording permission. Enable it in System Settings, then quit and reopen SecVisual Host."
            activeMode = nil
            sendControl(SessionControl(kind: .stopped))
            return
        }
        guard let created = createDisplay() else {
            status = "Could not create an extended display on this Mac."
            activeMode = nil
            sendControl(SessionControl(kind: .stopped))
            return
        }
        display = created
        displayID = SecVisualDisplayID(created)
        input = InputInjector(displayID: displayID)
        running = true
        status = "Extended display created. Starting capture…"
        guard paired, let link else { return }
        let capture = VideoCapture(displayID: displayID, preset: preset) { packet, completion in
            link.send(packet, completion: completion)
        }
        self.capture = capture
        captureStartTask = Task {
            do {
                try await capture.start()
                guard running, self.capture === capture else { return }
                RuntimeTrace.event(.hostCaptureStarted, session: link.diagnosticID)
                activeUsePending = true
                status = AXIsProcessTrusted() ? "Streaming the extended display." : "Streaming video. Accessibility permission is needed for input."
            } catch {
                if running, self.capture === capture {
                    let nsError = error as NSError
                    logError("Capture failed", error)
                    let message: String
                    if nsError.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain", nsError.code == -3801 {
                        RuntimeTrace.event(.hostCaptureFailed, session: link.diagnosticID, detail: .capturePermission)
                        message = "This SecVisual Host does not have screen recording permission. Check Screen & System Audio Recording, then quit and reopen the Host."
                    } else {
                        RuntimeTrace.event(.hostCaptureFailed, session: link.diagnosticID, detail: .captureOther)
                        message = "Capture failed. Check screen recording permission and try again."
                    }
                    stop(reason: message)
                }
            }
        }
    }

    func stop(reason: String? = nil, offerDonation: Bool = true) {
        guard running else { return }
        let oldMode = activeMode
        if let oldMode { lastStoppedMode = oldMode }
        RuntimeTrace.event(.hostCaptureStopped, session: link?.diagnosticID ?? "none")
        running = false
        stopping = true
        activeMode = nil
        sendControl(SessionControl(kind: .stopped, mode: oldMode))
        status = "Stopping the stream and removing the extended display…"
        input?.releaseAll()
        input = nil
        let oldCapture = capture
        capture = nil
        let oldStartTask = captureStartTask
        captureStartTask = nil
        let oldDisplay = display
        display = nil
        Task {
            await oldStartTask?.value
            await oldCapture?.stop()
            if let oldDisplay { SecVisualReleaseDisplay(oldDisplay) }
            status = reason ?? "Stopped. The extended display was removed."
            stopping = false
            finishActiveUse(offerDonation: offerDonation)
        }
    }

    func disconnect(reason: String? = nil) {
        if running { stop(offerDonation: false) }
        else {
            input?.releaseAll(); input = nil
            finishActiveUse(offerDonation: false)
        }
        paired = false
        activeMode = nil
        lastStoppedMode = nil
        code = nil
        deviceName = "Device"
        deviceType = "iPhone/iPad"
        let old = link
        link = nil
        old?.stop()
        pairingCode = nil
        acceptingAfter = Date().addingTimeInterval(3)
        status = reason ?? "Disconnected. Creating a new code…"
        if !permissionGateVisible && !permissionRestartRequested { advertise() }
        if listenerReady && !permissionGateVisible && !permissionRestartRequested {
            Task {
                try? await Task.sleep(for: .seconds(3))
                guard !paired, link == nil else { return }
                rotatePairingCode()
                if let reason { status = reason }
            }
        }
    }

    private var presetKey: String { "stream.\(deviceName).seccondScreen" }
    private func loadPreset() {
        preset = StreamPreset(rawValue: UserDefaults.standard.string(forKey: presetKey) ?? "") ?? .standard
    }
    func setPreset(_ value: StreamPreset) {
        preset = value
        UserDefaults.standard.set(value.rawValue, forKey: presetKey)
    }

    private func finishActiveUse(offerDonation: Bool) {
        guard activeUsePending else { return }
        activeUsePending = false
        if donationStore.completedUse(offerPrompt: offerDonation && paired &&
            !permissionGateVisible && !permissionRestartRequested) {
            donationPromptVisible = true
        }
    }

    func openDonationDetails() {
        let wasPromptVisible = donationPromptVisible
        donationPromptVisible = false
        if wasPromptVisible {
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                donationDetailsVisible = true
            }
        } else {
            donationDetailsVisible = true
        }
    }

    func deferDonation() {
        donationStore.deferPrompt()
        donationPromptVisible = false
    }

    func neverPromptDonation() {
        donationStore.neverPromptAgain()
        donationPromptVisible = false
    }
}
