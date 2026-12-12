import SwiftUI

struct HostDashboard: View {
    @ObservedObject var model: HostModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var codeSize: CGFloat = 56
    @State private var introStarted = false
    @State private var showIntro = true
    @State private var modeTapPending = false
    @State private var showSettings = false

    private var isAuthenticating: Bool { model.status.contains("authenticat") }
    private var isError: Bool {
        let status = model.status
        return status.contains("failed") || status.contains("Could not") ||
            status.contains("does not have") || status.contains("needs")
    }
    private var headline: String {
        let status = model.status
        if model.permissionGateVisible { return "Set Up SecVisual Permissions" }
        if model.stopping { return "Stopping display" }
        if status.contains("screen recording permission") || status.contains("Screen & System Audio Recording") { return "Screen recording permission needed" }
        if status.contains("Capture failed") || status.contains("Could not create") { return "Could not capture video" }
        if status.contains("Bonjour failed") || status.contains("Could not start Bonjour") { return "Could not connect" }
        if status.contains("Connection ended") { return "Disconnected" }
        if status.contains("Disconnected") { return "Disconnected" }
        if status.contains("code expired") || status.contains("old code expired") { return "Code expired" }
        if model.running {
            return status.contains("Starting capture") ? "Starting capture" : "Streaming video"
        }
        if isAuthenticating { return "Authenticating code" }
        if model.paired { return "Paired" }
        if model.code != nil { return "Ready to pair" }
        return "Starting"
    }
    private var detail: String {
        let status = model.status
        if model.permissionGateVisible { return "Check each permission before pairing with an iPad or iPhone." }
        if status.contains("screen recording permission") || status.contains("Screen & System Audio Recording") {
            return "Enable Screen & System Audio Recording for SecVisual Host, then quit and reopen it."
        }
        if status.contains("Capture failed") || status.contains("Could not create") {
            return "Stop the session and try again. If it fails again, check screen recording permission."
        }
        if status.contains("Bonjour failed") || status.contains("Could not start Bonjour") || status.contains("Bonjour is waiting") {
            return "Check Local Network access on your Mac, then retry Bonjour."
        }
        if status.contains("Connection ended") { return "Open Receiver and pair again with a new code." }
        if status.contains("Disconnected") { return "Open Receiver and pair again with a new code." }
        if status.contains("code expired") || status.contains("old code expired") {
            return "Enter the new code shown on your Mac."
        }
        if model.running {
            return status.contains("Accessibility permission")
                ? "Video is streaming. Enable Accessibility for touch and keyboard input."
                : "Seccond Screen is running in this local preview."
        }
        if isAuthenticating { return "Waiting for the device to finish authentication." }
        if model.paired { return "Choose a mode on your Mac to continue." }
        if model.code != nil { return "Choose this Mac on your iPhone or iPad, then enter the code below." }
        return "Preparing the Local Network connection."
    }

    var body: some View {
        ZStack {
            SVStyle.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    statusPanel
                    if model.permissionGateVisible {
                        permissionContent
                    } else if model.paired {
                        pairedContent
                    } else {
                        pairingContent
                    }
                    Text("SecVisual is an experimental local preview.")
                        .font(.caption)
                        .foregroundStyle(SVStyle.muted)
                        .accessibilityIdentifier("verificationNote")
                }
                .padding(30)
                .frame(maxWidth: 790)
                .frame(maxWidth: .infinity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.paired)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.activeMode)
            if showIntro {
                SVBrandIntro()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .frame(minWidth: 600, minHeight: 620)
        .preferredColorScheme(.dark)
        .onAppear {
            guard !introStarted else { return }
            introStarted = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 1550))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    showIntro = false
                }
                model.finishIntro()
            }
        }
        .onChange(of: model.activeMode) { _, _ in modeTapPending = false }
        .sheet(isPresented: $model.donationPromptVisible) {
            DonationPromptView(donate: model.openDonationDetails,
                               later: model.deferDonation,
                               never: model.neverPromptDonation)
        }
        .sheet(isPresented: $model.donationDetailsVisible) {
            DonationDetailsView(close: { model.donationDetailsVisible = false })
        }
        .accessibilityIdentifier(showIntro ? "secVisualIntro" : "hostDashboard")
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image("BrandArtwork")
                .resizable()
                .scaledToFit()
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("SecVisual")
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .foregroundStyle(.white)
                Text("MAC HOST")
                    .font(.caption.weight(.semibold))
                    .tracking(2.5)
                    .foregroundStyle(SVStyle.muted)
            }
            Spacer()
            Circle()
                .fill(model.paired ? SVStyle.accent : model.code != nil ? .green : SVStyle.muted)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
        }
    }

    private var permissionContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("REQUIRED PERMISSIONS").font(.caption.weight(.semibold))
                .tracking(2).foregroundStyle(SVStyle.muted)
            VStack(alignment: .leading, spacing: 5) {
                Text("Screen & System Audio Recording").font(.headline)
                Text(model.screenRecordingGranted ? "Granted · enables capture of the extended display." :
                    "Not granted · required to send the extended display to your iPad or iPhone.")
                    .font(.subheadline).foregroundStyle(SVStyle.muted)
                if !model.screenRecordingGranted {
                    Button("Request Screen Recording Access") { model.requestScreenRecording() }
                        .accessibilityIdentifier("requestScreenRecordingButton")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Accessibility").font(.headline)
                Text(model.accessibilityGranted ? "Granted · enables touch and keyboard control of the Mac." :
                    model.accessibilityPromptPending ? "Waiting for permission in System Settings. Choose Check Again after enabling it." :
                    "Not granted · required for touch and keyboard control of the Mac.")
                    .font(.subheadline).foregroundStyle(SVStyle.muted)
                if !model.accessibilityGranted {
                    Button("Request Accessibility Access") { model.requestAccessibility() }
                        .accessibilityIdentifier("requestAccessibilityButton")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Local Network / Bonjour").font(.headline)
                Text(model.bonjourPermissionStatus).font(.subheadline).foregroundStyle(SVStyle.muted)
                Text("macOS may ask for Local Network access when SecVisual starts Bonjour.")
                    .font(.caption).foregroundStyle(SVStyle.muted)
                if !model.listenerReady {
                    Button("Check Local Network / Bonjour") { model.beginBonjourPermissionCheck() }
                        .accessibilityIdentifier("checkBonjourButton")
                }
            }
            HStack {
                Button("Open System Settings") { model.openSystemSettings() }
                Button("Check Again") { model.refreshPermissions() }
                    .accessibilityIdentifier("refreshPermissionsButton")
            }
            Button("Finish and Restart") { model.completePermissionSetup() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.screenRecordingGranted || !model.accessibilityGranted ||
                          !model.listenerReady || model.permissionRestartRequested)
                .accessibilityIdentifier("completePermissionsButton")
            if model.permissionRestartRequested {
                Text(model.status).font(.subheadline).foregroundStyle(SVStyle.muted)
                Button("Quit Now") { model.quitForManualRestart() }
                    .accessibilityIdentifier("manualRestartButton")
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
        .accessibilityIdentifier("hostPermissionGate")
    }

    private var statusPanel: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: isError ? "exclamationmark.circle" :
                    model.running ? "display" : model.paired ? "checkmark.circle" : "circle.dotted")
                .font(.title3)
                .foregroundStyle(isError ? Color.orange : SVStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(.white)
                    .accessibilityIdentifier("hostStatus")
                Text(detail).font(.subheadline).foregroundStyle(SVStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
    }

    private var pairingContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("PAIRING").font(.caption.weight(.semibold)).tracking(2)
                .foregroundStyle(SVStyle.muted)
            if let code = model.code {
                VStack(alignment: .leading, spacing: 11) {
                    Text(String(code.prefix(3)) + " " + String(code.suffix(3)))
                        .font(.system(size: codeSize, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .tracking(5)
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                        .accessibilityLabel("Pairing code " + code)
                        .accessibilityIdentifier("hostPairingCode")
                    Text("This code is valid for two minutes and for this session only.")
                        .font(.subheadline)
                        .foregroundStyle(SVStyle.muted)
                }
            } else {
                ProgressView().tint(SVStyle.accent)
                    .accessibilityLabel("Preparing pairing code")
            }
            if model.code == nil && !isAuthenticating {
                Button("Retry Bonjour") { model.retryAdvertise() }
                    .buttonStyle(.borderedProminent)
                    .tint(SVStyle.accent)
                    .accessibilityIdentifier("retryBonjourButton")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
    }

    private var pairedContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("CONNECTED DEVICE")
                        .font(.caption.weight(.semibold)).tracking(2)
                        .foregroundStyle(SVStyle.muted)
                    Text(model.deviceName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(model.deviceType).font(.caption).foregroundStyle(SVStyle.muted)
                }
                Spacer()
                Button("Disconnect") { model.disconnect() }
                    .buttonStyle(.bordered)
                    .disabled(model.stopping)
                    .accessibilityIdentifier("hostDisconnectButton")
            }
            .svPanel()

            VStack(alignment: .leading, spacing: 13) {
                Text("EXTENDED DISPLAY")
                    .font(.caption.weight(.semibold)).tracking(2)
                    .foregroundStyle(SVStyle.muted)
                HStack(spacing: 12) {
                    modeCard(.seccondScreen, icon: "rectangle.on.rectangle", subtitle: model.running ? "Running" : "Try on a device")
                    Button("Settings") { showSettings.toggle() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("openSettingsButton")
                }
            }
            if model.activeMode == .seccondScreen || model.running || model.stopping {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Seccond Screen").font(.headline).foregroundStyle(.white)
                    Text("The extended display uses a private API in this local preview.")
                        .font(.subheadline).foregroundStyle(SVStyle.muted)
                    Button(model.stopping ? "Stopping…" : "Stop Safely") { model.stop() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(model.stopping || !model.running)
                        .accessibilityIdentifier("stopScreenButton")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .svPanel()
            }
            if showSettings {
                SettingsView(model: model)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .svPanel()
            }
        }
    }

    private func modeCard(_ mode: SessionMode, icon: String, subtitle: String) -> some View {
        return Button {
            guard !modeTapPending else { return }
            modeTapPending = true
            model.switchMode(mode)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(SVStyle.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.displayName).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                    Text(subtitle).font(.caption).foregroundStyle(SVStyle.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 77, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 17).fill(SVStyle.raised))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(SVStyle.line))
        }
        .buttonStyle(SVPressStyle())
        .disabled(model.stopping || modeTapPending || model.activeMode == mode)
        .accessibilityLabel(mode.displayName + ", " + subtitle)
        .accessibilityIdentifier("mode" + String(describing: mode))
    }
}
