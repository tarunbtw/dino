//
//  NewSpaceSheetView.swift
//  dino
//
//  Zen-styled workspace creation dialog with SF symbol picker, gradient tint preview, and cookie isolation choice.
//

import SwiftUI

struct NewSpaceSheetView: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool

    @State private var name: String = ""
    @State private var selectedIcon: String = "sparkles"
    @State private var selectedColorHex: String = Theme.spaceColors[0].hex
    @State private var selectedSecondaryHex: String? = nil
    @State private var sharesSignIns: Bool = false
    @FocusState private var isNameFocused: Bool

    private static let iconOptions: [String] = [
        "sparkles", "folder.fill", "globe", "briefcase.fill",
        "terminal.fill", "book.fill", "gamecontroller.fill", "bolt.fill"
    ]

    private var activeSpace: Space {
        store.activeSpace
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let accent = Theme.spaceColor(selectedColorHex)

        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    isPresented = false
                }

            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        // Header
                    HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.20))
                            .frame(width: 32, height: 32)
                        Image(systemName: selectedIcon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("New Workspace")
                            .font(Theme.font(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Text("Isolated tabs, gradient backdrop & cookies")
                            .font(Theme.font(size: 11.5))
                            .foregroundStyle(Theme.muted)
                    }

                    Spacer()
                }

                // Name Input
                TextField("Workspace name (e.g. Research, Work)", text: $name)
                    .textFieldStyle(.plain)
                    .font(Theme.font(size: 14, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .focused($isNameFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.chromeFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(accent.opacity(0.5), lineWidth: 1)
                    )
                    .onSubmit { finish() }

                // Icon Picker
                VStack(alignment: .leading, spacing: 8) {
                    Text("Icon")
                        .font(Theme.font(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)

                    HStack(spacing: 6) {
                        ForEach(Self.iconOptions, id: \.self) { symbol in
                            let isSelected = selectedIcon == symbol
                            Button {
                                withAnimation(Theme.Motion.hover) {
                                    selectedIcon = symbol
                                }
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(isSelected ? accent : Theme.muted)
                                    .frame(width: 34, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isSelected ? accent.opacity(0.18) : Theme.chromeFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(isSelected ? accent.opacity(0.75) : Theme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(ZenPressableButtonStyle())
                        }
                    }
                }

                // Atmosphere Accent Swatches
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Theme Color")
                            .font(Theme.font(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Button(selectedSecondaryHex == nil ? "+ Dual-Tone Glow" : "Dual-Tone On") {
                            withAnimation(Theme.Motion.hover) {
                                if selectedSecondaryHex == nil {
                                    selectedSecondaryHex = complementaryHex(for: selectedColorHex)
                                } else {
                                    selectedSecondaryHex = nil
                                }
                            }
                        }
                        .font(Theme.font(size: 11, weight: .medium))
                        .foregroundStyle(selectedSecondaryHex == nil ? Theme.muted : accent)
                        .buttonStyle(ZenPressableButtonStyle())
                    }

                    HStack(spacing: 9) {
                        ForEach(Theme.spaceColors, id: \.name) { item in
                            let isSelected = selectedColorHex.caseInsensitiveCompare(item.hex) == .orderedSame
                            Button {
                                withAnimation(Theme.Motion.hover) {
                                    selectedColorHex = item.hex
                                    if selectedSecondaryHex != nil {
                                        selectedSecondaryHex = complementaryHex(for: item.hex)
                                    }
                                }
                            } label: {
                                Circle()
                                    .fill(Theme.spaceColor(item.hex))
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white.opacity(isSelected ? 0.92 : 0), lineWidth: 2)
                                    )
                                    .scaleEffect(isSelected ? 1.12 : 1.0)
                            }
                            .buttonStyle(ZenPressableButtonStyle())
                            .help(item.name.capitalized)
                        }
                    }
                }

                // Container / Sign-Ins Isolation
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sign-Ins & Cookies")
                        .font(Theme.font(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)

                    choiceRow(
                        isSelected: !sharesSignIns,
                        title: "Separate session container",
                        caption: "Clean cookies & accounts isolated to this workspace"
                    ) {
                        sharesSignIns = false
                    }

                    choiceRow(
                        isSelected: sharesSignIns,
                        title: "Share with “\(activeSpace.name)”",
                        caption: "Reuse active logins and session storage"
                    ) {
                        sharesSignIns = true
                    }
                }

                // Actions
                HStack(spacing: 8) {
                    Spacer()

                    Button("Cancel") {
                        isPresented = false
                    }
                    .font(Theme.font(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.chromeFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                    .buttonStyle(ZenPressableButtonStyle())

                    Button("Create Workspace") {
                        finish()
                    }
                    .font(Theme.font(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.onAccentInk(for: selectedColorHex))
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent)
                    )
                    .buttonStyle(ZenPressableButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
                }
                .padding(22)
                }
                .frame(width: 392)
                .frame(maxHeight: max(260, geo.size.height - 48))
                .background {
                    CommandBarGlass(shape: shape, color: accent)
                }
                .clipShape(shape)
                .shadow(color: Theme.shadowPeek, radius: 26, y: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            selectedColorHex = nextAvailableColor()
            selectedSecondaryHex = complementaryHex(for: selectedColorHex)
            isNameFocused = true
        }
        .onExitCommand {
            isPresented = false
        }
    }

    private func choiceRow(isSelected: Bool, title: String, caption: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .strokeBorder(isSelected ? Theme.spaceColor(selectedColorHex) : Theme.faint, lineWidth: 1.5)
                    .overlay(
                        Circle()
                            .fill(isSelected ? Theme.spaceColor(selectedColorHex) : .clear)
                            .padding(3.5)
                    )
                    .frame(width: 14, height: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.font(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Text(caption)
                        .font(Theme.font(size: 11))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Theme.chromeHover : Theme.chromeFill.opacity(0.45))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ZenPressableButtonStyle())
    }

    private func finish() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = clean.isEmpty ? "New Space" : clean
        let stops: [String]? = selectedSecondaryHex.map { [selectedColorHex, $0] }
        store.createSpace(
            name: finalName,
            icon: selectedIcon,
            colorHex: selectedColorHex,
            sharesWithId: sharesSignIns ? activeSpace.id : nil,
            gradientColors: stops,
            gradientOpacity: 0.36,
            grainIntensity: 0.06
        )
        isPresented = false
    }

    private func nextAvailableColor() -> String {
        let usedHexes = Set(store.spaces.map { $0.colorHex.lowercased() })
        for item in Theme.spaceColors {
            if !usedHexes.contains(item.hex.lowercased()) {
                return item.hex
            }
        }
        return Theme.spaceColors[0].hex
    }

    private func complementaryHex(for hex: String) -> String {
        let palette = Theme.spaceColors.map(\.hex)
        guard let idx = palette.firstIndex(where: { $0.caseInsensitiveCompare(hex) == .orderedSame }) else {
            return palette.last ?? hex
        }
        return palette[(idx + 2) % palette.count]
    }
}
