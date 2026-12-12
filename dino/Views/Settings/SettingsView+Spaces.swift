//
//  SettingsView+Spaces.swift
//  dino
//
//  Zen-styled Workspaces pane: edits Spaces in-place without switching away from Settings,
//  supports full text editing including clearing, crisp monochrome SF symbols, and contrast-safe swatches.
//

import SwiftUI

extension SettingsView {
    var spacesSection: some View {
        SpacesSettingsContent(store: store)
    }
}

private struct SpacesSettingsContent: View {
    @ObservedObject var store: BrowserStore

    @State private var selectedSpaceId: UUID? = nil
    @State private var draftName: String = ""

    private static let iconChoices: [String] = [
        "folder", "globe", "briefcase", "terminal",
        "sparkles", "book", "bolt", "leaf",
        "music.note", "gamecontroller"
    ]

    private static let atmospherePresets: [(name: String, primary: String, secondary: String?, opacity: Double, grain: Double)] = [
        ("Solitary", "#8AB4F8", nil, 0.34, 0.06),
        ("Twilight", "#C58AF9", "#FF8BCB", 0.42, 0.08),
        ("Forest", "#81C995", "#78D9EC", 0.38, 0.06),
        ("Amber", "#FDD663", "#F28B82", 0.40, 0.08),
        ("Slate", "#9AA0A6", "#8AB4F8", 0.32, 0.05)
    ]

    private var editedSpace: Space {
        let targetId = selectedSpaceId ?? store.activeSpaceId
        return store.spaces.first(where: { $0.id == targetId }) ?? store.activeSpace
    }

    var body: some View {
        let target = editedSpace

        VStack(alignment: .leading, spacing: 22) {
            ZenSettingsGroup(title: "Workspaces") {
                ForEach(Array(store.spaces.enumerated()), id: \.element.id) { idx, space in
                    if idx > 0 {
                        ZenSettingsDivider()
                    }
                    let isEditing = space.id == target.id
                    let accent = Theme.spaceColor(space.colorHex)

                    HStack(spacing: 12) {
                        Image(systemName: space.icon.isEmpty ? "folder" : space.icon)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isEditing ? accent : Theme.muted)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(accent.opacity(isEditing ? 0.18 : 0.10))
                            )

                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text(space.name)
                                    .font(.system(size: 13, weight: isEditing ? .medium : .regular))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)

                                if space.id == store.activeSpaceId {
                                    Text("Active")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(accent.opacity(0.14), in: Capsule())
                                }
                            }

                            let containerText: String = {
                                if let sharedId = space.sharesWithId,
                                   let host = store.spaces.first(where: { $0.id == sharedId }) {
                                    return "Shares cookies with \(host.name)"
                                }
                                return "Isolated container"
                            }()
                            Text(containerText)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted)
                        }

                        Spacer()

                        if space.id != store.activeSpaceId {
                            ZenSettingsPillButton(title: "Switch") {
                                store.switchSpace(id: space.id)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(isEditing ? Theme.chromeFill.opacity(0.6) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedSpaceId = space.id
                        draftName = space.name
                    }
                }

                ZenSettingsDivider()

                HStack {
                    Button {
                        store.isShowingNewSpaceSheet = true
                        SettingsWindowController.shared.bringBrowserWindowForward()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .medium))
                            Text("New Workspace…")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
            }

            ZenSettingsGroup(title: "Customize “\(target.name)”") {
                ZenSettingsRow(title: "Name") {
                    TextField("Workspace name", text: $draftName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 210)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.settingsButtonBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Theme.settingsDivider, lineWidth: 1)
                        )
                        .onChange(of: draftName) { _, newValue in
                            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                store.updateSpace(id: target.id) { $0.name = newValue }
                            }
                        }
                        .onSubmit {
                            let clean = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if clean.isEmpty {
                                draftName = target.name
                            }
                        }
                }

                ZenSettingsDivider()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Icon")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)

                    HStack(spacing: 6) {
                        ForEach(Self.iconChoices, id: \.self) { symbol in
                            let picked = target.icon == symbol
                            Button {
                                store.updateSpace(id: target.id) { $0.icon = symbol }
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(picked ? Color.white : Theme.muted)
                                    .frame(width: 30, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(picked ? Color.accentColor : Theme.settingsButtonBg)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                ZenSettingsDivider()

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Atmosphere presets")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Button("Reset") {
                            store.updateSpace(id: target.id) {
                                $0.gradientColors = [$0.colorHex]
                                $0.gradientOpacity = 0.34
                                $0.grainIntensity = 0.06
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        ForEach(Self.atmospherePresets, id: \.name) { preset in
                            let stops = preset.secondary.map { [preset.primary, $0] } ?? [preset.primary]
                            let isPresetActive = target.colorHex.caseInsensitiveCompare(preset.primary) == .orderedSame
                                && (target.gradientColors ?? []) == stops
                            Button {
                                store.updateSpace(id: target.id) {
                                    $0.colorHex = preset.primary
                                    $0.gradientColors = stops
                                    $0.gradientOpacity = preset.opacity
                                    $0.grainIntensity = preset.grain
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: stops.map { Theme.spaceColor($0) },
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 12, height: 12)
                                    Text(preset.name)
                                        .font(.system(size: 11.5, weight: isPresetActive ? .medium : .regular))
                                        .foregroundStyle(Theme.ink)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(
                                    Capsule().fill(isPresetActive ? Theme.chromeHover : Theme.settingsButtonBg)
                                )
                                .overlay(
                                    Capsule().strokeBorder(isPresetActive ? Color.accentColor : Theme.settingsDivider, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                ZenSettingsDivider()

                ZenSettingsRow(title: "Primary tint") {
                    HStack(spacing: 8) {
                        ForEach(Theme.spaceColors, id: \.name) { item in
                            let isPicked = target.colorHex.caseInsensitiveCompare(item.hex) == .orderedSame
                            colorSwatchButton(hex: item.hex, isPicked: isPicked, name: item.name) {
                                store.updateSpace(id: target.id) {
                                    $0.colorHex = item.hex
                                    if var existing = $0.gradientColors, !existing.isEmpty {
                                        existing[0] = item.hex
                                        $0.gradientColors = existing
                                    } else {
                                        $0.gradientColors = [item.hex]
                                    }
                                }
                            }
                        }
                    }
                }

                ZenSettingsDivider()

                ZenSettingsRow(title: "Secondary glow") {
                    let currentSecondary = target.gradientColors?.dropFirst().first
                    HStack(spacing: 8) {
                        if currentSecondary != nil {
                            Button("Single") {
                                store.updateSpace(id: target.id) { $0.gradientColors = [$0.colorHex] }
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                            .buttonStyle(.plain)
                        }

                        ForEach(Theme.spaceColors, id: \.name) { item in
                            let isPicked = currentSecondary?.caseInsensitiveCompare(item.hex) == .orderedSame
                            colorSwatchButton(hex: item.hex, isPicked: isPicked, name: item.name) {
                                store.updateSpace(id: target.id) {
                                    $0.gradientColors = [$0.colorHex, item.hex]
                                }
                            }
                        }
                    }
                }

                ZenSettingsDivider()

                ZenSettingsRow(title: "Gradient intensity") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { target.gradientOpacity ?? 0.36 },
                                set: { val in store.updateSpace(id: target.id) { $0.gradientOpacity = val } }
                            ),
                            in: 0.0...0.65
                        )
                        .frame(width: 150)

                        Text("\(Int(round((target.gradientOpacity ?? 0.36) * 100)))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                ZenSettingsDivider()

                ZenSettingsRow(title: "Film grain texture") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { target.grainIntensity ?? 0.07 },
                                set: { val in store.updateSpace(id: target.id) { $0.grainIntensity = val } }
                            ),
                            in: 0.0...0.25
                        )
                        .frame(width: 150)

                        Text("\(Int(round((target.grainIntensity ?? 0.07) * 100)))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }

            if store.spaces.count > 1 {
                ZenSettingsGroup(title: "") {
                    ZenSettingsRow(
                        title: "Delete “\(target.name)”",
                        subtitle: "Tabs move safely to your primary workspace."
                    ) {
                        Button("Delete Workspace", role: .destructive) {
                            let idToDelete = target.id
                            store.deleteSpace(id: idToDelete)
                            selectedSpaceId = store.activeSpaceId
                            draftName = store.activeSpace.name
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                    }
                }
            }
        }
        .onAppear {
            if selectedSpaceId == nil {
                selectedSpaceId = store.activeSpaceId
                draftName = store.activeSpace.name
            }
        }
        .onChange(of: store.activeSpaceId) { _, newId in
            if selectedSpaceId == nil || !store.spaces.contains(where: { $0.id == selectedSpaceId }) {
                selectedSpaceId = newId
                draftName = store.activeSpace.name
            }
        }
    }

    private func colorSwatchButton(hex: String, isPicked: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Theme.Motion.hover) { action() }
        } label: {
            ZStack {
                Circle()
                    .fill(Theme.spaceColor(hex))
                    .frame(width: 20, height: 20)
                if isPicked {
                    Circle()
                        .strokeBorder(Theme.onAccentInk(for: hex), lineWidth: 2)
                        .frame(width: 16, height: 16)
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                }
            }
            .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(name.capitalized)
    }
}
