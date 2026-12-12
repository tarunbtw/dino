//
//  VerticalSidebarView.swift
//  dino
//
//  Zen-style vertical workspace rail supporting Expanded (163..500pt),
//  Collapsed Icon-Only (66pt), and Compact Floating Acrylic modes.
//

import SwiftUI
import AppKit

struct VerticalSidebarView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    var isFloatingPeek: Bool = false

    @State private var draggingTabId: UUID? = nil
    @State private var dragOffset: CGFloat = 0
    @State private var isSettling: Bool = false
    @State private var isHoveringNewTab: Bool = false
    @State private var isHoveringSidebar: Bool = false
    @State private var isHoveringResizer: Bool = false
    @State private var dragStartWidth: Double? = nil
    @State private var groupFrames: [UUID: CGRect] = [:]

    private let tabRowHeight: CGFloat = Theme.rowHeight
    private let tabRowSpacing: CGFloat = Theme.rowSpacing
    private var tabStep: CGFloat { tabRowHeight + tabRowSpacing }

    private var isCollapsedMode: Bool {
        !isFloatingPeek && settings.sidebarLayoutMode == .collapsed
    }

    private var sidebarWidth: CGFloat {
        isCollapsedMode ? 66 : CGFloat(settings.sidebarWidth)
    }

    var body: some View {
        Group {
            if isCollapsedMode {
                collapsedSidebarBody
            } else {
                expandedSidebarBody
            }
        }
        .frame(width: sidebarWidth)
        .onHover { isHoveringSidebar = $0 }
        .overlay(alignment: settings.sidebarOnRight ? .leading : .trailing) {
            if !isCollapsedMode && !isFloatingPeek {
                sidebarResizeHandle
            }
        }
    }

    // MARK: - Expanded / Compact Floating Sidebar

    @ViewBuilder
    private var expandedSidebarBody: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.top, isFloatingPeek ? 0 : store.menuBarDrop)

            addressBarSection

            if !store.basecampTabs.isEmpty {
                BasecampGrid(store: store, sidebarWidth: sidebarWidth)
            }

            ZenPinnedSeparator(
                store: store,
                isSidebarHovered: isHoveringSidebar
            )

            // Current Workspace Indicator Header
            ZenWorkspaceHeader(store: store)
                .padding(.bottom, 2)

            if settings.showNewTabAtTop {
                newTabRow
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)
            }

            // Scrollable Folders & Tabs
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: tabRowSpacing) {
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

                    let items = looseTabItems
                    let visualAnchorTabs: [Tab] = items.map { item in
                        switch item {
                        case .single(let tab): return tab
                        case .split(_, let leftTab, _): return leftTab
                        }
                    }
                    ForEach(items) { item in
                        switch item {
                        case .split(let split, let leftTab, let rightTab):
                            SplitRowView(store: store, split: split, leftTab: leftTab, rightTab: rightTab)
                        case .single(let tab):
                            let isDragging = draggingTabId == tab.id
                            let index = visualAnchorTabs.firstIndex(where: { $0.id == tab.id }) ?? 0
                            let offset = tabOffsetY(for: tab, index: index, tabs: visualAnchorTabs)

                            VerticalTabRowView(
                                store: store,
                                tab: tab,
                                isActive: tab.id == store.activeTabId,
                                isDragging: isDragging,
                                offsetY: offset,
                                onDragChanged: { translation, location in
                                    handleDragChanged(tabId: tab.id, translation: translation, location: location)
                                },
                                onDragEnded: { translation, location in
                                    handleDragEnded(tabId: tab.id, translation: translation, location: location, tabs: visualAnchorTabs)
                                }
                            )
                            .animation(draggingTabId == nil ? nil : (isDragging && !isSettling ? nil : .spring(response: 0.18, dampingFraction: 0.95)), value: offset)
                        }
                    }

                    if !settings.showNewTabAtTop {
                        newTabRow
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .contextMenu {
                    Button("New Tab Group", systemImage: "folder.badge.plus") {
                        store.createTabGroup()
                    }
                }
            }
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "VerticalSidebarSpace")
            .onPreferenceChange(TabGroupBoundsPreferenceKey.self) { newFrames in
                if groupFrames != newFrames {
                    groupFrames = newFrames
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            MiniPlayer(store: store)

            footerSection
                .padding(.horizontal, 10)
        }
    }

    // MARK: - Collapsed 66pt Icon Rail

    @ViewBuilder
    private var collapsedSidebarBody: some View {
        VStack(spacing: 6) {
            if !settings.sidebarOnRight {
                WindowLights(
                    monoAtRest: settings.useMonoWindowControls,
                    isWindowActive: store.isWindowMain,
                    isCompactWidth: true
                )
                .frame(width: 66, height: 28)
                .padding(.top, store.menuBarDrop + 4)
            } else {
                Spacer().frame(height: Theme.pageInset + store.menuBarDrop)
            }

            // Expand + Omnibox + New Tab Controls
            HStack(spacing: 4) {
                Door(icon: settings.sidebarOnRight ? "sidebar.trailing" : "sidebar.leading", help: "Expand Sidebar (⌘S)") {
                    withAnimation(Theme.Motion.compactSpring) {
                        settings.sidebarLayoutMode = .expanded
                    }
                }
                Door(icon: "magnifyingglass", help: "Open URL / Search (⌘L)") {
                    store.focusAddressBar(prefill: true)
                }
            }
            .padding(.horizontal, 6)

            Button {
                store.openNewTabOmnibox()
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
                    store.createTabGroup()
                }
                Button("Expand Sidebar", systemImage: "sidebar.leading") {
                    settings.sidebarLayoutMode = .expanded
                }
                Button("Compact Mode (Auto-Hide)", systemImage: "rectangle.inset.filled.and.person.filled") {
                    settings.sidebarLayoutMode = .compact
                }
            }
            .help("New tab (⌘T)")

            if !store.basecampTabs.isEmpty {
                BasecampGrid(store: store, sidebarWidth: sidebarWidth, isCollapsedRail: true)
            }

            Rectangle()
                .fill(Theme.border)
                .frame(width: 34, height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(store.openTabs) { tab in
                        CollapsedTabIconButton(store: store, tab: tab, isActive: tab.id == store.activeTabId)
                    }
                }
                .padding(.horizontal, 9)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 6) {
                SpaceRow(store: store, isCollapsedRail: true)
                DownloadsButton(store: store)
            }
            .padding(.bottom, Theme.pageInset)
        }
    }

    // MARK: - Header Section
    @ViewBuilder
    private var headerSection: some View {
        HStack(spacing: 2) {
            if !settings.sidebarOnRight || isFloatingPeek {
                WindowLights(monoAtRest: settings.useMonoWindowControls, isWindowActive: store.isWindowMain)
                    .frame(width: Theme.trafficLightsWidth, height: Theme.rowHeight)
            }

            Door(icon: settings.sidebarOnRight ? "sidebar.trailing" : "sidebar.leading", help: "Toggle Sidebar / Compact Mode (⌘S)") {
                settings.toggleSidebarCollapsed()
            }
            .contextMenu {
                Button("Expanded Sidebar") {
                    withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .expanded }
                }
                Button("Collapsed Icon Rail") {
                    withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .collapsed }
                }
                Button("Compact Mode (Auto-Hide)") {
                    withAnimation(Theme.Motion.compactSpring) { settings.sidebarLayoutMode = .compact }
                }
                Divider()
                Button(settings.sidebarOnRight ? "Move Sidebar to Left" : "Move Sidebar to Right") {
                    withAnimation(Theme.Motion.compactSpring) { settings.sidebarOnRight.toggle() }
                }
            }

            WindowDragArea()
                .frame(maxWidth: .infinity, maxHeight: Theme.rowHeight)

            if let activeTab = store.activeTab {
                SidebarNavButtons(tab: activeTab)
            } else {
                HStack(spacing: 2) {
                    Door(icon: "arrow.left", help: "Back (⌘[)") {}
                        .disabled(true)
                        .opacity(0.35)

                    Door(icon: "arrow.right", help: "Forward (⌘])") {}
                        .disabled(true)
                        .opacity(0.35)
                }
            }
        }
        .frame(height: Theme.rowHeight)
        .padding(.top, Theme.pageInset)
        .padding(.horizontal, 8)
    }

    // MARK: - Address Bar Section
    @ViewBuilder
    private var addressBarSection: some View {
        let isLookout = store.peekTab != nil
        if let activeTab = store.peekTab ?? store.activeTab {
            SidebarAddressBar(store: store, settings: settings, tab: activeTab, isLookout: isLookout)
                .id(activeTab.id)
        } else {
            EmptyAddressBar(store: store)
        }
    }

    // MARK: - New Tab Row
    @ViewBuilder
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
                    .font(.system(size: 13, weight: .medium))
                Text("New Tab")
                    .font(Theme.tabFont)
                Spacer()
            }
            .foregroundStyle(isHoveringNewTab ? Theme.ink : Theme.muted)
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .background(isHoveringNewTab ? Theme.chromeHover : Color.clear, in: RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
        }
        .buttonStyle(ZenPressableButtonStyle(scale: Theme.Motion.tabPressScale))
        .accessibilityIdentifier("dino.sidebar.newTab")
        .onHover { isHoveringNewTab = $0 }
        .animation(Theme.Motion.hover, value: isHoveringNewTab)
        .contextMenu {
            Button("New Tab Group", systemImage: "folder.badge.plus") {
                store.createTabGroup()
            }
        }
        .help("New tab (⌘T)")
    }

    // MARK: - Footer Section (Zen Library + Space Icon Strip + Quick Space Action)
    @ViewBuilder
    private var footerSection: some View {
        HStack(spacing: 6) {
            DownloadsButton(store: store)

            if !store.driftedTabs.isEmpty {
                OverflowButton(store: store)
            }

            SpaceRow(store: store)

            Door(icon: "plus", help: "New Space") {
                store.isShowingNewSpaceSheet = true
            }
        }
        .frame(height: 36)
        .padding(.bottom, Theme.pageInset)
    }

    // MARK: - Sidebar Resize Handle
    private var sidebarResizeHandle: some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 8)

            Capsule()
                .fill(Theme.spaceColor(store.activeSpace.colorHex).opacity(0.75))
                .frame(width: 3, height: isHoveringResizer || dragStartWidth != nil ? 44 : 0)
                .opacity(isHoveringResizer || dragStartWidth != nil ? 0.9 : 0)
                .animation(.easeOut(duration: 0.16), value: isHoveringResizer || dragStartWidth != nil)
        }
        .frame(width: 8)
        .contentShape(Rectangle())
        .systemCursor(.resizeLeftRight)
        .onHover { isHoveringResizer = $0 }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let startWidth = dragStartWidth ?? settings.sidebarWidth
                    if dragStartWidth == nil {
                        dragStartWidth = startWidth
                    }
                    let signedDelta = settings.sidebarOnRight ? -value.translation.width : value.translation.width
                    settings.sidebarWidth = min(500, max(163, startWidth + Double(signedDelta)))
                }
                .onEnded { _ in
                    dragStartWidth = nil
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(Theme.Motion.compactSpring) {
                settings.sidebarWidth = 240
            }
        }
    }

    // MARK: - Loose Tab Items (Unified Split Rows)
    private enum LooseTabItem: Identifiable {
        case single(Tab)
        case split(SplitPair, Tab, Tab)

        var id: String {
            switch self {
            case .single(let tab): return "single:\(tab.id)"
            case .split(let split, _, _): return "split:\(split.id)"
            }
        }
    }

    private var looseTabItems: [LooseTabItem] {
        var items: [LooseTabItem] = []
        var handled = Set<UUID>()
        let loose = store.looseTabs

        for tab in loose {
            if handled.contains(tab.id) { continue }
            if let pair = store.split(of: tab),
               let leftTab = store.tabs.first(where: { $0.id == pair.leftTabId }),
               let rightTab = store.tabs.first(where: { $0.id == pair.rightTabId }) {
                items.append(.split(pair, leftTab, rightTab))
                handled.insert(pair.leftTabId)
                handled.insert(pair.rightTabId)
            } else {
                items.append(.single(tab))
                handled.insert(tab.id)
            }
        }
        return items
    }

    // MARK: - Drag Reordering
    private func tabOffsetY(for tab: Tab, index: Int, tabs: [Tab]) -> CGFloat {
        guard let draggingId = draggingTabId, draggingId != tab.id,
              let fromIdx = tabs.firstIndex(where: { $0.id == draggingId }) else {
            return tab.id == draggingTabId ? dragOffset : 0
        }
        let currentIndex = index
        let projectedIndex = targetIndex(fromIndex: fromIdx, count: tabs.count)

        if fromIdx < projectedIndex {
            if currentIndex > fromIdx && currentIndex <= projectedIndex {
                return -tabStep
            }
        } else if fromIdx > projectedIndex {
            if currentIndex >= projectedIndex && currentIndex < fromIdx {
                return tabStep
            }
        }
        return 0
    }

    private func targetIndex(fromIndex: Int, count: Int) -> Int {
        let movedSlots = Int(round(dragOffset / tabStep))
        return min(max(fromIndex + movedSlots, 0), count - 1)
    }

    private func handleDragChanged(tabId: UUID, translation: CGFloat, location: CGPoint) {
        if draggingTabId == nil {
            draggingTabId = tabId
            store.draggingTabId = tabId
            isSettling = false
        }
        dragOffset = translation
        store.hoveredDropGroupId = groupFrames.first(where: { $0.value.contains(location) })?.key
    }

    private func handleDragEnded(tabId: UUID, translation: CGFloat, location: CGPoint, tabs: [Tab]) {
        let dropGroupId = store.hoveredDropGroupId ?? groupFrames.first(where: { $0.value.contains(location) })?.key
        store.draggingTabId = nil
        store.hoveredDropGroupId = nil

        if let dropGroupId {
            draggingTabId = nil
            dragOffset = 0
            isSettling = false
            store.moveTab(tabId: tabId, toGroupId: dropGroupId)
            return
        }

        guard let fromIdx = tabs.firstIndex(where: { $0.id == tabId }) else {
            draggingTabId = nil
            dragOffset = 0
            return
        }
        let toIdx = targetIndex(fromIndex: fromIdx, count: tabs.count)
        isSettling = true
        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
            dragOffset = CGFloat(toIdx - fromIdx) * tabStep
        }
        if toIdx != fromIdx,
           let fullFrom = store.tabs.firstIndex(where: { $0.id == tabId }),
           let fullTo = store.tabs.firstIndex(where: { $0.id == tabs[toIdx].id }) {
            store.moveTab(from: fullFrom, to: fullTo)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                draggingTabId = nil
                dragOffset = 0
                isSettling = false
            }
        }
    }
}

/// Hairline separator between Essentials and Workspace header that reveals a clean "Clear" sweep trigger on hover.
private struct ZenPinnedSeparator: View {
    @ObservedObject var store: BrowserStore
    let isSidebarHovered: Bool
    @State private var isHoveringClear = false

    var body: some View {
        let hasSweepable = store.openTabs.contains(where: { $0.id != store.activeTabId && !$0.isPlayingAudio })
        ZStack(alignment: .trailing) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 0.5)
                .opacity((isSidebarHovered && hasSweepable) ? 0.35 : 1.0)

            if isSidebarHovered && hasSweepable {
                Button {
                    var tidied = 0
                    for tab in store.openTabs where tab.id != store.activeTabId && !tab.isPlayingAudio && tab.groupId == nil {
                        store.drift(tab: tab)
                        tidied += 1
                    }
                    if tidied > 0 {
                        ToastCenter.shared.show("Tidied \(tidied) tab\(tidied == 1 ? "" : "s")", icon: "archivebox")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Clear")
                            .font(Theme.font(size: 10, weight: .medium))
                    }
                    .foregroundStyle(isHoveringClear ? Theme.ink : Theme.faint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.chromeHover, in: Capsule())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .onHover { isHoveringClear = $0 }
                .transition(.opacity)
                .help("Tidy inactive ungrouped tabs")
            }
        }
        .frame(height: 18)
        .padding(.horizontal, 12)
        .animation(Theme.Motion.toolbar, value: isSidebarHovered)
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
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                    .fill(isActive ? Theme.activeTab : (isHovering ? Theme.chromeHover : Color.clear))
                    .frame(width: 44, height: 36)
                    .overlay {
                        if tab.isInternalPage {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                        } else if let favicon = tab.favicon {
                            Image(nsImage: favicon)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 17, height: 17)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                .opacity(tab.tier == .cold && !isActive ? 0.55 : 1.0)
                        } else {
                            Image(systemName: tab.isBlank ? "macwindow" : "globe")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                        }
                    }

                if tab.isAgentDriving {
                    Circle()
                        .fill(Theme.spaceColor(store.activeSpace.colorHex))
                        .frame(width: 6, height: 6)
                        .padding(4)
                }
            }
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering = $0 }
        .help(tab.title.isEmpty ? (tab.url?.host ?? "Tab") : tab.title)
        .contextMenu {
            Button("Close Tab") { store.closeTab(id: tab.id) }
        }
    }
}

private struct TabGroupBoundsPreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// An individual tab row inside the vertical sidebar.
struct VerticalTabRowView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    let isActive: Bool
    let isDragging: Bool
    let offsetY: CGFloat
    let onDragChanged: (CGFloat, CGPoint) -> Void
    let onDragEnded: (CGFloat, CGPoint) -> Void

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false

    var body: some View {
        rowContent
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .background { rowBackground }
            .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            .onTapGesture { store.selectTab(id: tab.id) }
            .offset(y: offsetY)
            .zIndex(isDragging ? 100 : (isActive ? 1 : 0))
            .shadow(color: .black.opacity(isDragging ? 0.16 : 0), radius: 8, y: 2)
            .scaleEffect(isDragging ? 1.02 : (isPressed ? Theme.Motion.tabPressScale : 1.0))
            .gesture(dragReorderGesture)
            .onHover { isHovered = $0 }
            .animation(Theme.Motion.hover, value: isHovered)
            .help(displayTitle)
            .contextMenu { rowContextMenu }
    }

    private var dragReorderGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("VerticalSidebarSpace"))
            .onChanged { value in
                onDragChanged(value.translation.height, value.location)
            }
            .onEnded { value in
                onDragEnded(value.translation.height, value.location)
            }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isActive {
            ActiveTabBackground(spaceTint: Theme.spaceColor(store.activeSpace.colorHex))
        } else {
            RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                .fill(isHovered ? Theme.chromeHover : Color.clear)
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        let isCold = (tab.tier == .cold && !isActive)
        let titleColor: Color = isActive ? Theme.ink : (isCold ? Theme.faint : Theme.muted)
        let fontWeight: Font.Weight = isActive ? .medium : .regular

        HStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                tabIconView
                    .frame(width: 16, height: 16)
                    .opacity(isCold ? 0.55 : 1.0)

                if tab.isAgentDriving {
                    Circle()
                        .fill(Theme.spaceColor(store.activeSpace.colorHex))
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: 2, y: 2)
                }
            }

            Text(displayTitle)
                .font(.system(size: 13, weight: fontWeight))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(titleColor)
                .frame(maxWidth: .infinity, alignment: .leading)

            if tab.isPlayingAudio {
                Button {
                    tab.toggleMute()
                } label: {
                    Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help(tab.isAudioMuted ? "Unmute Tab" : "Mute Tab")
            }

            if isHovered {
                Button {
                    store.closeTab(id: tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 18, height: 18)
                        .background(Theme.chromeHover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help("Close tab (⌘W)")
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var rowContextMenu: some View {
            Button("Reload") {
                tab.reload()
            }
            Button("Duplicate Tab") {
                store.newTab(url: tab.url, isIncognito: tab.isIncognito, select: true)
            }
            if let url = tab.url, !tab.isBlank {
                Button("Copy URL", systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    ToastCenter.shared.show("Copied URL", icon: "link")
                }
            }
            Button("Open as Split", systemImage: "rectangle.split.2x1") {
                store.pickSplit(beside: tab)
            }
            Button(tab.place == .basecamp ? "Remove from Essentials" : "Add to Essentials") {
                store.togglePin(tabId: tab.id)
            }
            Button("New Folder with Tab", systemImage: "folder.badge.plus") {
                store.createTabGroup(spaceId: tab.spaceId, initialTabId: tab.id)
            }
            if !store.tabGroupsForActiveSpace.isEmpty || tab.groupId != nil {
                Menu("Move to Folder") {
                    ForEach(store.tabGroupsForActiveSpace) { grp in
                        Button(grp.name) {
                            store.moveTab(tabId: tab.id, toGroupId: grp.id)
                        }
                    }
                    if tab.groupId != nil {
                        Divider()
                        Button("Remove from Folder") {
                            store.moveTab(tabId: tab.id, toGroupId: nil)
                        }
                    }
                }
            }
            Button("Tidy Away", systemImage: "archivebox") {
                store.drift(tab: tab)
            }
            Divider()
            Button("Close Tab") {
                store.closeTab(id: tab.id)
            }
    }

    @ViewBuilder
    private var tabIconView: some View {
        if tab.isInternalPage {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
        } else if let favicon = tab.favicon {
            Image(nsImage: favicon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 3))
        } else {
            Image(systemName: tab.isBlank ? "macwindow" : "globe")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
        }
    }

    private var displayTitle: String {
        if tab.isInternalPage {
            return tab.title
        }
        if tab.isIncognito && (tab.url == nil || tab.isBlank) {
            return "Private Tab"
        }
        let trimmedTitle = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty && trimmedTitle != "New Tab" {
            return trimmedTitle
        }
        if let host = tab.url?.host, !host.isEmpty, !tab.isBlank {
            return host
        }
        return tab.isBlank ? "New Tab" : (trimmedTitle.isEmpty ? "New Tab" : trimmedTitle)
    }
}

/// Navigation Chevrons directly observing the active Tab for zero-latency enabled/disabled updates.
private struct SidebarNavButtons: View {
    @ObservedObject var tab: Tab

    var body: some View {
        HStack(spacing: 2) {
            Door(icon: "arrow.left", help: "Back (⌘[)") {
                tab.goBack()
            }
            .disabled(!tab.canGoBack)
            .opacity(tab.canGoBack ? 1.0 : 0.35)

            Door(icon: "arrow.right", help: "Forward (⌘])") {
                tab.goForward()
            }
            .disabled(!tab.canGoForward)
            .opacity(tab.canGoForward ? 1.0 : 0.35)
        }
    }
}

/// Selected vertical tab background (`--tab-background-color-selected` tinted faintly with active Space accent).
private struct ActiveTabBackground: View {
    let spaceTint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        shape
            .fill(Theme.activeTab)
            .overlay {
                shape.fill(spaceTint.opacity(0.06))
            }
            .overlay {
                shape.strokeBorder(Theme.border, lineWidth: 0.5)
            }
            .shadow(color: Theme.shadowSoft, radius: 1.5, y: 0.8)
    }
}

/// Hover-clean Zen URL pill: shows domain cleanly at rest; reveals copy/zoom/extension/bookmark/reload controls on hover.
private struct SidebarAddressBar: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var tab: Tab
    let isLookout: Bool

    @State private var isHovering: Bool = false

    var body: some View {
        let rawSite = WebAddress.site(of: tab.url)
        let displaySite = isLookout ? (rawSite.isEmpty ? "Glance" : "Glance: \(rawSite)") : rawSite
        let canBookmark = !tab.isBlank && tab.url != nil && !isLookout
        let isBookmarked = tab.url.map { settings.isBookmarked($0.absoluteString) } ?? false
        let fieldShape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)

        HStack(spacing: 4) {
            Button {
                store.focusAddressBar(prefill: true)
            } label: {
                HStack(spacing: 5) {
                    if tab.url?.scheme == "https" && !tab.isBlank {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                    }
                    Text(displaySite.isEmpty ? "Search or enter URL" : displaySite)
                        .font(Theme.font(size: 12.5, weight: .medium))
                        .foregroundStyle(displaySite.isEmpty ? Theme.faint : Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if tab.currentZoom != 1.0 {
                Button {
                    tab.resetZoom()
                } label: {
                    Text("\(Int(round(tab.currentZoom * 100)))%")
                        .font(Theme.font(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.chromeActive, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help("Reset Zoom (⌘0)")
            }

            ExtensionActionBar(store: store)
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
                .frame(width: isHovering ? nil : 0)
                .clipped()

            if isHovering {
                if let url = tab.url, !tab.isBlank {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        ToastCenter.shared.show("Copied URL", icon: "link")
                    } label: {
                        Image(systemName: "link")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help("Copy URL (⌘⇧C)")
                    .transition(.opacity)
                }

                if canBookmark {
                    Button {
                        store.toggleBookmark(for: tab)
                    } label: {
                        Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isBookmarked ? Theme.accent : Theme.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help(isBookmarked ? "Remove bookmark (⌘D)" : "Bookmark this tab (⌘D)")
                    .transition(.opacity)
                }

                Button {
                    if tab.isLoading { tab.stopLoading() } else { tab.reload() }
                } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help(tab.isLoading ? "Stop loading" : "Reload this page (⌘R)")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background {
            fieldShape
                .fill(isHovering ? Theme.chromeActive : Theme.chromeFill)
                .overlay {
                    fieldShape.strokeBorder(isHovering ? Theme.borderHover : Theme.border, lineWidth: 0.5)
                }
        }
        .contentShape(fieldShape)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.toolbar, value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

private struct EmptyAddressBar: View {
    @ObservedObject var store: BrowserStore
    @State private var isHovering: Bool = false

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        HStack(spacing: 6) {
            Button {
                store.focusAddressBar(prefill: true)
            } label: {
                HStack {
                    Text("Search or enter URL")
                        .font(Theme.font(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                    Spacer()
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background {
            fieldShape
                .fill(isHovering ? Theme.chromeActive : Theme.chromeFill)
                .overlay {
                    fieldShape.strokeBorder(isHovering ? Theme.borderHover : Theme.border, lineWidth: 0.5)
                }
        }
        .contentShape(fieldShape)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.toolbar, value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}
