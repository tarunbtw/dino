//
//  SettingsView+Bookmarks.swift
//  dino
//
//  Zen-styled Bookmarks pane with safe line truncation & unified card layout.
//

import SwiftUI
import AppKit

extension SettingsView {
    var bookmarksSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            ZenSettingsGroup(title: "Bookmarks (\(settings.bookmarks.count))") {
                if settings.bookmarks.isEmpty {
                    ZenSettingsRow(
                        title: "No saved bookmarks",
                        subtitle: "Press ⌘D on any page to save a bookmark."
                    ) {
                        ZenSettingsPillButton(title: "Import…") {
                            settings.promptBringThingsOver()
                        }
                    }
                } else {
                    ForEach(Array(settings.bookmarks.enumerated()), id: \.element.id) { idx, bookmark in
                        if idx > 0 {
                            ZenSettingsDivider()
                        }

                        HStack(spacing: 12) {
                            Image(systemName: "bookmark")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(bookmark.title)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Text(bookmark.url)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            ZenSettingsPillButton(title: "Open") {
                                store.openBookmark(bookmark)
                                if let browserWin = NSApp.windows.first(where: {
                                    $0 != SettingsWindowController.shared.settingsWindow && $0 != DinoHeadlessManager.shared.offscreenWindow && $0.isVisible
                                }) {
                                    browserWin.makeKeyAndOrderFront(nil)
                                }
                            }

                            Button {
                                settings.removeBookmark(id: bookmark.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .help("Delete bookmark")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                    }

                    ZenSettingsDivider()

                    ZenSettingsRow(title: "Import bookmarks from HTML or browser") {
                        ZenSettingsPillButton(title: "Import…") {
                            settings.promptBringThingsOver()
                        }
                    }
                }
            }
        }
    }
}
