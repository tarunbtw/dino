//
//  SettingsView+Agent.swift
//  dino
//
//  Zen-styled Agent pane: model provider, API keys & vault AES-GCM encryption.
//

import SwiftUI

extension SettingsView {
    var agentSection: some View {
        AgentSettingsContent()
    }
}

private struct AgentSettingsContent: View {
    @ObservedObject private var vault = DinoModelVault.shared

    @State private var activeProvider: DinoModelProvider = DinoModelVault.shared.activeProvider
    @State private var selectedModel: String = DinoModelVault.shared.selectedModel
    @State private var apiKeyInput: String = ""
    @State private var ollamaEndpointInput: String = DinoModelVault.shared.ollamaEndpoint
    @State private var vaultPassphraseInput: String = ""
    @State private var statusMessage: String? = nil
    @State private var isStatusError: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZenSettingsGroup(title: "Model") {
                ZenSettingsRow(title: "Provider") {
                    Menu {
                        ForEach(DinoModelProvider.allCases) { provider in
                            Button {
                                activeProvider = provider
                                vault.activeProvider = provider
                                selectedModel = vault.selectedModel
                                apiKeyInput = vault.isLocked ? "" : (vault.key(for: provider) ?? "")
                                statusMessage = nil
                            } label: {
                                if activeProvider == provider {
                                    Label(provider.displayName, systemImage: "checkmark")
                                } else {
                                    Text(provider.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(activeProvider.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.settingsButtonBg)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                ZenSettingsDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Model identifier")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Menu {
                            ForEach(activeProvider.availableModels, id: \.self) { m in
                                Button {
                                    selectedModel = m
                                    vault.selectedModel = m
                                    setStatus("Selected \(m)", isError: false)
                                } label: {
                                    if selectedModel == m {
                                        Label(m, systemImage: "checkmark")
                                    } else {
                                        Text(m)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Presets")
                                    .font(.system(size: 11.5, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    TextField("Enter model identifier…", text: $selectedModel)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))
                        .onChange(of: selectedModel) { _, newValue in
                            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                vault.selectedModel = clean
                            }
                        }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            ZenSettingsGroup(title: "Credentials & Encryption") {
                if vault.isLocked {
                    ZenSettingsRow(
                        title: "Vault locked",
                        subtitle: "Enter your passphrase below to view or update saved API keys"
                    ) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                    }
                    ZenSettingsDivider()
                }

                if activeProvider.requiresAPIKey {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("API Key")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            if vault.hasKey(for: activeProvider) {
                                Text(vault.isLocked ? "Saved (Locked)" : "Saved")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(vault.isLocked ? .orange : .green)
                            }
                        }

                        HStack(spacing: 8) {
                            SecureField(
                                vault.isLocked ? "Unlock vault to view/edit key…" : "Paste \(activeProvider.displayName) API key…",
                                text: $apiKeyInput
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))
                            .disabled(vault.isLocked)

                            ZenSettingsPillButton(
                                title: "Save",
                                isPrimary: true,
                                isDisabled: vault.isLocked || apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ) {
                                let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    vault.saveKey(trimmed, for: activeProvider)
                                    setStatus("API key saved", isError: false)
                                }
                            }

                            if vault.hasKey(for: activeProvider) && !vault.isLocked {
                                ZenSettingsPillButton(title: "Clear") {
                                    vault.deleteKey(for: activeProvider)
                                    apiKeyInput = ""
                                    setStatus("Key removed", isError: false)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Endpoint")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)

                        HStack(spacing: 8) {
                            TextField("http://localhost:11434/v1", text: $ollamaEndpointInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))

                            ZenSettingsPillButton(title: "Save") {
                                let trimmed = ollamaEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    vault.ollamaEndpoint = trimmed
                                    setStatus("Endpoint saved", isError: false)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                ZenSettingsDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Vault Encryption")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text(vault.isEncrypted ? (vault.isLocked ? "Locked" : "Unlocked (AES-GCM)") : "Standard (0600)")
                            .font(.system(size: 11))
                            .foregroundStyle(vault.isLocked ? .orange : Theme.muted)
                    }

                    HStack(spacing: 8) {
                        SecureField(
                            vault.isEncrypted ? "Enter vault passphrase…" : "Set passphrase to encrypt saved keys…",
                            text: $vaultPassphraseInput
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))

                        if vault.isLocked {
                            ZenSettingsPillButton(title: "Unlock", isPrimary: true, isDisabled: vaultPassphraseInput.isEmpty) {
                                if vault.unlock(passphrase: vaultPassphraseInput) {
                                    vaultPassphraseInput = ""
                                    syncFromVault()
                                    setStatus("Vault unlocked", isError: false)
                                } else {
                                    setStatus("Incorrect vault passphrase", isError: true)
                                }
                            }
                        } else if vault.isEncrypted {
                            ZenSettingsPillButton(title: "Lock") {
                                vault.lock()
                                apiKeyInput = ""
                                setStatus("Vault locked", isError: false)
                            }
                            ZenSettingsPillButton(title: "Disable", isDisabled: vaultPassphraseInput.isEmpty) {
                                if vault.disableEncryption(passphrase: vaultPassphraseInput) {
                                    vaultPassphraseInput = ""
                                    setStatus("Vault encryption removed", isError: false)
                                } else {
                                    setStatus("Incorrect passphrase to disable encryption", isError: true)
                                }
                            }
                        } else {
                            ZenSettingsPillButton(title: "Encrypt", isDisabled: vaultPassphraseInput.isEmpty) {
                                if vault.enableEncryption(passphrase: vaultPassphraseInput) {
                                    vaultPassphraseInput = ""
                                    setStatus("Saved API keys encrypted with AES-GCM", isError: false)
                                }
                            }
                        }
                    }

                    if let msg = statusMessage {
                        Text(msg)
                            .font(.system(size: 11))
                            .foregroundStyle(isStatusError ? .red : .green)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .onAppear { syncFromVault() }
    }

    private func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        isStatusError = isError
    }

    private func syncFromVault() {
        activeProvider = vault.activeProvider
        selectedModel = vault.selectedModel
        apiKeyInput = vault.isLocked ? "" : (vault.key(for: activeProvider) ?? "")
        ollamaEndpointInput = vault.ollamaEndpoint
    }
}
