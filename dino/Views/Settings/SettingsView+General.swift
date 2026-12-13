//
//  SettingsView+General.swift
//  dino
//

import SwiftUI

extension SettingsView {
    var generalSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            header(title: "General", subtitle: "")

            // Downloads shortcut group
            card(title: "Downloads") {
                SettingsRow(
                    title: "Download location",
                    subtitle: downloadManager.displayPath,
                    icon: "folder"
                ) {
                    HStack(spacing: 8) {
                        Button("Open Folder") {
                            downloadManager.openDownloadsFolder()
                        }
                        .buttonStyle(SettingsActionButtonStyle())

                        Button("All Downloads") {
                            selectedSection = .downloads
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            }

            // Data Import group
            card(title: "Import") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Import from Arc",
                        subtitle: "Bring in spaces, pinned tabs, and workspace colors from Arc.",
                        icon: "square.and.arrow.down"
                    ) {
                        Button("Import from Arc…") {
                            store.isShowingArcImportModal = true
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Import Browser Bookmarks",
                        subtitle: "Bring over bookmarks from Safari or Google Chrome.",
                        icon: "bookmark"
                    ) {
                        Button("Import Bookmarks…") {
                            settings.promptBringThingsOver()
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            }

            // Updates group
            card(title: "Updates") {
                UpdaterSettingsRows(updater: updater)
            }
        }
    }
}
