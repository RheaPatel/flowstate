import AVFoundation
import Foundation
import Speech
// Weak so the app still launches on macOS 13-15, where this framework is missing.
@_weakLinked import FoundationModels

/// Apple's on-device models, used when the cloud provider is rate-limited or
/// out of credits. Both need macOS 26; nothing leaves the Mac.
///
/// - Speech: SpeechTranscriber. Its language model is managed by macOS and
///   downloaded on first use if it is not installed yet.
/// - Cleanup: the Apple Intelligence language model, available when Apple
///   Intelligence is turned on in System Settings.
enum OnDeviceModels {
    enum Status: Equatable {
        case ready
        case needsNewerMacOS
        case appleIntelligenceOff
        case deviceNotEligible
        case modelDownloading
    }

    static var speechStatus: Status {
        guard #available(macOS 26.0, *) else { return .needsNewerMacOS }
        return SpeechTranscriber.isAvailable ? .ready : .deviceNotEligible
    }

    static var cleanupStatus: Status {
        guard #available(macOS 26.0, *) else { return .needsNewerMacOS }
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.appleIntelligenceNotEnabled):
            return .appleIntelligenceOff
        case .unavailable(.modelNotReady):
            return .modelDownloading
        case .unavailable:
            return .deviceNotEligible
        }
    }

    /// Loads the speech model in the background so the next on-device
    /// transcription starts quickly. Does nothing if the model is missing.
    static func prewarmSpeech(languageCode: String?) {
        guard #available(macOS 26.0, *), speechStatus == .ready else { return }
        Task.detached(priority: .utility) {
            try? await OnDeviceSpeech.prewarm(languageCode: languageCode)
        }
    }

    /// Nil when this Mac cannot transcribe on-device.
    static func makeLocalTranscriber() -> TranscriptionService.LocalTranscriber? {
        guard speechStatus == .ready else { return nil }
        return { fileURL, languageCode in
            guard #available(macOS 26.0, *) else {
                throw TranscriptionError.transcriptionFailed("On-device transcription needs macOS 26.")
            }
            return try await OnDeviceSpeech.transcribe(fileURL: fileURL, languageCode: languageCode)
        }
    }

    /// Returns a cleanup closure on macOS 26 even while Apple Intelligence is
    /// off: availability is checked on each call, so turning it on later
    /// works without restarting. Unavailable calls throw and the raw
    /// transcript is used.
    static func makeLocalCleanup() -> PostProcessingService.LocalCleanup? {
        guard #available(macOS 26.0, *) else { return nil }
        return { transcript, vocabulary, outputLanguage in
            try await OnDeviceCleanup.clean(
                transcript: transcript,
                vocabulary: vocabulary,
                outputLanguage: outputLanguage
            )
        }
    }
}

@available(macOS 26.0, *)
enum OnDeviceSpeech {
    static let analyzerOptions = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering)

    static func prewarm(languageCode: String?) async throws {
        let requested = languageCode.map { Locale(identifier: $0) } ?? Locale.current
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested),
              await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier }) else { return }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
        try await analyzer.prepareToAnalyze(in: nil)
        await analyzer.cancelAndFinishNow()
    }

    static func transcribe(fileURL: URL, languageCode: String?) async throws -> String {
        let requested = languageCode.map { Locale(identifier: $0) } ?? Locale.current
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw TranscriptionError.transcriptionFailed("On-device transcription doesn't support this language yet.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let collector = Task {
            var parts: [String] = []
            for try await result in transcriber.results {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { parts.append(text) }
            }
            return parts.joined(separator: " ")
        }

        do {
            let audioFile = try AVAudioFile(forReading: fileURL)
            _ = try await SpeechAnalyzer(
                inputAudioFile: audioFile,
                modules: [transcriber],
                // Keep the model loaded for a while so back-to-back dictations
                // do not each pay the load time.
                options: analyzerOptions,
                finishAfterFile: true
            )
            return try await withTaskCancellationHandler {
                try await collector.value
            } onCancel: {
                collector.cancel()
            }
        } catch {
            collector.cancel()
            throw error
        }
    }
}

@available(macOS 26.0, *)
enum OnDeviceCleanup {
    static func clean(transcript: String, vocabulary: [String], outputLanguage: String) async throws -> String {
        // Permissive guardrails: the model only rewrites the user's own words,
        // and the default guardrails refuse ordinary text that mentions
        // sensitive topics.
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        guard model.isAvailable else {
            throw PostProcessingError.cloudUnavailable
        }
        let session = LanguageModelSession(
            model: model,
            instructions: OnDeviceCleanupPrompt.instructions(vocabulary: vocabulary, outputLanguage: outputLanguage)
        )
        let response = try await session.respond(
            to: OnDeviceCleanupPrompt.userMessage(transcript: transcript),
            options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 2048)
        )
        return response.content
    }
}
