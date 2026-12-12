//
//  SettingsView+Shortcuts.swift
//  dino
//

import SwiftUI

extension SettingsView {
    var shortcutsSection: some View {
        let query = shortcutsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .center) {
                header(title: "Shortcuts", subtitle: "")
                Spacer()
                shortcutFilterField
            }

            let filteredGroups: [ShortcutGroup] = Self.shortcutGroups.compactMap { group in
                guard !query.isEmpty else { return group }
                let matches = group.items.filter {
                    $0.title.lowercased().contains(query)
                        || $0.keys.joined(separator: " ").lowercased().contains(query)
                        || group.title.lowercased().contains(query)
                }
                guard !matches.isEmpty else { return nil }
                return ShortcutGroup(id: group.id, title: group.title, items: matches)
            }

            if filteredGroups.isEmpty {
                card(title: "No Shortcuts Found") {
                    SettingsRow(
                        title: "No shortcuts matched \"\(shortcutsSearchQuery)\"",
                        subtitle: "Try searching by action (tab, split, space, reader) or modifier.",
                        icon: "command"
                    ) {
                        Button("Clear") {
                            shortcutsSearchQuery = ""
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            } else {
                ForEach(filteredGroups) { group in
                    card(title: group.title) {
                        VStack(spacing: 0) {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                SettingsRow(
                                    title: item.title,
                                    subtitle: item.detail
                                ) {
                                    ShortcutKeycaps(keys: item.keys)
                                }

                                if index < group.items.count - 1 {
                                    SettingsDivider()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var shortcutFilterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.muted)

            TextField("Filter shortcuts…", text: $shortcutsSearchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink)
                .frame(width: 150)

            if !shortcutsSearchQuery.isEmpty {
                Button(action: { shortcutsSearchQuery = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SettingsLayout.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
        )
    }

    private struct ShortcutItem: Identifiable {
        let id: String
        let title: String
        var detail: String? = nil
        let keys: [String]
    }

    private struct ShortcutGroup: Identifiable {
        let id: String
        let title: String
        let items: [ShortcutItem]
    }

    private static let shortcutGroups: [ShortcutGroup] = [
        ShortcutGroup(
            id: "navigation",
            title: "Navigation & Page",
            items: [
                ShortcutItem(id: "nav-url", title: "Focus Address Bar", keys: ["⌘", "L"]),
                ShortcutItem(id: "nav-palette", title: "Command Palette", keys: ["⌘", "K"]),
                ShortcutItem(id: "nav-quickopen", title: "Open Tab Search", keys: ["⌘", "⇧", "O"]),
                ShortcutItem(id: "nav-reload", title: "Reload Page", keys: ["⌘", "R"]),
                ShortcutItem(id: "nav-back", title: "Go Back", keys: ["⌘", "["]),
                ShortcutItem(id: "nav-forward", title: "Go Forward", keys: ["⌘", "]"]),
                ShortcutItem(id: "nav-find", title: "Find in Page", keys: ["⌘", "F"]),
                ShortcutItem(id: "nav-print", title: "Print Page", keys: ["⌘", "P"]),
                ShortcutItem(id: "nav-zoom-in", title: "Zoom In", keys: ["⌘", "+"]),
                ShortcutItem(id: "nav-zoom-out", title: "Zoom Out", keys: ["⌘", "−"]),
                ShortcutItem(id: "nav-zoom-reset", title: "Reset Zoom", keys: ["⌘", "0"])
            ]
        ),
        ShortcutGroup(
            id: "tabs",
            title: "Tabs & Windows",
            items: [
                ShortcutItem(id: "tab-new", title: "New Tab", keys: ["⌘", "T"]),
                ShortcutItem(id: "tab-reopen", title: "Reopen Closed Tab", keys: ["⌘", "⇧", "T"]),
                ShortcutItem(id: "tab-close", title: "Close Active Tab", keys: ["⌘", "W"]),
                ShortcutItem(id: "tab-pin", title: "Pin / Unpin Tab", keys: ["⌘", "⌥", "P"]),
                ShortcutItem(id: "tab-prev", title: "Previous Tab", keys: ["⌘", "{"]),
                ShortcutItem(id: "tab-next", title: "Next Tab", keys: ["⌘", "}"]),
                ShortcutItem(id: "tab-switch", title: "Quick Switch Recent Tab", keys: ["⌃", "Tab"]),
                ShortcutItem(id: "tab-incognito", title: "New Incognito Tab", keys: ["⌘", "⇧", "N"]),
                ShortcutItem(id: "win-new", title: "New Window", keys: ["⌘", "N"]),
                ShortcutItem(id: "win-close", title: "Close Window", keys: ["⌘", "⇧", "W"]),
                ShortcutItem(id: "split-toggle", title: "Open / Toggle Split View", keys: ["⌘", "⌥", "S"]),
                ShortcutItem(id: "split-swap", title: "Swap Split Panes", keys: ["⌘", "⌃", "S"])
            ]
        ),
        ShortcutGroup(
            id: "spaces",
            title: "Spaces & Sidebar",
            items: [
                ShortcutItem(id: "spc-sidebar", title: "Toggle Sidebar Collapse", keys: ["⌘", "S"]),
                ShortcutItem(id: "spc-next", title: "Next Space", keys: ["⌘", "⌃", "]"]),
                ShortcutItem(id: "spc-prev", title: "Previous Space", keys: ["⌘", "⌃", "["]),
                ShortcutItem(id: "spc-num", title: "Switch to Space 1–9", keys: ["⌃", "1–9"])
            ]
        ),
        ShortcutGroup(
            id: "tools",
            title: "Tools & Settings",
            items: [
                ShortcutItem(id: "tls-agent", title: "Toggle Agent Autopilot", keys: ["⌘", "⇧", "A"]),
                ShortcutItem(id: "tls-reader", title: "Toggle Reader Mode", keys: ["⌘", "⇧", "R"]),
                ShortcutItem(id: "tls-pip", title: "Picture-in-Picture", keys: ["⌘", "⇧", "P"]),
                ShortcutItem(id: "tls-zapper", title: "Element Zapper", keys: ["⌘", "⇧", "H"]),
                ShortcutItem(id: "tls-bookmark", title: "Bookmark Current Page", keys: ["⌘", "D"]),
                ShortcutItem(id: "tls-ext", title: "Extensions Modal", keys: ["⌘", "E"]),
                ShortcutItem(id: "tls-history", title: "Open History", keys: ["⌘", "Y"]),
                ShortcutItem(id: "tls-settings", title: "Open Settings", keys: ["⌘", ","]),
                ShortcutItem(id: "tls-dev", title: "Toggle Developer Drawer", keys: ["⌘", "⌥", "I"])
            ]
        )
    ]
}

// MARK: - Keycap Pill Badge

private struct ShortcutKeycaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.ink.opacity(0.9))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
                    )
            }
        }
    }
}
