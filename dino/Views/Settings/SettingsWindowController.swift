//
//  SettingsWindowController.swift
//  dino
//
//  Dedicated floating macOS Settings window matching Zen Browser's
//  zen-settings-window (separate NSWindow, vibrant 208pt rail, #0A84FF selection).
//

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private(set) var settingsWindow: NSWindow?
    private lazy var fallbackStore = BrowserStore(headless: true, managedByCoordinator: false)

    private override init() {
        super.init()
    }

    /// Opens (or focuses) the dedicated Zen-style Settings window, optionally switching sections.
    func show(section: String? = nil) {
        if DinoHeadlessManager.isHeadless { return }

        if let section = section {
            SettingsStore.shared.activeSection = section
        }

        let window = ensureWindow()
        if !window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        settingsWindow?.performClose(nil)
    }

    func bringBrowserWindowForward() {
        if let win = NSApp.windows.first(where: {
            $0 != settingsWindow && $0 != DinoHeadlessManager.shared.offscreenWindow && $0.isVisible
        }) {
            win.makeKeyAndOrderFront(nil)
        }
    }

    private func ensureWindow() -> NSWindow {
        if let existing = settingsWindow {
            return existing
        }

        let contentRect = NSRect(x: 0, y: 0, width: 780, height: 680)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 720, height: 480)
        window.title = "Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.delegate = self

        // Match Zen settings window: close dot active, miniaturize/zoom dimmed
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false

        let autosaveKey = "DinoSettingsWindow"
        if !window.setFrameAutosaveName(autosaveKey) || UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveKey)") == nil {
            window.center()
        }

        let hostView = SettingsWindowHost(
            coordinator: AppWindowCoordinator.shared,
            settings: SettingsStore.shared,
            fallbackStore: fallbackStore,
            onClose: { [weak window] in window?.performClose(nil) }
        )
        window.contentViewController = NSHostingController(rootView: hostView)
        settingsWindow = window
        return window
    }
}

private struct SettingsWindowHost: View {
    @ObservedObject var coordinator: AppWindowCoordinator
    @ObservedObject var settings: SettingsStore
    let fallbackStore: BrowserStore
    let onClose: () -> Void

    @State private var focusSearchTrigger: Int = 0

    var body: some View {
        let store = coordinator.activeStore ?? fallbackStore
        SettingsView(
            store: store,
            settings: settings,
            focusSearchTrigger: focusSearchTrigger
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(settings.colorScheme)
        .tint(settings.accentColor)
        .background {
            Group {
                Button("Close Settings") { onClose() }.keyboardShortcut("w", modifiers: .command)
                Button("Find Setting") { focusSearchTrigger += 1 }.keyboardShortcut("f", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
            .frame(width: 0, height: 0)
        }
        .onExitCommand {
            onClose()
        }
    }
}
