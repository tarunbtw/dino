//
//  SettingsView+Agent.swift
//  dino
//
//  Created for Dino Browser.
//  Developer settings for Agent, AI model providers, API keys, and endpoints.
//

import SwiftUI
import AppKit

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
    @State private var saveStatusMessage: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headerView

            providerCard
        }
        .onAppear {
            syncFromVault()
        }
    }

    // MARK: - Header

    private var headerView: some View {
        Text("Agent")
            .font(Theme.panelTitleFont)
            .foregroundStyle(Theme.ink)
    }

    // MARK: - Model Configuration Card

    private var providerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Provider Picker Row
            HStack {
                Text("Provider")
                    .font(Theme.font(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)

                Spacer()

                Menu {
                    ForEach(DinoModelProvider.allCases) { provider in
                        Button(action: {
                            activeProvider = provider
                            vault.activeProvider = provider
                            selectedModel = vault.selectedModel
                            apiKeyInput = vault.key(for: provider) ?? ""
                            saveStatusMessage = nil
                        }) {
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
                            .font(Theme.font(size: 12, weight: .medium))
                            .foregroundStyle(Theme.ink)

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.press, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.activeTabHairline, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
            }

            Rectangle()
                .fill(Theme.activeTabHairline)
                .frame(height: 0.5)

            // Model Identifier with Preset Picker & Immediate Sync
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Model")
                        .font(Theme.font(size: 13, weight: .medium))
                        .foregroundStyle(Theme.ink)

                    Spacer()

                    // Presets Dropdown
                    Menu {
                        Text("Presets")
                        Divider()
                        ForEach(activeProvider.availableModels, id: \.self) { m in
                            Button(action: {
                                selectedModel = m
                                vault.selectedModel = m
                                saveStatusMessage = "Model: \(m)"
                            }) {
                                HStack {
                                    Text(m)
                                    if selectedModel == m {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Presets")
                                .font(Theme.font(size: 11, weight: .medium))
                                .foregroundStyle(Theme.muted)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.press, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                }

                HStack(spacing: 8) {
                    TextField("Enter model identifier...", text: $selectedModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .onChange(of: selectedModel) { _, newValue in
                            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                vault.selectedModel = clean
                            }
                        }

                    Button("Save") {
                        let clean = selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            vault.selectedModel = clean
                            saveStatusMessage = "Model saved: \(clean)"
                        }
                    }
                    .controlSize(.small)
                }
            }

            Rectangle()
                .fill(Theme.activeTabHairline)
                .frame(height: 0.5)

            // API Key or Endpoint Row
            if activeProvider.requiresAPIKey {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("API Key")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)

                        Spacer()

                        if vault.hasKey(for: activeProvider) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(hex: 0x8FAE8B))
                                    .frame(width: 5, height: 5)
                                Text("Key saved")
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.faint)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        SecureField("Paste \(activeProvider.displayName) API key...", text: $apiKeyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        Button("Save") {
                            let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                vault.saveKey(trimmed, for: activeProvider)
                                saveStatusMessage = "Key saved"
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if vault.hasKey(for: activeProvider) {
                            Button("Clear", role: .destructive) {
                                vault.deleteKey(for: activeProvider)
                                apiKeyInput = ""
                                saveStatusMessage = "Key removed"
                            }
                            .controlSize(.small)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Endpoint")
                        .font(Theme.font(size: 13, weight: .medium))
                        .foregroundStyle(Theme.ink)

                    HStack(spacing: 8) {
                        TextField("http://localhost:11434/v1", text: $ollamaEndpointInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        Button("Save") {
                            let trimmed = ollamaEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                vault.ollamaEndpoint = trimmed
                                saveStatusMessage = "Endpoint saved"
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            if let msg = saveStatusMessage {
                Text(msg)
                    .font(Theme.font(size: 11))
                    .foregroundStyle(Color(hex: 0x8FAE8B))
            }

            Rectangle()
                .fill(Theme.activeTabHairline)
                .frame(height: 0.5)

            vaultSecurityRow
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.hover)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.activeTabHairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var vaultSecurityRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Vault Encryption")
                    .font(Theme.font(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(vault.isEncrypted ? (vault.isLocked ? "Locked" : "Unlocked (AES-GCM)") : "Standard (0600)")
                    .font(Theme.font(size: 11))
                    .foregroundStyle(vault.isLocked ? .orange : Theme.muted)
            }

            HStack(spacing: 8) {
                SecureField(vault.isEncrypted ? "Enter vault passphrase..." : "Set passphrase to encrypt saved keys...", text: $vaultPassphraseInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                if vault.isLocked {
                    Button("Unlock") {
                        if vault.unlock(passphrase: vaultPassphraseInput) {
                            vaultPassphraseInput = ""
                            syncFromVault()
                            saveStatusMessage = "Vault unlocked"
                        } else {
                            saveStatusMessage = "Incorrect vault passphrase"
                        }
                    }
                    .controlSize(.small)
                } else if vault.isEncrypted {
                    Button("Lock") {
                        vault.lock()
                        apiKeyInput = ""
                        saveStatusMessage = "Vault locked"
                    }
                    .controlSize(.small)

                    Button("Disable") {
                        if vault.disableEncryption(passphrase: vaultPassphraseInput) {
                            vaultPassphraseInput = ""
                            saveStatusMessage = "Vault encryption removed"
                        } else {
                            saveStatusMessage = "Incorrect passphrase to disable encryption"
                        }
                    }
                    .controlSize(.small)
                } else {
                    Button("Encrypt") {
                        let pass = vaultPassphraseInput
                        if vault.enableEncryption(passphrase: pass) {
                            vaultPassphraseInput = ""
                            saveStatusMessage = "Saved API keys encrypted with AES-GCM"
                        }
                    }
                    .controlSize(.small)
                    .disabled(vaultPassphraseInput.isEmpty)
                }
            }
        }
    }

    private func syncFromVault() {
        activeProvider = vault.activeProvider
        selectedModel = vault.selectedModel
        apiKeyInput = vault.key(for: activeProvider) ?? ""
        ollamaEndpointInput = vault.ollamaEndpoint
    }
}
