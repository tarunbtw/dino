//
//  SpaceRow.swift
//  dino
//
//  Zen-style workspace switcher:
//  quiet multi-space header (hidden when only 1 workspace exists, matching Zen),
//  and minimal 16px monochrome/tinted footer switcher strip (`#zen-workspaces-button`).
//

import SwiftUI
import AppKit

struct ZenWorkspaceHeader: View {
    @ObservedObject var store: BrowserStore
    @State private var isHovering = false
    @State private var isShowingSpaces = false

    var body: some View {
        let space = store.activeSpace
        let accent = Theme.spaceColor(space.colorHex)
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)

        if store.spaces.count > 1 {
            Button {
                isShowingSpaces.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: space.icon.isEmpty ? "folder" : space.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(accent)

                    Text(space.name)
                        .font(Theme.font(size: 12, weight: .semibold))
                        .foregroundStyle(isHovering ? Theme.ink : Theme.muted)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if isHovering || isShowingSpaces {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.faint)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    shape.fill(isHovering || isShowingSpaces ? Theme.chromeHover : Color.clear)
                )
                .contentShape(shape)
            }
            .buttonStyle(ZenPressableButtonStyle())
            .onHover { hovering in
                withAnimation(Theme.Motion.hover) { isHovering = hovering }
            }
            .padding(.horizontal, 8)
            .popover(isPresented: $isShowingSpaces, arrowEdge: .trailing) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        }
    }
}

/// Bottom Zen Workspace Icon Strip (preserves `dino.space.switcher` and `dino.space.item.*`).
struct SpaceRow: View {
    @ObservedObject var store: BrowserStore
    var isCollapsedRail: Bool = false

    @State private var isShowingSpaces: Bool = false
    @State private var hoveredSpaceId: UUID? = nil

    var body: some View {
        if isCollapsedRail {
            Button {
                isShowingSpaces.toggle()
            } label: {
                let space = store.activeSpace
                let accent = Theme.spaceColor(space.colorHex)
                Image(systemName: space.icon.isEmpty ? "folder" : space.icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Theme.chromeFill)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(ZenPressableButtonStyle())
            .accessibilityIdentifier("dino.space.switcher")
            .help(store.activeSpace.name)
            .popover(isPresented: $isShowingSpaces, arrowEdge: .trailing) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        } else {
            HStack(spacing: 4) {
                ForEach(store.spaces) { space in
                    let isActive = space.id == store.activeSpaceId
                    let isHovered = hoveredSpaceId == space.id
                    let accent = Theme.spaceColor(space.colorHex)

                    Button {
                        if isActive {
                            isShowingSpaces.toggle()
                        } else {
                            store.switchSpace(id: space.id)
                        }
                    } label: {
                        Image(systemName: space.icon.isEmpty ? "folder" : space.icon)
                            .font(.system(size: 13.5, weight: isActive ? .semibold : .regular))
                            .foregroundStyle(isActive ? accent : Theme.muted)
                            .opacity(isActive ? 1.0 : (isHovered ? 0.92 : 0.65))
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isHovered ? Theme.chromeHover : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .accessibilityIdentifier(isActive ? "dino.space.switcher" : "dino.space.item.\(space.name)")
                    .onHover { hovering in
                        withAnimation(Theme.Motion.hover) {
                            hoveredSpaceId = hovering ? space.id : (hoveredSpaceId == space.id ? nil : hoveredSpaceId)
                        }
                    }
                    .help(space.name)
                    .contextMenu {
                        Button("Switch to \(space.name)") {
                            store.switchSpace(id: space.id)
                        }
                        Button("Workspace Settings…", systemImage: "slider.horizontal.3") {
                            store.switchSpace(id: space.id)
                            SettingsWindowController.shared.show(section: "Spaces")
                        }
                        if store.spaces.count > 1 {
                            Divider()
                            Button("Delete Workspace", role: .destructive) {
                                store.deleteSpace(id: space.id)
                            }
                        }
                    }
                }
            }
            .popover(isPresented: $isShowingSpaces, arrowEdge: .top) {
                SpacesPopoverPanel(store: store, isPresented: $isShowingSpaces)
            }
        }
    }
}

private struct SpacesPopoverPanel: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Workspaces")
                    .font(Theme.groupHeaderFont)
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button {
                    isPresented = false
                    store.isShowingNewSpaceSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.chromeHover))
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help("New Workspace")
            }
            .padding(.horizontal, 4)

            Divider()

            VStack(spacing: 3) {
                ForEach(store.spaces) { s in
                    let isSelected = s.id == store.activeSpaceId
                    let accent = Theme.spaceColor(s.colorHex)
                    Button {
                        store.switchSpace(id: s.id)
                        isPresented = false
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: s.icon.isEmpty ? "folder" : s.icon)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isSelected ? accent : Theme.muted)
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(accent.opacity(isSelected ? 0.18 : 0.08))
                                )

                            Text(s.name)
                                .font(Theme.font(size: 12.5, weight: isSelected ? .medium : .regular))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)

                            Spacer()

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Theme.chromeHover : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            Button {
                isPresented = false
                SettingsWindowController.shared.show(section: "Spaces")
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text("Manage Workspaces…")
                        .font(Theme.font(size: 12))
                    Spacer()
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 236)
    }
}
