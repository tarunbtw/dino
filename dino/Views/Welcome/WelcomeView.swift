//
//  WelcomeView.swift
//  dino
//

import SwiftUI

struct WelcomeView: View {
    @ObservedObject var settings: SettingsStore
    var store: BrowserStore? = nil
    var onComplete: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible: Bool = false

    init(settings: SettingsStore, store: BrowserStore? = nil, onComplete: (() -> Void)? = nil) {
        self.settings = settings
        self.store = store
        self.onComplete = onComplete
    }

    var body: some View {
        ZStack {
            ZStack {
                WindowVibrancyView(material: .underWindowBackground, blendingMode: .behindWindow)
                Color(hex: 0x121214, opacity: 0.48)
            }
            .ignoresSafeArea()

            VStack {
                WindowDragArea()
                    .frame(height: 38)
                Spacer()
            }
            .zIndex(10)

            VStack(spacing: 28) {
                VStack(spacing: 12) {
                    Text("Dino")
                        .font(.system(size: 44, weight: .semibold))
                        .tracking(-0.9)
                        .foregroundStyle(Color(hex: 0xF5F6F8))
                        .opacity(isVisible ? 1 : 0)
                        .offset(y: isVisible || reduceMotion ? 0 : 10)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.42), value: isVisible)

                    VStack(spacing: 4) {
                        Text("A quiet, native agentic browser for macOS.")
                        Text("Dino is minimal, keyboard-first with CLI & browser agent control")
                    }
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .multilineTextAlignment(.center)
                    .opacity(isVisible ? 1 : 0)
                    .offset(y: isVisible || reduceMotion ? 0 : 10)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.42).delay(0.10), value: isVisible)
                }

                Button(action: finish) {
                    HStack(spacing: 7) {
                        Text("Start Using")
                            .font(.system(size: 13.5, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .buttonStyle(WelcomePillButtonStyle(reduceMotion: reduceMotion))
                .keyboardShortcut(.defaultAction)
                .opacity(isVisible ? 1 : 0)
                .offset(y: isVisible || reduceMotion ? 0 : 8)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.38).delay(0.18), value: isVisible)
            }
            .padding(.horizontal, 36)
        }
        .onAppear {
            if reduceMotion {
                isVisible = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    isVisible = true
                }
            }
        }
    }

    private func finish() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            settings.hasCompletedOnboarding = true
            if settings.hasSeenQuickShortcutsCard {
                store?.openNewTabOmnibox()
            }
            onComplete?()
        }
    }
}

private struct WelcomePillButtonStyle: ButtonStyle {
    let reduceMotion: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(hex: 0x101216))
            .padding(.horizontal, 22)
            .frame(height: 38)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(hex: 0xF1F3F5).opacity(isHovering ? 1.0 : 0.94))
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 12, y: 5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }
}
