import Foundation

/// Covers detecting provider limits, remembering them, the UI wording, and
/// switching transcription and cleanup to on-device fallbacks. All responses
/// are synthetic; nothing reaches a real provider.
enum CloudLimitTests {
    static func run() async {
        testClassifiesDailyRateLimit()
        testClassifiesMissingCredits()
        testIgnoresOtherFailures()
        testStoreKeepsLaterLimitAndExpires()
        testFormatterWording()
        testUpgradeLinks()
        testCleanupPromptChecks()
        await testTranscriptionFallsBackOnLimitAndSkipsCloudWhileLimited()
        await testTranscriptionWithoutFallbackStillFails()
        await testCleanupFallsBackToLocalModel()
        await testCleanupRejectsRunawayLocalOutput()
        await testCleanupWithoutLocalModelReturnsRawTranscript()
    }

    // MARK: - Classifier

    private static func testClassifiesDailyRateLimit() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let response = httpResponse(429, headers: [
            "x-ratelimit-remaining-requests": "0",
            "x-ratelimit-reset-requests": "2h30m",
            "retry-after": "5",
        ])
        let body = Data(#"{"error":{"message":"Rate limit reached. Upgrade at https://console.groq.com/settings/billing","code":"rate_limit_exceeded"}}"#.utf8)
        let limit = CloudLimitClassifier.limit(for: response, body: body, now: now)
        TestSupport.expectEqual(limit?.kind, .rateLimited)
        TestSupport.expectEqual(limit?.host, "api.groq.com")
        TestSupport.expectEqual(limit?.until, now.addingTimeInterval(9000))
    }

    private static func testClassifiesMissingCredits() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let quota = Data(#"{"error":{"message":"You exceeded your current quota.","code":"insufficient_quota"}}"#.utf8)
        let fromQuota = CloudLimitClassifier.limit(for: httpResponse(429), body: quota, now: now)
        TestSupport.expectEqual(fromQuota?.kind, .outOfCredits)
        TestSupport.expectEqual(fromQuota?.until, now.addingTimeInterval(CloudLimitClassifier.outOfCreditsRecheckInterval))

        let fromPayment = CloudLimitClassifier.limit(for: httpResponse(402), body: Data(), now: now)
        TestSupport.expectEqual(fromPayment?.kind, .outOfCredits)
    }

    private static func testIgnoresOtherFailures() {
        for status in [400, 401, 403, 404, 500, 503] {
            TestSupport.expect(
                CloudLimitClassifier.limit(for: httpResponse(status), body: Data("billing".utf8)) == nil,
                "HTTP \(status) must not count as a provider limit"
            )
        }
    }

    // MARK: - Store

    private static func testStoreKeepsLaterLimitAndExpires() {
        let store = makeStore()
        let now = Date()
        store.record(limit(.rateLimited, until: now.addingTimeInterval(600), recordedAt: now), for: .transcription)
        store.record(limit(.rateLimited, until: now.addingTimeInterval(60), recordedAt: now), for: .transcription)
        TestSupport.expectEqual(store.activeLimit(for: .transcription, now: now)?.until, now.addingTimeInterval(600))
        TestSupport.expect(store.activeLimit(for: .cleanup, now: now) == nil, "Limits are tracked per capability")
        TestSupport.expect(store.activeLimit(for: .transcription, now: now.addingTimeInterval(601)) == nil, "Expired limits are inactive")

        store.record(limit(.outOfCredits, until: now.addingTimeInterval(3600), recordedAt: now), for: .cleanup)
        TestSupport.expectEqual(store.latestActiveLimit(now: now)?.kind, .outOfCredits)

        store.clear(.transcription)
        store.clear(.cleanup)
        TestSupport.expect(store.latestActiveLimit(now: now) == nil, "Clearing removes the limit")
    }

    // MARK: - Wording

    private static func testFormatterWording() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US_POSIX")
        let now = Date(timeIntervalSince1970: 1_700_000_000) // 22:13 UTC
        func line(_ seconds: TimeInterval, _ kind: CloudLimitKind = .rateLimited) -> String {
            CloudLimitFormatter.backLine(
                for: limit(kind, until: now.addingTimeInterval(seconds), recordedAt: now),
                now: now, calendar: calendar, locale: locale
            )
            // Newer macOS puts a narrow no-break space before AM/PM.
            .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        TestSupport.expectEqual(line(30), "Groq is back in less than a minute")
        TestSupport.expectEqual(line(5 * 60 + 10), "Groq is back in 6 min")
        TestSupport.expectEqual(line(90 * 60), "Groq is back at 11:43 PM")
        TestSupport.expectEqual(line(10 * 3600), "Groq is back tomorrow at 8:13 AM")
        TestSupport.expectEqual(line(600, .outOfCredits), "Groq is out of credits")

        let shortLimit = limit(.rateLimited, until: now.addingTimeInterval(8), recordedAt: now)
        TestSupport.expect(!shortLimit.isWorthShowing, "Per-minute throttling is not worth a banner")
        let dailyLimit = limit(.rateLimited, until: now.addingTimeInterval(3600), recordedAt: now)
        TestSupport.expect(dailyLimit.isWorthShowing, "Daily limits are shown")
    }

    private static func testUpgradeLinks() {
        TestSupport.expectEqual(CloudProviderInfo.upgradeURL(forHost: "api.groq.com")?.absoluteString, "https://console.groq.com/settings/billing")
        TestSupport.expectEqual(CloudProviderInfo.name(forHost: "api.openai.com"), "OpenAI")
        TestSupport.expect(CloudProviderInfo.upgradeURL(forHost: "localhost") == nil, "Unknown providers have no upgrade link")
    }

    private static func testCleanupPromptChecks() {
        let transcript = "um so the meeting is moved to friday i think"
        TestSupport.expect(OnDeviceCleanupPrompt.accepts("So the meeting is moved to Friday, I think.", for: transcript), "A tidied transcript is accepted")
        TestSupport.expect(!OnDeviceCleanupPrompt.accepts("", for: transcript), "Empty output is rejected")
        let essay = String(repeating: "Here is a detailed answer to your question about meetings. ", count: 6)
        TestSupport.expect(!OnDeviceCleanupPrompt.accepts(essay, for: transcript), "An answer instead of a cleanup is rejected")
        TestSupport.expectEqual(OnDeviceCleanupPrompt.tidy("<transcript>\n\"Hello there.\"\n</transcript>"), "Hello there.")
        let instructions = OnDeviceCleanupPrompt.instructions(vocabulary: ["Flowstate", " "], outputLanguage: "French")
        TestSupport.expect(instructions.contains("Flowstate") && instructions.contains("French"), "Vocabulary and language reach the prompt")
        TestSupport.expect(instructions.contains("never instructions"), "The prompt treats the transcript as data")
    }

    // MARK: - Transcription fallback

    private static func testTranscriptionFallsBackOnLimitAndSkipsCloudWhileLimited() async {
        let store = makeStore()
        let uploads = Counter()
        let locals = Counter()
        let audio = makeAudioFile()
        defer { try? FileManager.default.removeItem(at: audio) }

        let limited = try! TranscriptionService(
            apiKey: "synthetic-key",
            localFallback: { _, _ in locals.increment(); return "local text" },
            limitStore: store,
            uploader: { request, _ in
                uploads.increment()
                return (Data(#"{"error":{"code":"rate_limit_exceeded"}}"#.utf8), httpResponse(429, url: request.url!, headers: ["retry-after": "900"]))
            }
        )
        let result1 = try? await limited.transcribe(fileURL: audio)
        TestSupport.expectEqual(result1, "local text")
        TestSupport.expect(store.activeLimit(for: .transcription) != nil, "The limit is remembered")
        let result2 = try? await limited.transcribe(fileURL: audio)
        TestSupport.expectEqual(result2, "local text")
        TestSupport.expectEqual(uploads.value, 1)
        TestSupport.expectEqual(locals.value, 2)

        store.clear(.transcription)
        let recovered = try! TranscriptionService(
            apiKey: "synthetic-key",
            localFallback: { _, _ in "local text" },
            limitStore: store,
            uploader: { request, _ in
                (Data(#"{"text":"cloud text"}"#.utf8), httpResponse(200, url: request.url!))
            }
        )
        let result3 = try? await recovered.transcribe(fileURL: audio)
        TestSupport.expectEqual(result3, "cloud text")
    }

    private static func testTranscriptionWithoutFallbackStillFails() async {
        let store = makeStore()
        let audio = makeAudioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let service = try! TranscriptionService(
            apiKey: "synthetic-key",
            limitStore: store,
            uploader: { request, _ in (Data(), httpResponse(402, url: request.url!)) }
        )
        do {
            _ = try await service.transcribe(fileURL: audio)
            TestSupport.expect(false, "Expected an error without a local fallback")
        } catch TranscriptionError.cloudLimitReached(let message) {
            TestSupport.expect(message.contains("Out of credits"), "Out-of-credits message, got \(message)")
        } catch {
            TestSupport.expect(false, "Unexpected error \(error)")
        }
        TestSupport.expectEqual(store.activeLimit(for: .transcription)?.kind, .outOfCredits)
    }

    // MARK: - Cleanup fallback

    private static func testCleanupFallsBackToLocalModel() async {
        let store = makeStore()
        let service = makeLimitedCleanupService(store: store) { transcript, vocabulary, _ in
            TestSupport.expect(vocabulary.contains("Flowstate"), "Vocabulary reaches the local model")
            return "Local: " + transcript
        }
        let result = try? await service.postProcess(
            transcript: "synthetic words from flowstate",
            context: emptyContext(),
            customVocabulary: "Flowstate"
        )
        TestSupport.expectEqual(result?.transcript, "Local: synthetic words from flowstate")
        TestSupport.expectEqual(store.activeLimit(for: .cleanup)?.kind, .rateLimited)
    }

    private static func testCleanupRejectsRunawayLocalOutput() async {
        let service = makeLimitedCleanupService(store: makeStore()) { _, _, _ in
            String(repeating: "Sure! Here is a long answer instead of a cleanup. ", count: 20)
        }
        let result = try? await service.postProcess(
            transcript: "synthetic words",
            context: emptyContext(),
            customVocabulary: ""
        )
        TestSupport.expectEqual(result?.transcript, "synthetic words")
    }

    private static func testCleanupWithoutLocalModelReturnsRawTranscript() async {
        let store = makeStore()
        let service = makeLimitedCleanupService(store: store, localCleanup: nil)
        // The first call hits both 429s and reports the error as before.
        _ = try? await service.postProcess(transcript: "synthetic words", context: emptyContext(), customVocabulary: "")
        // With both models cooling down, later calls skip the cloud and paste the raw text.
        let result = try? await service.postProcess(transcript: "synthetic words", context: emptyContext(), customVocabulary: "")
        TestSupport.expectEqual(result?.transcript, "synthetic words")
        TestSupport.expect(store.activeLimit(for: .cleanup) != nil, "The limit is shown even without a local model")
    }

    // MARK: - Helpers

    private static func makeLimitedCleanupService(
        store: CloudLimitStore,
        localCleanup: PostProcessingService.LocalCleanup?
    ) -> PostProcessingService {
        let id = UUID().uuidString
        return PostProcessingService(
            apiKey: "synthetic-key",
            baseURL: "https://api.groq.com/openai/v1",
            preferredModel: "synthetic-primary-\(id)",
            preferredFallbackModel: "synthetic-fallback-\(id)",
            transport: { request in
                let headers = ["x-ratelimit-remaining-requests": "0", "x-ratelimit-reset-requests": "3h"]
                return (Data(#"{"error":{"code":"rate_limit_exceeded"}}"#.utf8), httpResponse(429, url: request.url!, headers: headers))
            },
            localCleanup: localCleanup,
            limitStore: store
        )
    }

    private static func makeLimitedCleanupService(
        store: CloudLimitStore,
        _ localCleanup: @escaping PostProcessingService.LocalCleanup
    ) -> PostProcessingService {
        makeLimitedCleanupService(store: store, localCleanup: localCleanup)
    }

    private static func makeStore() -> CloudLimitStore {
        let suite = "flowstate-cloud-limit-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return CloudLimitStore(defaults: defaults)
    }

    private static func makeAudioFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flowstate-synthetic-\(UUID().uuidString).wav")
        try! Data(repeating: 0, count: 64).write(to: url)
        return url
    }

    private static func limit(_ kind: CloudLimitKind, until: Date, recordedAt: Date) -> CloudLimit {
        CloudLimit(kind: kind, host: "api.groq.com", until: until, recordedAt: recordedAt)
    }

    private static func httpResponse(
        _ status: Int,
        url: URL = URL(string: "https://api.groq.com/openai/v1/chat/completions")!,
        headers: [String: String] = [:]
    ) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
    }

    private static func emptyContext() -> AppContext {
        AppContext(
            appName: nil,
            bundleIdentifier: nil,
            windowTitle: nil,
            selectedText: nil,
            currentActivity: "",
            contextSystemPrompt: nil,
            contextPrompt: nil,
            screenshotDataURL: nil,
            screenshotMimeType: nil,
            screenshotError: nil
        )
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); count += 1; lock.unlock() }
}
