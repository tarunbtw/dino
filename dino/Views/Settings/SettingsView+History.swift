//
//  SettingsView+History.swift
//  dino
//
//  Zen-styled History pane with search filter, grouped visits & browser window opening.
//

import SwiftUI
import AppKit

extension SettingsView {
    var historySection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    TextField("Search history…", text: $historySearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)
                    if !historySearchQuery.isEmpty {
                        Button { historySearchQuery = "" } label: {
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

                if !historyStore.items.isEmpty {
                    Button("Clear History…", role: .destructive) {
                        showingClearHistoryAlert = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .confirmationDialog("Clear Browsing History?", isPresented: $showingClearHistoryAlert, titleVisibility: .visible) {
                        Button("Clear All History", role: .destructive) {
                            historyStore.clear()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Removes all \(historyStore.items.count) items from local history.")
                    }
                }
            }

            let groups = historyStore.grouped(matching: historySearchQuery)

            if groups.isEmpty {
                ZenSettingsGroup(title: "") {
                    VStack(spacing: 8) {
                        Image(systemName: historySearchQuery.isEmpty ? "clock" : "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.faint)
                        Text(historySearchQuery.isEmpty ? "No History" : "No Results")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text(historySearchQuery.isEmpty ? "Visited pages appear here." : "No matches for “\(historySearchQuery)”.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(groups) { group in
                        ZenSettingsGroup(title: "\(group.title) (\(group.items.count))") {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    ZenSettingsDivider()
                                }
                                HistoryRowView(item: item, store: store, historyStore: historyStore)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct HistoryRowView: View {
    let item: HistoryItem
    @ObservedObject var store: BrowserStore
    @ObservedObject var historyStore: HistoryStore

    @State private var isDeleteHovered: Bool = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    var body: some View {
        HStack(spacing: 12) {
            Text(Self.timeFormatter.string(from: item.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.faint)
                .frame(width: 56, alignment: .leading)

            if let cached = FaviconService.shared.cachedFavicon(for: item.host) {
                Image(nsImage: cached)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 15, height: 15)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 15, height: 15)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                Text(item.host.isEmpty ? item.url : item.host)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }

            Spacer()

            ZenSettingsPillButton(title: "Open") {
                if let url = URL(string: item.url) {
                    store.newTab(url: url, select: true)
                    if let browserWin = NSApp.windows.first(where: {
                        $0 != SettingsWindowController.shared.settingsWindow && $0 != DinoHeadlessManager.shared.offscreenWindow && $0.isVisible
                    }) {
                        browserWin.makeKeyAndOrderFront(nil)
                    }
                }
            }

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    historyStore.removeItem(id: item.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDeleteHovered ? Theme.ink : Theme.faint)
                    .frame(width: 24, height: 24)
                    .background(isDeleteHovered ? Theme.chromeHover : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .help("Remove from history")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contextMenu {
            Button("Open in New Tab") {
                if let url = URL(string: item.url) {
                    store.newTab(url: url, select: true)
                }
            }
            Button("Copy Link Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url, forType: .string)
            }
            Divider()
            Button("Delete from History", role: .destructive) {
                historyStore.removeItem(id: item.id)
            }
        }
    }
}
