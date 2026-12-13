//
//  SettingsView+Extensions.swift
//  dino
//

import AppKit
import SwiftUI
import WebKit

extension SettingsView {
    var extensionsSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            header(title: "Extensions", subtitle: "")

            // Add from Chrome Web Store Card
            card(title: "Chrome Web Store") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("Store URL or extension ID", text: $webStoreInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                            .onSubmit { installFromWebStore() }

                        Button(action: { installFromWebStore() }) {
                            if isInstallingExtension {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("Install")
                            }
                        }
                        .buttonStyle(SettingsActionButtonStyle(prominent: true))
                        .disabled(isInstallingExtension || webStoreInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button("Open Store") {
                            let storeURL = URL(string: "https://chromewebstore.google.com")!
                            store.newTab(url: storeURL, select: true)
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }

                    if let errorMessage = extensionErrorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Text(errorMessage)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(14)
            }

            // Developer Mode Card
            card(title: "Developer Mode") {
                SettingsRow(
                    title: "Load unpacked extension",
                    subtitle: "Choose a local folder containing a manifest.json file.",
                    icon: "folder"
                ) {
                    Button("Choose Folder…") {
                        loadUnpackedFolder()
                    }
                    .buttonStyle(SettingsActionButtonStyle())
                }
            }

            // Installed Extensions List Card
            card(title: "Installed (\(extensionManager.installed.count))") {
                if extensionManager.installed.isEmpty {
                    SettingsRow(
                        title: "No extensions installed",
                        subtitle: "Install an extension from the Chrome Web Store above or load an unpacked folder.",
                        icon: "puzzlepiece.extension"
                    ) {
                        EmptyView()
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(extensionManager.installed.enumerated()), id: \.element.id) { index, ext in
                            HStack(spacing: 12) {
                                Image(systemName: "puzzlepiece.extension")
                                    .font(.system(size: 15))
                                    .foregroundStyle(ext.enabled ? Color.accentColor : Theme.muted)
                                    .frame(width: 28, height: 28)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(ext.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Theme.ink)
                                        Text("v\(ext.version)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Theme.muted)
                                        if !ext.fromStore {
                                            Text("Unpacked")
                                                .font(.system(size: 10, weight: .medium))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.white.opacity(0.08), in: Capsule())
                                                .foregroundStyle(Theme.muted)
                                        }
                                        if !ext.compatibilityWarnings.isEmpty {
                                            Label("Limited APIs", systemImage: "exclamationmark.triangle.fill")
                                                .font(.system(size: 10, weight: .medium))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.16), in: Capsule())
                                                .foregroundStyle(Color.orange)
                                                .help("Chromium-only APIs not supported in WebKit: \(ext.compatibilityWarnings.joined(separator: ", "))")
                                        }
                                    }
                                }

                                Spacer()

                                if extensionManager.hasRequestedHostPermissions(for: ext.id) {
                                    let allSites = extensionManager.hasAllHostPermissions(for: ext.id)
                                    Button(action: {
                                        extensionManager.setAllHostPermissions(!allSites, for: ext.id)
                                    }) {
                                        Image(systemName: allSites ? "globe.badge.chevron.backward" : "globe")
                                            .font(.system(size: 13))
                                            .foregroundStyle(allSites ? Color.accentColor : Theme.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .help(allSites ? "Website Access: Allowed on all requested sites (click to revoke)" : "Website Access: Not granted (click to allow)")
                                }

                                if ext.optionsPath != nil || extensionManager.contexts[ext.id]?.optionsPageURL != nil {
                                    Button(action: {
                                        extensionManager.openOptionsPage(for: ext.id)
                                    }) {
                                        Image(systemName: "gearshape")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Options")
                                }

                                Button(action: {
                                    extensionManager.togglePinned(id: ext.id)
                                }) {
                                    Image(systemName: ext.pinned ? "pin.fill" : "pin")
                                        .font(.system(size: 13))
                                        .foregroundStyle(ext.pinned ? Color.accentColor : Theme.muted)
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

                                Button(action: {
                                    extensionManager.remove(id: ext.id)
                                }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                                .help("Remove")
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .frame(minHeight: SettingsLayout.rowMinHeight)

                            if index < extensionManager.installed.count - 1 {
                                SettingsDivider()
                            }
                        }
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
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handlePanel)
        } else {
            panel.begin(completionHandler: handlePanel)
        }
    }
}
