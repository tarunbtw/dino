//
//  SpaceRow.swift
//  dino
//

import AppKit
import SwiftUI

struct SpaceGlyphBadge: View {
    let icon: String
    let colorHex: String
    var size: CGFloat = 20

    var body: some View {
        let color = Theme.spaceColor(colorHex)
        ZStack {
            Circle()
                .fill(color.opacity(0.18))
            Circle()
                .strokeBorder(color.opacity(0.38), lineWidth: 0.75)
            Image(systemName: icon)
                .font(.system(size: size * 0.50, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

struct SpaceRow: View {
    @ObservedObject var store: BrowserStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var isShowingSpaces = false

    var body: some View {
        let space = store.activeSpace
        let color = Theme.spaceColor(space.colorHex)
        let isActive = isHovering || isShowingSpaces

        HStack(spacing: 4) {
            Button {
                isShowingSpaces.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(isActive ? Theme.surfaceHover : Theme.surface)
                    Circle()
                        .fill(color.opacity(isActive ? 0.20 : 0.12))
                    Circle()
                        .strokeBorder(color.opacity(isActive ? 0.55 : 0.30), lineWidth: 1)
                    Image(systemName: space.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(color)
                }
                .frame(width: 30, height: 30)
                .contentShape(Circle())
            }
            .buttonStyle(SpaceSwitcherButtonStyle(reduceMotion: reduceMotion))
            .accessibilityIdentifier("dino.space.switcher")
            .accessibilityLabel(space.name)
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            .help("\(space.name) — Switch Space")
            .popover(isPresented: $isShowingSpaces, arrowEdge: .top) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SpaceSwitcherButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct SpacesPopoverPanel: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool
    @State private var hoveredRowId: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, s in
                let isSelected = s.id == store.activeSpaceId
                let rowId = s.id.uuidString
                Button {
                    store.switchSpace(id: s.id)
                    isPresented = false
                } label: {
                    HStack(spacing: 9) {
                        SpaceGlyphBadge(
                            icon: s.icon,
                            colorHex: s.colorHex,
                            size: 20
                        )

                        Text(s.name)
                            .font(Theme.font(size: 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)

                        Spacer(minLength: 16)

                        if index < 9 {
                            Text("⌃\(index + 1)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.faint)
                        }

                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? Theme.surfaceHover : (hoveredRowId == rowId ? Theme.hover : Color.clear))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredRowId = $0 ? rowId : (hoveredRowId == rowId ? nil : hoveredRowId) }
            }

            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
                .padding(.vertical, 4)

            popoverAction(id: "new-space", icon: "plus", title: "New Space…") {
                isPresented = false
                store.isShowingNewSpaceSheet = true
            }

            popoverAction(id: "space-settings", icon: "slider.horizontal.3", title: "Space Settings…") {
                isPresented = false
                store.openSettings(section: "Spaces")
            }
        }
        .padding(8)
        .frame(width: 216)
        .background(Theme.surface)
        .preferredColorScheme(.dark)
    }

    private func popoverAction(id: String, icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 18)

                Text(title)
                    .font(Theme.font(size: 12.5, weight: .regular))
                    .foregroundStyle(Theme.ink)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hoveredRowId == id ? Theme.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredRowId = $0 ? id : (hoveredRowId == id ? nil : hoveredRowId) }
    }
}
