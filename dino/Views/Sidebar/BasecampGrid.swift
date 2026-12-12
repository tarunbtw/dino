//
//  BasecampGrid.swift
//  dino
//
//  Zen-style Essentials grid: adaptive 2-4 column tiles with blurred favicon
//  active glow inside a frosted inner frame, plus single-column compact mode.
//

import SwiftUI
import AppKit

struct BasecampGrid: View {
    @ObservedObject var store: BrowserStore
    let sidebarWidth: CGFloat
    var isCollapsedRail: Bool = false

    var body: some View {
        let tiles = store.basecampTabs
        if !tiles.isEmpty {
            if isCollapsedRail {
                VStack(spacing: 4) {
                    ForEach(tiles) { tab in
                        BasecampTileView(store: store, tab: tab, height: 38)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 6)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46, maximum: 70), spacing: 4)], spacing: 4) {
                    ForEach(tiles) { tab in
                        BasecampTileView(store: store, tab: tab, height: 46)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
    }
}

private struct BasecampTileView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    let height: CGFloat

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isFocused = tab.id == store.activeTabId
        let outerShape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: Theme.tabRadius - 1.5, style: .continuous)
        let innerFill = colorScheme == .dark
            ? Color(hex: 0x3A383C, opacity: isHovering ? 0.80 : 0.88)
            : Color.white.opacity(isHovering ? 0.82 : 0.88)

        Button {
            store.selectTab(id: tab.id)
        } label: {
            ZStack {
                if isFocused {
                    outerShape.fill(Theme.chromeFill)

                    if let favicon = tab.favicon {
                        Image(nsImage: favicon)
                            .resizable()
                            .scaledToFill()
                            .frame(height: height)
                            .scaleEffect(2.1)
                            .blur(radius: 14)
                            .opacity(0.85)
                            .clipShape(outerShape)
                    } else {
                        Theme.spaceColor(store.activeSpace.colorHex)
                            .opacity(0.32)
                            .blur(radius: 8)
                            .clipShape(outerShape)
                    }

                    innerShape
                        .fill(innerFill)
                        .padding(2)
                        .shadow(color: Theme.shadowSoft, radius: 1.5, y: 0.5)
                } else {
                    outerShape
                        .fill(isHovering ? Theme.chromeActive : Theme.chromeFill)
                }

                // Foreground Icon
                if let favicon = tab.favicon {
                    Image(nsImage: favicon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .opacity(tab.tier == .cold && !isFocused ? 0.6 : 1.0)
                } else {
                    let letter = tab.title.isEmpty ? (tab.url?.host?.prefix(1).uppercased() ?? "E") : String(tab.title.prefix(1)).uppercased()
                    Text(letter)
                        .font(Theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(isFocused ? Theme.ink : Theme.muted)
                }

                if tab.isAwayFromHome && !isFocused {
                    VStack {
                        Spacer()
                        Circle()
                            .fill(Theme.spaceColor(store.activeSpace.colorHex).opacity(0.9))
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 4)
                    }
                }
            }
            .frame(height: height)
            .clipShape(outerShape)
            .contentShape(outerShape)
        }
        .buttonStyle(ZenPressableButtonStyle(scale: 0.965))
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .help(tab.title.isEmpty ? (tab.url?.host ?? "Essential Tab") : tab.title)
        .contextMenu {
            if tab.isAwayFromHome {
                Button("Reset to Home", systemImage: "house") {
                    tab.goHome()
                }
            }
            Button("Open as Split", systemImage: "rectangle.split.2x1") {
                store.pickSplit(beside: tab)
            }
            Button("Remove from Essentials", systemImage: "pin.slash") {
                store.removeFromBasecamp(tab: tab)
            }
            Divider()
            Button("Close Tab", systemImage: "xmark") {
                store.closeTab(id: tab.id)
            }
        }
    }
}
