//
//  SettingsView+Downloads.swift
//  dino
//
//  Zen-styled Downloads management pane inside the dedicated Settings window.
//

import SwiftUI
import AppKit

extension SettingsView {
    var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            ZenSettingsGroup(title: "Downloads (\(downloadManager.downloads.count))") {
                if downloadManager.downloads.isEmpty {
                    ZenSettingsRow(
                        title: "No recent downloads",
                        subtitle: "Files you download appear here and in your Downloads folder."
                    ) {
                        ZenSettingsPillButton(title: "Open Folder") {
                            downloadManager.openDownloadsFolder()
                        }
                    }
                } else {
                    ForEach(Array(downloadManager.downloads.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            ZenSettingsDivider()
                        }
                        downloadSettingsRow(item: item)
                    }

                    ZenSettingsDivider()

                    ZenSettingsRow(title: "Manage downloads") {
                        HStack(spacing: 8) {
                            ZenSettingsPillButton(title: "Open Folder") {
                                downloadManager.openDownloadsFolder()
                            }
                            if downloadManager.downloads.contains(where: { $0.state != .downloading }) {
                                ZenSettingsPillButton(title: "Clear Completed") {
                                    downloadManager.clearCompleted()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func downloadSettingsRow(item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.iconName)
                .font(.system(size: 16))
                .foregroundStyle(item.statusColor)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.suggestedFilename)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(item.state.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.statusColor)

                    if !item.formattedSize.isEmpty {
                        Text("· \(item.formattedSize)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }

                    if let err = item.errorMessage {
                        Text("— \(err)")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.state == .downloading {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 80)

                Button { item.cancel() } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            } else if item.state == .completed {
                ZenSettingsPillButton(title: "Open") {
                    downloadManager.openFile(item)
                }
                ZenSettingsPillButton(title: "Finder") {
                    downloadManager.showInFinder(item)
                }
            }

            Button { downloadManager.removeDownload(item) } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("Remove")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }
}
