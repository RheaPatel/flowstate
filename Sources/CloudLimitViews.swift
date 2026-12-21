import AppKit
import SwiftUI

/// Publishes the current cloud limit for the UI and clears it when it expires.
@MainActor
final class CloudLimitMonitor: ObservableObject {
    static let shared = CloudLimitMonitor()

    @Published private(set) var limit: CloudLimit?

    private var timer: Timer?
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: CloudLimitStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        let current = CloudLimitStore.shared.latestActiveLimit()
        let visible = current?.isWorthShowing == true ? current : nil
        if visible != limit { limit = visible }
        scheduleTimer(active: visible != nil)
    }

    private func scheduleTimer(active: Bool) {
        if !active {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        // Refresh often enough that "back in N min" stays current.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 5
    }

    static func openUpgradePage(for limit: CloudLimit) {
        guard let url = CloudProviderInfo.upgradeURL(forHost: limit.host) else { return }
        NSWorkspace.shared.open(url)
    }
}

enum LocalFallbackCopy {
    static func title(for limit: CloudLimit) -> String {
        let name = CloudProviderInfo.name(forHost: limit.host)
        switch limit.kind {
        case .rateLimited: return "\(name) limit reached"
        case .outOfCredits: return "\(name) is out of credits"
        }
    }

    static func detail(for limit: CloudLimit, localFallbackEnabled: Bool) -> String {
        var parts: [String] = []
        let speechReady = OnDeviceModels.speechStatus == .ready
        if localFallbackEnabled && speechReady {
            parts.append("Dictation is running on this Mac for now, so you can keep going.")
            if OnDeviceModels.cleanupStatus != .ready {
                parts.append("Text isn't polished until Apple Intelligence is on.")
            }
        } else {
            parts.append("Dictation may not work until then.")
        }
        switch limit.kind {
        case .rateLimited:
            parts.append(CloudLimitFormatter.backLine(for: limit) + ".")
        case .outOfCredits:
            parts.append("Add credits to switch back.")
        }
        return parts.joined(separator: " ")
    }

    static func upgradeLabel(for limit: CloudLimit) -> String {
        let name = CloudProviderInfo.name(forHost: limit.host)
        return limit.kind == .outOfCredits ? "Add \(name) credits" : "Upgrade \(name)"
    }
}

/// Banner shown at the top of Home while the cloud provider is limited.
struct CloudLimitBanner: View {
    @AppStorage("local_fallback_enabled") private var localFallbackEnabled = true
    @ObservedObject private var monitor = CloudLimitMonitor.shared

    var body: some View {
        if let limit = monitor.limit {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalFallbackCopy.title(for: limit))
                        .font(.system(size: 14, weight: .semibold))
                    Text(LocalFallbackCopy.detail(for: limit, localFallbackEnabled: localFallbackEnabled))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if CloudProviderInfo.upgradeURL(forHost: limit.host) != nil {
                    Button(LocalFallbackCopy.upgradeLabel(for: limit)) {
                        CloudLimitMonitor.openUpgradePage(for: limit)
                    }
                    .fixedSize()
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.96, blue: 0.88))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(red: 0.93, green: 0.80, blue: 0.55), lineWidth: 1)
            )
        }
    }
}

/// Settings card content for the on-device fallback.
struct LocalFallbackSettingsSection: View {
    @AppStorage("local_fallback_enabled") private var localFallbackEnabled = true
    @ObservedObject private var monitor = CloudLimitMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Switch to on-device models when Groq runs out", isOn: $localFallbackEnabled)

            Text("When your provider hits its rate limit or runs out of credits, \(AppName.displayName) transcribes and tidies up your dictation with Apple's built-in models instead. Nothing leaves your Mac, and it switches back once the provider is available.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            statusRow("Speech", status: OnDeviceModels.speechStatus, readyText: "Ready")
            statusRow("Text cleanup", status: OnDeviceModels.cleanupStatus, readyText: "Ready (Apple Intelligence)")

            if let limit = monitor.limit {
                Divider()
                HStack(spacing: 8) {
                    Text("\(LocalFallbackCopy.title(for: limit)). \(limit.kind == .rateLimited ? CloudLimitFormatter.backLine(for: limit) + "." : "Add credits to switch back.")")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    if CloudProviderInfo.upgradeURL(forHost: limit.host) != nil {
                        Button(LocalFallbackCopy.upgradeLabel(for: limit)) {
                            CloudLimitMonitor.openUpgradePage(for: limit)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func statusRow(_ label: String, status: OnDeviceModels.Status, readyText: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: status == .ready ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(status == .ready ? Color.green : Color.secondary)
            Text(label).font(.caption.weight(.semibold))
            Text(statusText(status, readyText: readyText))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusText(_ status: OnDeviceModels.Status, readyText: String) -> String {
        switch status {
        case .ready: return readyText
        case .needsNewerMacOS: return "Needs macOS 26 or later."
        case .appleIntelligenceOff: return "Turn on Apple Intelligence in System Settings to polish text on-device. Until then the raw transcript is pasted."
        case .modelDownloading: return "Apple Intelligence is still downloading its model."
        case .deviceNotEligible: return "Not supported on this Mac."
        }
    }
}
