import SwiftUI

/// Thin segmented progress bar across the top of onboarding.
struct SetupProgressBar: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index <= current ? FlowTheme.ink : Color.black.opacity(0.08))
                    .frame(height: 3)
            }
        }
        .animation(.easeOut(duration: 0.2), value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(total)")
    }
}

/// Black pill for primary actions, quiet text button for secondary ones.
struct FlowSetupButtonStyle: ButtonStyle {
    var isPrimary = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, isPrimary ? 18 : 10)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(isPrimary ? FlowTheme.ink.opacity(configuration.isPressed ? 0.8 : 1) : Color.clear)
            )
            .foregroundStyle(isPrimary ? Color.white : FlowTheme.muted)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
    }
}

/// Right-hand panel in onboarding: a soft gradient with a mock document
/// being dictated into, plus a badge for the current step.
struct SetupIllustrationPanel: View {
    let symbol: String
    let caption: String

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.90, green: 0.87, blue: 0.99), Color(red: 0.97, green: 0.90, blue: 0.94)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 26) {
                Spacer()

                ZStack(alignment: .topTrailing) {
                    MockDocument()
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(FlowTheme.accent))
                        .shadow(color: FlowTheme.accent.opacity(0.35), radius: 10, y: 4)
                        .offset(x: 18, y: -18)
                        .id(symbol)
                        .transition(.scale.combined(with: .opacity))
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: symbol)

                Text(caption)
                    .font(FlowTheme.display(20))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(FlowTheme.ink)
                    .frame(maxWidth: 320)
                    .id(caption)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: caption)

                Spacer()

                SetupDemoBar()
                    .padding(.bottom, 26)
            }
            .padding(30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

private struct MockDocument: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in
                    Circle().fill(color.opacity(0.55)).frame(width: 7, height: 7)
                }
            }
            .padding(.bottom, 4)
            Text("Hey team, quick update: the launch is moving to Thursday so design has time to finish the mockups.")
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                Text("Let me know if that works")
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.ink)
                BlinkingCaret()
            }
            RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.06)).frame(width: 180, height: 8)
            RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.06)).frame(width: 120, height: 8)
        }
        .padding(18)
        .frame(width: 300, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
        )
    }
}

private struct BlinkingCaret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
            Rectangle()
                .fill(FlowTheme.accent)
                .frame(width: 1.5, height: 15)
                .opacity(on ? 1 : 0)
                .padding(.leading, 1)
        }
    }
}

private struct SetupDemoBar: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let levels: [CGFloat] = (0..<FlowBarState.historyLength).map { i in
                let x = t * 2.1 - Double(i) * 0.5
                return CGFloat(0.2 + 0.6 * abs(sin(x) * cos(x * 0.41)))
            }
            FlowBarWaveform(levels: levels)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Capsule(style: .continuous).fill(Color.black))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
        }
    }
}
