//
//  SettingsView+History.swift
//  dino
//
//  Created by tarun on 11/10/26.
//

import SwiftUI

extension SettingsView {
    var historySection: some View {
        VStack(alignment: .leading, spacing: 20) {
            // History Header & Clear Action
            HStack(alignment: .center) {
                header(title: "History", subtitle: "")

                Spacer()

                if !historyStore.items.isEmpty {
                    Button(action: { showingClearHistoryAlert = true }) {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                            Text("Clear History")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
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

            // Search Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)

                TextField("Search history...", text: $historySearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink)

                if !historySearchQuery.isEmpty {
                    Button(action: { historySearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.faint)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.hover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            // Date Groups List
            let groups = historyStore.grouped(matching: historySearchQuery)

            if groups.isEmpty {
                emptyHistoryView
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            // Date Section Header
                            HStack {
                                Text(group.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.ink)

                                Spacer()

                                Text("\(group.items.count) visit\(group.items.count == 1 ? "" : "s")")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.faint)
                            }
                            .padding(.horizontal, 2)

                            // Group Items Container Card
                            VStack(spacing: 0) {
                                ForEach(group.items) { item in
                                    historyRow(item: item)
                                    if item.id != group.items.last?.id {
                                        Divider().opacity(0.08)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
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
                }
            }
        }
    }

    @ViewBuilder
    func historyRow(item: HistoryItem) -> some View {
        HistoryRowView(item: item, store: store, historyStore: historyStore)
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 12) {
            Image(systemName: historySearchQuery.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
                .font(.system(size: 32))
                .foregroundStyle(Theme.faint)
                .padding(.top, 24)

            Text(historySearchQuery.isEmpty ? "No History" : "No Results")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.muted)

            Text(
                historySearchQuery.isEmpty
                    ? "Visited pages appear here."
                    : "No matches for \"\(historySearchQuery)\"."
            )
            .font(.system(size: 12))
            .foregroundStyle(Theme.faint)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SettingsLayout.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
        )
    }

    // MARK: - Extensions Section

}

private struct HistoryRowView: View {
    let item: HistoryItem
    @ObservedObject var store: BrowserStore
    @ObservedObject var historyStore: HistoryStore

    @State private var isOpenHovered: Bool = false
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
                .frame(width: 58, alignment: .leading)

            if let cached = FaviconService.shared.cachedFavicon(for: item.host) {
                Image(nsImage: cached)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 14, height: 14)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                Text(item.host.isEmpty ? item.url : item.host)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if let url = URL(string: item.url) {
                    store.newTab(url: url, select: true)
                }
            }

            Spacer()

            Button(action: {
                if let url = URL(string: item.url) {
                    store.newTab(url: url, select: true)
                }
            }) {
                Text("Open")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        isOpenHovered ? Theme.accentFaint : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .onHover { isOpenHovered = $0 }

            Button(action: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    historyStore.removeItem(id: item.id)
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDeleteHovered ? Theme.ink : Theme.faint)
                    .frame(width: 20, height: 20)
                    .background(
                        isDeleteHovered ? Theme.hover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .help("Remove from history")
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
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
