//
//  SettingsView+General.swift
//  dino
//
//  Zen-styled General pane: Downloads location, Software Updates, and Browser Data Import.
//

import SwiftUI
import AppKit

extension SettingsView {
    var generalSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Downloads
            zenGroup(title: "Downloads") {
                zenRow(title: "Download location") {
                    Button {
                        downloadManager.openDownloadsFolder()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.accentColor)
                            Text("Downloads")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.right")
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
                    .buttonStyle(.plain)
                }
            }

            // Updates
            zenGroup(title: "Updates") {
                zenRow(title: currentVersionTitle, subtitle: updaterStatusText) {
                    updaterActionControl
                }

                zenDivider()

                zenRow(title: "Installation", subtitle: "Check automatically for new Dino releases") {
                    Toggle("", isOn: Binding(
                        get: { updater.autoInstall },
                        set: { updater.autoInstall = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            // Import
            zenGroup(title: "Import") {
                zenRow(
                    title: "Import from Arc",
                    subtitle: "Spaces, essentials, and pinned tabs"
                ) {
                    ZenSettingsPillButton(title: "Import…") {
                        store.isShowingArcImportModal = true
                        SettingsWindowController.shared.bringBrowserWindowForward()
                    }
                }

                zenDivider()

                zenRow(
                    title: "Import from Chrome, Brave, Edge, or HTML",
                    subtitle: "Bring over bookmarks and browsing data"
                ) {
                    ZenSettingsPillButton(title: "Bring Things Over…") {
                        settings.promptBringThingsOver()
                    }
                }
            }
        }
    }

    private var currentVersionTitle: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "Version \(ver)"
    }

    private var updaterStatusText: String {
        switch updater.stage {
        case .none:
            return updater.statusMessage.isEmpty ? "Dino is up to date" : updater.statusMessage
        case .checking:
            return "Checking for updates…"
        case .fetching(let release, let progress):
            return "Downloading \(release.version) (\(Int(progress * 100))%)…"
        case .ready(let release):
            return "Dino \(release.version) ready to relaunch"
        case .waiting(let release):
            return "Dino \(release.version) available"
        case .failed(let error):
            return error
        }
    }

    @ViewBuilder
    private var updaterActionControl: some View {
        switch updater.stage {
        case .ready:
            ZenSettingsPillButton(title: "Relaunch", isPrimary: true) {
                updater.relaunch()
            }
        case .waiting:
            if Updater.isHomebrewManaged {
                ZenSettingsPillButton(title: "Copy Brew Upgrade", isPrimary: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("brew upgrade --cask dino", forType: .string)
                    ToastCenter.shared.show("Copied brew upgrade command")
                }
            } else {
                ZenSettingsPillButton(title: "Install", isPrimary: true) {
                    updater.install()
                }
            }
        case .fetching:
            ProgressView()
                .controlSize(.small)
        default:
            ZenSettingsPillButton(title: "Check for Updates…", isDisabled: updater.checking) {
                updater.checkByHand()
            }
        }
    }
}
