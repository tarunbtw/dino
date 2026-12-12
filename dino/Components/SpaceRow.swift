//
//  SpaceRow.swift
//  dino
//
//  Zen-style Workspace Header + Bottom Compact Icon Switcher Strip,
//  retiring cartoonish avatars in favor of minimal monochrome/accented SF symbols.
//

import SwiftUI
import AppKit

/// Top Workspace Header Row inside the sidebar (zen-workspaces.css `.zen-current-workspace-indicator`).
struct ZenWorkspaceHeader: View {
    @ObservedObject var store: BrowserStore
    @State private var isHovering = false
    @State private var isShowingSpaces = false

    var body: some View {
        let space = store.activeSpace
        let accent = Theme.spaceColor(space.colorHex)

        HStack(spacing: 8) {
            Image(systemName: space.icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isHovering || isShowingSpaces ? accent : accent.opacity(0.85))
                .frame(width: 18, height: 18)

            Text(store.isPrivateWindow ? "Private" : space.name)
                .font(Theme.font(size: 13, weight: .semibold))
                .foregroundStyle(isHovering || isShowingSpaces ? Theme.ink : Theme.muted)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isHovering || isShowingSpaces {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 22, height: 22)
                    .background(Theme.chromeHover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background {
            RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                .fill(isHovering || isShowingSpaces ? Theme.chromeHover : Color.clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
        .onTapGesture {
            if !store.isPrivateWindow {
                isShowingSpaces.toggle()
            }
        }
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .padding(.horizontal, 8)
        .popover(isPresented: $isShowingSpaces, arrowEdge: .trailing) {
            SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
        }
    }
}

/// Bottom Zen Workspace Icon Strip (compact icon buttons; preserves `dino.space.switcher`).
struct SpaceRow: View {
    @ObservedObject var store: BrowserStore
    var isCollapsedRail: Bool = false
    @State private var hoveredSpaceId: UUID? = nil
    @State private var isShowingSpaces = false

    var body: some View {
        if isCollapsedRail {
            Button {
                isShowingSpaces.toggle()
            } label: {
                let space = store.activeSpace
                Image(systemName: space.icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.spaceColor(space.colorHex))
                    .frame(width: 34, height: 34)
                    .background(Theme.chromeFill, in: RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            }
            .buttonStyle(ZenPressableButtonStyle())
            .accessibilityIdentifier("dino.space.switcher")
            .help("Switch Space")
            .popover(isPresented: $isShowingSpaces, arrowEdge: .trailing) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        } else {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(store.spaces) { space in
                            let isActive = space.id == store.activeSpaceId
                            let isHovered = hoveredSpaceId == space.id
                            let tint = Theme.spaceColor(space.colorHex)

                            Button {
                                if isActive {
                                    isShowingSpaces.toggle()
                                } else {
                                    store.switchSpace(id: space.id)
                                }
                            } label: {
                                Image(systemName: space.icon)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(isActive ? tint : Theme.muted)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isActive ? Theme.chromeFill : (isHovered ? Theme.chromeHover : Color.clear))
                                    )
                                    .opacity(isActive || isHovered ? 1.0 : 0.65)
                                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(ZenPressableButtonStyle())
                            .accessibilityIdentifier(isActive ? "dino.space.switcher" : "dino.space.item.\(space.name)")
                            .onHover { hoveredSpaceId = $0 ? space.id : (hoveredSpaceId == space.id ? nil : hoveredSpaceId) }
                            .animation(Theme.Motion.hover, value: isHovered)
                            .help("\(space.name)\(isActive ? " (click for Space menu)" : "")")
                            .contextMenu {
                                Button("Switch to \(space.name)") {
                                    store.switchSpace(id: space.id)
                                }
                                Button("Space Settings…", systemImage: "slider.horizontal.3") {
                                    store.switchSpace(id: space.id)
                                    store.openSettings(section: "Spaces")
                                }
                                if store.spaces.count > 1 {
                                    Divider()
                                    Button("Delete Space", systemImage: "trash", role: .destructive) {
                                        store.deleteSpace(id: space.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .popover(isPresented: $isShowingSpaces, arrowEdge: .top) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        }
    }
}

struct SpacesPopoverPanel: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool
    @State private var hoveredRowId: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, s in
                let isSelected = s.id == store.activeSpaceId
                let rowId = s.id.uuidString
                let tint = Theme.spaceColor(s.colorHex)
                Button {
                    store.switchSpace(id: s.id)
                    isPresented = false
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: s.icon)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isSelected ? tint : Theme.muted)
                            .frame(width: 22, height: 22)
                            .background(tint.opacity(isSelected ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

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
                                .foregroundStyle(tint)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? Theme.chromeFill : (hoveredRowId == rowId ? Theme.chromeHover : Color.clear))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(ZenPressableButtonStyle(scale: 0.985))
                .onHover { hoveredRowId = $0 ? rowId : (hoveredRowId == rowId ? nil : hoveredRowId) }
            }

            Rectangle()
                .fill(Theme.border)
                .frame(height: 0.5)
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
        .frame(width: 220)
        .background(Theme.surface)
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
                    .fill(hoveredRowId == id ? Theme.chromeHover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ZenPressableButtonStyle(scale: 0.985))
        .onHover { hoveredRowId = $0 ? id : (hoveredRowId == id ? nil : hoveredRowId) }
    }
}
