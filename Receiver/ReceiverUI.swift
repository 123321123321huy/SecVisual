import Network
import SwiftUI

struct ReceiverDashboard: View {
    @ObservedObject var model: ReceiverModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var introStarted = false
    @State private var showIntro = true

    private var streaming: Bool { model.ready && model.mode == .seccondScreen }
    private var statusTitle: String {
        if model.connecting { return "Connecting" }
        if model.stoppingMode { return "Stopping mode" }
        if streaming { return model.frameCount > 0 ? "Receiving video" : "Waiting for video" }
        if model.ready { return "Paired" }
        if model.status.contains("invalid or expired") || model.status.contains("Pairing timed out") {
            return "Pairing failed"
        }
        if model.status.contains("Connection lost") { return "Disconnected" }
        if model.status.contains("Disconnected") { return "Disconnected" }
        if model.status.contains("Could not find") || model.status.contains("Waiting for Local Network") {
            return "Could not find a Mac"
        }
        if model.hosts.isEmpty { return "Searching for Macs" }
        if model.selectedEndpoint != nil { return "Enter pairing code" }
        return "Choose a Mac"
    }
    private var statusDetail: String {
        if model.connecting { return "Authenticating the code with your Mac…" }
        if model.stoppingMode { return "Waiting for the Mac to stop the stream and return to the mode menu." }
        if streaming {
            return model.frameCount > 0
                ? "The extended display is visible."
                : "The Mac selected Seccond Screen. Waiting for the first frame."
        }
        if model.ready { return "Choose a mode on your Mac to continue." }
        if statusTitle == "Pairing failed" {
            return "Check the new code on your Mac and try again."
        }
        if statusTitle == "Disconnected" { return "Choose your Mac and enter a new code to pair again." }
        if statusTitle == "Could not find a Mac" {
            return "Check Wi-Fi, Local Network access, and the Host status on your Mac."
        }
        if model.hosts.isEmpty {
            return "Open SecVisual on your Mac and check that both devices use the same Wi-Fi network."
        }
        return "Choose your Mac and enter the six-digit code shown there."
    }

    var body: some View {
        ZStack {
            SVStyle.ink.ignoresSafeArea()
            if streaming {
                DisplayView(renderer: model.renderer, send: model.sendInput)
                    .ignoresSafeArea()
                streamingControls
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        statusCard
                        if model.ready { waitingCard }
                        else { discoveryCard }
                    }
                    .frame(maxWidth: 660)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.ready)
            }
            if showIntro {
                SVBrandIntro()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !introStarted else { return }
            introStarted = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 1550))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    showIntro = false
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image("BrandArtwork")
                .resizable()
                .scaledToFit()
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("SecVisual")
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .foregroundStyle(.white)
                Text("RECEIVER").font(.caption2.weight(.semibold))
                    .tracking(2).foregroundStyle(SVStyle.muted)
            }
            Spacer()
            if model.ready || model.connecting {
                if model.ready && model.mode != nil {
                    Button(model.stoppingMode ? "Stopping…" : "Stop Mode") { model.stopMode() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.stoppingMode)
                        .accessibilityLabel("Stop mode and stay paired")
                        .accessibilityIdentifier("receiverStopModeButton")
                }
                Button("Disconnect") { model.disconnect() }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Disconnect")
                    .accessibilityIdentifier("receiverDisconnectButton")
            }
        }
    }

    private var statusCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.ready ? "checkmark.circle" :
                model.connecting ? "circle.dotted" : "wifi")
                .foregroundStyle(SVStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(statusTitle).font(.headline).foregroundStyle(.white)
                    .accessibilityIdentifier("receiverStatus")
                Text(statusDetail).font(.subheadline)
                    .foregroundStyle(SVStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if model.connecting { ProgressView().tint(SVStyle.accent) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
    }

    private var discoveryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("MACS ON YOUR NETWORK").font(.caption.weight(.semibold))
                    .tracking(2).foregroundStyle(SVStyle.muted)
                Spacer()
                Text("\(model.hosts.count)").font(.caption.monospacedDigit())
                    .foregroundStyle(SVStyle.muted)
            }
            if model.hosts.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "desktopcomputer")
                        .font(.title2).foregroundStyle(SVStyle.accent)
                        .accessibilityHidden(true)
                    Text("No Macs found")
                        .font(.subheadline).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                .accessibilityIdentifier("emptyMacState")
            } else {
                ForEach(Array(model.hosts.enumerated()), id: \.offset) { index, host in
                    let selected = model.selectedEndpoint == host.endpoint
                    Button {
                        model.selectedEndpoint = host.endpoint
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer")
                                .foregroundStyle(SVStyle.accent)
                                .accessibilityHidden(true)
                            Text(hostName(host))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(SVStyle.accent)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 15)
                            .fill(selected ? SVStyle.accent.opacity(0.18) : SVStyle.raised))
                        .overlay(RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(selected ? SVStyle.accent : SVStyle.line))
                    }
                    .buttonStyle(SVPressStyle())
                    .disabled(model.connecting)
                    .accessibilityLabel("Choose a Mac: " + hostName(host))
                    .accessibilityIdentifier("macChoice\(index)")
                }
            }
            if model.selectedEndpoint != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PAIRING CODE").font(.caption.weight(.semibold))
                        .tracking(2).foregroundStyle(SVStyle.muted)
                    TextField("Six-digit code on your Mac", text: $model.enteredCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .onChange(of: model.enteredCode) { _, value in
                            let filtered = String(value.filter(\.isNumber).prefix(6))
                            if filtered != value { model.enteredCode = filtered }
                        }
                        .font(.title2.monospacedDigit())
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 13).fill(.white))
                        .foregroundStyle(SVStyle.ink)
                        .disabled(model.connecting)
                        .accessibilityIdentifier("pairingCodeField")
                    Button("Pair") { model.connect() }
                        .buttonStyle(.borderedProminent)
                        .tint(SVStyle.accent)
                        .disabled(model.enteredCode.count != 6 || model.connecting)
                        .accessibilityIdentifier("pairButton")
                }
            }
            Button("Search Again") { model.retryBrowse() }
                .buttonStyle(.bordered)
                .disabled(model.connecting)
                .accessibilityIdentifier("retryBrowseButton")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
    }

    private var waitingCard: some View {
        HStack(spacing: 17) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.title2)
                .foregroundStyle(SVStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Waiting for your Mac to start Seccond Screen")
                    .font(.headline).foregroundStyle(.white)
                Text("When Seccond Screen starts, video will appear here.")
                    .font(.subheadline).foregroundStyle(SVStyle.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .svPanel()
    }

    private var streamingControls: some View {
        VStack {
            HStack {
                Label(statusTitle, systemImage: "display")
                    .font(.caption.weight(.semibold))
                    .padding(10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("streamStatus")
                Spacer()
                Button(model.stoppingMode ? "Stopping…" : "Stop Mode") { model.stopMode() }
                    .font(.caption.weight(.semibold))
                    .padding(10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(SVPressStyle())
                    .disabled(model.stoppingMode)
                    .accessibilityLabel("Stop mode and stay paired")
                    .accessibilityIdentifier("receiverStopModeButton")
                Button("Disconnect") { model.disconnect() }
                    .font(.caption.weight(.semibold))
                    .padding(10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(SVPressStyle())
                    .accessibilityLabel("Disconnect")
                    .accessibilityIdentifier("receiverDisconnectButton")
            }
            .padding(12)
            Spacer()
        }
    }

    private func hostName(_ host: NWBrowser.Result) -> String {
        if case let .service(name, _, _, _) = host.endpoint { return name }
        return "Mac SecVisual"
    }
}
