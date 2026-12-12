//
//  LookoutLayer.swift
//  dino
//
//  Zen Glance transient link preview overlay:
//  80% card over 0.97-scaled parent page, with detached circular gutter controls.
//

import SwiftUI
import AppKit

struct LookoutLayer: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    let tab: Tab

    @State private var growth: CGFloat = 0
    @State private var isConfirmingClose: Bool = false
    @State private var confirmResetTask: Task<Void, Never>? = nil
    @State private var keepWorkItem: DispatchWorkItem? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            let insetX = max(0, (w * 0.10) * (1 - growth))
            let insetY = max(0, (h * 0.08) * (1 - growth))
            let cornerRadius = max(0, Theme.panelRadius * (1 - growth))

            ZStack {
                // Dimmed frosted backdrop
                Theme.commandDim
                    .ignoresSafeArea()
                    .opacity(Double(1 - growth))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        closeImmediately()
                    }

                // Centered Preview Card + Detached Outside Gutter Action Stack
                HStack(alignment: .top, spacing: 12) {
                    WebStage(tab: tab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.page)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Theme.borderHover, lineWidth: 0.5)
                                .opacity(Double(1 - growth))
                        }
                        .shadow(color: Color.black.opacity(Double(0.42 * (1 - growth))), radius: 28, y: 12)

                    if growth == 0 {
                        VStack(spacing: 10) {
                            GlanceCloseButton(isConfirming: isConfirmingClose) {
                                if isConfirmingClose {
                                    closeImmediately()
                                } else {
                                    confirmResetTask?.cancel()
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        isConfirmingClose = true
                                    }
                                    confirmResetTask = Task {
                                        try? await Task.sleep(for: .seconds(2.2))
                                        guard !Task.isCancelled else { return }
                                        await MainActor.run {
                                            withAnimation(.easeOut(duration: 0.18)) {
                                                isConfirmingClose = false
                                            }
                                        }
                                    }
                                }
                            }

                            GlanceCircleButton(
                                icon: "arrow.up.left.and.arrow.down.right",
                                accent: spaceAccent,
                                help: "Expand as Full Tab"
                            ) {
                                keep(beside: false)
                            }

                            GlanceCircleButton(
                                icon: "rectangle.split.2x1",
                                accent: spaceAccent,
                                help: "Open in Split View"
                            ) {
                                keep(beside: true)
                            }
                        }
                        .padding(.top, 12)
                        .frame(width: 44, alignment: .leading)
                        .transition(.opacity)
                    }
                }
                .padding(.leading, insetX)
                .padding(.trailing, max(0, insetX - (growth == 0 ? 56 : 0)))
                .padding(.vertical, insetY)
            }
            .frame(width: w, height: h)
        }
        .onDisappear {
            confirmResetTask?.cancel()
            confirmResetTask = nil
            keepWorkItem?.cancel()
            keepWorkItem = nil
        }
    }

    private func closeImmediately() {
        guard growth == 0 else { return }
        confirmResetTask?.cancel()
        keepWorkItem?.cancel()
        keepWorkItem = nil
        store.closePeek()
    }

    private func keep(beside: Bool) {
        guard growth == 0 else { return }
        confirmResetTask?.cancel()
        keepWorkItem?.cancel()
        if reduceMotion {
            store.keepPeek(beside: beside)
        } else {
            withAnimation(Theme.Motion.compactSpring) {
                growth = 1
            }
            let item = DispatchWorkItem {
                store.keepPeek(beside: beside)
            }
            keepWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
        }
    }
}

private struct GlanceCircleButton: View {
    let icon: String
    let accent: Color
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background {
                    Circle()
                        .fill(isHovered ? Theme.surfaceHover : Theme.surface)
                        .overlay(Circle().fill(accent.opacity(0.06)))
                }
                .overlay(Circle().strokeBorder(Theme.borderHover, lineWidth: 0.5))
                .shadow(color: Theme.shadowSoft, radius: 6, y: 2)
                .scaleEffect(isHovered ? 1.04 : 1.0)
        }
        .buttonStyle(ZenPressableButtonStyle(scale: 0.96))
        .onHover { isHovered = $0 }
        .animation(Theme.Motion.hover, value: isHovered)
        .help(help)
    }
}

private struct GlanceCloseButton: View {
    let isConfirming: Bool
    let action: () -> Void

    @State private var isHovered = false
    private let confirmRed = Color(hex: 0xDC3545)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                if isConfirming {
                    Text("Close")
                        .font(Theme.font(size: 11.5, weight: .semibold))
                        .transition(.opacity)
                }
            }
            .foregroundStyle(isConfirming ? Color.white : Theme.ink)
            .padding(.horizontal, isConfirming ? 12 : 0)
            .frame(minWidth: 36, minHeight: 36, maxHeight: 36)
            .background {
                Capsule()
                    .fill(isConfirming ? confirmRed : (isHovered ? Theme.surfaceHover : Theme.surface))
            }
            .overlay(Capsule().strokeBorder(isConfirming ? Color.clear : Theme.borderHover, lineWidth: 0.5))
            .shadow(color: Theme.shadowSoft, radius: 6, y: 2)
        }
        .buttonStyle(ZenPressableButtonStyle(scale: 0.96))
        .onHover { isHovered = $0 }
        .animation(Theme.Motion.hover, value: isHovered)
        .help(isConfirming ? "Click again to close Glance" : "Close Glance (Esc)")
    }
}
