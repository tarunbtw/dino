//
//  SettingsView+Spaces.swift
//  dino
//

import AppKit
import SwiftUI

extension SettingsView {
    var spacesSection: some View {
        let activeSpace = store.activeSpace

        return VStack(alignment: .leading, spacing: 26) {
            header(title: "Spaces", subtitle: "")

            // Spaces List & Selection
            card(title: "Your Spaces") {
                VStack(spacing: 0) {
                    ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, s in
                        let isSelected = s.id == store.activeSpaceId

                        Button {
                            store.switchSpace(id: s.id)
                        } label: {
                            HStack(spacing: 12) {
                                SpaceGlyphBadge(
                                    icon: s.icon,
                                    colorHex: s.colorHex,
                                    size: 24
                                )

                                Text(s.name)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(Theme.ink)

                                Spacer()

                                if index < 9 {
                                    Text("⌃\(index + 1)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.faint)
                                }

                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(minHeight: SettingsLayout.rowMinHeight)
                            .background(isSelected ? Color.white.opacity(0.04) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        SettingsDivider()
                    }

                    SettingsRow(
                        title: "Create a New Space",
                        subtitle: "Organize tabs into separate workspaces with distinct icons and colors.",
                        icon: "plus.circle"
                    ) {
                        Button("New Space…") {
                            store.isShowingNewSpaceSheet = true
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            }

            // Edit Active Space
            card(title: "Space Details: \(activeSpace.name)") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Name",
                        subtitle: "Shown in the sidebar space switcher.",
                        icon: "character.cursor.ibeam"
                    ) {
                        TextField("Space Name", text: Binding(
                            get: { store.spaces.first(where: { $0.id == activeSpace.id })?.name ?? activeSpace.name },
                            set: { newName in
                                guard let idx = store.spaces.firstIndex(where: { $0.id == activeSpace.id }) else { return }
                                store.spaces[idx].name = newName
                            }
                        ))
                        .onSubmit {
                            guard let idx = store.spaces.firstIndex(where: { $0.id == activeSpace.id }) else { return }
                            let clean = store.spaces[idx].name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                store.spaces[idx].name = clean
                                store.persistSession()
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Color",
                        subtitle: "Accent color used for the space badge.",
                        icon: "paintpalette"
                    ) {
                        HStack(spacing: 8) {
                            ForEach(Theme.spaceColors, id: \.name) { item in
                                let isPicked = activeSpace.colorHex.lowercased() == item.hex.lowercased()
                                Button(action: {
                                    if let idx = store.spaces.firstIndex(where: { $0.id == activeSpace.id }) {
                                        store.spaces[idx].colorHex = item.hex
                                        store.persistSession()
                                    }
                                }) {
                                    ZStack {
                                        Circle()
                                            .fill(Theme.spaceColor(item.hex))
                                            .frame(width: 20, height: 20)

                                        if isPicked {
                                            Circle()
                                                .strokeBorder(Theme.ink, lineWidth: 2)
                                                .frame(width: 20, height: 20)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .help(item.name.capitalized)
                            }
                        }
                    }
                }
            }

            // Delete Space
            if store.spaces.count > 1 {
                card(title: "Delete Space") {
                    SettingsRow(
                        title: "Delete “\(activeSpace.name)”",
                        subtitle: "Tabs move to your primary space.",
                        icon: "trash"
                    ) {
                        Button("Delete Space", role: .destructive) {
                            store.deleteSpace(id: activeSpace.id)
                        }
                        .buttonStyle(SettingsActionButtonStyle(destructive: true))
                    }
                }
            }
        }
    }
}
