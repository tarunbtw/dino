//
//  SettingsView+General.swift
//  dino
//
//  Zen-styled Look, Sidebar Layout, Window Chrome, Search Engine, Software Updates & Import settings.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsView {
    var generalSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            header(title: "General", subtitle: "Look, workspace layout, search, and updates.")

            // Look & Appearance
            card(title: "Appearance") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        appearanceOptionCard(id: "dark", title: "Dark", frameHex: 0x171717, pageHex: 0x1E1E1E, isSystem: false)
                        appearanceOptionCard(id: "light", title: "Light", frameHex: 0xECECED, pageHex: 0xF7F7F8, isSystem: false)
                        appearanceOptionCard(id: "system", title: "System", frameHex: 0x171717, pageHex: 0xECECED, isSystem: true)
                    }

                    Divider()

                    HStack(spacing: 14) {
                        backdropThumbnail

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Custom Backdrop")
                                .font(Theme.font(size: 13, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Text(settings.customBackdropPath.isEmpty ? "Using active Space ambient gradient" : "Custom image or GIF backdrop active")
                                .font(Theme.font(size: 11))
                                .foregroundStyle(Theme.muted)
                        }

                        Spacer()

                        if !settings.customBackdropPath.isEmpty {
                            Button("Reset") {
                                settings.resetCustomBackdrop()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button(settings.customBackdropPath.isEmpty ? "Choose Image…" : "Change…") {
                            pickCustomBackdrop()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // Sidebar & Workspace Layout
            card(title: "Workspace Layout") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        layoutOptionCard(
                            mode: .expanded,
                            title: "Expanded",
                            subtitle: "240pt sidebar + labels"
                        )
                        layoutOptionCard(
                            mode: .collapsed,
                            title: "Collapsed",
                            subtitle: "66pt icon-only rail"
                        )
                        layoutOptionCard(
                            mode: .compact,
                            title: "Compact",
                            subtitle: "Edge-hover drawer (⌘⌥C)"
                        )
                    }

                    Divider()

                    settingToggleRow(
                        title: "Sidebar on Right",
                        caption: "Anchor the workspace rail and Compact hot-edge to the trailing window edge",
                        isOn: $settings.sidebarOnRight
                    )

                    Divider()

                    settingToggleRow(
                        title: "Show New Tab Button at Top",
                        caption: "Pin the + New Tab pill immediately beneath your pinned Essentials grid",
                        isOn: $settings.showNewTabAtTop
                    )

                    Divider()

                    settingToggleRow(
                        title: "Monochrome Traffic Lights",
                        caption: "Subtle resting dots that reveal macOS window controls on hover",
                        isOn: $settings.useMonoWindowControls
                    )

                    Divider()

                    settingToggleRow(
                        title: "Dim Inactive Windows",
                        caption: "Calmly lower backdrop vibrancy saturation when Dino loses focus",
                        isOn: $settings.grayOutInactiveWindows
                    )
                }
            }

            // Search Engine
            card(title: "Search Engine") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Default Search Engine")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Menu {
                            ForEach(searchEngines, id: \.id) { engine in
                                Button {
                                    settings.searchEngine = engine.id
                                } label: {
                                    if settings.searchEngine == engine.id {
                                        Label(engine.label, systemImage: "checkmark")
                                    } else {
                                        Text(engine.label)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(settings.searchEngineLabel)
                                    .font(Theme.font(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.muted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Theme.chromeFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Theme.border, lineWidth: 1)
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    Divider()

                    settingToggleRow(
                        title: "Omnibox Suggestions",
                        caption: "Query DuckDuckGo privacy-respecting instant suggestions while typing",
                        isOn: $settings.searchSuggestions
                    )
                }
            }

            // Software Updates
            card(title: "Software Updates") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.71"
                            Text("Dino v\(ver)")
                                .font(Theme.font(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.ink)

                            switch updater.stage {
                            case .none:
                                Text(updater.statusMessage.isEmpty ? "Up to date" : updater.statusMessage)
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.muted)
                            case .checking:
                                Text("Checking for updates…")
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.muted)
                            case .fetching(let release, let progress):
                                Text("Downloading \(release.version) (\(Int(progress * 100))%)…")
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.accent)
                            case .ready(let release):
                                Text("Dino \(release.version) ready")
                                    .font(Theme.font(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                            case .waiting(let release):
                                Text("Dino \(release.version) available")
                                    .font(Theme.font(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                            case .failed(let error):
                                Text(error)
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(.red)
                            }
                        }

                        Spacer()

                        switch updater.stage {
                        case .ready:
                            Button("Relaunch") { updater.relaunch() }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.accent)
                                .controlSize(.small)
                        case .waiting:
                            if Updater.isHomebrewManaged {
                                Button("Copy Brew Upgrade") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString("brew upgrade --cask dino", forType: .string)
                                    ToastCenter.shared.show("Copied brew upgrade command")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.accent)
                                .controlSize(.small)
                            } else {
                                Button("Install") { updater.install() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Theme.accent)
                                    .controlSize(.small)
                            }
                        case .fetching:
                            EmptyView()
                        default:
                            Button("Check for Updates") { updater.checkByHand() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(updater.checking)
                        }
                    }

                    Divider()

                    Toggle(isOn: Binding(
                        get: { updater.autoInstall },
                        set: { updater.autoInstall = $0 }
                    )) {
                        Text("Check automatically")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                    }
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                }
            }

            // Import
            card(title: "Import") {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import from Arc")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text("Spaces, favorites, and pinned tabs")
                            .font(Theme.font(size: 11))
                            .foregroundStyle(Theme.muted)
                    }

                    Spacer()

                    Button("Import…") {
                        store.isShowingArcImportModal = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func appearanceOptionCard(id: String, title: String, frameHex: UInt32, pageHex: UInt32, isSystem: Bool) -> some View {
        let isSelected = settings.theme == id
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            withAnimation(Theme.Motion.hover) {
                settings.theme = id
            }
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    if isSystem {
                        HStack(spacing: 0) {
                            Color(hex: 0x171717)
                            Color(hex: 0xECECED)
                        }
                    } else {
                        Color(hex: frameHex)
                    }

                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSystem ? Color(hex: 0x262626) : Color(hex: pageHex))
                        .padding(.leading, 18)
                        .padding(.top, 7)
                        .padding(.trailing, 6)
                        .padding(.bottom, 6)
                }
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )

                Text(title)
                    .font(Theme.font(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(shape.fill(isSelected ? Theme.accent.opacity(0.12) : Theme.chromeFill))
            .overlay(shape.strokeBorder(isSelected ? Theme.accent : Theme.border, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(ZenPressableButtonStyle())
        .accessibilityIdentifier("dino.settings.theme.\(id)")
    }

    private func layoutOptionCard(mode: SettingsStore.SidebarLayoutMode, title: String, subtitle: String) -> some View {
        let isSelected = settings.sidebarLayoutMode == mode
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            withAnimation(Theme.Motion.compactSpring) {
                settings.sidebarLayoutMode = mode
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if mode == .expanded {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.accent.opacity(0.35))
                            .frame(width: 24, height: 26)
                    } else if mode == .collapsed {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.accent.opacity(0.35))
                            .frame(width: 10, height: 26)
                    } else {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.accent.opacity(0.6))
                            .frame(width: 3, height: 26)
                    }
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.chromeHover)
                        .frame(height: 26)
                }

                Text(title)
                    .font(Theme.font(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.muted)

                Text(subtitle)
                    .font(Theme.font(size: 10))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(isSelected ? Theme.accent.opacity(0.12) : Theme.chromeFill))
            .overlay(shape.strokeBorder(isSelected ? Theme.accent : Theme.border, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(ZenPressableButtonStyle())
        .accessibilityIdentifier("dino.settings.layout.\(mode.rawValue)")
    }

    private func settingToggleRow(title: String, caption: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.font(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text(caption)
                    .font(Theme.font(size: 11))
                    .foregroundStyle(Theme.muted)
            }
        }
        .toggleStyle(.switch)
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var backdropThumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let customPath = settings.customBackdropPath

        Group {
            if let img = settings.cachedBackdropImage {
                let imgSize = img.size.width > 0 && img.size.height > 0 ? img.size : CGSize(width: 64, height: 40)
                BackdropImageView(image: img, animates: true)
                    .id(customPath)
                    .aspectRatio(imgSize, contentMode: .fill)
            } else {
                ZStack {
                    Theme.page
                    Image(systemName: "paintpalette")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(width: 64, height: 40)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Theme.borderHover, lineWidth: 1)
        }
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
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handlePanel)
        } else {
            panel.begin(completionHandler: handlePanel)
        }
    }
}
