import AppKit
import SwiftUI

// MARK: - Windows

/// A panel that can take typing (for notes) without activating Flowstate,
/// so it sits beside the meeting app like a sidebar.
private final class MeetingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MeetingWindowController {
    static let shared = MeetingWindowController()

    private var panel: NSPanel?
    private var promptPanel: NSPanel?
    private var promptDismissWork: DispatchWorkItem?

    func showPanel(for id: UUID) {
        MeetingPanelState.shared.meetingID = id
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let size = NSSize(width: 380, height: 640)
        let panel = MeetingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = NSColor(red: 0.984, green: 0.976, blue: 0.961, alpha: 1)
        panel.minSize = NSSize(width: 320, height: 420)
        panel.contentView = NSHostingView(rootView: MeetingPanelView())
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let height = min(size.height, visible.height - 40)
            panel.setFrame(
                NSRect(x: visible.maxX - size.width - 16, y: visible.maxY - height - 16, width: size.width, height: height),
                display: false
            )
        }
        panel.setFrameAutosaveName("FlowstateMeetingPanel")
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hidePanel() {
        panel?.orderOut(nil)
    }

    func showDetectionPrompt(appName: String) {
        promptDismissWork?.cancel()
        let size = NSSize(width: 372, height: 76)
        let panel = promptPanel ?? {
            let panel = MeetingPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: MeetingDetectionPromptView())
            promptPanel = panel
            return panel
        }()
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrame(
                NSRect(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 8, width: size.width, height: size.height),
                display: false
            )
        }
        panel.orderFrontRegardless()

        let work = DispatchWorkItem {
            Task { @MainActor in MeetingManager.shared.hideDetectionPrompt() }
        }
        promptDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: work)
    }

    func hideDetectionPrompt() {
        promptDismissWork?.cancel()
        promptPanel?.orderOut(nil)
    }
}

final class MeetingPanelState: ObservableObject {
    static let shared = MeetingPanelState()
    @Published var meetingID: UUID?
}

// MARK: - Side panel

struct MeetingPanelView: View {
    @ObservedObject private var manager = MeetingManager.shared
    @ObservedObject private var state = MeetingPanelState.shared
    @State private var tab: MeetingTab = .notes

    var body: some View {
        Group {
            if let id = state.meetingID, let meeting = manager.meeting(id) {
                VStack(spacing: 0) {
                    MeetingPanelHeader(meeting: meeting)
                    MeetingTabPicker(tab: $tab)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                    Rectangle().fill(FlowTheme.hairline).frame(height: 1)
                    MeetingTabContent(meeting: meeting, tab: tab, compact: true)
                }
                .onChange(of: manager.summaryState(for: id)) { newValue in
                    if newValue == .generating { tab = .aiNotes }
                }
            } else {
                Text("No meeting")
                    .foregroundStyle(FlowTheme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FlowTheme.background)
        .foregroundStyle(FlowTheme.ink)
        .tint(FlowTheme.accent)
    }
}

private struct MeetingPanelHeader: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting

    private var isLive: Bool { manager.activeMeetingID == meeting.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if isLive {
                    RecordingDot()
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(MeetingTranscriptFormatter.timestamp(meeting.duration))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(FlowTheme.muted)
                    }
                    LevelMeter(level: manager.micLevel, label: "You")
                    if manager.isCapturingSystemAudio {
                        LevelMeter(level: manager.systemLevel, label: "Others")
                    }
                } else {
                    Text("Ended · \(MeetingTranscriptFormatter.timestamp(meeting.duration))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FlowTheme.muted)
                }
                Spacer()
                Button {
                    NotificationCenter.default.post(name: .showHub, object: nil)
                    HubRouter.shared.section = .meetings
                    HubRouter.shared.selectedMeetingID = meeting.id
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .foregroundStyle(FlowTheme.muted)
                .help("Open in \(AppName.displayName)")
            }
            .padding(.leading, 64) // clear the window buttons

            HStack(alignment: .center, spacing: 10) {
                MeetingTitleField(meeting: meeting, fontSize: 20)
                if isLive {
                    Button("Stop") { manager.stop() }
                        .buttonStyle(FlowSetupButtonStyle())
                        .controlSize(.small)
                } else {
                    Button("Done") { MeetingWindowController.shared.hidePanel() }
                        .buttonStyle(FlowSetupButtonStyle(isPrimary: false))
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }
}

private struct RecordingDot: View {
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 8, height: 8)
            .opacity(pulse ? 0.35 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
            .onAppear { pulse = true }
    }
}

private struct LevelMeter: View {
    let level: Float
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(FlowTheme.faint)
            HStack(spacing: 1.5) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(Double(index) < normalized * 5 ? FlowTheme.accent : FlowTheme.hairline)
                        .frame(width: 2.5, height: 4 + CGFloat(index) * 1.6)
                }
            }
            .animation(.easeOut(duration: 0.15), value: normalized)
        }
    }

    private var normalized: Double {
        // Speech RMS is roughly 0.01–0.2; map it onto 0–1 on a log scale.
        guard level > 0.002 else { return 0 }
        return min(1, max(0, (log10(Double(level)) + 2.7) / 2))
    }
}

// MARK: - Shared meeting content

enum MeetingTab: String, CaseIterable, Identifiable {
    case notes, transcript, aiNotes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notes: return "My notes"
        case .transcript: return "Transcript"
        case .aiNotes: return "AI notes"
        }
    }
    var icon: String {
        switch self {
        case .notes: return "square.and.pencil"
        case .transcript: return "text.quote"
        case .aiNotes: return "sparkles"
        }
    }
}

private struct MeetingTabPicker: View {
    @Binding var tab: MeetingTab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MeetingTab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 11))
                        Text(item.title).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tab == item ? FlowTheme.card : .clear)
                            .shadow(color: .black.opacity(tab == item ? 0.06 : 0), radius: 2, y: 1)
                    )
                    .foregroundStyle(tab == item ? FlowTheme.ink : FlowTheme.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FlowTheme.sidebar))
    }
}

struct MeetingTitleField: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    var fontSize: CGFloat = 26
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Meeting title", text: $draft)
            .textFieldStyle(.plain)
            .font(FlowTheme.display(fontSize))
            .focused($focused)
            .onAppear { draft = meeting.title }
            .onChange(of: meeting.title) { newValue in
                if !focused { draft = newValue }
            }
            .onChange(of: meeting.id) { _ in draft = meeting.title }
            .onSubmit { manager.rename(meeting.id, to: draft) }
            .onChange(of: focused) { isFocused in
                if !isFocused { manager.rename(meeting.id, to: draft) }
            }
    }
}

struct MeetingTabContent: View {
    let meeting: Meeting
    let tab: MeetingTab
    var compact = false

    var body: some View {
        switch tab {
        case .notes: MeetingNotesEditor(meeting: meeting, compact: compact)
        case .transcript: MeetingTranscriptView(meeting: meeting, compact: compact)
        case .aiNotes: MeetingAINotesView(meeting: meeting, compact: compact)
        }
    }
}

private struct MeetingNotesEditor: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    let compact: Bool
    @State private var draft = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $draft)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, compact ? 11 : 0)
                .padding(.vertical, 10)
            if draft.isEmpty {
                Text("Jot down what matters to you. When the meeting ends, AI fills in the rest from the transcript.")
                    .font(.system(size: 14))
                    .foregroundStyle(FlowTheme.faint)
                    .padding(.horizontal, compact ? 16 : 5)
                    .padding(.vertical, 10)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { draft = meeting.notes }
        .onChange(of: meeting.id) { _ in draft = meeting.notes }
        .onChange(of: draft) { newValue in
            if newValue != meeting.notes { manager.setNotes(newValue, for: meeting.id) }
        }
    }
}

private struct MeetingTranscriptView: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    let compact: Bool

    private var turns: [MeetingSegment] {
        MeetingTranscriptFormatter.turns(from: meeting.orderedSegments)
    }

    private var isLive: Bool { manager.activeMeetingID == meeting.id }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if turns.isEmpty {
                        Text(isLive
                             ? "Listening… The transcript appears here in short pieces as people talk."
                             : "No speech was transcribed.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                    }
                    ForEach(turns) { turn in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(turn.speaker.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(turn.speaker == .you ? FlowTheme.accent : FlowTheme.muted)
                                Text(MeetingTranscriptFormatter.timestamp(turn.offset))
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(FlowTheme.faint)
                            }
                            Text(turn.text)
                                .font(.system(size: 13))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .id(turn.id)
                    }
                    if isLive && manager.pendingTranscriptions > 0 {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Transcribing…")
                                .font(.system(size: 12))
                                .foregroundStyle(FlowTheme.faint)
                        }
                    }
                    if meeting.failedChunkCount > 0 {
                        Text("\(meeting.failedChunkCount) piece\(meeting.failedChunkCount == 1 ? "" : "s") of audio couldn't be transcribed.")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(compact ? 16 : 0)
            }
            .onChange(of: meeting.segments.count) { _ in
                if isLive { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
        }
    }
}

private struct MeetingAINotesView: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    let compact: Bool

    private var state: MeetingManager.SummaryState { manager.summaryState(for: meeting.id) }
    private var isLive: Bool { manager.activeMeetingID == meeting.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if state == .generating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Writing your notes…")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                    }
                } else if case .failed(let message) = state {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                }

                if let summary = meeting.summary, !summary.isEmpty {
                    MarkdownNotesView(markdown: summary)
                    HStack(spacing: 8) {
                        Button {
                            copy(summary)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        Button {
                            manager.summarize(meeting.id)
                        } label: {
                            Label("Regenerate", systemImage: "arrow.clockwise")
                        }
                        .disabled(state == .generating)
                    }
                    .buttonStyle(FlowSetupButtonStyle(isPrimary: false))
                    .controlSize(.small)
                } else if state != .generating {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(isLive
                             ? "AI notes are written automatically when the meeting ends, combining your notes with the transcript."
                             : "Turn your notes and the transcript into a summary with key points, decisions and action items.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            manager.summarize(meeting.id)
                        } label: {
                            Label(isLive ? "Summarize so far" : "Generate AI notes", systemImage: "sparkles")
                        }
                        .buttonStyle(FlowSetupButtonStyle(isPrimary: !isLive))
                        .controlSize(.small)
                        .disabled(!meeting.hasTranscript && meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? 16 : 0)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Renders the small Markdown subset the AI writes: headings, bullets,
/// checkboxes and inline emphasis.
struct MarkdownNotesView: View {
    let markdown: String

    private enum Line: Hashable {
        case heading(String, Int)
        case bullet(String, Int)
        case checkbox(String, Bool)
        case paragraph(String)
        case spacer
    }

    private var lines: [Line] {
        markdown.components(separatedBy: "\n").map { raw in
            let indent = raw.prefix { $0 == " " }.count / 2
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return .spacer }
            if line.hasPrefix("### ") { return .heading(String(line.dropFirst(4)), 3) }
            if line.hasPrefix("## ") { return .heading(String(line.dropFirst(3)), 2) }
            if line.hasPrefix("# ") { return .heading(String(line.dropFirst(2)), 1) }
            for prefix in ["- [ ] ", "* [ ] "] where line.hasPrefix(prefix) {
                return .checkbox(String(line.dropFirst(prefix.count)), false)
            }
            for prefix in ["- [x] ", "* [x] ", "- [X] "] where line.hasPrefix(prefix) {
                return .checkbox(String(line.dropFirst(prefix.count)), true)
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                return .bullet(String(line.dropFirst(2)), indent)
            }
            return .paragraph(line)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .heading(let text, let level):
                    inline(text)
                        .font(level == 1 ? FlowTheme.display(22) : .system(size: level == 2 ? 15 : 13, weight: .semibold))
                        .padding(.top, 8)
                case .bullet(let text, let indent):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(FlowTheme.faint)
                        inline(text)
                    }
                    .padding(.leading, CGFloat(indent) * 16)
                case .checkbox(let text, let done):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12))
                            .foregroundStyle(FlowTheme.accent)
                        inline(text)
                    }
                case .paragraph(let text):
                    inline(text)
                case .spacer:
                    Color.clear.frame(height: 2)
                }
            }
        }
        .font(.system(size: 13))
        .textSelection(.enabled)
    }

    private func inline(_ text: String) -> some View {
        let attributed = (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
        return Text(attributed).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Detection prompt

struct MeetingDetectionPromptView: View {
    @ObservedObject private var manager = MeetingManager.shared

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(FlowTheme.accentSoft).frame(width: 34, height: 34)
                Image(systemName: "waveform").foregroundStyle(FlowTheme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Meeting detected")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Text(manager.detectedApp.map { "\($0) is using your mic" } ?? "Take notes?")
                    .font(.system(size: 11))
                    .foregroundStyle(FlowTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Take notes") { manager.acceptDetectedMeeting() }
                .buttonStyle(FlowSetupButtonStyle())
                .controlSize(.small)
                .fixedSize()
            Button {
                manager.hideDetectionPrompt()
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(FlowTheme.faint)
        }
        .padding(.horizontal, 14)
        .frame(width: 360, height: 64)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(FlowTheme.background)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(FlowTheme.hairline, lineWidth: 1)
        )
        .foregroundStyle(FlowTheme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .light)
    }
}

// MARK: - Hub page

struct MeetingsPage: View {
    @ObservedObject private var manager = MeetingManager.shared
    @ObservedObject private var router = HubRouter.shared

    var body: some View {
        if let id = router.selectedMeetingID, let meeting = manager.meeting(id) {
            MeetingDetailPage(meeting: meeting)
        } else {
            MeetingsListPage()
        }
    }
}

private struct MeetingsListPage: View {
    @ObservedObject private var manager = MeetingManager.shared
    @AppStorage(MeetingManager.Keys.detectionEnabled) private var detectionEnabled = true
    @AppStorage(MeetingManager.Keys.autoStart) private var autoStart = false
    @AppStorage(MeetingManager.Keys.captureSystemAudio) private var captureSystemAudio = true

    private var groups: [(day: Date, meetings: [Meeting])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: manager.meetings) { calendar.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!.sorted { $0.startedAt > $1.startedAt }) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Meetings").font(FlowTheme.display(32))
                        Text("Notes and a live transcript on the side of any call, then AI notes when it ends.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                    }
                    Spacer(minLength: 16)
                    Button {
                        if manager.isRecording { manager.stop() } else { manager.start() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: manager.isRecording ? "stop.fill" : "record.circle")
                            Text(manager.isRecording ? "Stop notes" : "Start notes")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(manager.isRecording ? Color.red : FlowTheme.ink))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                if let error = manager.startError {
                    Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingRow("Notice when a meeting starts (Zoom, Meet, Teams, FaceTime, Slack…)", isOn: $detectionEnabled)
                    settingRow("Start taking notes automatically, without asking", isOn: $autoStart)
                        .disabled(!detectionEnabled)
                        .opacity(detectionEnabled ? 1 : 0.5)
                    settingRow("Record other people through your Mac's audio", isOn: $captureSystemAudio)
                    Text("Recording the Mac's audio needs macOS 14.2 or later and asks once for System Audio Recording permission (not Screen Recording). Without it, only your microphone is transcribed. Audio is never saved; transcripts and notes stay on this Mac. Let others know you're taking notes.")
                        .font(.system(size: 11))
                        .foregroundStyle(FlowTheme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 13))
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FlowTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FlowTheme.hairline, lineWidth: 1))

                if manager.meetings.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "person.2.wave.2")
                            .font(.system(size: 28))
                            .foregroundStyle(FlowTheme.faint)
                        Text("No meetings yet")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Join a call and Flowstate offers to take notes, or click Start notes.")
                            .font(.system(size: 12))
                            .foregroundStyle(FlowTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }

                ForEach(groups, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(dayLabel(group.day).uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(FlowTheme.faint)
                        VStack(spacing: 0) {
                            ForEach(Array(group.meetings.enumerated()), id: \.element.id) { index, meeting in
                                if index > 0 { Rectangle().fill(FlowTheme.hairline).frame(height: 1) }
                                MeetingRow(meeting: meeting)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FlowTheme.card))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FlowTheme.hairline, lineWidth: 1))
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 44)
            .padding(.top, 52)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private func settingRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn).labelsHidden()
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter.string(from: day)
    }
}

private struct MeetingRow: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    @State private var hovered = false

    private var preview: String {
        if let summary = meeting.summary {
            let lines = summary.components(separatedBy: "\n")
            if let tldr = lines.first(where: { $0.hasPrefix("**TL;DR:**") }) {
                return tldr.replacingOccurrences(of: "**TL;DR:**", with: "").trimmingCharacters(in: .whitespaces)
            }
            if let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }) {
                return first
            }
        }
        if let first = MeetingTranscriptFormatter.turns(from: meeting.orderedSegments).first {
            return first.text
        }
        return meeting.notes.isEmpty ? "No transcript" : meeting.notes
    }

    var body: some View {
        Button {
            HubRouter.shared.selectedMeetingID = meeting.id
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Text(meeting.startedAt, style: .time)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(FlowTheme.faint)
                    .frame(width: 64, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(meeting.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if manager.activeMeetingID == meeting.id {
                            Text("LIVE")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.red))
                                .foregroundStyle(.white)
                        } else if manager.summaryState(for: meeting.id) == .generating {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    Text(preview.replacingOccurrences(of: "**", with: ""))
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.muted)
                        .lineLimit(2)
                }
                Spacer()
                Text(MeetingTranscriptFormatter.timestamp(meeting.duration))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(FlowTheme.faint)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(hovered ? Color.black.opacity(0.025) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct MeetingDetailPage: View {
    @ObservedObject private var manager = MeetingManager.shared
    let meeting: Meeting
    @State private var tab: MeetingTab = .aiNotes
    @State private var confirmingDelete = false

    private var isLive: Bool { manager.activeMeetingID == meeting.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button {
                    HubRouter.shared.selectedMeetingID = nil
                } label: {
                    Label("Meetings", systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(FlowTheme.muted)
                Spacer()
                if isLive {
                    Button("Show side panel") { MeetingWindowController.shared.showPanel(for: meeting.id) }
                        .buttonStyle(FlowSetupButtonStyle(isPrimary: false))
                        .controlSize(.small)
                    Button("Stop") { manager.stop() }
                        .buttonStyle(FlowSetupButtonStyle())
                        .controlSize(.small)
                } else {
                    Button {
                        copyAll()
                    } label: {
                        Label("Copy all", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(FlowSetupButtonStyle(isPrimary: false))
                    .controlSize(.small)
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(FlowSetupButtonStyle(isPrimary: false))
                    .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                MeetingTitleField(meeting: meeting)
                HStack(spacing: 6) {
                    Text(meeting.startedAt, format: .dateTime.weekday(.wide).month().day().hour().minute())
                    Text("·")
                    Text(MeetingTranscriptFormatter.timestamp(meeting.duration))
                    if let app = meeting.appName {
                        Text("·")
                        Text(app)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.muted)
            }

            MeetingTabPicker(tab: $tab)
                .frame(maxWidth: 420)

            MeetingTabContent(meeting: meeting, tab: tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: 820, alignment: .leading)
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            tab = isLive ? .notes : (meeting.summary == nil && !meeting.hasTranscript ? .notes : .aiNotes)
        }
        .alert("Delete this meeting?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                HubRouter.shared.selectedMeetingID = nil
                manager.delete(meeting.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its notes, transcript and AI notes are removed from this Mac. This can't be undone.")
        }
    }

    private func copyAll() {
        var parts = ["# \(meeting.title)"]
        if let summary = meeting.summary { parts.append(summary) }
        let notes = meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { parts.append("## My notes\n\(notes)") }
        let transcript = MeetingTranscriptFormatter.plainText(meeting.orderedSegments)
        if !transcript.isEmpty { parts.append("## Transcript\n\(transcript)") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.joined(separator: "\n\n"), forType: .string)
    }
}
