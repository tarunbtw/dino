//
//  SettingsView+Downloads.swift
//  dino
//
//  Created by tarun on 11/10/26.
//

import SwiftUI
import AppKit

extension SettingsView {
    var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            header(title: "Downloads", subtitle: "")

            // Downloads List Card
            card(title: "Recent (\(downloadManager.downloads.count))") {
                if downloadManager.downloads.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.faint)
                            .padding(.top, 8)
                        Text("No downloads yet.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        HStack {
                            Spacer()
                            Button("Clear All") {
                                downloadManager.clearCompleted()
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .padding(.bottom, 8)

                        ForEach(Array(downloadManager.downloads.enumerated()), id: \.element.id) { index, item in
                            downloadSettingsRow(item: item)
                            if index < downloadManager.downloads.count - 1 {
                                SettingsDivider()
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func downloadSettingsRow(item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.iconName)
                .font(.system(size: 20))
                .foregroundStyle(item.statusColor)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.suggestedFilename)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.state.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.statusColor)

                    if !item.formattedSize.isEmpty {
                        Text("•")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.muted)
                        Text(item.formattedSize)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }

                    if let err = item.errorMessage {
                        Text("— \(err)")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            if item.state == .downloading {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 80)

                Button(action: { item.cancel() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            } else if item.state == .completed {
                Button("Open") {
                    downloadManager.openFile(item)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Finder") {
                    downloadManager.showInFinder(item)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button(action: { downloadManager.removeDownload(item) }) {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .help("Remove")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - General Section

}
