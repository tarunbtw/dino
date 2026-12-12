//
//  VerticalSidebarView.swift
//  dino
//
//  Firn-style vertical sidebar: traffic lights, sidebar toggle, navigation chevrons,
//  address bar with resting domain, space tabs list with + New tab, and centered space profile switcher.
//

import SwiftUI
import AppKit

struct VerticalSidebarView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    var isPeeking: Bool = false

    @State private var draggingTabId: UUID? = nil
    @State private var dragOffset: CGFloat = 0
    @State private var isSettling: Bool = false
    @State private var isHoveringNewTab: Bool = false
    @State private var dragStartWidth: Double? = nil
    @State private var groupFrames: [UUID: CGRect] = [:]

    private let tabRowHeight: CGFloat = Theme.rowHeight
    private let tabRowSpacing: CGFloat = Theme.rowSpacing
    private var tabStep: CGFloat { tabRowHeight + tabRowSpacing }

    private var sidebarWidth: CGFloat { CGFloat(settings.sidebarWidth) }

    var body: some View {
        VStack(spacing: 0) {
            // Header: Traffic lights, Sidebar door, Back/Forward
            headerSection
                .padding(.top, store.menuBarDrop)

            // Address bar with domain & reload
            addressBarSection

            // Basecamp Pinned Tiles (if any)
            if !store.basecampTabs.isEmpty {
                BasecampGrid(store: store, sidebarWidth: sidebarWidth)

                Rectangle()
                    .fill(Theme.activeTabHairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }

            // Tabs List for Active Space
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: tabRowSpacing) {
                    // Tab Groups for Active Space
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

                    // Loose Everyday Tabs & Unified Split Rows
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

                    // + New tab button
                    newTabRow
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

            // Audio & Media Mini-Player Capsule
            MiniPlayer(store: store)

            // Centered Space Profile Row
            footerSection
                .padding(.horizontal, 10)
        }
        .frame(width: sidebarWidth)
        .background {
            if settings.isVibrancyEnabled {
                if isPeeking {
                    ZStack {
                        WindowVibrancyView(material: .popover, blendingMode: .withinWindow)
                        Color(hex: 0x1A1A1C, opacity: 0.58)
                    }
                    .ignoresSafeArea()
                } else {
                    Color.clear
                }
            } else {
                Theme.frame.ignoresSafeArea()
            }
        }
        .overlay(alignment: .trailing) {
            sidebarResizeHandle
        }
    }

    // MARK: - Header Section
    @ViewBuilder
    private var headerSection: some View {
        HStack(spacing: 2) {
            WindowLights()
                .frame(width: Theme.trafficLightsWidth, height: Theme.rowHeight)

            Door(icon: "sidebar.leading", help: "Hide sidebar (⌘S)") {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    settings.toggleSidebarCollapsed()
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
        Button(action: {
            if store.isPickingSplit {
                store.commitSplitPickWithNewTab(selectAnchor: false)
            } else {
                store.openNewTabOmnibox()
            }
        }) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .medium))
                Text("New tab")
                    .font(Theme.tabFont)
                Spacer()
            }
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .background(isHoveringNewTab ? Theme.hover : Color.clear, in: RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dino.sidebar.newTab")
        .onHover { isHoveringNewTab = $0 }
        .contextMenu {
            Button("New Tab Group", systemImage: "folder.badge.plus") {
                store.createTabGroup()
            }
        }
        .help("New tab (⌘T)")
    }

    // MARK: - Centered Space Row with Downloads & Overflow Buttons
    @ViewBuilder
    private var footerSection: some View {
        HStack(spacing: 6) {
            SpaceRow(store: store)

            DownloadsButton(store: store)

            OverflowButton(store: store)
        }
        .padding(.bottom, Theme.pageInset)
    }

    // MARK: - Sidebar Resize Handle
    private var sidebarResizeHandle: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 6)
            .contentShape(Rectangle().inset(by: -3))
            .systemCursor(.resizeLeftRight)
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let startWidth = dragStartWidth ?? settings.sidebarWidth
                        if dragStartWidth == nil {
                            dragStartWidth = startWidth
                        }
                        settings.sidebarWidth = min(360, max(180, startWidth + Double(value.translation.width)))
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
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

    var body: some View {
        HStack(spacing: 8) {
            tabIconView
                .frame(width: 16, height: 16)

            Text(displayTitle)
                .font(.system(size: 13, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isActive ? Theme.ink : Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isHovered {
                Button(action: {
                    store.closeTab(id: tab.id)
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close tab (⌘W)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background {
            if isActive {
                ActiveTabBackground()
            } else {
                RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                    .fill(isHovered ? Theme.hover : Color.clear)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
        .onTapGesture {
            store.selectTab(id: tab.id)
        }
        .offset(y: offsetY)
        .zIndex(isDragging ? 100 : (isActive ? 1 : 0))
        .shadow(color: .black.opacity(isDragging ? 0.16 : 0), radius: 8, y: 2)
        .scaleEffect(isDragging ? 1.02 : 1.0)
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("VerticalSidebarSpace"))
                .onChanged { value in
                    onDragChanged(value.translation.height, value.location)
                }
                .onEnded { value in
                    onDragEnded(value.translation.height, value.location)
                }
        )
        .onHover { isHovered = $0 }
        .help(displayTitle)
        .contextMenu {
            Button("Reload") {
                tab.reload()
            }
            Button("Duplicate Tab") {
                store.newTab(url: tab.url, isIncognito: tab.isIncognito, select: true)
            }
            Button("Open as Split", systemImage: "rectangle.split.2x1") {
                store.pickSplit(beside: tab)
            }
            Button(tab.place == .basecamp ? "Remove from Basecamp" : "Add to Basecamp") {
                store.togglePin(tabId: tab.id)
            }
            Button("New Group with Tab", systemImage: "folder.badge.plus") {
                store.createTabGroup(spaceId: tab.spaceId, initialTabId: tab.id)
            }
            if !store.tabGroupsForActiveSpace.isEmpty || tab.groupId != nil {
                Menu("Move to Group") {
                    ForEach(store.tabGroupsForActiveSpace) { grp in
                        Button(grp.name) {
                            store.moveTab(tabId: tab.id, toGroupId: grp.id)
                        }
                    }
                    if tab.groupId != nil {
                        Divider()
                        Button("Remove from Group") {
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

/// The tab on screen: a lifted HeroUI surface card.
private struct ActiveTabBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        shape
            .fill(Theme.activeTab)
            .overlay {
                shape.strokeBorder(Theme.border, lineWidth: 1)
            }
            .shadow(color: Theme.shadowSoft, radius: 2, y: 1)
    }
}

/// Dedicated address bar observing the active Tab directly so KVO loading progress updates stream smoothly without mouse hover.
private struct SidebarAddressBar: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var tab: Tab
    let isLookout: Bool

    @State private var isHovering: Bool = false

    var body: some View {
        let rawSite = WebAddress.site(of: tab.url)
        let displaySite = isLookout ? (rawSite.isEmpty ? "Lookout" : "Lookout: \(rawSite)") : rawSite
        let canBookmark = !tab.isBlank && tab.url != nil && !isLookout
        let isBookmarked = tab.url.map { settings.isBookmarked($0.absoluteString) } ?? false
        let fieldShape = RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)

        HStack(spacing: 6) {
            Button(action: {
                store.focusAddressBar(prefill: true)
            }) {
                HStack(spacing: 0) {
                    Text(displaySite.isEmpty ? "Search or enter address" : displaySite)
                        .font(Theme.tabFont)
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
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.surfaceActive, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Reset Zoom (⌘0)")
            }

            ExtensionActionBar(store: store)

            if (isHovering || isBookmarked) && canBookmark {
                Button(action: {
                    store.toggleBookmark(for: tab)
                }) {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isBookmarked ? Theme.accent : Theme.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isBookmarked ? "Remove bookmark (⌘D)" : "Bookmark this tab (⌘D)")
                .transition(.opacity)
            }

            Button(action: {
                if tab.isLoading { tab.stopLoading() } else { tab.reload() }
            }) {
                Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tab.isLoading ? "Stop loading" : "Reload this page (⌘R)")
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background {
            fieldShape
                .fill(isHovering ? Theme.surfaceHover : Theme.surface)
                .overlay {
                    LoadingFrost(
                        isLoading: tab.isLoading,
                        progress: tab.estimatedProgress
                    )
                    .clipShape(fieldShape)
                }
                .overlay {
                    fieldShape.strokeBorder(isHovering ? Theme.borderHover : Theme.border, lineWidth: 1)
                }
        }
        .contentShape(fieldShape)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

private struct EmptyAddressBar: View {
    @ObservedObject var store: BrowserStore
    @State private var isHovering: Bool = false

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
        HStack(spacing: 6) {
            Button(action: {
                store.focusAddressBar(prefill: true)
            }) {
                HStack {
                    Text("Search or enter address")
                        .font(Theme.tabFont)
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                    Spacer()
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.faint.opacity(0.4))
                .frame(width: 22, height: 22)
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background {
            fieldShape
                .fill(isHovering ? Theme.surfaceHover : Theme.surface)
                .overlay {
                    fieldShape.strokeBorder(isHovering ? Theme.borderHover : Theme.border, lineWidth: 1)
                }
        }
        .contentShape(fieldShape)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}
