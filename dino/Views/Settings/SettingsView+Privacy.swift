//
//  SettingsView+Privacy.swift
//  dino
//

import SwiftUI

extension SettingsView {
    var privacySection: some View {
        let sortedHosts = zapperStore.zappedByHost.keys.sorted()

        return VStack(alignment: .leading, spacing: 26) {
            header(title: "Privacy & Security", subtitle: "")

            // Content blocker rules
            card(title: "Tracking & Ad Blocking") {
                SettingsRow(
                    title: "Content Blocker",
                    subtitle: contentBlocker.isReady
                        ? "Blocks known third-party trackers, beacons, and ad networks inside WebKit."
                        : "Compiling content blocking rule list…",
                    icon: "shield"
                ) {
                    Toggle("", isOn: $contentBlocker.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            // Per-site element zapper rules
            card(title: "Element Zapper Rules (\(sortedHosts.count))") {
                if sortedHosts.isEmpty {
                    SettingsRow(
                        title: "No hidden elements",
                        subtitle: "Press ⌘⇧H on any page to select and hide distracting page elements.",
                        icon: "eye.slash"
                    ) {
                        EmptyView()
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(sortedHosts.enumerated()), id: \.element) { index, host in
                            let count = zapperStore.zappedByHost[host]?.count ?? 0
                            SettingsRow(
                                title: host,
                                subtitle: "\(count) hidden selector\(count == 1 ? "" : "s")",
                                icon: "globe"
                            ) {
                                Button("Reset") {
                                    zapperStore.clearSelectors(for: host)
                                }
                                .buttonStyle(SettingsActionButtonStyle(destructive: true))
                            }

                            if index < sortedHosts.count - 1 {
                                SettingsDivider()
                            }
                        }
                    }
                }
            }

            // Local automation security & runtime endpoints
            card(title: "Local Agent Server & Access") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Navigation Policy",
                        subtitle: "Controls which domains external CLI / Agent automation can visit.",
                        icon: "lock.shield"
                    ) {
                        Picker("", selection: $agentServer.policyMode) {
                            Text("Permissive").tag("permissive")
                            Text("Ask on New Domain").tag("ask")
                            Text("Strict Allowlist").tag("strict")
                        }
                        .labelsHidden()
                        .frame(width: 175)
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Local HTTP Bridge",
                        subtitle: agentServer.isRunning
                            ? "Listening on 127.0.0.1:\(agentServer.port)"
                            : "Not running",
                        icon: "network"
                    ) {
                        StatusDotPill(
                            label: agentServer.isRunning ? "Active" : "Offline",
                            isActive: agentServer.isRunning
                        )
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Unix Socket Bridge",
                        subtitle: DinoUnixSocketBridge.defaultSocketPath,
                        icon: "terminal"
                    ) {
                        StatusDotPill(
                            label: DinoUnixSocketBridge.shared.isListening ? "Listening" : "Inactive",
                            isActive: DinoUnixSocketBridge.shared.isListening
                        )
                    }
                }
            }
        }
    }
}

private struct StatusDotPill: View {
    let label: String
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isActive ? Color.green : Theme.faint)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
        )
    }
}
