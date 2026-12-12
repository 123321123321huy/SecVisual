import SwiftUI

enum SVStyle {
    static let ink = Color(red: 0.055, green: 0.067, blue: 0.086)
    static let panel = Color(red: 0.105, green: 0.122, blue: 0.15)
    static let raised = Color(red: 0.15, green: 0.17, blue: 0.20)
    static let accent = Color(red: 0.45, green: 0.76, blue: 0.98)
    static let muted = Color(red: 0.67, green: 0.72, blue: 0.78)
    static let line = Color.white.opacity(0.12)
}

struct SVPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(SVStyle.panel)
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(SVStyle.line, lineWidth: 1)
                    }
            )
    }
}

extension View {
    func svPanel() -> some View { modifier(SVPanel()) }
}

struct SVPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .brightness(hovering ? 0.06 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
            .onHover { hovering = $0 }
    }
}

struct SVBrandIntro: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            SVStyle.ink.ignoresSafeArea()
            VStack(spacing: 24) {
                Image("BrandArtwork")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 148, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: 31, style: .continuous))
                    .shadow(color: SVStyle.accent.opacity(0.16), radius: 28, y: 12)
                    .scaleEffect(reduceMotion || appeared ? 1 : 0.88)
                    .opacity(reduceMotion || appeared ? 1 : 0)
                VStack(spacing: 7) {
                    Text("SecVisual")
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("A new screen space")
                        .font(.subheadline)
                        .foregroundStyle(SVStyle.muted)
                }
                .offset(y: reduceMotion || appeared ? 0 : 12)
                .opacity(reduceMotion || appeared ? 1 : 0)
            }
            .accessibilityElement(children: .combine)
        }
        .onAppear {
            if reduceMotion { appeared = true }
            else {
                withAnimation(.easeOut(duration: 0.65)) { appeared = true }
            }
        }
    }
}
