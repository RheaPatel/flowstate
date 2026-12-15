import AVFoundation
import CoreAudio
import Foundation
import os

/// Captures meeting audio as two 16 kHz mono streams: the microphone ("you")
/// and, on macOS 14.2+, everything the Mac plays ("others") through a Core
/// Audio process tap. The tap needs the "System Audio Recording Only"
/// permission, not Screen Recording. Samples are buffered in memory and
/// drained by the caller; nothing is written to disk here.
final class MeetingAudioCapture {
    static let sampleRate = 16_000

    private static let logger = Logger(subsystem: "com.rheapatel.flowstate", category: "MeetingAudio")
    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(sampleRate),
        channels: 1,
        interleaved: false
    )!

    private struct Buffers {
        var mic: [Float] = []
        var system: [Float] = []
        var micLevel: Float = 0
        var systemLevel: Float = 0
    }

    private let buffers = OSAllocatedUnfairLock(initialState: Buffers())
    private var engine: AVAudioEngine?
    private var micConverter: AVAudioConverter?
    private var systemTap: AnyObject?

    private(set) var isCapturingSystemAudio = false

    func start(captureSystemAudio: Bool) throws {
        try startMicrophone()
        if captureSystemAudio {
            if #available(macOS 14.2, *) {
                do {
                    let tap = SystemAudioTap { [weak self] samples in
                        self?.appendSystem(samples)
                    }
                    try tap.start()
                    systemTap = tap
                    isCapturingSystemAudio = true
                } catch {
                    Self.logger.error("System audio capture unavailable: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        micConverter = nil
        if #available(macOS 14.2, *) {
            (systemTap as? SystemAudioTap)?.stop()
        }
        systemTap = nil
        isCapturingSystemAudio = false
    }

    /// Returns and clears everything captured since the last call.
    func drain() -> (mic: [Float], system: [Float], micLevel: Float, systemLevel: Float) {
        buffers.withLock { state in
            let result = (state.mic, state.system, state.micLevel, state.systemLevel)
            state.mic.removeAll(keepingCapacity: true)
            state.system.removeAll(keepingCapacity: true)
            state.micLevel = 0
            state.systemLevel = 0
            return result
        }
    }

    // MARK: Microphone

    private func startMicrophone() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw MeetingCaptureError.noMicrophone
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: Self.targetFormat) else {
            throw MeetingCaptureError.unsupportedFormat
        }
        micConverter = converter
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self, let samples = Self.convert(buffer, with: converter) else { return }
            self.appendMic(samples)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    private func appendMic(_ samples: [Float]) {
        let level = MeetingAudioMath.rms(samples)
        buffers.withLock { state in
            state.mic.append(contentsOf: samples)
            state.micLevel = max(state.micLevel, level)
        }
    }

    private func appendSystem(_ samples: [Float]) {
        let level = MeetingAudioMath.rms(samples)
        buffers.withLock { state in
            state.system.append(contentsOf: samples)
            state.systemLevel = max(state.systemLevel, level)
        }
    }

    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> [Float]? {
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let channel = output.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}

enum MeetingCaptureError: LocalizedError {
    case noMicrophone
    case unsupportedFormat
    case coreAudio(String, OSStatus)

    var errorDescription: String? {
        switch self {
        case .noMicrophone:
            return "No microphone is available."
        case .unsupportedFormat:
            return "The microphone's audio format isn't supported."
        case .coreAudio(let step, let status):
            return "System audio capture failed (\(step), \(status))."
        }
    }
}

// MARK: - System audio (Core Audio process tap)

@available(macOS 14.2, *)
private final class SystemAudioTap {
    private let onSamples: ([Float]) -> Void
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var converter: AVAudioConverter?
    private let queue = DispatchQueue(label: "com.rheapatel.flowstate.meeting-tap", qos: .userInitiated)

    init(onSamples: @escaping ([Float]) -> Void) {
        self.onSamples = onSamples
    }

    func start() throws {
        // Tap everything the Mac plays except Flowstate's own sounds.
        var excluded: [AudioObjectID] = []
        if let ownProcess = Self.processObject(for: getpid()) {
            excluded.append(ownProcess)
        }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "Flowstate meeting notes"

        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw MeetingCaptureError.coreAudio("create tap", status) }

        let outputUID = try Self.defaultOutputDeviceUID()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Flowstate Meeting Tap",
            kAudioAggregateDeviceUIDKey: "com.rheapatel.flowstate.meeting-tap.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else {
            stop()
            throw MeetingCaptureError.coreAudio("create device", status)
        }

        var streamDescription = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        status = AudioObjectGetPropertyData(tapID, &formatAddress, 0, nil, &size, &streamDescription)
        guard status == noErr, let tapFormat = AVAudioFormat(streamDescription: &streamDescription) else {
            stop()
            throw MeetingCaptureError.coreAudio("read format", status)
        }
        guard let converter = AVAudioConverter(
            from: tapFormat,
            to: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(MeetingAudioCapture.sampleRate), channels: 1, interleaved: false)!
        ) else {
            stop()
            throw MeetingCaptureError.unsupportedFormat
        }
        self.converter = converter

        let onSamples = self.onSamples
        status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, inputData, _, _, _ in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: inputData, deallocator: nil),
                  let samples = MeetingAudioCapture.convert(buffer, with: converter) else { return }
            onSamples(samples)
        }
        guard status == noErr, let ioProcID else {
            stop()
            throw MeetingCaptureError.coreAudio("create IO", status)
        }
        status = AudioDeviceStart(aggregateID, ioProcID)
        guard status == noErr else {
            stop()
            throw MeetingCaptureError.coreAudio("start", status)
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        ioProcID = nil
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private static func processObject(for pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputDeviceUID() throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr else { throw MeetingCaptureError.coreAudio("output device", status) }

        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid)
        guard status == noErr, let uid else { throw MeetingCaptureError.coreAudio("output UID", status) }
        return uid.takeRetainedValue() as String
    }
}

// MARK: - Which app is using the microphone

enum MicrophoneUsage {
    /// Name of a known meeting app currently recording from a microphone,
    /// ignoring Flowstate itself. Uses Core Audio's per-process input state
    /// (macOS 14.2+); on older systems falls back to "the default mic is in
    /// use and a meeting app is running".
    static func activeMeetingApp(runningBundleIDs: () -> [String]) -> String? {
        if #available(macOS 14.2, *) {
            return processesRecordingInput()
                .lazy
                .compactMap { MeetingApps.name(forBundleID: $0) }
                .first
        }
        guard defaultInputIsRunningSomewhere() else { return nil }
        return runningBundleIDs()
            .lazy
            .filter { !isBrowser($0) }
            .compactMap { MeetingApps.name(forBundleID: $0) }
            .first
    }

    private static func isBrowser(_ bundleID: String) -> Bool {
        ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser",
         "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser"].contains(bundleID)
    }

    @available(macOS 14.2, *)
    private static func processesRecordingInput() -> [String] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }

        let ownPID = getpid()
        return objects.compactMap { object in
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(object, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                  running != 0 else { return nil }

            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr, pid == ownPID {
                return nil
            }

            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var bundleID: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(object, &bundleAddress, 0, nil, &bundleSize, &bundleID) == noErr,
                  let bundleID else { return nil }
            return bundleID.takeRetainedValue() as String
        }
    }

    private static func defaultInputIsRunningSomewhere() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return false
        }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }
}
