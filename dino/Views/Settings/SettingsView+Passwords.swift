//
//  SettingsView+Passwords.swift
//  dino
//
//  Zen-styled Passwords pane backed by macOS KeychainVault.
//

import SwiftUI
import AppKit

extension SettingsView {
    var passwordsSection: some View {
        PasswordsSectionView()
    }
}

private struct PasswordsSectionView: View {
    @State private var credentials: [StoredCredential] = []
    @State private var searchQuery: String = ""
    @State private var isAddingNew: Bool = false
    @State private var newHost: String = ""
    @State private var newUser: String = ""
    @State private var newPassword: String = ""
    @State private var showNewPassword: Bool = false
    @State private var copiedId: String? = nil
    @State private var errorMessage: String? = nil

    private var filteredCredentials: [StoredCredential] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return credentials }
        return credentials.filter {
            $0.host.lowercased().contains(q) || $0.user.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    TextField("Filter saved logins…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))

                ZenSettingsPillButton(title: isAddingNew ? "Cancel" : "Add Login", isPrimary: !isAddingNew) {
                    withAnimation(Theme.Motion.hover) {
                        isAddingNew.toggle()
                        if !isAddingNew {
                            errorMessage = nil
                            newHost = ""
                            newUser = ""
                            newPassword = ""
                            showNewPassword = false
                        }
                    }
                }
            }

            if isAddingNew {
                ZenSettingsGroup(title: "New Login") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            TextField("Website (e.g. github.com)", text: $newHost)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))

                            TextField("Username or email", text: $newUser)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))
                        }

                        HStack(spacing: 8) {
                            Group {
                                if showNewPassword {
                                    TextField("Password", text: $newPassword)
                                } else {
                                    SecureField("Password", text: $newPassword)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.settingsDivider, lineWidth: 1))

                            Button {
                                showNewPassword.toggle()
                            } label: {
                                Image(systemName: showNewPassword ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 28, height: 28)
                                    .background(Theme.settingsButtonBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            ZenSettingsPillButton(title: "Save", isPrimary: true) {
                                saveNewCredential()
                            }
                        }

                        if let err = errorMessage {
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(14)
                }
            }

            ZenSettingsGroup(title: "Saved Logins (\(filteredCredentials.count))") {
                if filteredCredentials.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "key")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.faint)
                        Text(credentials.isEmpty ? "No saved passwords" : "No matching logins")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text(credentials.isEmpty ? "Logins are stored securely in macOS Keychain." : "No matches for “\(searchQuery)”.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    ForEach(Array(filteredCredentials.enumerated()), id: \.element.id) { index, cred in
                        if index > 0 {
                            ZenSettingsDivider()
                        }

                        HStack(spacing: 12) {
                            Image(systemName: "globe")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(cred.host)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                Text(cred.user)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }

                            Spacer()

                            ZenSettingsPillButton(title: copiedId == cred.id ? "Copied" : "Copy") {
                                copyPassword(for: cred)
                            }

                            Button {
                                deleteCredential(cred)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .help("Delete login")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                    }
                }
            }
        }
        .onAppear { refreshList() }
    }

    private func refreshList() {
        credentials = KeychainVault.shared.allCredentials()
    }

    private func saveNewCredential() {
        let cleanH = newHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanU = newUser.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanH.isEmpty, !cleanU.isEmpty, !newPassword.isEmpty else {
            errorMessage = "Fill in website, username, and password."
            return
        }
        errorMessage = nil
        if KeychainVault.shared.save(host: cleanH, user: cleanU, secret: newPassword) {
            newHost = ""
            newUser = ""
            newPassword = ""
            showNewPassword = false
            isAddingNew = false
            refreshList()
        } else {
            errorMessage = "Failed to save into macOS Keychain."
        }
    }

    private func copyPassword(for cred: StoredCredential) {
        Task.detached(priority: .userInitiated) {
            guard let password = KeychainVault.shared.readPassword(for: cred) else { return }
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(password, forType: .string)
                copiedId = cred.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if copiedId == cred.id {
                        copiedId = nil
                    }
                }
            }
        }
    }

    private func deleteCredential(_ cred: StoredCredential) {
        if KeychainVault.shared.delete(credential: cred) {
            refreshList()
        }
    }
}
