//
//  ContentView.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI
import AppKit

struct ContentView: View {
    private static let isRunningTests = !DinoApp.isUITesting && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    let windowId: UUID

    init(windowId: UUID? = nil) {
        self.windowId = windowId ?? AppWindowCoordinator.shared.nextLaunchWindowID()
    }

    var body: some View {
        if DinoHeadlessManager.isHeadless || Self.isRunningTests {
            Color.clear.frame(width: 0, height: 0)
        } else {
            BrowserMainView(store: AppWindowCoordinator.shared.store(for: windowId))
        }
    }
}

private struct BrowserMainView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            BrowserView(store: store)
                .ignoresSafeArea()

            if !settings.hasCompletedOnboarding && !DinoApp.isUITesting {
                WelcomeView(settings: settings, store: store)
                    .transition(.opacity.combined(with: .scale(scale: 1.01)))
                    .zIndex(500)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(WindowSetup(store: store, isVibrancyEnabled: settings.isVibrancyEnabled || !settings.hasCompletedOnboarding))
        .preferredColorScheme(.dark)
        .tint(settings.accentColor)
        .onAppear {
            AppWindowCoordinator.shared.onOpenWindowRequested = { newId in
                openWindow(id: "browser", value: newId)
            }
            for extraId in AppWindowCoordinator.shared.dequeueExtraLaunchWindowIDs() {
                openWindow(id: "browser", value: extraId)
            }
            if !DinoApp.isUITesting {
                DinoAgentServer.shared.start()
            }
        }
    }
}
