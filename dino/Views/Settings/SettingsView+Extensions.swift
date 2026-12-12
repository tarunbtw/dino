//
//  SettingsView+Extensions.swift
//  dino
//
//  Zen-styled Extensions management pane with unified row metrics and clean truncation.
//

import SwiftUI
import AppKit
import WebKit

extension SettingsView {
    var extensionsSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZenSettingsGroup(title: "Add Extension") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Chrome Web Store URL or extension ID…", text: $webStoreInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))
                            .onSubmit { installFromWebStore() }

                        ZenSettingsPillButton(
                            title: isInstallingExtension ? "Installing…" : "Install",
                            isPrimary: true,
                            isDisabled: isInstallingExtension || webStoreInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            installFromWebStore()
                        }

                        ZenSettingsPillButton(title: "Open Store") {
                            let storeURL = URL(string: "https://chromewebstore.google.com")!
                            store.newTab(url: storeURL, select: true)
                            if let browserWin = NSApp.windows.first(where: {
                                $0 != SettingsWindowController.shared.settingsWindow && $0 != DinoHeadlessManager.shared.offscreenWindow && $0.isVisible
                            }) {
                                browserWin.makeKeyAndOrderFront(nil)
                            }
                        }
                    }

                    if let errorMessage = extensionErrorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Text(errorMessage)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                ZenSettingsDivider()

                ZenSettingsRow(
                    title: "Developer Mode",
                    subtitle: "Load an unpacked MV2/MV3 folder containing manifest.json"
                ) {
                    ZenSettingsPillButton(title: "Choose Folder…") {
                        loadUnpackedFolder()
                    }
                }
            }

            ZenSettingsGroup(title: "Installed (\(extensionManager.installed.count))") {
                if extensionManager.installed.isEmpty {
                    ZenSettingsRow(title: "No extensions installed") { EmptyView() }
                } else {
                    ForEach(Array(extensionManager.installed.enumerated()), id: \.element.id) { idx, ext in
                        if idx > 0 {
                            ZenSettingsDivider()
                        }

                        HStack(spacing: 12) {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 15))
                                .foregroundStyle(ext.enabled ? Color.accentColor : Theme.muted)
                                .frame(width: 26, height: 26)
                                .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(ext.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Text("v\(ext.version)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.muted)

                                    if !ext.fromStore {
                                        Text("Unpacked")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.settingsButtonBg, in: Capsule())
                                            .foregroundStyle(Theme.muted)
                                    }

                                    if !ext.compatibilityWarnings.isEmpty {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.orange)
                                            .help("Chromium-only APIs not supported in WebKit: \(ext.compatibilityWarnings.joined(separator: ", "))")
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            HStack(spacing: 8) {
                                if extensionManager.hasRequestedHostPermissions(for: ext.id) {
                                    let allSites = extensionManager.hasAllHostPermissions(for: ext.id)
                                    Button {
                                        extensionManager.setAllHostPermissions(!allSites, for: ext.id)
                                    } label: {
                                        Image(systemName: allSites ? "globe.badge.chevron.backward" : "globe")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(allSites ? Color.accentColor : Theme.muted)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                    .help(allSites ? "Website Access: Allowed on all requested sites" : "Website Access: Click to grant all sites")
                                }

                                if ext.optionsPath != nil || extensionManager.contexts[ext.id]?.optionsPageURL != nil {
                                    Button {
                                        extensionManager.openOptionsPage(for: ext.id)
                                    } label: {
                                        Image(systemName: "gearshape")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(Theme.muted)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Options")
                                }

                                Button {
                                    extensionManager.togglePinned(id: ext.id)
                                } label: {
                                    Image(systemName: ext.pinned ? "pin.fill" : "pin")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(ext.pinned ? Color.accentColor : Theme.muted)
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .help(ext.pinned ? "Unpin from Toolbar" : "Pin to Toolbar")

                                Toggle("", isOn: Binding(
                                    get: { ext.enabled },
                                    set: { _ in extensionManager.toggleEnabled(id: ext.id) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)

                                Button {
                                    extensionManager.remove(id: ext.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.muted)
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .help("Remove")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private func installFromWebStore() {
        let input = webStoreInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        isInstallingExtension = true
        extensionErrorMessage = nil
        Task {
            do {
                try await extensionManager.installFromWebStore(idOrURL: input)
                webStoreInput = ""
                isInstallingExtension = false
            } catch {
                extensionErrorMessage = error.localizedDescription
                isInstallingExtension = false
            }
        }
    }

    private func loadUnpackedFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select Unpacked Extension Folder"
        panel.message = "Choose a directory containing manifest.json"
        panel.prompt = "Load"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        let handlePanel: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let folderURL = panel.url else { return }
            isInstallingExtension = true
            extensionErrorMessage = nil
            Task {
                do {
                    try await extensionManager.installUnpacked(folderURL: folderURL)
                    isInstallingExtension = false
                } catch {
                    extensionErrorMessage = error.localizedDescription
                    isInstallingExtension = false
                }
            }
        }
        if let window = SettingsWindowController.shared.settingsWindow ?? NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handlePanel)
        } else {
            panel.begin(completionHandler: handlePanel)
        }
    }
}
