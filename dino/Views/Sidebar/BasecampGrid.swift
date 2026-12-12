//
//  BasecampGrid.swift
//  dino
//
//  Zen-style Essentials grid: 46pt rounded tiles (`chromeFill`),
//  subtle Space-tinted active plate over soft diffused favicon ambiance, zero neon slop.
//

import SwiftUI

struct BasecampGrid: View {
    @ObservedObject var store: BrowserStore
    let sidebarWidth: CGFloat
    var isCollapsedRail: Bool = false

    private var columns: [GridItem] {
        if isCollapsedRail {
            return [GridItem(.fixed(44), spacing: 4)]
        }
        let usable = max(140, sidebarWidth - 20)
        let count = min(4, max(2, Int(usable / 54)))
        return Array(repeating: GridItem(.flexible(minimum: 42), spacing: 4), count: count)
    }

    var body: some View {
        let basecampTabs = store.basecampTabs
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)

        if !basecampTabs.isEmpty {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(basecampTabs) { tab in
                    EssentialTile(
                        tab: tab,
                        isSelected: store.isVisibleOnScreen(tabId: tab.id),
                        spaceAccent: spaceAccent,
                        onSelect: { store.selectTab(id: tab.id) },
                        onRemove: { store.removeFromBasecamp(tab: tab) },
                        onClose: { store.closeTab(id: tab.id) }
                    )
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
        }
    }
}

private struct EssentialTile: View {
    @ObservedObject var tab: Tab
    let isSelected: Bool
    let spaceAccent: Color
    let onSelect: () -> Void
    let onRemove: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: max(8, Theme.tabRadius - 2), style: .continuous)

        Button(action: onSelect) {
            ZStack {
                if isSelected, let favicon = tab.favicon {
                    Image(nsImage: favicon)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .scaleEffect(1.6)
                        .blur(radius: 10)
                        .opacity(0.26)
                        .allowsHitTesting(false)
                }

                if isSelected {
                    innerShape
                        .fill(Theme.page.opacity(0.82))
                        .overlay(innerShape.fill(spaceAccent.opacity(0.14)))
                        .padding(2)
                }

                tileIcon
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background {
                shape.fill(isHovering ? Theme.chromeHover : Theme.chromeFill)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    isSelected ? Theme.borderHover : (isHovering ? Theme.border : Color.clear),
                    lineWidth: 1
                )
            }
            .overlay(alignment: .topLeading) {
                if tab.tier == .cold && !isSelected {
                    Circle()
                        .fill(Theme.muted)
                        .frame(width: 4, height: 4)
                        .padding(6)
                }
            }
        }
        .buttonStyle(ZenPressableButtonStyle(scale: Theme.Motion.tabPressScale))
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button("Remove from Essentials", systemImage: "pin.slash") { onRemove() }
            Button("Reload Tab", systemImage: "arrow.clockwise") { tab.reload() }
            Divider()
            Button("Close Tab", systemImage: "xmark") { onClose() }
        }
        .help(tab.title.isEmpty ? (tab.url?.host ?? "Essential") : tab.title)
    }

    @ViewBuilder
    private var tileIcon: some View {
        if tab.isInternalPage {
            Image(systemName: "gearshape")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
        } else if tab.isBlank {
            Image(systemName: "macwindow")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
        } else if let favicon = tab.favicon {
            Image(nsImage: favicon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else if let host = tab.url?.host, !host.isEmpty {
            let letter = String(host.replacingOccurrences(of: "www.", with: "").prefix(1)).uppercased()
            Text(letter)
                .font(Theme.font(size: 14, weight: .semibold))
                .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
        } else {
            Image(systemName: "globe")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.faint)
        }
    }
}
