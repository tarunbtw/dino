//
//  SettingsView+Extensions.swift
//  dino
//
//  Created by tarun on 11/10/26.
//

import SwiftUI
import AppKit
import WebKit

extension SettingsView {
    var extensionsSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            header(title: "Extensions", subtitle: "")

            // Add from Chrome Web Store Card
            card(title: "Chrome Web Store") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Store URL or extension ID", text: $webStoreInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .onSubmit { installFromWebStore() }

                        Button(action: { installFromWebStore() }) {
                            if isInstallingExtension {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 60)
                            } else {
                                Text("Install")
                                    .frame(width: 60)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isInstallingExtension || webStoreInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button("Open Store") {
                            let storeURL = URL(string: "https://chromewebstore.google.com")!
                            store.newTab(url: storeURL, select: true)
                        }
                        .buttonStyle(.bordered)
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
            }

            // Developer Mode Card
            card(title: "Developer Mode") {
                HStack(spacing: 12) {
                    Text("Load unpacked extension")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)

                    Spacer()

                    Button("Choose Folder…") {
                        loadUnpackedFolder()
                    }
                    .buttonStyle(.bordered)
                }
            }

            // Installed Extensions List Card
            card(title: "Installed (\(extensionManager.installed.count))") {
                if extensionManager.installed.isEmpty {
                    Text("No extensions installed.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 12) {
                        ForEach(extensionManager.installed) { ext in
                            HStack(spacing: 12) {
                                Image(systemName: "puzzlepiece.extension")
                                    .font(.system(size: 16))
                                    .foregroundStyle(ext.enabled ? Theme.accent : Theme.muted)
                                    .frame(width: 28, height: 28)
                                    .background(Theme.hover, in: RoundedRectangle(cornerRadius: 6))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(ext.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Theme.ink)
                                        Text("v\(ext.version)")
                                            .font(.system(size: 11, weight: .regular))
                                            .foregroundStyle(Theme.muted)
                                        if !ext.fromStore {
                                            Text("Unpacked")
                                                .font(.system(size: 9, weight: .semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Theme.press, in: Capsule())
                                                .foregroundStyle(Theme.muted)
                                        }
                                        if !ext.compatibilityWarnings.isEmpty {
                                            Label("Limited APIs", systemImage: "exclamationmark.triangle.fill")
                                                .font(.system(size: 9, weight: .semibold))
                                                .padding(.horizontal, 5)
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
                                            .font(.system(size: 12))
                                            .foregroundStyle(allSites ? Theme.accent : Theme.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .help(allSites ? "Website Access: Allowed on all requested sites (click to revoke)" : "Website Access: Not granted (click to allow)")
                                }

                                if ext.optionsPath != nil || extensionManager.contexts[ext.id]?.optionsPageURL != nil {
                                    Button(action: {
                                        extensionManager.openOptionsPage(for: ext.id)
                                    }) {
                                        Image(systemName: "gearshape")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Options")
                                }

                                Button(action: {
                                    extensionManager.togglePinned(id: ext.id)
                                }) {
                                    Image(systemName: ext.pinned ? "pin.fill" : "pin")
                                        .font(.system(size: 12))
                                        .foregroundStyle(ext.pinned ? Theme.accent : Theme.muted)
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
                                .tint(Theme.accent)

                                Button(action: {
                                    extensionManager.remove(id: ext.id)
                                }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                                .help("Remove")
                            }
                            .padding(.vertical, 6)

                            if ext.id != extensionManager.installed.last?.id {
                                Divider().opacity(0.1)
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
