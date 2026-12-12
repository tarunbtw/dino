//
//  SettingsView+About.swift
//  dino
//

import AppKit
import SwiftUI

extension SettingsView {
    var aboutSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            header(title: "About Dino", subtitle: "")

            AboutHeroCard()

            card(title: "Updates") {
                UpdaterSettingsRows(updater: updater)
            }

            card(title: "Environment") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Engine",
                        subtitle: "Native Apple WebKit (WKWebView) on macOS",
                        icon: "safari"
                    ) {
                        Text("WebKit")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Operating System",
                        subtitle: ProcessInfo.processInfo.operatingSystemVersionString,
                        icon: "desktopcomputer"
                    ) {
                        EmptyView()
                    }
                }
            }

            card(title: "Project & Resources") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Source Repository",
                        subtitle: "github.com/t4run/dino",
                        icon: "chevron.left.forwardslash.chevron.right"
                    ) {
                        Button("Open") {
                            if let url = URL(string: "https://github.com/t4run/dino") {
                                store.newTab(url: url, select: true)
                            }
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Report an Issue",
                        subtitle: "Open bug reports or feature feedback on GitHub Issues.",
                        icon: "exclamationmark.bubble"
                    ) {
                        Button("Issues") {
                            if let url = URL(string: "https://github.com/t4run/dino/issues") {
                                store.newTab(url: url, select: true)
                            }
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            }
        }
    }
}

// MARK: - About Hero Card

private struct AboutHeroCard: View {
    @State private var copiedVersion = false

    private var versionString: String {
        "Version \(Updater.currentVersion) (Build \(Updater.currentBuild))"
    }

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(DinoVersion.appName)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.ink)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(versionString, forType: .string)
                    copiedVersion = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        copiedVersion = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(copiedVersion ? "Copied to Clipboard" : versionString)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(copiedVersion ? Color.green : Theme.muted)
                        Image(systemName: copiedVersion ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(copiedVersion ? Color.green : Theme.faint)
                    }
                }
                .buttonStyle(.plain)
                .help("Click to copy version string")
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SettingsLayout.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
        )
    }
}

// MARK: - Shared Updater Rows

struct UpdaterSettingsRows: View {
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(
                title: "Dino \(Updater.currentVersion) (\(Updater.currentBuild))",
                subtitle: updater.statusMessage,
                icon: "arrow.triangle.2.circlepath"
            ) {
                updaterActionControl
            }

            if !Updater.isHomebrewManaged && !Updater.isDevelopmentBuild {
                SettingsDivider()

                SettingsRow(
                    title: "Automatic Updates",
                    subtitle: "Download verified updates in the background and install on relaunch.",
                    icon: "clock.arrow.circlepath"
                ) {
                    Toggle("", isOn: $updater.autoInstall)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var updaterActionControl: some View {
        if Updater.isHomebrewManaged {
            Text("Managed via Homebrew")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.muted)
        } else if Updater.isDevelopmentBuild {
            Text("Local Build")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.muted)
        } else {
            switch updater.stage {
            case .ready(let release):
                Button("Install \(release.version)") {
                    updater.install()
                }
                .buttonStyle(SettingsActionButtonStyle(prominent: true))

            case .waiting:
                Button("Relaunch Dino") {
                    updater.relaunch()
                }
                .buttonStyle(SettingsActionButtonStyle(prominent: true))

            case .fetching(_, let progress):
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .frame(width: 80)
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 11.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                }

            case .checking:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }

            case .none, .failed:
                Button(updater.checking ? "Checking…" : "Check for Updates…") {
                    updater.checkByHand()
                }
                .buttonStyle(SettingsActionButtonStyle())
                .disabled(updater.checking)
            }
        }
    }
}
