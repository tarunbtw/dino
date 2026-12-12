//
//  SplitRowView.swift
//  dino
//
//  Zen-style unified sidebar row representing a Split View pair.
//  Renders two side-by-side panes with a crisp center divider and non-shifting hover close.
//

import SwiftUI
import AppKit

struct SplitRowView: View {
    @ObservedObject var store: BrowserStore
    let split: SplitPair
    @ObservedObject var leftTab: Tab
    @ObservedObject var rightTab: Tab

    @State private var isHoveringRow = false
    @State private var hoveredTabId: UUID? = nil

    private var isOnScreen: Bool {
        store.activeTabId == leftTab.id || store.activeTabId == rightTab.id
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)

        GeometryReader { geo in
            let w = geo.size.width
            let leftShare = CGFloat(split.ratio)
            let leftWidth = max(40, w * leftShare)
            let rightWidth = max(40, w - leftWidth)

            HStack(spacing: 0) {
                halfPane(tab: leftTab, width: leftWidth)

                Rectangle()
                    .fill(Theme.border)
                    .frame(width: 1, height: 16)

                halfPane(tab: rightTab, width: rightWidth)
            }
        }
        .frame(height: Theme.rowHeight)
        .background {
            if isOnScreen {
                shape.fill(Theme.activeTab)
                    .overlay(shape.fill(spaceAccent.opacity(0.08)))
                    .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
            } else if isHoveringRow {
                shape.fill(Theme.chromeHover)
            }
        }
        .contentShape(shape)
        .onHover { isHoveringRow = $0 }
    }

    @ViewBuilder
    private func halfPane(tab: Tab, width: CGFloat) -> some View {
        let isTabActive = store.activeTabId == tab.id
        let isTabHovered = hoveredTabId == tab.id
        let showClose = isTabHovered || (isHoveringRow && isTabActive)

        ZStack(alignment: .trailing) {
            Button {
                store.selectTab(id: tab.id)
            } label: {
                HStack(spacing: 5) {
                    halfTabIcon(for: tab, isActive: isTabActive)

                    Text(tab.title.isEmpty ? (tab.url?.host ?? "New Tab") : tab.title)
                        .font(Theme.tabFont)
                        .foregroundStyle(isTabActive ? Theme.ink : Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showClose {
                Button {
                    store.closeTab(id: tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Theme.chromeHover))
                }
                .buttonStyle(ZenPressableButtonStyle())
                .padding(.trailing, 5)
                .help("Close tab")
            }
        }
        .frame(width: width, height: Theme.rowHeight)
        .contentShape(Rectangle())
        .onHover { isHover in
            if isHover {
                hoveredTabId = tab.id
            } else if hoveredTabId == tab.id {
                hoveredTabId = nil
            }
        }
        .contextMenu {
            Button("Separate Tabs", systemImage: "rectangle.split.2x1.slash") {
                store.closeSplit(for: tab.id)
            }
            Button("Swap Sides", systemImage: "arrow.left.arrow.right") {
                store.swapSplit(splitPairId: split.id)
            }
            Divider()
            Button("Pin to Essentials", systemImage: "pin") {
                store.addToBasecamp(tab: tab)
            }
            Button("Close Tab", systemImage: "xmark") {
                store.closeTab(id: tab.id)
            }
        }
    }

    @ViewBuilder
    private func halfTabIcon(for tab: Tab, isActive: Bool) -> some View {
        if tab.isInternalPage {
            Image(systemName: "gearshape")
                .font(.system(size: 11.5))
                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                .frame(width: 14, height: 14)
        } else if tab.isBlank {
            Image(systemName: "macwindow")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.faint)
                .frame(width: 14, height: 14)
        } else if let favicon = tab.favicon {
            Image(nsImage: favicon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 2.5))
        } else {
            Image(systemName: "globe")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.faint)
                .frame(width: 14, height: 14)
        }
    }
}
