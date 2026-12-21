import Foundation

@main
struct FlowstateTests {
    static func main() async {
        await AppContextServiceTests.run()
        await ContextCaptureTests.run()
        await LLMAPITransportTests.run()
        TemperatureCapabilityCacheTests.run()
        ModelConfigurationTests.run()
        RecordingCaptureTimingTests.run()
        RecordingTimerPreferenceTests.run()
        ShortcutCleanupPreferenceTests.run()
        OriginalFieldInsertionPreferenceTests.run()
        ShortcutCoreTests.run()
        SemanticVersionTests.run()
        UpdateSignatureVerifierTests.run()
        LLMCooldownManagerTests.run()
        PostProcessingServiceTests.run()
        TranscriptionErrorPresentationCoreTests.run()
        TranscriptTextCoreTests.run()
        AppTextInsertionCoreTests.run()
        AppTextInsertionDispatchTests.run()
        await TranscriptionServiceTests.run()
        await APIConfigurationDraftTests.run()
        await MeetingCoreTests.run()
        await CloudLimitTests.run()
        print("FlowstateTests passed")
    }
}
