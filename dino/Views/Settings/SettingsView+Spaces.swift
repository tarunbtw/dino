//
//  SettingsView+Spaces.swift
//  dino
//
//  Zen-styled Space management: crisp SF icons, cookie containers, Oklab dual-stop ambient gradients & film grain.
//

import SwiftUI

extension SettingsView {
    private static let spaceIconChoices: [String] = [
        "sparkles", "folder.fill", "globe", "briefcase.fill",
        "terminal.fill", "book.fill", "gamecontroller.fill", "bolt.fill",
        "leaf.fill", "music.note", "film.fill", "cart.fill"
    ]

    private static let atmospherePresets: [(name: String, primary: String, secondary: String?, opacity: Double, grain: Double)] = [
        ("Solitary Mist", "#8AB4F8", nil, 0.34, 0.06),
        ("Twilight Rose", "#7A6CF6", "#EA6A9C", 0.42, 0.08),
        ("Deep Forest", "#34A853", "#2E7D8C", 0.38, 0.06),
        ("Sunset Amber", "#F97316", "#D946EF", 0.40, 0.08),
        ("Arctic Slate", "#64748B", "#38BDF8", 0.32, 0.05)
    ]

    var spacesSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            header(title: "Spaces", subtitle: "Organize contexts, isolated cookies, and Zen ambient gradients.")

            // Spaces List & Selection
            card(title: "Your Workspaces") {
                VStack(spacing: 6) {
                    ForEach(store.spaces) { s in
                        let isSelected = s.id == store.activeSpaceId
                        let accent = Theme.spaceColor(s.colorHex)

                        HStack(spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(accent.opacity(isSelected ? 0.24 : 0.14))
                                    .frame(width: 28, height: 28)
                                Image(systemName: s.icon.isEmpty ? "sparkles" : s.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(accent)
                            }

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(s.name)
                                    .font(Theme.font(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.ink)

                                let containerSummary: String = {
                                    if let sharedId = s.sharesWithId,
                                       let target = store.spaces.first(where: { $0.id == sharedId }) {
                                        return "Shares cookies with \(target.name)"
                                    }
                                    return "Isolated session container"
                                }()
                                Text(containerSummary)
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }

                            Spacer()

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(accent)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? Theme.chromeHover : Theme.chromeFill.opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isSelected ? accent.opacity(0.45) : Theme.border, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.switchSpace(id: s.id)
                        }
                    }

                    Button {
                        store.isShowingNewSpaceSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                            Text("New Workspace…")
                                .font(Theme.font(size: 13, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Theme.chromeFill.opacity(0.4))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .padding(.top, 4)
                }
            }

            // Edit Active Space + Zen Oklab Atmosphere
            let activeSpace = store.activeSpace
            let activeAccent = Theme.spaceColor(activeSpace.colorHex)

            card(title: "Edit “\(activeSpace.name)”") {
                VStack(alignment: .leading, spacing: 16) {
                    // Name
                    HStack {
                        Text("Name")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 90, alignment: .leading)

                        TextField("Workspace Name", text: Binding(
                            get: { activeSpace.name },
                            set: { newVal in
                                let clean = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty {
                                    store.updateSpace(id: activeSpace.id) { $0.name = newVal }
                                }
                            }
                        ))
                        .textFieldStyle(.plain)
                        .font(Theme.font(size: 13))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Theme.chromeFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    }

                    Divider()

                    // Symbol Icon
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Icon")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 34, maximum: 40), spacing: 8)], spacing: 8) {
                            ForEach(Self.spaceIconChoices, id: \.self) { symbol in
                                let picked = activeSpace.icon == symbol
                                Button {
                                    store.updateSpace(id: activeSpace.id) { $0.icon = symbol }
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(picked ? activeAccent : Theme.muted)
                                        .frame(width: 34, height: 30)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(picked ? activeAccent.opacity(0.18) : Theme.chromeFill)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(picked ? activeAccent.opacity(0.75) : Theme.border, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(ZenPressableButtonStyle())
                            }
                        }
                    }

                    Divider()

                    // Quick Atmosphere Presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Atmosphere Presets")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Self.atmospherePresets, id: \.name) { preset in
                                    let stops = preset.secondary.map { [preset.primary, $0] } ?? [preset.primary]
                                    Button {
                                        store.updateSpace(id: activeSpace.id) {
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
                                                .frame(width: 14, height: 14)
                                            Text(preset.name)
                                                .font(Theme.font(size: 11.5, weight: .medium))
                                                .foregroundStyle(Theme.ink)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Theme.chromeFill, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                                    }
                                    .buttonStyle(ZenPressableButtonStyle())
                                }
                            }
                        }
                    }

                    Divider()

                    // Primary Accent Color
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Primary Tint")
                            .font(Theme.font(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink)

                        HStack(spacing: 10) {
                            ForEach(Theme.spaceColors, id: \.name) { item in
                                let isPicked = activeSpace.colorHex.caseInsensitiveCompare(item.hex) == .orderedSame
                                Button {
                                    store.updateSpace(id: activeSpace.id) {
                                        $0.colorHex = item.hex
                                        if var existing = $0.gradientColors, !existing.isEmpty {
                                            existing[0] = item.hex
                                            $0.gradientColors = existing
                                        } else {
                                            $0.gradientColors = [item.hex]
                                        }
                                    }
                                } label: {
                                    Circle()
                                        .fill(Theme.spaceColor(item.hex))
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(isPicked ? 0.92 : 0), lineWidth: 2)
                                        )
                                        .scaleEffect(isPicked ? 1.1 : 1.0)
                                }
                                .buttonStyle(ZenPressableButtonStyle())
                                .help(item.name.capitalized)
                            }
                        }
                    }

                    // Secondary Gradient Stop
                    VStack(alignment: .leading, spacing: 8) {
                        let currentSecondary = activeSpace.gradientColors?.dropFirst().first
                        HStack {
                            Text("Secondary Glow Stop")
                                .font(Theme.font(size: 13, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            if currentSecondary != nil {
                                Button("Single Color") {
                                    store.updateSpace(id: activeSpace.id) {
                                        $0.gradientColors = [$0.colorHex]
                                    }
                                }
                                .font(Theme.font(size: 11, weight: .medium))
                                .foregroundStyle(Theme.muted)
                                .buttonStyle(ZenPressableButtonStyle())
                            }
                        }

                        HStack(spacing: 10) {
                            ForEach(Theme.spaceColors, id: \.name) { item in
                                let isPicked = currentSecondary?.caseInsensitiveCompare(item.hex) == .orderedSame
                                Button {
                                    store.updateSpace(id: activeSpace.id) {
                                        $0.gradientColors = [$0.colorHex, item.hex]
                                    }
                                } label: {
                                    Circle()
                                        .fill(Theme.spaceColor(item.hex))
                                        .frame(width: 22, height: 22)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(isPicked ? 0.92 : 0), lineWidth: 2)
                                        )
                                        .scaleEffect(isPicked ? 1.1 : 1.0)
                                }
                                .buttonStyle(ZenPressableButtonStyle())
                                .help(item.name.capitalized)
                            }
                        }
                    }

                    Divider()

                    // Gradient Opacity & Film Grain Sliders
                    VStack(spacing: 12) {
                        HStack {
                            Text("Gradient Opacity")
                                .font(Theme.font(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 120, alignment: .leading)

                            Slider(
                                value: Binding(
                                    get: { activeSpace.gradientOpacity ?? 0.36 },
                                    set: { val in
                                        store.updateSpace(id: activeSpace.id) { $0.gradientOpacity = val }
                                    }
                                ),
                                in: 0.0...0.65
                            )
                            .tint(activeAccent)

                            Text("\(Int(round((activeSpace.gradientOpacity ?? 0.36) * 100)))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 36, alignment: .trailing)
                        }

                        HStack {
                            Text("Film Grain Texture")
                                .font(Theme.font(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 120, alignment: .leading)

                            Slider(
                                value: Binding(
                                    get: { activeSpace.grainIntensity ?? 0.07 },
                                    set: { val in
                                        store.updateSpace(id: activeSpace.id) { $0.grainIntensity = val }
                                    }
                                ),
                                in: 0.0...0.25
                            )
                            .tint(activeAccent)

                            Text("\(Int(round((activeSpace.grainIntensity ?? 0.07) * 100)))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }

            // Delete Space
            if store.spaces.count > 1 {
                card(title: "Delete Workspace") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Delete “\(activeSpace.name)”")
                                .font(Theme.font(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                            Text("Tabs move safely to your primary workspace.")
                                .font(Theme.font(size: 11))
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Delete Workspace", role: .destructive) {
                            store.deleteSpace(id: activeSpace.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                }
            }
        }
    }
}
