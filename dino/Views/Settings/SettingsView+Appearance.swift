//
//  SettingsView+Appearance.swift
//  dino
//
//  Zen-styled Appearance pane matching zen-settings `Appearance`:
//  Toolbar Layout thumbnails, Theme (Dark/Light/System), Chrome toggles & Custom Backdrop.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsView {
    var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Layout (matches Zen Screenshot 3)
            zenGroup(title: "Layout") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        Text("Toolbar layout")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                            .padding(.top, 6)

                        Spacer()

                        HStack(spacing: 8) {
                            zenLayoutThumb(mode: .expanded, title: "Single toolbar")
                            zenLayoutThumb(mode: .collapsed, title: "Collapsed sidebar")
                            zenLayoutThumb(mode: .compact, title: "Compact mode")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }

                zenDivider()

                zenRow(title: "Show tabs on the right") {
                    Toggle("", isOn: $settings.sidebarOnRight)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                zenDivider()

                zenRow(title: "Keep the new tab button above the tabs") {
                    Toggle("", isOn: $settings.showNewTabAtTop)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                zenDivider()

                zenRow(
                    title: "Monochrome traffic lights",
                    subtitle: "Subtle resting window dots that color on hover"
                ) {
                    Toggle("", isOn: $settings.useMonoWindowControls)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                zenDivider()

                zenRow(
                    title: "Dim inactive windows",
                    subtitle: "Calmly desaturate vibrancy when Dino is in the background"
                ) {
                    Toggle("", isOn: $settings.grayOutInactiveWindows)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            // Look & Theme
            zenGroup(title: "Theme & Backdrop") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        Text("Color scheme")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)

                        Spacer()

                        HStack(spacing: 8) {
                            appearanceThemeCard(id: "dark", title: "Dark", frameHex: 0x171717, pageHex: 0x222224, isSystem: false)
                            appearanceThemeCard(id: "light", title: "Light", frameHex: 0xE5E5E7, pageHex: 0xFFFFFF, isSystem: false)
                            appearanceThemeCard(id: "system", title: "System", frameHex: 0x171717, pageHex: 0xFFFFFF, isSystem: true)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                zenDivider()

                zenRow(
                    title: "Custom backdrop",
                    subtitle: settings.customBackdropPath.isEmpty ? "Using active workspace ambient gradient" : "Custom image or GIF active"
                ) {
                    HStack(spacing: 10) {
                        backdropPreviewThumbnail

                        if !settings.customBackdropPath.isEmpty {
                            ZenSettingsPillButton(title: "Reset") {
                                settings.resetCustomBackdrop()
                            }
                        }

                        ZenSettingsPillButton(title: settings.customBackdropPath.isEmpty ? "Choose…" : "Change…") {
                            pickCustomBackdrop()
                        }
                    }
                }
            }
        }
    }

    private func zenLayoutThumb(mode: SettingsStore.SidebarLayoutMode, title: String) -> some View {
        let isSelected = settings.sidebarLayoutMode == mode

        return Button {
            withAnimation(Theme.Motion.compactSpring) {
                settings.sidebarLayoutMode = mode
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    // Zen wallpaper / accent mini frame
                    LinearGradient(
                        colors: [
                            Theme.spaceColor(store.activeSpace.colorHex).opacity(0.75),
                            Theme.spaceColor(store.activeSpace.colorHex).opacity(0.35),
                            Color(hex: 0x1C1C22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    HStack(spacing: 4) {
                        if mode == .expanded {
                            VStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.65)).frame(height: 6)
                                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.3)).frame(height: 4)
                                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.3)).frame(height: 4)
                                Spacer(minLength: 0)
                            }
                            .frame(width: 22)
                            .padding(.top, 2)
                        } else if mode == .collapsed {
                            VStack(spacing: 3) {
                                Circle().fill(Color.white.opacity(0.65)).frame(width: 6, height: 6)
                                Circle().fill(Color.white.opacity(0.3)).frame(width: 6, height: 6)
                                Spacer(minLength: 0)
                            }
                            .frame(width: 10)
                            .padding(.top, 2)
                        }

                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.white.opacity(0.92))
                    }
                    .padding(5)
                }
                .frame(width: 84, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )

                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(width: 88)
            }
            .padding(4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dino.settings.layout.\(mode.rawValue)")
    }

    private func appearanceThemeCard(id: String, title: String, frameHex: UInt32, pageHex: UInt32, isSystem: Bool) -> some View {
        let isSelected = settings.theme == id

        return Button {
            withAnimation(Theme.Motion.hover) {
                settings.theme = id
            }
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    if isSystem {
                        HStack(spacing: 0) {
                            ZStack(alignment: .bottomTrailing) {
                                Color(hex: 0x171717)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color(hex: 0x262628))
                                    .frame(width: 26, height: 28)
                            }
                            ZStack(alignment: .bottomLeading) {
                                Color(hex: 0xE5E5E7)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color.white)
                                    .frame(width: 26, height: 28)
                            }
                        }
                    } else {
                        Color(hex: frameHex)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(hex: pageHex))
                            .padding(.leading, 14)
                            .padding(.top, 6)
                            .padding(.trailing, 4)
                            .padding(.bottom, 4)
                    }
                }
                .frame(width: 68, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Theme.settingsDivider, lineWidth: isSelected ? 2 : 1)
                )

                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dino.settings.theme.\(id)")
    }

    @ViewBuilder
    private var backdropPreviewThumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let customPath = settings.customBackdropPath

        Group {
            if let img = settings.cachedBackdropImage {
                let imgSize = img.size.width > 0 && img.size.height > 0 ? img.size : CGSize(width: 56, height: 34)
                BackdropImageView(image: img, animates: true)
                    .id(customPath)
                    .aspectRatio(imgSize, contentMode: .fill)
            } else {
                let stops = (store.activeSpace.gradientColors ?? [store.activeSpace.colorHex])
                    .map { Theme.spaceColor($0) }
                LinearGradient(
                    colors: stops.isEmpty ? [Theme.page] : stops.map { $0.opacity(0.65) },
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .frame(width: 56, height: 34)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.settingsDivider, lineWidth: 1))
    }

    private func pickCustomBackdrop() {
        let panel = NSOpenPanel()
        panel.title = "Choose Backdrop"
        panel.prompt = "Set Backdrop"
        panel.allowedContentTypes = [.image, .gif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let handlePanel: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                settings.setCustomBackdrop(from: url)
            }
        }
        if let window = SettingsWindowController.shared.settingsWindow ?? NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handlePanel)
        } else {
            panel.begin(completionHandler: handlePanel)
        }
    }
}
