import AppKit
import Foundation
import os

/// Runs meeting notes: records the mic and system audio, transcribes them in
/// ~25 second pieces as the meeting goes, keeps the meeting on disk, and
/// writes AI notes when it ends. Also watches for meeting apps using the mic.
@MainActor
final class MeetingManager: ObservableObject {
    static let shared = MeetingManager()

    enum SummaryState: Equatable {
        case idle
        case generating
        case failed(String)
    }

    enum Keys {
        static let detectionEnabled = "meeting_detection_enabled"
        static let autoStart = "meeting_auto_start"
        static let captureSystemAudio = "meeting_capture_system_audio"
    }

    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var activeMeetingID: UUID?
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var systemLevel: Float = 0
    @Published private(set) var isCapturingSystemAudio = false
    @Published private(set) var pendingTranscriptions = 0
    @Published private(set) var summaryStates: [UUID: SummaryState] = [:]
    @Published private(set) var startError: String?
    /// Meeting app detected using the mic, offered to the user.
    @Published private(set) var detectedApp: String?

    var isRecording: Bool { activeMeetingID != nil }

    /// Set by the app: builds a transcription service from current settings.
    var makeTranscriptionService: (() throws -> TranscriptionService)?
    /// Set by the app: AI provider settings for summaries.
    var summaryConfiguration: (() -> MeetingSummaryConfiguration)?
    /// Set by the app: true while dictation is recording (it also uses the mic).
    var isDictating: (() -> Bool)?
    /// Set by the app: shows or hides the side panel.
    var onShowPanel: (@MainActor (UUID) -> Void)?
    var onShowDetectionPrompt: (@MainActor (String) -> Void)?
    var onHideDetectionPrompt: (@MainActor () -> Void)?

    private static let logger = Logger(subsystem: "com.rheapatel.flowstate", category: "Meetings")
    private let store: MeetingStore
    private var capture: MeetingAudioCapture?
    private var micChunker = MeetingChunker()
    private var systemChunker = MeetingChunker()
    private var pumpTimer: Timer?
    private var detectionTimer: Timer?
    private var detectionPolicy = MeetingDetectionPolicy()
    private var startedFromDetection = false
    private var transcriptionChain: Task<Void, Never>?
    private var summaryTasks: [UUID: Task<Void, Never>] = [:]
    private var saveWorkItems: [UUID: DispatchWorkItem] = [:]
    private let tempDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("FlowstateMeetingChunks", isDirectory: true)

    init(store: MeetingStore = MeetingStore()) {
        self.store = store
        UserDefaults.standard.register(defaults: [
            Keys.detectionEnabled: true,
            Keys.autoStart: false,
            Keys.captureSystemAudio: true,
        ])
        meetings = store.loadAll()
        // Close out any meeting left open by a crash or quit.
        for index in meetings.indices where meetings[index].endedAt == nil {
            let lastOffset = meetings[index].segments.map(\.offset).max() ?? 0
            meetings[index].endedAt = meetings[index].startedAt.addingTimeInterval(lastOffset + 25)
            try? store.save(meetings[index])
        }
    }

    func meeting(_ id: UUID) -> Meeting? {
        meetings.first { $0.id == id }
    }

    var activeMeeting: Meeting? {
        activeMeetingID.flatMap(meeting)
    }

    func summaryState(for id: UUID) -> SummaryState {
        summaryStates[id] ?? .idle
    }

    // MARK: Recording

    @discardableResult
    func start(appName: String? = nil, fromDetection: Bool = false) -> Bool {
        if let activeMeetingID {
            onShowPanel?(activeMeetingID)
            return true
        }
        startError = nil
        hideDetectionPrompt()

        let capture = MeetingAudioCapture()
        let captureSystemAudio = UserDefaults.standard.bool(forKey: Keys.captureSystemAudio)
        do {
            try capture.start(captureSystemAudio: captureSystemAudio)
        } catch {
            startError = "Couldn't start recording: \(error.localizedDescription)"
            Self.logger.error("Meeting capture failed to start: \(error.localizedDescription, privacy: .public)")
            return false
        }

        let meeting = Meeting(appName: appName)
        meetings.insert(meeting, at: 0)
        activeMeetingID = meeting.id
        self.capture = capture
        isCapturingSystemAudio = capture.isCapturingSystemAudio
        startedFromDetection = fromDetection
        micChunker = MeetingChunker(sampleRate: MeetingAudioCapture.sampleRate)
        systemChunker = MeetingChunker(sampleRate: MeetingAudioCapture.sampleRate)
        persist(meeting.id, immediately: true)

        pumpTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pump() }
        }
        onShowPanel?(meeting.id)
        return true
    }

    func stop() {
        guard let id = activeMeetingID, let capture else { return }
        pump()
        capture.stop()
        self.capture = nil
        pumpTimer?.invalidate()
        pumpTimer = nil
        micLevel = 0
        systemLevel = 0
        isCapturingSystemAudio = false
        startedFromDetection = false

        if let chunk = micChunker.flush() { enqueue(chunk, speaker: .you, meetingID: id) }
        if let chunk = systemChunker.flush() { enqueue(chunk, speaker: .others, meetingID: id) }

        update(id) { $0.endedAt = Date() }
        activeMeetingID = nil
        persist(id, immediately: true)

        // Write AI notes once the last pieces are transcribed.
        let chain = transcriptionChain
        Task { @MainActor [weak self] in
            await chain?.value
            guard let self, let meeting = self.meeting(id) else { return }
            if meeting.hasTranscript || !meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.summarize(id)
            }
        }
    }

    private func pump() {
        guard let id = activeMeetingID, let capture else { return }
        let drained = capture.drain()
        micLevel = drained.micLevel
        systemLevel = drained.systemLevel
        for chunk in micChunker.append(drained.mic) {
            enqueue(chunk, speaker: .you, meetingID: id)
        }
        for chunk in systemChunker.append(drained.system) {
            enqueue(chunk, speaker: .others, meetingID: id)
        }
    }

    // MARK: Transcription

    private func enqueue(_ chunk: MeetingAudioChunk, speaker: MeetingSpeaker, meetingID: UUID) {
        guard chunk.duration >= 0.5, chunk.containsSpeech else { return }
        pendingTranscriptions += 1
        let previous = transcriptionChain
        // One request at a time keeps us inside free-tier rate limits.
        transcriptionChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            let text = await self.transcribe(chunk)
            self.pendingTranscriptions -= 1
            if let text {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                self.update(meetingID) {
                    $0.segments.append(MeetingSegment(offset: chunk.startOffset, speaker: speaker, text: trimmed))
                }
            } else {
                self.update(meetingID) { $0.failedChunkCount += 1 }
            }
            self.persist(meetingID, immediately: true)
        }
    }

    private func transcribe(_ chunk: MeetingAudioChunk) async -> String? {
        guard let makeTranscriptionService else { return nil }
        let fileURL = tempDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            try MeetingAudioMath.wavData(samples: chunk.samples, sampleRate: chunk.sampleRate)
                .write(to: fileURL, options: .completeFileProtection)
            let service = try makeTranscriptionService()
            for attempt in 0..<3 {
                do {
                    return try await service.transcribe(fileURL: fileURL)
                } catch {
                    Self.logger.error("Meeting chunk transcription failed: \(error.localizedDescription, privacy: .public)")
                    if attempt < 2 {
                        try? await Task.sleep(nanoseconds: UInt64(3 + attempt * 7) * 1_000_000_000)
                    }
                }
            }
        } catch {
            Self.logger.error("Meeting chunk could not be prepared: \(error.localizedDescription, privacy: .public)")
        }
        return nil
    }

    // MARK: AI notes

    func summarize(_ id: UUID) {
        guard let meeting = meeting(id), let summaryConfiguration else { return }
        summaryTasks[id]?.cancel()
        summaryStates[id] = .generating
        let summarizer = MeetingSummarizer(configuration: summaryConfiguration())
        summaryTasks[id] = Task { @MainActor [weak self] in
            do {
                let result = try await summarizer.summarize(meeting)
                guard let self else { return }
                self.update(id) { meeting in
                    meeting.summary = result.notes
                    meeting.summaryGeneratedAt = Date()
                    if meeting.hasDefaultTitle, let title = result.title {
                        meeting.title = title
                    }
                }
                self.summaryStates[id] = .idle
                self.persist(id, immediately: true)
            } catch is CancellationError {
                self?.summaryStates[id] = .idle
            } catch {
                self?.summaryStates[id] = .failed(error.localizedDescription)
            }
            self?.summaryTasks[id] = nil
        }
    }

    // MARK: Editing

    func setNotes(_ notes: String, for id: UUID) {
        update(id) { $0.notes = notes }
        persist(id)
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) {
            $0.title = trimmed
            $0.hasDefaultTitle = false
        }
        persist(id)
    }

    func delete(_ id: UUID) {
        if activeMeetingID == id { stop() }
        summaryTasks[id]?.cancel()
        meetings.removeAll { $0.id == id }
        summaryStates[id] = nil
        saveWorkItems[id]?.cancel()
        try? store.delete(id)
    }

    private func update(_ id: UUID, _ change: (inout Meeting) -> Void) {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        change(&meetings[index])
    }

    private func persist(_ id: UUID, immediately: Bool = false) {
        saveWorkItems[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let meeting = self.meeting(id) else { return }
            do {
                try self.store.save(meeting)
            } catch {
                Self.logger.error("Saving meeting failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        saveWorkItems[id] = work
        if immediately {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }
    }

    // MARK: Meeting detection

    func startDetection() {
        guard detectionTimer == nil else { return }
        detectionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkForMeeting() }
        }
    }

    private func checkForMeeting() {
        guard UserDefaults.standard.bool(forKey: Keys.detectionEnabled) else {
            hideDetectionPrompt()
            return
        }
        // Our own recording would otherwise look like a meeting on macOS < 14.2.
        if #unavailable(macOS 14.2), isRecording || isDictating?() == true { return }

        let app = MicrophoneUsage.activeMeetingApp {
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        }
        switch detectionPolicy.update(meetingApp: app, now: Date()) {
        case .meetingStarted(let appName):
            guard !isRecording else { return }
            if UserDefaults.standard.bool(forKey: Keys.autoStart) {
                start(appName: appName, fromDetection: true)
            } else {
                detectedApp = appName
                onShowDetectionPrompt?(appName)
            }
        case .meetingEnded:
            hideDetectionPrompt()
            if isRecording, startedFromDetection {
                stop()
            }
        case nil:
            break
        }
    }

    func acceptDetectedMeeting() {
        let app = detectedApp
        hideDetectionPrompt()
        start(appName: app, fromDetection: true)
    }

    func hideDetectionPrompt() {
        guard detectedApp != nil else { return }
        detectedApp = nil
        onHideDetectionPrompt?()
    }
}
