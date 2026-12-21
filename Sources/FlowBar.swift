import AppKit
import SwiftUI

// MARK: - Preferences

/// Which recording indicator to use, stored in UserDefaults.
///
/// - `flow_bar` (default): a small floating pill at the bottom of the screen
///   that is always there, grows when you hover it, and comes alive with a
///   waveform while you dictate.
/// - `menu_bar`: the original FreeFlow notch / drop-down overlay.
enum OverlayStylePreference {
    static let storageKey = "overlay_style"
    static let flowBar = "flow_bar"
    static let menuBar = "menu_bar"

    static let alwaysVisibleKey = "flow_bar_always_visible"

    static var usesFlowBar: Bool {
        UserDefaults.standard.string(forKey: storageKey) != menuBar
    }

    static var flowBarAlwaysVisible: Bool {
        (UserDefaults.standard.object(forKey: alwaysVisibleKey) as? Bool) ?? true
    }
}

/// Words shown in the idle tooltip, e.g. "Click or hold" + "fn" + "to start dictating".
struct FlowBarHint: Equatable {
    var prefix: String
    var key: String
    var suffix: String

    static let `default` = FlowBarHint(prefix: "Click or hold", key: "fn", suffix: "to start dictating")
}

// MARK: - Facade

/// Routes recording-indicator calls from `AppState` to the Flow bar or to the
/// legacy menu-bar overlay, depending on the user's choice.
final class RecordingOverlayManager {
    private let notch = NotchOverlayManager()
    private let flowBar = FlowBarManager()
    private var idleBarRequested = false
    private var defaultsObserver: NSObjectProtocol?

    var onStopButtonPressed: (() -> Void)?
    var onCancelButtonPressed: (() -> Void)?
    var onUpdateOverlayPressed: (() -> Void)?
    var onFlowBarActivated: (() -> Void)?
    var hintProvider: (() -> FlowBarHint)?

    init() {
        notch.onStopButtonPressed = { [weak self] in self?.onStopButtonPressed?() }
        notch.onUpdateOverlayPressed = { [weak self] in self?.onUpdateOverlayPressed?() }
        flowBar.onStop = { [weak self] in self?.onStopButtonPressed?() }
        flowBar.onCancel = { [weak self] in self?.onCancelButtonPressed?() }
        flowBar.onActivate = { [weak self] in self?.onFlowBarActivated?() }
        flowBar.onUpdatePressed = { [weak self] in self?.onUpdateOverlayPressed?() }
        flowBar.hintProvider = { [weak self] in self?.hintProvider?() ?? .default }

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyIdleBarPreference()
        }
    }

    deinit {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
    }

    private var usesFlowBar: Bool { OverlayStylePreference.usesFlowBar }

    /// Turn the resting Flow bar on once onboarding is finished.
    func setIdleBarEnabled(_ enabled: Bool) {
        DispatchQueue.main.async {
            self.idleBarRequested = enabled
            self.applyIdleBarPreference()
        }
    }

    private func applyIdleBarPreference() {
        let wantsIdle = idleBarRequested && usesFlowBar && OverlayStylePreference.flowBarAlwaysVisible
        flowBar.setIdleEnabled(wantsIdle)
    }

    func showInitializing(mode: RecordingTriggerMode = .hold, isCommandMode: Bool = false) {
        if usesFlowBar {
            flowBar.showInitializing(mode: mode, isCommandMode: isCommandMode)
        } else {
            notch.showInitializing(mode: mode, isCommandMode: isCommandMode)
        }
    }

    func showRecording(
        mode: RecordingTriggerMode = .hold,
        isCommandMode: Bool = false,
        startedAt: ContinuousClock.Instant = .now,
        showsRecordingTimer: Bool
    ) {
        if usesFlowBar {
            flowBar.showRecording(mode: mode, isCommandMode: isCommandMode, startedAt: startedAt, showsTimer: showsRecordingTimer)
        } else {
            notch.showRecording(mode: mode, isCommandMode: isCommandMode, startedAt: startedAt, showsRecordingTimer: showsRecordingTimer)
        }
    }

    func transitionToRecording(
        mode: RecordingTriggerMode = .hold,
        isCommandMode: Bool = false,
        startedAt: ContinuousClock.Instant = .now,
        showsRecordingTimer: Bool
    ) {
        if usesFlowBar {
            flowBar.showRecording(mode: mode, isCommandMode: isCommandMode, startedAt: startedAt, showsTimer: showsRecordingTimer)
        } else {
            notch.transitionToRecording(mode: mode, isCommandMode: isCommandMode, startedAt: startedAt, showsRecordingTimer: showsRecordingTimer)
        }
    }

    func setRecordingTriggerMode(_ mode: RecordingTriggerMode, animated: Bool) {
        if usesFlowBar {
            flowBar.setTriggerMode(mode)
        } else {
            notch.setRecordingTriggerMode(mode, animated: animated)
        }
    }

    func updateAudioLevel(_ level: Float) {
        if usesFlowBar {
            flowBar.updateAudioLevel(level)
        } else {
            notch.updateAudioLevel(level)
        }
    }

    func showTranscribing() {
        if usesFlowBar { flowBar.showTranscribing() } else { notch.showTranscribing() }
    }

    func showFailureIndicator() {
        if usesFlowBar { flowBar.showError(nil) } else { notch.showFailureIndicator() }
    }

    func showError(_ message: String) {
        if usesFlowBar { flowBar.showError(message) } else { notch.showError(message) }
    }

    func showUpdateAvailable(version: String) {
        if usesFlowBar { flowBar.showUpdateAvailable(version: version) } else { notch.showUpdateAvailable(version: version) }
    }

    func showNotice(_ text: String) {
        if usesFlowBar { flowBar.showNotice(text) } else { notch.showError(text) }
    }

    func dismiss() {
        // Always clear both so switching styles mid-session never strands one.
        notch.dismiss()
        flowBar.dismiss()
    }
}

// MARK: - State

final class FlowBarState: ObservableObject {
    enum Phase: Equatable {
        case hidden
        case idle
        case initializing
        case recording
        case transcribing
        case error(String?)
        case updateAvailable
        /// A short informational message, e.g. that dictation ran on-device.
        case notice(String)
    }

    static let historyLength = 8

    @Published var phase: Phase = .hidden
    @Published var triggerMode: RecordingTriggerMode = .hold
    @Published var isCommandMode = false
    @Published var isHovered = false
    @Published var levels: [CGFloat] = Array(repeating: 0, count: FlowBarState.historyLength)
    @Published var recordingStartedAt: ContinuousClock.Instant?
    @Published var showsTimer = false
    @Published var hint: FlowBarHint = .default

    var pillSize: CGSize {
        switch phase {
        case .hidden:
            return CGSize(width: 36, height: 6)
        case .idle:
            return isHovered ? CGSize(width: 96, height: 28) : CGSize(width: 46, height: 10)
        case .initializing, .transcribing:
            return CGSize(width: 96, height: 32)
        case .recording:
            var width: CGFloat = triggerMode == .toggle ? 172 : 118
            if isCommandMode { width += 24 }
            if showsTimer { width += 40 }
            return CGSize(width: width, height: 34)
        case .error:
            return CGSize(width: 96, height: 32)
        case .updateAvailable:
            return CGSize(width: 172, height: 32)
        case .notice(let text):
            return CGSize(width: min(440, 44 + CGFloat(text.count) * 6.6), height: 32)
        }
    }

    /// True when clicks should land on the pill instead of passing through.
    var acceptsClicks: Bool {
        switch phase {
        case .idle, .updateAvailable: return true
        case .recording: return triggerMode == .toggle
        default: return false
        }
    }
}

// MARK: - Manager

final class FlowBarManager {
    static let panelSize = CGSize(width: 460, height: 140)
    static let bottomInset: CGFloat = 10

    let state = FlowBarState()
    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onActivate: (() -> Void)?
    var onUpdatePressed: (() -> Void)?
    var hintProvider: (() -> FlowBarHint)?

    private var panel: NSPanel?
    private var mouseTimer: Timer?
    private var idleEnabled = false
    private var errorToken: UUID?
    private var hideWorkItem: DispatchWorkItem?

    // MARK: Public API (always call from any thread)

    func setIdleEnabled(_ enabled: Bool) {
        onMain {
            guard self.idleEnabled != enabled else { return }
            self.idleEnabled = enabled
            if self.state.phase == .idle || self.state.phase == .hidden {
                self.returnToRest()
            }
        }
    }

    func showInitializing(mode: RecordingTriggerMode, isCommandMode: Bool) {
        onMain {
            self.state.triggerMode = mode
            self.state.isCommandMode = isCommandMode
            self.state.recordingStartedAt = nil
            self.state.showsTimer = false
            self.present(.initializing)
        }
    }

    func showRecording(mode: RecordingTriggerMode, isCommandMode: Bool, startedAt: ContinuousClock.Instant, showsTimer: Bool) {
        onMain {
            self.state.triggerMode = mode
            self.state.isCommandMode = isCommandMode
            self.state.recordingStartedAt = startedAt
            self.state.showsTimer = showsTimer
            self.state.levels = Array(repeating: 0, count: FlowBarState.historyLength)
            self.present(.recording)
        }
    }

    func setTriggerMode(_ mode: RecordingTriggerMode) {
        onMain {
            self.state.triggerMode = mode
            self.updateMouseHandling()
        }
    }

    func updateAudioLevel(_ level: Float) {
        onMain {
            guard self.state.phase == .recording else { return }
            var levels = self.state.levels
            levels.removeFirst()
            levels.append(CGFloat(min(max(level, 0), 1)))
            self.state.levels = levels
        }
    }

    func showTranscribing() {
        onMain { self.present(.transcribing) }
    }

    func showError(_ message: String?) {
        onMain {
            let token = UUID()
            self.errorToken = token
            self.present(.error(message))
            DispatchQueue.main.asyncAfter(deadline: .now() + (message == nil ? 1.6 : 5.0)) { [weak self] in
                guard let self, self.errorToken == token, case .error = self.state.phase else { return }
                self.returnToRest()
            }
        }
    }

    func showUpdateAvailable(version _: String) {
        onMain { self.present(.updateAvailable) }
    }

    func showNotice(_ text: String) {
        onMain { self.present(.notice(text)) }
    }

    func dismiss() {
        onMain {
            guard self.state.phase != .hidden, self.state.phase != .idle else { return }
            self.returnToRest()
        }
    }

    // MARK: Internals

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func returnToRest() {
        errorToken = nil
        if idleEnabled {
            present(.idle)
        } else {
            hide()
        }
    }

    private func present(_ phase: FlowBarState.Phase) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        if let hint = hintProvider?() { state.hint = hint }
        if phase != .idle { state.isHovered = false }
        let panel = ensurePanel()
        reposition(panel)
        panel.orderFrontRegardless()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            state.phase = phase
        }
        startMouseTracking()
        updateMouseHandling()
    }

    private func hide() {
        guard let panel else {
            state.phase = .hidden
            return
        }
        withAnimation(.easeOut(duration: 0.18)) {
            state.phase = .hidden
        }
        stopMouseTracking()
        panel.ignoresMouseEvents = true
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.phase == .hidden else { return }
            self.panel?.orderOut(nil)
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = Self.panelSize
        let panel = FlowBarPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let root = FlowBarView(
            state: state,
            onActivate: { [weak self] in self?.onActivate?() },
            onStop: { [weak self] in self?.onStop?() },
            onCancel: { [weak self] in self?.onCancel?() },
            onUpdate: { [weak self] in self?.onUpdatePressed?() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    /// Same display-selection rules as the menu-bar overlay (`overlay_display_id`).
    private var targetScreen: NSScreen? {
        let savedID = UserDefaults.standard.integer(forKey: "overlay_display_id")
        switch savedID {
        case 0:
            return NSScreen.main ?? NSScreen.screens.first
        case -1:
            return NSScreen.screens.first ?? NSScreen.main
        default:
            return NSScreen.screens.first(where: { Int($0.displayID ?? 0) == savedID })
                ?? NSScreen.screens.first ?? NSScreen.main
        }
    }

    private func reposition(_ panel: NSPanel) {
        guard let screen = targetScreen else { return }
        let size = Self.panelSize
        let visible = screen.visibleFrame
        let frame = NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + 2,
            width: size.width,
            height: size.height
        )
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: Hover + click-through

    private func startMouseTracking() {
        guard mouseTimer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.updateMouseHandling()
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
    }

    private func stopMouseTracking() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        if state.isHovered { state.isHovered = false }
    }

    /// The panel is mostly transparent, so it ignores the mouse except while
    /// the pointer is over the pill. That keeps everything behind it clickable.
    private func updateMouseHandling() {
        guard let panel else { return }
        if state.phase == .idle { reposition(panel) }

        let pointer = NSEvent.mouseLocation
        let pill = state.pillSize
        let hotSize: CGSize
        if state.phase == .idle {
            hotSize = state.isHovered
                ? CGSize(width: pill.width + 16, height: pill.height + 14)
                : CGSize(width: 76, height: 26)
        } else {
            hotSize = CGSize(width: pill.width + 4, height: pill.height + 4)
        }
        let pillCenter = CGPoint(
            x: panel.frame.midX,
            y: panel.frame.minY + Self.bottomInset + pill.height / 2
        )
        let hotRect = CGRect(
            x: pillCenter.x - hotSize.width / 2,
            y: pillCenter.y - hotSize.height / 2,
            width: hotSize.width,
            height: hotSize.height
        )
        let inside = hotRect.contains(pointer)

        let hovered = inside && state.phase == .idle
        if state.isHovered != hovered {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                state.isHovered = hovered
            }
        }
        let shouldIgnore = !(inside && state.acceptsClicks)
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }
}

/// Never becomes key, so clicking the pill leaves focus in the app you're typing in.
private final class FlowBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Views

struct FlowBarView: View {
    @ObservedObject var state: FlowBarState
    let onActivate: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    let onUpdate: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            bubble
            pill
        }
        .padding(.bottom, FlowBarManager.bottomInset)
        .frame(width: FlowBarManager.panelSize.width, height: FlowBarManager.panelSize.height)
    }

    // MARK: Bubble (tooltip / error message)

    @ViewBuilder
    private var bubble: some View {
        if state.phase == .idle && state.isHovered {
            FlowBarBubble {
                (Text(state.hint.prefix + " ")
                    + Text(state.hint.key).fontWeight(.bold)
                    + Text(" " + state.hint.suffix))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
            }
            .transition(.opacity.combined(with: .offset(y: 6)))
        } else if case .error(let message?) = state.phase {
            FlowBarBubble {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                    Text(message)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: 380)
            }
            .transition(.opacity.combined(with: .offset(y: 6)))
        }
    }

    // MARK: Pill

    private var isResting: Bool {
        state.phase == .idle && !state.isHovered
    }

    private var pill: some View {
        let size = state.pillSize
        return ZStack {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(isResting ? 0.55 : 0.94))
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(isResting ? 0.35 : 0.16), lineWidth: 1)
            pillContent
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
        .frame(width: size.width, height: size.height)
        .opacity(state.phase == .hidden ? 0 : 1)
        .scaleEffect(state.phase == .hidden ? 0.6 : 1, anchor: .bottom)
        .shadow(color: .black.opacity(isResting ? 0.12 : 0.28), radius: isResting ? 3 : 10, y: isResting ? 1 : 4)
        .contentShape(Capsule())
        .onTapGesture {
            switch state.phase {
            case .idle: onActivate()
            case .updateAvailable: onUpdate()
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        switch state.phase {
        case .recording: return "Dictating"
        case .transcribing: return "Transcribing"
        case .initializing: return "Starting microphone"
        case .error: return "Dictation failed"
        case .updateAvailable: return "Update available"
        case .notice(let text): return text
        default: return "Dictation bar"
        }
    }

    @ViewBuilder
    private var pillContent: some View {
        switch state.phase {
        case .hidden:
            EmptyView()
        case .idle:
            if state.isHovered {
                HStack(spacing: 4) {
                    ForEach(0..<9, id: \.self) { _ in
                        Circle()
                            .fill(Color.white.opacity(0.55))
                            .frame(width: 3, height: 3)
                    }
                }
            }
        case .initializing:
            FlowBarThinkingDots(color: .white.opacity(0.9))
        case .recording:
            recordingContent
        case .transcribing:
            FlowBarThinkingDots(color: .white)
        case .error:
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color(red: 0.92, green: 0.26, blue: 0.26)))
        case .updateAvailable:
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("Update available")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
        case .notice(let text):
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.system(size: 12, weight: .semibold))
                Text(text)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
        }
    }

    private var recordingContent: some View {
        HStack(spacing: 8) {
            if state.triggerMode == .toggle {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .help("Cancel")
                .accessibilityLabel("Cancel dictation")
            }
            if state.isCommandMode {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            FlowBarWaveform(levels: state.levels)
            if state.showsTimer, let start = state.recordingStartedAt {
                FlowBarElapsedTime(start: start)
            }
            if state.triggerMode == .toggle {
                Button(action: onStop) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(red: 0.94, green: 0.27, blue: 0.27)))
                }
                .buttonStyle(.plain)
                .help("Finish and paste")
                .accessibilityLabel("Stop dictation")
            }
        }
        .padding(.horizontal, 6)
    }
}

struct FlowBarBubble<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(white: 0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }
}

/// Live waveform: the newest level sits in the middle and ripples outward.
struct FlowBarWaveform: View {
    let levels: [CGFloat]
    var barCount = 13
    var maxHeight: CGFloat = 20
    var color: Color = .white

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: height(for: index, time: time))
                }
            }
            .frame(height: maxHeight)
            .animation(.spring(response: 0.16, dampingFraction: 0.82), value: levels)
        }
    }

    private func height(for index: Int, time: TimeInterval) -> CGFloat {
        let center = (barCount - 1) / 2
        let distance = abs(index - center)
        let level: CGFloat = {
            guard !levels.isEmpty else { return 0 }
            let sample = max(levels.count - 1 - distance, 0)
            return levels[sample]
        }()
        let envelope = 1 - CGFloat(distance) / CGFloat(center + 1) * 0.55
        let breathing = 0.09 + 0.07 * CGFloat(0.5 + 0.5 * sin(time * 5.2 - Double(distance) * 0.9))
        let value = max(breathing, min(1, level * 1.3) * envelope)
        return 3 + (maxHeight - 3) * value
    }
}

/// Soft traveling dots used while the microphone warms up and while transcribing.
struct FlowBarThinkingDots: View {
    var color: Color = .white
    var count = 7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { index in
                    let pulse = pulse(index: index, time: time)
                    Circle()
                        .fill(color.opacity(0.28 + 0.72 * pulse))
                        .frame(width: 4, height: 4)
                        .offset(y: -2.5 * pulse)
                }
            }
        }
    }

    private func pulse(index: Int, time: TimeInterval) -> CGFloat {
        let wave = sin(time * 4.2 - Double(index) * 0.55)
        return CGFloat(pow(max(0, wave), 3))
    }
}

private struct FlowBarElapsedTime: View {
    let start: ContinuousClock.Instant

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let seconds = max(0, start.duration(to: .now).components.seconds)
            Text(String(format: "%lld:%02lld", seconds / 60, seconds % 60))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
        }
    }
}

// MARK: - Style picker (Settings + onboarding)

struct OverlayStylePicker: View {
    @AppStorage(OverlayStylePreference.storageKey) private var style = OverlayStylePreference.flowBar
    @AppStorage(OverlayStylePreference.alwaysVisibleKey) private var alwaysVisible = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                option(
                    tag: OverlayStylePreference.flowBar,
                    title: "Flow bar",
                    subtitle: "A small pill at the bottom of your screen."
                ) {
                    FlowBarStylePreview()
                }
                option(
                    tag: OverlayStylePreference.menuBar,
                    title: "Menu bar",
                    subtitle: "Stays up by the notch while you talk."
                ) {
                    MenuBarStylePreview()
                }
            }

            if style == OverlayStylePreference.flowBar {
                Toggle("Keep the Flow bar on screen when not dictating", isOn: $alwaysVisible)
                    .font(.system(size: 13))
                Text("Hover it to see your shortcut, or click it to start dictating.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func option<Preview: View>(
        tag: String,
        title: String,
        subtitle: String,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        let isSelected = style == tag
        return Button {
            style = tag
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                preview()
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(red: 0.93, green: 0.91, blue: 0.97))
                    )
                HStack(spacing: 6) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? FlowTheme.accent : Color.secondary)
                    Text(title).font(.system(size: 13, weight: .semibold))
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? FlowTheme.accent : Color.primary.opacity(0.08), lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct FlowBarStylePreview: View {
    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 6) {
                FlowBarWaveform(levels: [0.2, 0.35, 0.5, 0.4, 0.6, 0.75, 0.55, 0.7], barCount: 9, maxHeight: 12)
            }
            .padding(.horizontal, 10)
            .frame(height: 20)
            .background(Capsule().fill(Color.black.opacity(0.92)))
            .padding(.bottom, 8)
        }
    }
}

private struct MenuBarStylePreview: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 10)
                .overlay(
                    UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                        .fill(Color.black)
                        .frame(width: 64, height: 14)
                        .overlay(
                            FlowBarWaveform(levels: [0.3, 0.5, 0.6, 0.7], barCount: 5, maxHeight: 8)
                                .offset(y: 1)
                        ),
                    alignment: .top
                )
            Spacer()
        }
    }
}
