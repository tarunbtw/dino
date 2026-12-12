//
//  dinoApp.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI

struct DinoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    nonisolated static var isUITesting: Bool { CommandLine.arguments.contains("--uitesting") }

    init() {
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
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    SettingsWindowController.shared.show()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .printItem) {
                // Replaces standard Print and Page Setup so ⌘P belongs directly to browser view and ⇧⌘P belongs to Picture-in-Picture
            }
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    AppWindowCoordinator.shared.requestNewWindow()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Private Window") {
                    AppWindowCoordinator.shared.requestNewWindow(isPrivate: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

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
            for window in NSApplication.shared.windows where window != DinoHeadlessManager.shared.offscreenWindow && window != SettingsWindowController.shared.settingsWindow {
                window.orderOut(nil)
            }
            return
        }

        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApplication.shared.windows where window != DinoHeadlessManager.shared.offscreenWindow && window != SettingsWindowController.shared.settingsWindow {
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

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard !DinoHeadlessManager.isHeadless else { return nil }
        let menu = NSMenu()
        let newWindowItem = NSMenuItem(title: "New Window", action: #selector(dockNewWindow(_:)), keyEquivalent: "")
        newWindowItem.target = self
        menu.addItem(newWindowItem)

        let newPrivateItem = NSMenuItem(title: "New Private Window", action: #selector(dockNewPrivateWindow(_:)), keyEquivalent: "")
        newPrivateItem.target = self
        menu.addItem(newPrivateItem)
        return menu
    }

    @objc private func dockNewWindow(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        _ = AppWindowCoordinator.shared.requestNewWindow()
    }

    @objc private func dockNewPrivateWindow(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        _ = AppWindowCoordinator.shared.requestNewWindow(isPrivate: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if DinoHeadlessManager.isHeadless {
            NSApplication.shared.setActivationPolicy(.accessory)
            if let guiPid = DinoCLIManager.getRunningGUIPID(),
               let guiApp = NSRunningApplication(processIdentifier: guiPid) {
                if #available(macOS 14.0, *) {
                    guiApp.activate()
                } else {
                    guiApp.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
                }
                return true
            }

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
            for window in sender.windows where window != DinoHeadlessManager.shared.offscreenWindow && window != SettingsWindowController.shared.settingsWindow {
                window.makeKeyAndOrderFront(self)
                sender.activate(ignoringOtherApps: true)
                return true
            }
            _ = AppWindowCoordinator.shared.requestNewWindow()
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
