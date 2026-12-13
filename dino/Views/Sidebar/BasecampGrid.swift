//
//  BasecampGrid.swift
//  dino
//
//  Ported from Firn's Basecamp: everyday pinned sites as square tiles
//  at the top of the sidebar. Responsive balanced flow layout.
//

import SwiftUI
import AppKit

struct BasecampGrid: View {
    @ObservedObject var store: BrowserStore
    let sidebarWidth: CGFloat

    var body: some View {
        let tiles = store.basecampTabs
        if !tiles.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 56), spacing: 6)], spacing: 6) {
                ForEach(tiles) { tab in
                    BasecampTileView(store: store, tab: tab)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }
    }
}

private struct BasecampTileView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    @State private var isHovering = false

    var body: some View {
        let isFocused = tab.id == store.activeTabId

        Button(action: {
            store.selectTab(id: tab.id)
        }) {
            ZStack {
                // Background fill
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isFocused ? Theme.activeTab : (isHovering ? Theme.surfaceHover : Theme.surface))

                // Favicon or initial
                if let favicon = tab.favicon {
                    Image(nsImage: favicon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                } else {
                    let letter = tab.title.isEmpty ? (tab.url?.host?.prefix(1).uppercased() ?? "T") : String(tab.title.prefix(1)).uppercased()
                    Text(letter)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isFocused ? Theme.ink : Theme.muted)
                }
            }
            .frame(height: 40)
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isFocused
                            ? Theme.accent.opacity(0.65)
                            : (isHovering ? Theme.borderHover : Theme.border),
                        lineWidth: isFocused ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .onHover { isHovering = $0 }
        .help(tab.title.isEmpty ? (tab.url?.host ?? "Pinned Tile") : tab.title)
        .contextMenu {
            if tab.isAwayFromHome {
                Button("Go Back to Home", systemImage: "house") {
                    tab.goHome()
                }
            }
            Button("Open as Split", systemImage: "rectangle.split.2x1") {
                store.pickSplit(beside: tab)
            }
            Button("Remove from Basecamp", systemImage: "pin.slash") {
                store.removeFromBasecamp(tab: tab)
            }
            Divider()
            Button("Close Tab", systemImage: "xmark") {
                store.closeTab(id: tab.id)
            }
        }
    }
}

