import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()
    var setupWindow: NSWindow?
    private var hubWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NetworkMonitor.shared.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowSetup),
            name: .showSetup,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowSettings),
            name: .showSettings,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowHub),
            name: .showHub,
            object: nil
        )

        let setupDone = appState.hasCompletedSetup
        Task { @MainActor in
            self.configureMeetings()
            if setupDone { MeetingManager.shared.startDetection() }
        }

        if !appState.hasCompletedSetup {
            showSetupWindow()
        } else {
            appState.startHotkeyMonitoring()
            appState.startAccessibilityPolling()
            appState.overlayManager.setIdleBarEnabled(true)
            Task { @MainActor in
                UpdateManager.shared.startPeriodicChecks()
            }

            if !AXIsProcessTrusted() {
                appState.showAccessibilityAlert()
            }
        }

    }

    @MainActor
    private func configureMeetings() {
        let meetings = MeetingManager.shared
        let appState = appState
        meetings.makeTranscriptionService = { try appState.makeTranscriptionService() }
        meetings.summaryConfiguration = {
            MeetingSummaryConfiguration(
                apiKey: appState.apiKey,
                baseURL: appState.apiBaseURL,
                model: appState.postProcessingModel,
                fallbackModel: appState.postProcessingFallbackModel
            )
        }
        meetings.isDictating = { appState.isRecording }
        meetings.onShowPanel = { id in MeetingWindowController.shared.showPanel(for: id) }
        meetings.onShowDetectionPrompt = { app in MeetingWindowController.shared.showDetectionPrompt(appName: app) }
        meetings.onHideDetectionPrompt = { MeetingWindowController.shared.hideDetectionPrompt() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard appState.hasCompletedSetup else { return true }
        if !flag {
            showHubWindow()
        }
        return true
    }

    @objc func handleShowSetup() {
        // Single wizard at a time — opening a second leaks the first's
        // willClose observer and breaks the bail-restore.
        if let existing = setupWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let wasCompleted = appState.hasCompletedSetup
        appState.hasCompletedSetup = false
        appState.stopAccessibilityPolling()
        appState.stopHotkeyMonitoring()
        appState.overlayManager.setIdleBarEnabled(false)
        showSetupWindow()

        // Restore prior state if the user closes the wizard without completing.
        // completeSetup() flips hasCompletedSetup back to true before window.close(),
        // so the !hasCompletedSetup check below correctly skips the restore there.
        if wasCompleted, let window = setupWindow {
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                guard let self = self else { return }
                if !self.appState.hasCompletedSetup {
                    self.appState.hasCompletedSetup = true
                    self.appState.startHotkeyMonitoring()
                    self.appState.startAccessibilityPolling()
                    self.appState.overlayManager.setIdleBarEnabled(true)
                    if self.hubWindow == nil {
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
                self.setupWindow = nil
            }
        }
    }

    /// Settings live in a sheet over the main window, like the rest of the app.
    @objc private func handleShowSettings() {
        showHubWindow()
        HubRouter.shared.showsSettings = true
    }

    @objc private func handleShowHub() {
        showHubWindow()
    }

    func showHubWindow() {
        NSApp.setActivationPolicy(.regular)

        if let hubWindow {
            hubWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingView = NSHostingView(rootView: HubView().environmentObject(appState))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppName.displayName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = NSColor(red: 0.984, green: 0.976, blue: 0.961, alpha: 1)
        window.contentView = hostingView
        window.minSize = NSSize(width: 900, height: 600)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("FlowstateHubWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        hubWindow = window

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            HubRouter.shared.showsSettings = false
            if self?.setupWindow == nil {
                NSApp.setActivationPolicy(.accessory)
            }
            self?.hubWindow = nil
        }
    }

    func showSetupWindow() {
        NSApp.setActivationPolicy(.regular)

        let setupView = SetupView(onComplete: { [weak self] in
            self?.completeSetup()
        })
        .environmentObject(appState)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppName.displayName
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.contentView = NSHostingView(rootView: setupView)
        window.minSize = NSSize(width: 980, height: 680)
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .aqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.isReleasedWhenClosed = false

        self.setupWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    func completeSetup() {
        appState.hasCompletedSetup = true
        setupWindow?.close()
        setupWindow = nil
        NSApp.setActivationPolicy(.accessory)
        appState.startHotkeyMonitoring()
        appState.startAccessibilityPolling()
        appState.overlayManager.setIdleBarEnabled(true)
        Task { @MainActor in
            MeetingManager.shared.startDetection()
            UpdateManager.shared.startPeriodicChecks()
        }

        if !AXIsProcessTrusted() {
            appState.showAccessibilityAlert()
        }

        // Land on Home after onboarding so the new user sees where things live.
        showHubWindow()
    }
}
