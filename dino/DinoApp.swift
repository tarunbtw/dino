//
//  dinoApp.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI

@main
struct DinoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    nonisolated static var isUITesting: Bool { CommandLine.arguments.contains("--uitesting") }

    init() {
        signal(SIGPIPE, SIG_IGN)
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])

        if DinoCLIManager.run() {
            exit(0)
        }

        if DinoHeadlessManager.isHeadless {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
    }

    var body: some Scene {
        WindowGroup("Dino", id: "browser", for: UUID.self) { $windowId in
            ContentView(windowId: windowId)
        } defaultValue: {
            AppWindowCoordinator.shared.nextLaunchWindowID()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    Updater.shared.checkByHand()
                }
            }
            CommandGroup(replacing: .printItem) {
                // Replaces standard Print and Page Setup so ⌘P belongs directly to browser view and ⇧⌘P belongs to Picture-in-Picture
            }
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    AppWindowCoordinator.shared.requestNewWindow()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Bring Things Over...") {
                    SettingsStore.shared.promptBringThingsOver()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false

        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil && !DinoApp.isUITesting {
            NSApplication.shared.setActivationPolicy(.prohibited)
            return
        }

        if !DinoApp.isUITesting {
            DinoCLIManager.recordCurrentPID()
        }

        if DinoHeadlessManager.isHeadless {
            NSApplication.shared.setActivationPolicy(.accessory)
            DinoHeadlessManager.shared.start()
            for window in NSApplication.shared.windows where window != DinoHeadlessManager.shared.offscreenWindow {
                window.orderOut(nil)
            }
            return
        }

        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApplication.shared.windows where window != DinoHeadlessManager.shared.offscreenWindow {
                window.makeKeyAndOrderFront(nil)
            }
        }

        if !DinoApp.isUITesting {
            Updater.shared.checkIfDue()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if DinoHeadlessManager.isHeadless {
            // A headless background worker was running, and the human user clicked the Dock icon or launched Dino!
            // Ensure worker retains its background accessory status:
            NSApplication.shared.setActivationPolicy(.accessory)

            // If a regular GUI app is already running, activate it:
            if let guiPid = DinoCLIManager.getRunningGUIPID(),
               let guiApp = NSRunningApplication(processIdentifier: guiPid) {
                if #available(macOS 14.0, *) {
                    guiApp.activate()
                } else {
                    guiApp.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
                }
                return true
            }

            // Spawn the visible GUI browser instance for the human user:
            let appURL = DinoCLIManager.appBundleURL
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.arguments = ["--gui"]
            var env = ProcessInfo.processInfo.environment
            env["DINO_HEADLESS"] = "0"
            config.environment = env
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
                if let error = error {
                    NSLog("[dino] Failed to open GUI browser: %@", error.localizedDescription)
                }
            }
            return true
        }

        if !flag {
            for window in sender.windows where window != DinoHeadlessManager.shared.offscreenWindow {
                window.makeKeyAndOrderFront(self)
                sender.activate(ignoringOtherApps: true)
                return true
            }
            if AppWindowCoordinator.shared.windowCount == 0 {
                _ = AppWindowCoordinator.shared.requestNewWindow()
            } else {
                let appURL = DinoCLIManager.appBundleURL
                let config = NSWorkspace.OpenConfiguration()
                config.arguments = []
                config.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            }
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !DinoHeadlessManager.isHeadless {
            AppWindowCoordinator.shared.persistAllWindows()
        }
        DinoAgentServer.shared.stop()
        DinoCLIManager.cleanupOnExit()
    }
}
