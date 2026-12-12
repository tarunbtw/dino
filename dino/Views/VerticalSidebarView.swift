//
//  VerticalSidebarView.swift
//  dino
//
//  Zen-aligned vertical sidebar supporting Expanded, 66pt Collapsed Rail, and Compact peek modes,
//  hover-stable 36pt URL pill, clean folder & tab rows, and monochrome footer.
//

import SwiftUI
import AppKit

struct VerticalSidebarView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    var isFloatingPeek: Bool = false

    @State private var draggingTabId: UUID? = nil
    @State private var dragOffset: CGFloat = 0
    @State private var isHoveringNewTab: Bool = false
    @State private var isHoveringResizer: Bool = false
    @State private var dragStartWidth: Double? = nil
    @State private var groupFrames: [UUID: CGRect] = [:]
    @State private var isHoveringCollapsedToggle: Bool = false
    @State private var isHoveringCollapsedSearch: Bool = false
    @State private var isHoveringSettingsBtn: Bool = false

    private let tabRowHeight: CGFloat = Theme.rowHeight
    private let tabRowSpacing: CGFloat = Theme.rowSpacing
    private var tabStep: CGFloat { tabRowHeight + tabRowSpacing }

    private var isCollapsedMode: Bool {
        !isFloatingPeek && settings.sidebarLayoutMode == .collapsed
    }

    private var sidebarWidth: CGFloat {
        if isCollapsedMode { return 66 }
        return CGFloat(max(186, min(500, settings.sidebarWidth)))
    }

    var body: some View {
        ZStack(alignment: settings.sidebarOnRight ? .leading : .trailing) {
            if isCollapsedMode {
                collapsedSidebarBody
            } else {
                expandedSidebarBody
            }

            if !isCollapsedMode && !isFloatingPeek {
                sidebarResizeHandle
            }
        }
        .frame(width: sidebarWidth)
        .frame(maxHeight: .infinity)
    }

    // MARK: - Expanded / Compact-Peek Layout

    private var expandedSidebarBody: some View {
        VStack(spacing: 0) {
            headerSection
            addressBarSection

            if !store.basecampTabs.isEmpty {
                BasecampGrid(store: store, sidebarWidth: sidebarWidth)
            }

            ZenPinnedSeparator(store: store)

            ZenWorkspaceHeader(store: store)
                .padding(.bottom, 2)

            if settings.showNewTabAtTop {
                newTabRow
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: Theme.rowSpacing) {
                    if !store.tabGroupsForActiveSpace.isEmpty {
                        VStack(spacing: 4) {
                            ForEach(store.tabGroupsForActiveSpace) { group in
                                TabGroupCardView(store: store, group: group)
                                    .background(
                                        GeometryReader { geo in
                                            Color.clear.preference(
                                                key: TabGroupBoundsPreferenceKey.self,
                                                value: [group.id: geo.frame(in: .named("VerticalSidebarSpace"))]
                                            )
                                        }
                                    )
                            }
                        }
                        .padding(.horizontal, 8)
                    }

                    let looseTabs = looseTabItems
                    let visualAnchorTabs = store.looseTabs

                    LazyVStack(spacing: Theme.rowSpacing) {
                        ForEach(looseTabs) { item in
                            switch item {
                            case .split(let pair, let leftTab, let rightTab):
                                SplitRowView(store: store, split: pair, leftTab: leftTab, rightTab: rightTab)
                            case .single(let tab):
                                VerticalTabRowView(
                                    store: store,
                                    tab: tab,
                                    isActive: store.isVisibleOnScreen(tabId: tab.id),
                                    isDragging: draggingTabId == tab.id,
                                    onSelect: { store.selectTab(id: tab.id) },
                                    onClose: { store.closeTab(id: tab.id) },
                                    onDragChanged: { translation, location in
                                        handleDragChanged(tabId: tab.id, translation: translation, location: location)
                                    },
                                    onDragEnded: { translation, location in
                                        handleDragEnded(tabId: tab.id, translation: translation, location: location, tabs: visualAnchorTabs)
                                    }
                                )
                                .offset(y: draggingTabId == tab.id ? dragOffset : 0)
                                .zIndex(draggingTabId == tab.id ? 20 : 0)
                            }
                        }

                        if !settings.showNewTabAtTop {
                            newTabRow
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
            }
            .coordinateSpace(name: "VerticalSidebarSpace")
            .onPreferenceChange(TabGroupBoundsPreferenceKey.self) { groupFrames = $0 }

            MiniPlayer(store: store)
            footerSection
        }
    }

    // MARK: - Collapsed 66pt Icon Rail

    private var collapsedSidebarBody: some View {
        VStack(spacing: 4) {
            ZStack {
                WindowDragArea()
                VStack(spacing: 2) {
                    if !settings.sidebarOnRight && !isFloatingPeek {
                        WindowLights(
                            monoAtRest: settings.useMonoWindowControls,
                            isWindowActive: store.isWindowMain,
                            isCompactWidth: true
                        )
                        .frame(width: 66, height: 34)
                    }

                    HStack(spacing: 4) {
                        collapsedIconButton(
                            systemName: "sidebar.leading",
                            help: "Expand Sidebar (⌘S)",
                            isHovering: $isHoveringCollapsedToggle
                        ) {
                            withAnimation(Theme.Motion.compactSpring) {
                                settings.sidebarLayoutMode = .expanded
                            }
                        }

                        collapsedIconButton(
                            systemName: "magnifyingglass",
                            help: "Open URL / Search (⌘L)",
                            isHovering: $isHoveringCollapsedSearch
                        ) {
                            store.focusAddressBar(prefill: true)
                        }
                    }
                    .frame(height: 26)
                }
            }
            .padding(.top, settings.sidebarOnRight ? (Theme.pageInset + store.menuBarDrop) : (store.menuBarDrop + 2))
            .frame(width: 66)

            if !store.basecampTabs.isEmpty {
                BasecampGrid(store: store, sidebarWidth: sidebarWidth, isCollapsedRail: true)
            }

            Divider()
                .background(Theme.border)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)

            Button {
                if store.isPickingSplit {
                    store.commitSplitPickWithNewTab(selectAnchor: false)
                } else {
                    store.openNewTabOmnibox()
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 34)
                    .background(Theme.chromeFill, in: RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            }
            .buttonStyle(ZenPressableButtonStyle())
            .accessibilityIdentifier("dino.sidebar.newTab")
            .contextMenu {
                Button("New Tab Group", systemImage: "folder.badge.plus") {
                    settings.sidebarLayoutMode = .expanded
                    _ = store.createTabGroup()
                }
                Button("Expand Sidebar", systemImage: "sidebar.leading") {
                    settings.sidebarLayoutMode = .expanded
                }
            }
            .help("New tab (⌘T)")

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(store.tabGroupsForActiveSpace) { group in
                        let members = store.tabs(in: group)
                        let hasActive = members.contains { store.isVisibleOnScreen(tabId: $0.id) }
                        CollapsedFolderButton(
                            group: group,
                            accent: Theme.spaceColor(store.activeSpace.colorHex),
                            hasActiveChild: hasActive
                        ) {
                            withAnimation(Theme.Motion.compactSpring) {
                                settings.sidebarLayoutMode = .expanded
                                if group.isFolded { store.toggleFoldGroup(id: group.id) }
                            }
                        }
                    }

                    ForEach(looseTabItems) { item in
                        switch item {
                        case .split(_, let leftTab, let rightTab):
                            CollapsedTabIconButton(
                                store: store,
                                tab: leftTab,
                                isActive: store.isVisibleOnScreen(tabId: leftTab.id)
                            )
                            CollapsedTabIconButton(
                                store: store,
                                tab: rightTab,
                                isActive: store.isVisibleOnScreen(tabId: rightTab.id)
                            )
                        case .single(let tab):
                            CollapsedTabIconButton(
                                store: store,
                                tab: tab,
                                isActive: store.isVisibleOnScreen(tabId: tab.id)
                            )
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Spacer(minLength: 4)

            VStack(spacing: 4) {
                SpaceRow(store: store, isCollapsedRail: true)
                DownloadsButton(store: store)
                Button {
                    SettingsWindowController.shared.show()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(isHoveringSettingsBtn ? Theme.ink : Theme.muted)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isHoveringSettingsBtn ? Theme.chromeHover : Color.clear)
                        )
                }
                .buttonStyle(ZenPressableButtonStyle())
                .onHover { isHoveringSettingsBtn = $0 }
                .help("Settings (⌘,)")
            }
            .padding(.bottom, 10)
        }
    }

    private func collapsedIconButton(
        systemName: String,
        help: String,
        isHovering: Binding<Bool>,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(isHovering.wrappedValue ? Theme.ink : Theme.muted)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovering.wrappedValue ? Theme.chromeHover : Color.clear)
                )
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering.wrappedValue = $0 }
        .help(help)
    }

    // MARK: - Top Header Section (38pt consistent height)

    private var headerSection: some View {
        HStack(spacing: 4) {
            if !settings.sidebarOnRight && !isFloatingPeek {
                WindowLights(
                    monoAtRest: settings.useMonoWindowControls,
                    isWindowActive: store.isWindowMain
                )
                .frame(width: Theme.trafficLightsWidth, height: 38)
            }

            WindowDragArea()
                .frame(minWidth: 6, maxWidth: .infinity)
                .frame(height: 38)

            Door(
                icon: settings.sidebarLayoutMode == .compact ? "sidebar.squares.leading" : "sidebar.leading",
                help: "Toggle Sidebar (⌘S)"
            ) {
                settings.toggleSidebarCollapsed()
            }
            .contextMenu {
                Button("Expanded Sidebar") { withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .expanded } }
                Button("Collapsed Icon Rail") { withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .collapsed } }
                Button("Compact Mode (Auto-Hide)") { withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .compact } }
                Divider()
                Button(settings.sidebarOnRight ? "Move Sidebar to Left" : "Move Sidebar to Right") {
                    withAnimation(Theme.Motion.compactSpring) { settings.sidebarOnRight.toggle() }
                }
            }

            if let activeTab = store.activeTab {
                SidebarNavButtons(tab: activeTab)
            } else {
                HStack(spacing: 2) {
                    Door(icon: "chevron.left") {}
                        .disabled(true)
                        .opacity(0.35)
                    Door(icon: "chevron.right") {}
                        .disabled(true)
                        .opacity(0.35)
                }
            }
        }
        .padding(.leading, (!settings.sidebarOnRight && !isFloatingPeek) ? 2 : 8)
        .padding(.trailing, 8)
        .padding(.top, isFloatingPeek ? 6 : (Theme.pageInset + store.menuBarDrop))
        .frame(height: 38 + (isFloatingPeek ? 6 : (Theme.pageInset + store.menuBarDrop)))
    }

    // MARK: - URL Bar Section

    @ViewBuilder
    private var addressBarSection: some View {
        let isLookout = store.peekTab != nil
        if let activeTab = store.peekTab ?? store.activeTab, !activeTab.isBlank {
            SidebarAddressBar(store: store, tab: activeTab, isLookout: isLookout)
                .id(activeTab.id)
        } else {
            EmptyAddressBar(store: store)
        }
    }

    // MARK: - New Tab Button

    private var newTabRow: some View {
        Button {
            if store.isPickingSplit {
                store.commitSplitPickWithNewTab(selectAnchor: false)
            } else {
                store.openNewTabOmnibox()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12.5, weight: .medium))
                Text("New Tab")
                    .font(Theme.tabFont)
                Spacer()
            }
            .foregroundStyle(isHoveringNewTab ? Theme.ink : Theme.muted)
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .background(
                isHoveringNewTab ? Theme.chromeHover : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
        }
        .buttonStyle(ZenPressableButtonStyle(scale: Theme.Motion.tabPressScale))
        .accessibilityIdentifier("dino.sidebar.newTab")
        .onHover { isHoveringNewTab = $0 }
        .animation(Theme.Motion.hover, value: isHoveringNewTab)
        .contextMenu {
            Button("New Tab Group", systemImage: "folder.badge.plus") {
                _ = store.createTabGroup()
            }
        }
        .help("New tab (⌘T)")
    }

    // MARK: - Minimal Monochrome Footer (`#zen-sidebar-foot-buttons`)

    private var footerSection: some View {
        HStack(spacing: 4) {
            DownloadsButton(store: store)

            OverflowButton(store: store)

            Spacer(minLength: 4)

            SpaceRow(store: store)

            Spacer(minLength: 4)

            Button {
                SettingsWindowController.shared.show()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isHoveringSettingsBtn ? Theme.ink : Theme.muted)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isHoveringSettingsBtn ? Theme.chromeHover : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(ZenPressableButtonStyle())
            .onHover { isHoveringSettingsBtn = $0 }
            .help("Settings (⌘,)")

            Menu {
                Button("New Tab", systemImage: "plus.rectangle") { store.openNewTabOmnibox() }
                Button("New Tab Group", systemImage: "folder.badge.plus") { _ = store.createTabGroup() }
                Button("New Workspace…", systemImage: "square.stack") { store.isShowingNewSpaceSheet = true }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Create New…")
        }
        .padding(.horizontal, 8)
        .padding(.bottom, isFloatingPeek ? 8 : Theme.pageInset)
        .frame(height: 36 + (isFloatingPeek ? 8 : Theme.pageInset))
    }

    // MARK: - Resize Handle (186pt .. 500pt)

    private var sidebarResizeHandle: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .systemCursor(.resizeLeftRight)
            .onHover { isHoveringResizer = $0 }
            .overlay(alignment: settings.sidebarOnRight ? .leading : .trailing) {
                Rectangle()
                    .fill(isHoveringResizer ? Theme.borderHover : Color.clear)
                    .frame(width: 2)
                    .padding(.vertical, 12)
                    .animation(Theme.Motion.hover, value: isHoveringResizer)
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartWidth == nil { dragStartWidth = settings.sidebarWidth }
                        let delta = settings.sidebarOnRight ? -value.translation.width : value.translation.width
                        let clamped = max(186, min(500, (dragStartWidth ?? settings.sidebarWidth) + delta))
                        settings.sidebarWidth = clamped
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
            .onTapGesture(count: 2) {
                withAnimation(Theme.Motion.compactSpring) {
                    settings.sidebarWidth = 230
                }
            }
    }

    // MARK: - Loose Tab Ordering & Glitch-Free Drag Reorder

    private enum LooseTabItem: Identifiable {
        case single(Tab)
        case split(SplitPair, Tab, Tab)

        var id: UUID {
            switch self {
            case .single(let tab): return tab.id
            case .split(let pair, _, _): return pair.id
            }
        }
    }

    private var looseTabItems: [LooseTabItem] {
        var items: [LooseTabItem] = []
        var handled = Set<UUID>()

        for tab in store.looseTabs {
            if handled.contains(tab.id) { continue }
            if let pair = store.split(of: tab),
               let left = store.tabs.first(where: { $0.id == pair.leftTabId }),
               let right = store.tabs.first(where: { $0.id == pair.rightTabId }) {
                items.append(.split(pair, left, right))
                handled.insert(pair.leftTabId)
                handled.insert(pair.rightTabId)
            } else {
                items.append(.single(tab))
                handled.insert(tab.id)
            }
        }
        return items
    }

    private func handleDragChanged(tabId: UUID, translation: CGFloat, location: CGPoint) {
        if draggingTabId == nil {
            draggingTabId = tabId
            store.draggingTabId = tabId
        }
        dragOffset = translation
        store.hoveredDropGroupId = groupFrames.first(where: { $0.value.contains(location) })?.key
    }

    private func handleDragEnded(tabId: UUID, translation: CGFloat, location: CGPoint, tabs: [Tab]) {
        defer {
            store.draggingTabId = nil
            store.hoveredDropGroupId = nil
        }

        guard store.tabs.first(where: { $0.id == tabId }) != nil,
              let fromIdx = tabs.firstIndex(where: { $0.id == tabId }) else {
            draggingTabId = nil
            dragOffset = 0
            return
        }

        for (groupId, frame) in groupFrames {
            if frame.contains(location) {
                store.moveTab(tabId: tabId, toGroupId: groupId)
                draggingTabId = nil
                dragOffset = 0
                return
            }
        }

        let shift = Int(round(dragOffset / tabStep))
        let toIdx = max(0, min(tabs.count - 1, fromIdx + shift))

        if fromIdx != toIdx {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                if toIdx < fromIdx {
                    store.moveTab(id: tabId, before: tabs[toIdx].id)
                } else if toIdx + 1 < tabs.count {
                    store.moveTab(id: tabId, before: tabs[toIdx + 1].id)
                } else if let afterLast = store.tabs.firstIndex(where: { $0.id == tabs[toIdx].id }),
                          let globalFrom = store.tabs.firstIndex(where: { $0.id == tabId }) {
                    store.moveTab(from: globalFrom, to: afterLast)
                }
                draggingTabId = nil
                dragOffset = 0
            }
        } else {
            withAnimation(Theme.Motion.compactSpring) {
                draggingTabId = nil
                dragOffset = 0
            }
        }
    }
}

// MARK: - Zen Pinned/Clear Divider

private struct ZenPinnedSeparator: View {
    @ObservedObject var store: BrowserStore
    @State private var isHoveringRow = false
    @State private var isHoveringClear = false

    private var hasSweepable: Bool {
        store.openTabs.contains(where: { $0.groupId == nil && $0.id != store.activeTabId && !$0.isPlayingAudio })
    }

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)

            if isHoveringRow && hasSweepable {
                Button {
                    withAnimation(Theme.Motion.compactSpring) {
                        var tidied = 0
                        for tab in store.openTabs where tab.groupId == nil && tab.id != store.activeTabId && !tab.isPlayingAudio {
                            store.drift(tab: tab)
                            tidied += 1
                        }
                        if tidied > 0 {
                            ToastCenter.shared.show("Tidied \(tidied) tab\(tidied == 1 ? "" : "s")", icon: "archivebox")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Clear")
                            .font(Theme.font(size: 10, weight: .medium))
                    }
                    .foregroundStyle(isHoveringClear ? Theme.ink : Theme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isHoveringClear ? Theme.chromeHover : Color.clear, in: Capsule())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .onHover { isHoveringClear = $0 }
                .transition(.opacity)
                .help("Tidy loose tabs in this Space")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 18)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) {
                isHoveringRow = hovering
            }
        }
    }
}

// MARK: - Collapsed Rail Cells

private struct CollapsedFolderButton: View {
    let group: TabGroup
    let accent: Color
    let hasActiveChild: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: group.isFolded ? "folder" : "folder.fill")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(hasActiveChild ? accent : Theme.muted)
                    .frame(width: 44, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                            .fill(hasActiveChild ? Theme.activeTab : (isHovering ? Theme.chromeHover : Color.clear))
                    )

                if hasActiveChild {
                    Circle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                        .padding(6)
                }
            }
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering = $0 }
        .help(group.name.isEmpty ? "Folder" : group.name)
    }
}

private struct CollapsedTabIconButton: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    let isActive: Bool
    @State private var isHovering = false

    var body: some View {
        Button {
            store.selectTab(id: tab.id)
        } label: {
            ZStack {
                if tab.isInternalPage {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5))
                        .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                } else if tab.isBlank {
                    Image(systemName: "macwindow")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.muted)
                } else if let fav = tab.favicon {
                    Image(nsImage: fav)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 13.5))
                        .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                }
            }
            .frame(width: 44, height: 34)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                        .fill(Theme.activeTab)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                } else if isHovering {
                    RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                        .fill(Theme.chromeHover)
                }
            }
            .opacity(tab.tier == .cold && !isActive ? 0.55 : 1.0)
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering = $0 }
        .help(tab.title.isEmpty ? (tab.url?.host ?? "Tab") : tab.title)
    }
}

private struct TabGroupBoundsPreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

// MARK: - Vertical Tab Row (Zero-Jump Overlaid Controls)

struct VerticalTabRowView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    let isActive: Bool
    var isDragging: Bool = false
    let onSelect: () -> Void
    let onClose: () -> Void
    var onDragChanged: (CGFloat, CGPoint) -> Void = { _, _ in }
    var onDragEnded: (CGFloat, CGPoint) -> Void = { _, _ in }

    @State private var isHovered: Bool = false
    @State private var isHoveringClose: Bool = false

    var body: some View {
        rowContent
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .background(rowBackground)
            .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            .opacity(tab.tier == .cold && !isActive && !isHovered ? 0.55 : 1.0)
            .scaleEffect(isDragging ? 1.015 : 1.0)
            .gesture(dragReorderGesture)
            .onHover { isHovered = $0 }
            .animation(Theme.Motion.hover, value: isHovered)
            .help(displayTitle)
            .contextMenu { rowContextMenu }
    }

    private var dragReorderGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("VerticalSidebarSpace"))
            .onChanged { value in onDragChanged(value.translation.height, value.location) }
            .onEnded { value in onDragEnded(value.translation.height, value.location) }
    }

    @ViewBuilder
    private var rowBackground: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        if isActive {
            ActiveTabBackground(spaceAccent: Theme.spaceColor(store.activeSpace.colorHex), isDragging: isDragging)
        } else if isHovered {
            shape.fill(Theme.chromeHover)
        }
    }

    private var rowContent: some View {
        ZStack(alignment: .trailing) {
            Button(action: onSelect) {
                HStack(spacing: 8.5) {
                    tabIconView
                    Text(displayTitle)
                        .font(Theme.tabFont)
                        .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(ZenPressableButtonStyle(scale: Theme.Motion.tabPressScale))

            // Trailing Audio / Close overlay (never reflows or jumps tab title on hover)
            if isHovered || tab.isPlayingAudio || tab.isAudioMuted {
                HStack(spacing: 3) {
                    if tab.isPlayingAudio || tab.isAudioMuted {
                        Button { tab.toggleMute() } label: {
                            Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(tab.isAudioMuted ? Theme.muted : Theme.accent)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(ZenPressableButtonStyle())
                        .help(tab.isAudioMuted ? "Unmute Tab" : "Mute Tab")
                    }

                    if isHovered {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isHoveringClose ? Theme.ink : Theme.muted)
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isHoveringClose ? Theme.chromeActive : Color.clear)
                                )
                        }
                        .buttonStyle(ZenPressableButtonStyle())
                        .onHover { isHoveringClose = $0 }
                        .help("Close Tab (⌘W)")
                    }
                }
                .padding(.leading, 12)
                .background(
                    LinearGradient(
                        colors: [Color.clear, (isActive ? Theme.surface : Theme.frame).opacity(0.85)],
                        startPoint: .leading,
                        endPoint: UnitPoint(x: 0.25, y: 0.5)
                    )
                )
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var rowContextMenu: some View {
        Button("New Folder with Tab", systemImage: "folder.badge.plus") {
            _ = store.createTabGroup(initialTabId: tab.id)
        }
        Button("Pin to Essentials", systemImage: "pin") {
            store.addToBasecamp(tab: tab)
        }
        if store.split(of: tab) == nil && store.openTabs.count > 1 {
            Button("Open in Split View", systemImage: "rectangle.split.2x1") {
                store.pickSplit(beside: tab)
            }
        }
        Button(tab.isAudioMuted ? "Unmute Tab" : "Mute Tab", systemImage: tab.isAudioMuted ? "speaker.wave.2" : "speaker.slash") {
            tab.toggleMute()
        }
        Divider()
        if !store.tabGroupsForActiveSpace.isEmpty {
            Menu("Move to Folder") {
                ForEach(store.tabGroupsForActiveSpace) { group in
                    if group.id != tab.groupId {
                        Button(group.name.isEmpty ? "Folder" : group.name) {
                            store.moveTab(tabId: tab.id, toGroupId: group.id)
                        }
                    }
                }
                if tab.groupId != nil {
                    Divider()
                    Button("Remove from Folder") {
                        store.moveTab(tabId: tab.id, toGroupId: nil)
                    }
                }
            }
            Divider()
        }
        Button("Reload Tab", systemImage: "arrow.clockwise") { tab.reload() }
        Button("Duplicate Tab", systemImage: "plus.square.on.square") {
            if let u = tab.url { _ = store.newTab(url: u, select: true) }
        }
        Divider()
        Button("Close Tab", systemImage: "xmark") { onClose() }
    }

    @ViewBuilder
    private var tabIconView: some View {
        if tab.isInternalPage {
            Image(systemName: "gearshape")
                .font(.system(size: 12.5))
                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                .frame(width: 16, height: 16)
        } else if tab.isBlank {
            Image(systemName: "macwindow")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.faint)
                .frame(width: 16, height: 16)
        } else if tab.isLoading {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)
                .frame(width: 16, height: 16)
        } else if let fav = tab.favicon {
            Image(nsImage: fav)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        } else {
            Image(systemName: "globe")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.faint)
                .frame(width: 16, height: 16)
        }
    }

    private var displayTitle: String {
        if tab.isInternalPage { return "Settings" }
        if tab.isBlank { return tab.isIncognito ? "Private Tab" : "New Tab" }
        let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return tab.url?.host ?? tab.url?.absoluteString ?? "Untitled"
    }
}

// MARK: - Nav Buttons (`chevron.left` / `chevron.right`)

private struct SidebarNavButtons: View {
    @ObservedObject var tab: Tab

    var body: some View {
        HStack(spacing: 2) {
            Door(icon: "chevron.left", help: "Back (⌘[)") {
                tab.goBack()
            }
            .disabled(!tab.canGoBack)
            .opacity(tab.canGoBack ? 1.0 : 0.35)

            Door(icon: "chevron.right", help: "Forward (⌘])") {
                tab.goForward()
            }
            .disabled(!tab.canGoForward)
            .opacity(tab.canGoForward ? 1.0 : 0.35)
        }
    }
}

// MARK: - Active Tab Background

private struct ActiveTabBackground: View {
    let spaceAccent: Color
    let isDragging: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        shape
            .fill(Theme.activeTab)
            .overlay(shape.fill(spaceAccent.opacity(0.07)))
            .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
            .shadow(
                color: isDragging ? Theme.shadowPeek : Theme.shadowSoft.opacity(0.55),
                radius: isDragging ? 8 : 2,
                y: isDragging ? 4 : 1
            )
    }
}

// MARK: - Hover-Stable Zen URL Bar Pill

private struct SidebarAddressBar: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    var isLookout: Bool = false
    @State private var isHovering: Bool = false

    private var displayText: String {
        if tab.isInternalPage { return "dino://settings" }
        guard let url = tab.url else { return "Search or enter address" }
        if let host = url.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return url.absoluteString
    }

    private var urlString: String {
        tab.url?.absoluteString ?? ""
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
        let isBookmarked = SettingsStore.shared.isBookmarked(urlString)

        ZStack(alignment: .trailing) {
            Button {
                store.focusAddressBar(prefill: true)
            } label: {
                HStack(spacing: 6) {
                    if tab.isIncognito {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    } else if isLookout {
                        Image(systemName: "eye")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }

                    Text(displayText)
                        .font(Theme.font(size: 13, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Trailing Controls Overlay (never jumps domain width on hover)
            HStack(spacing: 2) {
                ExtensionActionBar(store: store)
                    .opacity(isHovering ? 1 : 0)
                    .allowsHitTesting(isHovering)

                if tab.currentZoom != 1.0 && !tab.isInternalPage && !isHovering {
                    Button { tab.resetZoom() } label: {
                        Text("\(Int(round(tab.currentZoom * 100)))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.accentFaint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .help("Reset Zoom (⌘0)")
                }

                if isHovering && !tab.isInternalPage {
                    if let url = tab.url {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            ToastCenter.shared.show("Copied URL", icon: "link")
                        } label: {
                            Image(systemName: "link")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ZenPressableButtonStyle())
                        .help("Copy Link (⇧⌘C)")

                        Button {
                            store.toggleBookmark(for: tab)
                        } label: {
                            Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 11.5))
                                .foregroundStyle(isBookmarked ? Theme.accent : Theme.muted)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ZenPressableButtonStyle())
                        .help(isBookmarked ? "Remove Bookmark" : "Bookmark (⌘D)")
                    }

                    Button {
                        if tab.isLoading { tab.stopLoading() } else { tab.reload() }
                    } label: {
                        Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help(tab.isLoading ? "Stop" : "Reload (⌘R)")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .frame(height: 36)
            .background {
                if isHovering {
                    LinearGradient(
                        colors: [Color.clear, Theme.surface.opacity(0.95)],
                        startPoint: .leading,
                        endPoint: UnitPoint(x: 0.28, y: 0.5)
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 36)
        .background(
            shape.fill(
                tab.isIncognito
                ? Theme.accent.opacity(isHovering ? 0.14 : 0.08)
                : (isHovering ? Theme.chromeHover : Theme.chromeFill)
            )
        )
        .overlay(
            shape.strokeBorder(tab.isIncognito ? Theme.accent.opacity(0.28) : Color.clear, lineWidth: 1)
        )
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.toolbar, value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }
}

private struct EmptyAddressBar: View {
    @ObservedObject var store: BrowserStore
    @State private var isHovering: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)

        Button {
            store.openNewTabOmnibox()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)

                Text("Search or enter address…")
                    .font(Theme.font(size: 12.5))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("⌘L")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.faint)
                    .opacity(isHovering ? 1 : 0.7)
            }
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(shape.fill(isHovering ? Theme.chromeHover : Theme.chromeFill))
            .contentShape(shape)
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.toolbar, value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }
}
