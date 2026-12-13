//
//  SettingsView+Appearance.swift
//  dino
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            header(title: "Appearance", subtitle: "")

            // Window translucency / vibrancy
            card(title: "Window") {
                SettingsRow(
                    title: "Translucent Vibrancy",
                    subtitle: "Let desktop wallpaper softly blur through the sidebar and empty tabs.",
                    icon: "rectangle.on.rectangle"
                ) {
                    Toggle("", isOn: $settings.isVibrancyEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            // Sidebar layout controls
            card(title: "Sidebar") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Collapse Sidebar",
                        subtitle: "Hide the vertical tab rail and expand the web stage (⌘S).",
                        icon: "sidebar.left"
                    ) {
                        Toggle("", isOn: $settings.isSidebarCollapsed)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Sidebar Width",
                        subtitle: "Adjust the vertical tab rail between 180 pt and 360 pt.",
                        icon: "arrow.left.and.right"
                    ) {
                        HStack(spacing: 10) {
                            Slider(value: $settings.sidebarWidth, in: 180...360)
                                .frame(width: 132)

                            Text("\(Int(settings.sidebarWidth.rounded())) pt")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.muted)
                                .frame(minWidth: 46, alignment: .trailing)

                            if Int(settings.sidebarWidth.rounded()) != 240 {
                                Button("Reset") {
                                    settings.sidebarWidth = 240
                                }
                                .buttonStyle(SettingsActionButtonStyle())
                            }
                        }
                    }
                }
            }

            // Empty tab wallpaper / backdrop
            card(title: "Backdrop") {
                SettingsRow(
                    title: settings.customBackdropPath.isEmpty ? "Solid Theme (Default)" : "Custom Image / GIF",
                    subtitle: "Shown behind empty tabs and workspace transitions.",
                    icon: "photo"
                ) {
                    HStack(spacing: 10) {
                        backdropThumbnail

                        if !settings.customBackdropPath.isEmpty {
                            Button("Reset") {
                                settings.resetCustomBackdrop()
                            }
                            .buttonStyle(SettingsActionButtonStyle())
                        }

                        Button(settings.customBackdropPath.isEmpty ? "Choose Image…" : "Change…") {
                            pickCustomBackdrop()
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var backdropThumbnail: some View {
        let customPath = settings.customBackdropPath
        if !customPath.isEmpty {
            if let img = settings.cachedBackdropImage {
                BackdropImageView(image: img, animates: true)
                    .frame(width: 56, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.75)
                    )
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 56, height: 34)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.frame)
                .frame(width: 56, height: 34)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.75)
                )
        }
    }

    private func pickCustomBackdrop() {
        let panel = NSOpenPanel()
        panel.title = "Choose Custom Backdrop"
        panel.message = "Select an image or animated GIF for your empty tab backdrop."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .gif, .png, .jpeg, .webP, .tiff]

        if panel.runModal() == .OK, let url = panel.url {
            settings.setCustomBackdrop(from: url)
        }
    }
}
