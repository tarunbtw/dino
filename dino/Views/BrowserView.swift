//
//  BrowserView.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI
import AppKit

/// Main browser window view coordinating the top bar, loading progress, tab stage, and settings.
struct BrowserView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var toastCenter = ToastCenter.shared
    @State private var isCommandPaletteVisible: Bool = false
    @State private var isSidebarPeeking: Bool = false
    @State private var peekHideTask: Task<Void, Never>? = nil

    private var pageRadius: CGFloat {
        Theme.pageCornerRadius(for: store.windowCornerRadius)
    }

    private var dockedSidebarWidth: CGFloat {
        switch settings.sidebarLayoutMode {
        case .expanded: return CGFloat(settings.sidebarWidth)
        case .collapsed: return 66
        case .compact: return 0
        }
    }

    private var stageLeadingPad: CGFloat {
        Theme.pageInset + (settings.sidebarOnRight ? 0 : dockedSidebarWidth)
    }

    private var stageTrailingPad: CGFloat {
        Theme.pageInset + (settings.sidebarOnRight ? dockedSidebarWidth : 0)
    }

    private var stageTopPad: CGFloat {
        if settings.sidebarOnRight && settings.sidebarLayoutMode != .compact {
            return 38 + store.menuBarDrop
        }
        if settings.sidebarLayoutMode == .compact {
            return 18 + store.menuBarDrop
        }
        return Theme.pageInset + store.menuBarDrop
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // Window Drag & Zoom clearance + Zen Centered Top Capsule Loading Indicator
            VStack {
                ZStack {
                    WindowDragArea()
                        .frame(height: stageTopPad)
                        .frame(maxWidth: .infinity)

                    if let activeTab = store.activeTab, activeTab.isLoading, !activeTab.isBlank {
                        ZenTopLoadingBar(
                            progress: activeTab.estimatedProgress,
                            accent: Theme.spaceColor(store.activeSpace.colorHex)
                        )
                        .padding(.leading, stageLeadingPad)
                        .padding(.trailing, stageTrailingPad)
                        .allowsHitTesting(false)
                    }
                }
                .padding(.top, store.menuBarDrop)
                Spacer()
            }
            .zIndex(100)

            let currentSidebarWidth = CGFloat(settings.sidebarWidth)

            let hasSplitActive = (store.activeSplitPair != nil || store.isPickingSplit)
            Group {
                if store.isPickingSplit, let anchorTab = store.splitPickAnchor {
                    HStack(spacing: Theme.pageInset) {
                        if store.splitPickSide == .left {
                            ZStack {
                                TabStageView(store: store, tab: anchorTab, settings: settings)
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        store.commitSplitPickWithNewTab(selectAnchor: true)
                                    }
                            }
                            .background(Theme.page)
                            .clipShape(RoundedRectangle(cornerRadius: pageRadius, style: .continuous))
                            .frame(maxWidth: .infinity)

                            ZStack {
                                RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                                    .fill(Theme.page)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                                            .strokeBorder(Theme.activeTabHairline, lineWidth: 0.5)
                                    }
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.commitSplitPickWithNewTab(selectAnchor: false)
                            }
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                                    .fill(Theme.page)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                                            .strokeBorder(Theme.activeTabHairline, lineWidth: 0.5)
                                    }
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.commitSplitPickWithNewTab(selectAnchor: false)
                            }

                            ZStack {
                                TabStageView(store: store, tab: anchorTab, settings: settings)
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        store.commitSplitPickWithNewTab(selectAnchor: true)
                                    }
                            }
                            .background(Theme.page)
                            .clipShape(RoundedRectangle(cornerRadius: pageRadius, style: .continuous))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .transition(.opacity)
                } else if let split = store.activeSplitPair,
                   let leftTab = store.tabs.first(where: { $0.id == split.leftTabId }),
                   let rightTab = store.tabs.first(where: { $0.id == split.rightTabId }) {
                    SplitStageView(store: store, split: split, leftTab: leftTab, rightTab: rightTab, settings: settings, pageRadius: pageRadius, isCommandPaletteVisible: isCommandPaletteVisible)
                        .id(split.id)
                } else if let activeTab = store.activeTab {
                    TabStageView(store: store, tab: activeTab, settings: settings, isCommandPaletteVisible: isCommandPaletteVisible)
                        .id(activeTab.id)
                } else {
                    ZStack {
                        DinoStageScene(spaceColorHex: store.activeSpace.colorHex)

                        if !store.isAddressBarFocused && !isCommandPaletteVisible {
                            OmniboxModalView(store: store, isPresented: .constant(true), isEmbeddedStage: true, isSuppressed: isCommandPaletteVisible)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .background(hasSplitActive ? Color.clear : Theme.page)
            .clipShape(RoundedRectangle(cornerRadius: hasSplitActive ? 0 : pageRadius, style: .continuous))
            .overlay {
                if !hasSplitActive {
                    RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if !hasSplitActive && store.activeTab?.isAgentDriving == true {
                    RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.85), lineWidth: 2.0)
                        .shadow(color: Theme.accent.opacity(0.35), radius: 8)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: hasSplitActive ? Color.clear : Theme.shadowLift, radius: 8, y: 3)
            .scaleEffect(store.peekTab != nil ? 0.97 : 1.0)
            .animation(Theme.Motion.overlay, value: store.peekTab != nil)
            .padding(.top, stageTopPad)
            .padding(.bottom, Theme.pageInset)
            .padding(.leading, stageLeadingPad)
            .padding(.trailing, stageTrailingPad)
            .animation(Theme.Motion.compactSpring, value: settings.sidebarLayoutMode)
            .animation(Theme.Motion.compactSpring, value: settings.sidebarOnRight)
            .animation(Theme.Motion.compactSpring, value: settings.sidebarWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(0)

            // Keep native macOS window controls accessible top-leading when sidebar is docked right
            if settings.sidebarOnRight && settings.sidebarLayoutMode != .compact {
                VStack {
                    HStack {
                        WindowLights(monoAtRest: settings.useMonoWindowControls, isWindowActive: store.isWindowMain)
                            .frame(width: Theme.trafficLightsWidth, height: Theme.rowHeight)
                            .padding(.top, Theme.pageInset + store.menuBarDrop)
                            .padding(.leading, Theme.pageInset)
                        Spacer()
                    }
                    Spacer()
                }
                .zIndex(120)
            }

            // In-App Autonomous Copilot (Terax-style floating docked card & minimized pip)
            if store.isAutopilotRailVisible {
                let autopilotTrailing = settings.sidebarOnRight ? (stageTrailingPad + 8) : 16
                if store.isAutopilotMinimized {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            AutopilotMinimizedButton(store: store)
                                .padding(.trailing, autopilotTrailing)
                                .padding(.bottom, 16)
                        }
                    }
                    .transition(.scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity))
                    .zIndex(160)
                } else {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            AutopilotRailView(store: store)
                                .padding(.trailing, autopilotTrailing)
                                .padding(.bottom, 16)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity),
                        removal: .scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity)
                    ))
                    .zIndex(160)
                }
            }

            // Docked Sidebar (Expanded or 66pt Collapsed Rail, left or right side)
            if settings.sidebarLayoutMode != .compact {
                HStack(spacing: 0) {
                    if settings.sidebarOnRight { Spacer(minLength: 0) }
                    VerticalSidebarView(store: store, settings: settings)
                        .transition(.move(edge: settings.sidebarOnRight ? .trailing : .leading))
                    if !settings.sidebarOnRight { Spacer(minLength: 0) }
                }
                .zIndex(50)
            }

            // Compact Mode Floating Acrylic Sidebar Reveal (edge hot-zone + outside click/hover)
            if settings.sidebarLayoutMode == .compact {
                HStack(spacing: 0) {
                    if settings.sidebarOnRight { Spacer() }
                    Color.clear
                        .frame(width: 12)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            if hovering {
                                withAnimation(Theme.Motion.compactSpring) {
                                    isSidebarPeeking = true
                                }
                            }
                        }
                    if !settings.sidebarOnRight { Spacer() }
                }
                .zIndex(150)

                if isSidebarPeeking {
                    let peekShape = RoundedRectangle(cornerRadius: pageRadius, style: .continuous)
                    HStack(spacing: 0) {
                        if settings.sidebarOnRight { Spacer(minLength: 0) }
                        VerticalSidebarView(store: store, settings: settings, isFloatingPeek: true)
                            .frame(width: currentSidebarWidth)
                            .background {
                                ZenVisualEffectView(
                                    material: .hudWindow,
                                    blendingMode: .withinWindow,
                                    followsActiveState: false
                                )
                                .clipShape(peekShape)
                                .overlay { peekShape.fill(Theme.frameWash) }
                            }
                            .clipShape(peekShape)
                            .overlay { peekShape.strokeBorder(Theme.borderHover, lineWidth: 0.5) }
                            .shadow(color: Theme.shadowPeek, radius: 22, x: settings.sidebarOnRight ? -6 : 6, y: 4)
                            .padding(Theme.pageInset)
                            .onHover { inside in
                                peekHideTask?.cancel()
                                if inside {
                                    isSidebarPeeking = true
                                } else {
                                    peekHideTask = Task {
                                        try? await Task.sleep(for: .milliseconds(180))
                                        guard !Task.isCancelled else { return }
                                        await MainActor.run {
                                            let hasActiveChild = (NSApp.keyWindow?.childWindows?.contains(where: { $0.isVisible }) ?? false)
                                            if !store.isAddressBarFocused && !hasActiveChild {
                                                withAnimation(Theme.Motion.compactSpring) {
                                                    isSidebarPeeking = false
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        if !settings.sidebarOnRight { Spacer(minLength: 0) }
                    }
                    .transition(.move(edge: settings.sidebarOnRight ? .trailing : .leading).combined(with: .opacity))
                    .zIndex(200)
                }
            }

            if isCommandPaletteVisible {
                CommandPaletteView(store: store, settings: settings, onDismiss: {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                        isCommandPaletteVisible = false
                    }
                })
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(300)
            }

            // Modal Centered Floating Omnibox / Command Bar
            if store.isAddressBarFocused {
                OmniboxModalView(store: store, isPresented: $store.isAddressBarFocused)
                    .padding(.leading, stageLeadingPad)
                    .padding(.top, stageTopPad)
                    .padding(.trailing, stageTrailingPad)
                    .padding(.bottom, Theme.pageInset)
                    .zIndex(350)
            }

            // Modal New Space Sheet
            if store.isShowingNewSpaceSheet {
                NewSpaceSheetView(store: store, isPresented: $store.isShowingNewSpaceSheet)
                    .zIndex(360)
            }

            // One-time Keybinds Card shown once after onboarding completes
            if !DinoApp.isUITesting && settings.hasCompletedOnboarding && !settings.hasSeenQuickShortcutsCard {
                QuickShortcutsCardView {
                    withAnimation(.easeOut(duration: 0.2)) {
                        settings.hasSeenQuickShortcutsCard = true
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                .zIndex(358)
            }

            // Modal Arc Import Sheet
            if store.isShowingArcImportModal {
                ArcImportModal(store: store, isPresented: $store.isShowingArcImportModal)
                    .zIndex(362)
            }

            // Modal Extensions Popup (⌘E)
            if store.isShowingExtensionsModal {
                ExtensionsModalView(store: store, isPresented: $store.isShowingExtensionsModal)
                    .zIndex(365)
            }

            // Lookout Link Preview Overlay (sits below modals/omnibox so ⌘L/⌘K/⌘E stay accessible)
            if let peekTab = store.peekTab {
                LookoutLayer(store: store, settings: settings, tab: peekTab)
                    .transition(.opacity)
                    .zIndex(250)
            }

            // Visual ⌃Tab Quick Switcher Panel
            if store.isQuickSwitcherVisible {
                QuickSwitcherPanel(store: store)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(450)
            }

            // Zen Floating Bottom-Trailing Toast Capsule
            if let toast = toastCenter.currentToast {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        ZenToastPill(item: toast)
                            .padding(.trailing, 18)
                            .padding(.bottom, 18)
                    }
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(480)
            }
        }
        .background(
            ZenWindowAtmosphere(
                space: store.activeSpace,
                isPrivate: store.isPrivateWindow,
                isWindowMain: store.isWindowMain,
                grayInactive: settings.grayOutInactiveWindows
            )
            .ignoresSafeArea()
        )
        .onExitCommand {
            if isCommandPaletteVisible {
                isCommandPaletteVisible = false
            } else if store.isQuickSwitcherVisible {
                store.cancelTabSwitch()
            } else if store.isShowingExtensionsModal {
                store.isShowingExtensionsModal = false
            } else if store.isShowingArcImportModal {
                store.isShowingArcImportModal = false
            } else if store.isShowingNewSpaceSheet {
                store.isShowingNewSpaceSheet = false
            } else if !DinoApp.isUITesting && settings.hasCompletedOnboarding && !settings.hasSeenQuickShortcutsCard {
                settings.hasSeenQuickShortcutsCard = true
            } else if store.isPickingSplit {
                store.cancelSplitPick()
            } else if store.isAddressBarFocused {
                store.isAddressBarFocused = false
                store.isEditingCurrentURL = false
            } else if store.peekTab != nil {
                store.closePeek()
            } else if let tab = store.activeTab, tab.isReaderModeActive {
                tab.toggleReaderMode()
            } else if let tab = store.activeTab, tab.isZapperActive {
                tab.stopElementZapper()
            }
        }
        .background {
            QuickSwitchKeyMonitor(store: store)
        }
        .background {
            keyboardShortcutBridge
        }
    }

    @ViewBuilder
    private var keyboardShortcutBridge: some View {
        Group {
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
            Button("New Tab") { store.openNewTabOmnibox() }.keyboardShortcut("t", modifiers: .command)
            Button("Reopen Closed Tab") { store.reopenLastClosedTab() }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("New Incognito Tab") { store.newIncognitoTab() }.keyboardShortcut("t", modifiers: [.command, .option])
            Button("Close Tab") { if let activeId = store.activeTabId { store.closeTab(id: activeId) } }.keyboardShortcut("w", modifiers: .command)
            Button("Address Bar") { store.focusAddressBar(prefill: true) }.keyboardShortcut("l", modifiers: .command)
            Button("Reload") { store.reload() }.keyboardShortcut("r", modifiers: .command)
            Button("Back") { store.goBack() }.keyboardShortcut("[", modifiers: .command)
            Button("Forward") { store.goForward() }.keyboardShortcut("]", modifiers: .command)
            Button("Prev Tab") { store.selectPreviousTab() }.keyboardShortcut("{", modifiers: .command)
            Button("Next Tab") { store.selectNextTab() }.keyboardShortcut("}", modifiers: .command)
            Button("History") { store.openSettings(section: "History") }.keyboardShortcut("y", modifiers: .command)
            Button("Bookmark") { store.toggleBookmark() }.keyboardShortcut("d", modifiers: .command)
            Button("Extensions") { store.isShowingExtensionsModal.toggle() }.keyboardShortcut("e", modifiers: .command)
            Button("Zoom In") { store.activeTab?.zoomIn() }.keyboardShortcut("+", modifiers: .command)
            Button("Zoom In Eq") { store.activeTab?.zoomIn() }.keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { store.activeTab?.zoomOut() }.keyboardShortcut("-", modifiers: .command)
            Button("Zoom Reset") { store.activeTab?.resetZoom() }.keyboardShortcut("0", modifiers: .command)
            Button("Find") { toggleFindBar() }.keyboardShortcut("f", modifiers: .command)
            Button("Print") { store.activeTab?.printPage() }.keyboardShortcut("p", modifiers: .command)
            Button("Dev Drawer") { toggleDevDrawer() }.keyboardShortcut("i", modifiers: [.command, .option])
            Button("Command Palette") { withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) { isCommandPaletteVisible.toggle() } }.keyboardShortcut("k", modifiers: .command)
            Button("Element Zapper") { store.activeTab?.toggleElementZapper() }.keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Reader Mode") { store.activeTab?.toggleReaderMode() }.keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Picture in Picture") { store.activeTab?.togglePictureInPicture() }.keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Toggle Split View") {
                if store.activeSplitPair != nil {
                    store.toggleSplitCurrentTab()
                } else if store.isPickingSplit {
                    store.commitSplitPickWithNewTab()
                } else if let active = store.activeTab {
                    store.pickSplit(beside: active)
                }
            }.keyboardShortcut("s", modifiers: [.command, .option])
            Button("Swap Split Panes") { store.swapSplit() }.keyboardShortcut("s", modifiers: [.command, .control])
            Button("Toggle Sidebar Collapse") { settings.toggleSidebarCollapsed() }.keyboardShortcut("s", modifiers: .command)
            Button("Toggle Compact Mode") { settings.toggleCompactMode() }.keyboardShortcut("c", modifiers: [.command, .option])
            Button("Copy Current URL") {
                if let url = store.activeTab?.url, store.activeTab?.isBlank == false {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    ToastCenter.shared.show("Copied URL", icon: "link")
                }
            }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Toggle Pin Tab") { if let id = store.activeTabId { store.togglePin(tabId: id) } }.keyboardShortcut("p", modifiers: [.command, .option])
            Button("Next Space") { store.switchNextSpace() }.keyboardShortcut("]", modifiers: [.command, .control])
            Button("Prev Space") { store.switchPreviousSpace() }.keyboardShortcut("[", modifiers: [.command, .control])
            Button("Space 1") { store.switchSpace(at: 0) }.keyboardShortcut("1", modifiers: .control)
            Button("Space 2") { store.switchSpace(at: 1) }.keyboardShortcut("2", modifiers: .control)
            Button("Space 3") { store.switchSpace(at: 2) }.keyboardShortcut("3", modifiers: .control)
            Button("Space 4") { store.switchSpace(at: 3) }.keyboardShortcut("4", modifiers: .control)
            Button("Space 5") { store.switchSpace(at: 4) }.keyboardShortcut("5", modifiers: .control)
            Button("Space 6") { store.switchSpace(at: 5) }.keyboardShortcut("6", modifiers: .control)
            Button("Space 7") { store.switchSpace(at: 6) }.keyboardShortcut("7", modifiers: .control)
            Button("Space 8") { store.switchSpace(at: 7) }.keyboardShortcut("8", modifiers: .control)
            Button("Space 9") { store.switchSpace(at: 8) }.keyboardShortcut("9", modifiers: .control)
            Button("Toggle Autopilot") {
                withAnimation(Theme.glide) {
                    if !store.isAutopilotRailVisible {
                        store.isAutopilotRailVisible = true
                        store.isAutopilotMinimized = false
                    } else if store.isAutopilotMinimized {
                        store.isAutopilotMinimized = false
                    } else {
                        store.isAutopilotMinimized = true
                    }
                }
            }.keyboardShortcut("a", modifiers: [.command, .shift])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }


    private func toggleFindBar() {
        guard let tab = store.activeTab, !tab.isInternalPage && !tab.isBlank else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            tab.isFindBarVisible.toggle()
        }
    }

    private func toggleDevDrawer() {
        guard let tab = store.activeTab, !tab.isInternalPage && !tab.isBlank else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            tab.isDevDrawerVisible.toggle()
        }
    }
}

/// Stage hosting the active tab: renders native SettingsView for internal pages, WebStage for web URLs, or EmptyStateView for blank tabs.
private struct TabStageView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tab: Tab
    @ObservedObject var settings: SettingsStore
    var isCommandPaletteVisible: Bool = false

    var body: some View {
        ZStack {
            if tab.isInternalPage {
                SettingsView(store: store, settings: settings)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else if tab.isBlank {
                // Calm empty start state when tab has no URL loaded
                ZStack {
                    DinoStageScene(spaceColorHex: store.activeSpace.colorHex)

                    if tab.isIncognito {
                        VStack(spacing: 8) {
                            Image(systemName: "eye.slash.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(Theme.accent)

                            Text("Private Browsing")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.ink)

                            Text("Dino does not save your history, cookies, or site data for this tab.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                    } else if !store.isAddressBarFocused {
                        OmniboxModalView(store: store, isPresented: .constant(true), isEmbeddedStage: true, isSuppressed: isCommandPaletteVisible)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    store.openNewTabOmnibox()
                }
                .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    if tab.isHitlActive {
                        HitlBannerView(tab: tab)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // Contextual Chrome Web Store extension installation banner
                    if tab.chromeWebStoreExtensionId != nil {
                        HStack(spacing: 8) {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)

                            Text(tab.chromeWebStoreExtensionName ?? "Extension")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)

                            Spacer()

                            WebStoreInstallPill(tab: tab, store: store)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(Theme.page)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(Theme.activeTabHairline)
                                .frame(height: 0.5)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    ZStack {
                        WebStage(tab: tab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if let snapshot = store.tabSnapshots[tab.id], tab.isLoading {
                            Image(nsImage: snapshot)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if tab.isDevDrawerVisible {
                        DevDrawerView(tab: tab, store: store)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.88), value: tab.chromeWebStoreExtensionId)
                .animation(.spring(response: 0.26, dampingFraction: 0.86), value: tab.isDevDrawerVisible)
                .animation(.spring(response: 0.24, dampingFraction: 0.88), value: tab.isHitlActive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Distraction-Free Reading Mode (⌘⇧R)
            if tab.isReaderModeActive, let article = tab.readerArticle {
                ReaderView(article: article, onClose: {
                    tab.toggleReaderMode()
                })
                .transition(.opacity)
                .zIndex(150)
            }

            // Chrome/Arc-style Floating Swipe Gesture Indicator
            if let swipe = tab.swipeState {
                SwipeIndicatorView(swipe: swipe, accentColor: settings.accentColor)
                    .transition(.opacity)
            }

            // Sleek Floating Find in Page Bar (⌘F)
            if tab.isFindBarVisible {
                FindInPageView(tab: tab)
                    .padding(.top, 12)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }

            // Element Zapper Mode Floating Translucent Capsule Bar (⇧⌘H)
            if tab.isZapperActive {
                ZapperFloatingBar(tab: tab)
                    .padding(.top, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
                    .zIndex(200)
            }
            // Zen-styled Floating Status Pill (#statuspanel)
            if let link = tab.hoveredLink, !link.isEmpty {
                let spaceTint = Theme.spaceColor(store.activeSpace.colorHex)
                VStack {
                    Spacer()
                    HStack {
                        Text(link)
                            .font(Theme.font(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                Capsule()
                                    .fill(Theme.surface)
                                    .overlay(Capsule().fill(spaceTint.opacity(0.14)))
                            }
                            .overlay(Capsule().strokeBorder(Theme.borderHover, lineWidth: 0.8))
                            .shadow(color: Theme.shadowSoft, radius: 8, y: 2)
                            .frame(maxWidth: 480, alignment: .leading)
                        Spacer()
                    }
                    .padding(.leading, 8)
                    .padding(.bottom, 6)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
                .zIndex(250)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Zen Split View stage supporting horizontal side-by-side and vertical stacked layouts,
/// per-pane 34pt micro toolbars, 2pt active outline, and 3-dot gap resize grip.
private struct SplitStageView: View {
    @ObservedObject var store: BrowserStore
    let split: SplitPair
    @ObservedObject var leftTab: Tab
    @ObservedObject var rightTab: Tab
    @ObservedObject var settings: SettingsStore
    let pageRadius: CGFloat
    var isCommandPaletteVisible: Bool = false

    private let dividerGap: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            if split.orientation == .vertical {
                let totalH = geo.size.height
                let usableH = max(120, totalH - dividerGap)
                let topH = max(120, min(usableH - 120, usableH * CGFloat(split.ratio)))
                let bottomH = max(120, usableH - topH)

                VStack(spacing: 0) {
                    paneView(for: leftTab, width: geo.size.width, height: topH)
                    SplitDividerView(store: store, split: split, totalSpan: usableH)
                        .frame(height: dividerGap)
                    paneView(for: rightTab, width: geo.size.width, height: bottomH)
                }
            } else {
                let totalW = geo.size.width
                let usableW = max(120, totalW - dividerGap)
                let leftW = max(120, min(usableW - 120, usableW * CGFloat(split.ratio)))
                let rightW = max(120, usableW - leftW)

                HStack(spacing: 0) {
                    paneView(for: leftTab, width: leftW, height: geo.size.height)
                    SplitDividerView(store: store, split: split, totalSpan: usableW)
                        .frame(width: dividerGap)
                    paneView(for: rightTab, width: rightW, height: geo.size.height)
                }
            }
        }
        .coordinateSpace(name: "SplitStageCoordinateSpace")
    }

    @ViewBuilder
    private func paneView(for tab: Tab, width: CGFloat, height: CGFloat) -> some View {
        let isFocused = store.activeTabId == tab.id
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)
        let shape = RoundedRectangle(cornerRadius: pageRadius, style: .continuous)

        VStack(spacing: 0) {
            ZenSplitPaneToolbar(
                store: store,
                split: split,
                tab: tab,
                isFocused: isFocused
            )

            TabStageView(store: store, tab: tab, settings: settings, isCommandPaletteVisible: isCommandPaletteVisible)
        }
        .frame(width: width, height: height)
        .background(Theme.page)
        .clipShape(shape)
        .overlay {
            if isFocused {
                shape
                    .strokeBorder(spaceAccent.opacity(0.75), lineWidth: 2.0)
                    .allowsHitTesting(false)
            } else {
                shape
                    .strokeBorder(Theme.border, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .shadow(
            color: isFocused ? Theme.shadowLift : Color.clear,
            radius: isFocused ? 8 : 0,
            y: isFocused ? 3 : 0
        )
    }
}

/// 34pt Zen Per-Pane Split Toolbar (`zen-browser-toolbar.css`) with navigation, clickable domain pill, and layout menu.
private struct ZenSplitPaneToolbar: View {
    @ObservedObject var store: BrowserStore
    let split: SplitPair
    @ObservedObject var tab: Tab
    let isFocused: Bool

    var body: some View {
        let domain = WebAddress.site(of: tab.url)

        HStack(spacing: 4) {
            HStack(spacing: 2) {
                Button { tab.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(ZenPressableButtonStyle())
                .disabled(!tab.canGoBack)
                .opacity(tab.canGoBack ? (isFocused ? 0.85 : 0.45) : 0.25)

                Button { tab.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(ZenPressableButtonStyle())
                .disabled(!tab.canGoForward)
                .opacity(tab.canGoForward ? (isFocused ? 0.85 : 0.45) : 0.25)

                Button {
                    if tab.isLoading { tab.stopLoading() } else { tab.reload() }
                } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(ZenPressableButtonStyle())
                .opacity(isFocused ? 0.85 : 0.0)
                .allowsHitTesting(isFocused)
            }

            Spacer(minLength: 8)

            Button {
                store.selectTab(id: tab.id)
                store.focusAddressBar(prefill: true)
            } label: {
                Text(domain.isEmpty ? "New Tab" : domain)
                    .font(Theme.font(size: 12, weight: .medium))
                    .foregroundStyle(isFocused ? Theme.ink : Theme.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Theme.chromeHover.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(ZenPressableButtonStyle())

            Spacer(minLength: 8)

            Menu {
                Button(split.orientation == .horizontal ? "Switch to Stacked" : "Switch to Side-by-Side", systemImage: split.orientation == .horizontal ? "rectangle.split.1x2" : "rectangle.split.2x1") {
                    store.toggleSplitOrientation(splitPairId: split.id)
                }
                Button("Swap Panes", systemImage: "arrow.left.arrow.right") {
                    store.swapSplit(splitPairId: split.id)
                }
                Button("Reset 50 / 50", systemImage: "equal") {
                    store.setSplitRatio(splitPairId: split.id, ratio: 0.5)
                }
                Divider()
                Button("Separate from Split", systemImage: "arrow.up.left.and.arrow.down.right") {
                    store.closeSplit(for: tab.id)
                }
                Button("Close Pane", systemImage: "xmark", role: .destructive) {
                    store.closeTab(id: tab.id)
                }
            } label: {
                Image(systemName: split.orientation == .horizontal ? "rectangle.split.2x1" : "rectangle.split.1x2")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isFocused ? Theme.ink : Theme.muted)
                    .frame(width: 26, height: 24)
                    .background(Theme.chromeHover.opacity(isFocused ? 0.7 : 0.0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(isFocused ? 1.0 : 0.0)
            .allowsHitTesting(isFocused)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(Theme.page)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.border.opacity(0.75))
                .frame(height: 0.5)
        }
    }
}

/// Zen 3-dot gap resizer between split panes supporting both horizontal and vertical orientation.
private struct SplitDividerView: View {
    @ObservedObject var store: BrowserStore
    let split: SplitPair
    let totalSpan: CGFloat

    @State private var isHovered: Bool = false

    var body: some View {
        let isVertical = (split.orientation == .vertical)
        ZStack {
            Color.clear
                .contentShape(Rectangle())

            Group {
                if isVertical {
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().frame(width: 3, height: 3)
                        }
                    }
                } else {
                    VStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().frame(width: 3, height: 3)
                        }
                    }
                }
            }
            .foregroundStyle(isHovered ? Theme.ink : Theme.faint)
            .opacity(isHovered ? 0.85 : 0.45)
            .animation(.easeInOut(duration: 0.14), value: isHovered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .systemCursor(isVertical ? .resizeUpDown : .resizeLeftRight)
        .onHover { isHovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("SplitStageCoordinateSpace"))
                .onChanged { value in
                    let coord = (isVertical ? value.location.y : value.location.x) - 4
                    let newRatio = min(0.8, max(0.2, Double(coord / max(1, totalSpan))))
                    store.setSplitRatio(splitPairId: split.id, ratio: newRatio)
                }
                .onEnded { _ in
                    store.persistSession()
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(Theme.Motion.compactSpring) {
                store.setSplitRatio(splitPairId: split.id, ratio: 0.5)
            }
        }
        .contextMenu {
            Button(isVertical ? "Switch to Side-by-Side" : "Switch to Stacked") {
                store.toggleSplitOrientation(splitPairId: split.id)
            }
            Button("Swap Panes") {
                store.swapSplit(splitPairId: split.id)
            }
            Button("Reset to 50 / 50") {
                store.setSplitRatio(splitPairId: split.id, ratio: 0.5)
            }
            Divider()
            Button("Separate Tabs (Ungroup)") {
                store.closeSplit(for: split.leftTabId)
            }
        }
    }
}

/// Sleek floating swipe gesture navigation indicator (inspired by Chrome and Arc).
private struct SwipeIndicatorView: View {
    let swipe: Tab.SwipeGestureState
    let accentColor: Color

    var body: some View {
        HStack {
            if swipe.direction == .forward {
                Spacer()
            }

            ZStack {
                Circle()
                    .fill(Theme.surface)
                    .frame(width: 44, height: 44)
                    .overlay(
                        Circle()
                            .strokeBorder(swipe.isTriggered ? accentColor.opacity(0.85) : Theme.border, lineWidth: swipe.isTriggered ? 2 : 1)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)

                Image(systemName: swipe.direction == .back ? "chevron.left" : "chevron.right")
                    .font(.system(size: 15, weight: swipe.isTriggered ? .bold : .semibold))
                    .foregroundStyle(swipe.isTriggered ? accentColor : Theme.ink)
                    .scaleEffect(swipe.isTriggered ? 1.15 : 1.0)
            }
            .offset(x: swipeOffset)
            .scaleEffect(swipeScale)
            .opacity(swipeOpacity)
            .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.78), value: swipe.distance)
            .animation(.easeInOut(duration: 0.15), value: swipe.isTriggered)

            if swipe.direction == .back {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private var swipeOffset: CGFloat {
        let maxTravel: CGFloat = 32
        let travel = min(swipe.distance * 0.45, maxTravel)
        return swipe.direction == .back ? travel : -travel
    }

    private var swipeScale: CGFloat {
        let minScale: CGFloat = 0.8
        let scale = minScale + (min(swipe.progress, 1.0) * 0.2)
        return swipe.isTriggered ? scale * 1.08 : scale
    }

    private var swipeOpacity: Double {
        return Double(min(swipe.progress * 1.4, 1.0))
    }
}

/// Sleek floating translucent capsule banner for Element Zapper mode (⇧⌘H)
private struct ZapperFloatingBar: View {
    @ObservedObject var tab: Tab
    @ObservedObject var zapperStore = ZapperStore.shared
    @State private var isDoneHovered: Bool = false
    @State private var isUnhideHovered: Bool = false

    var body: some View {
        let host = tab.url?.host ?? ""
        let zappedCount = zapperStore.count(for: host)

        HStack(spacing: 10) {
            // Accent icon badge
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.16))
                    .frame(width: 20, height: 20)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.red)
            }

            // Description text
            HStack(spacing: 5) {
                Text("Element Zapper")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("— Click elements to hide")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }

            // Hidden count & Unhide All button
            if zappedCount > 0 {
                HStack(spacing: 4) {
                    Text("\(zappedCount)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Text("hidden")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Theme.surfaceActive))

                Button(action: {
                    tab.unhideAllZappedElements()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Unhide All")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(isUnhideHovered ? Theme.surfaceHover : Theme.hover)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .systemCursor(.pointingHand)
                .onHover { isUnhideHovered = $0 }
            }

            Divider()
                .frame(height: 14)
                .opacity(0.25)

            // Done Button (Custom capsule pill, comfortable vertical padding, never chopped)
            Button(action: {
                tab.stopElementZapper()
            }) {
                HStack(spacing: 4) {
                    Text("Done")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Esc")
                        .font(.system(size: 9.5, weight: .medium))
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.white.opacity(0.25)))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(isDoneHovered ? Color.red.opacity(0.95) : Color.red.opacity(0.85))
                        .shadow(color: Color.red.opacity(0.35), radius: 4, y: 1.5)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .systemCursor(.pointingHand)
            .keyboardShortcut(.escape, modifiers: [])
            .onHover { isDoneHovered = $0 }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Theme.surface)
                .shadow(color: .black.opacity(0.22), radius: 14, x: 0, y: 6)
                .shadow(color: .black.opacity(0.10), radius: 3, x: 0, y: 1)
        )
        .overlay(
            Capsule()
                .strokeBorder(Theme.border, lineWidth: 1)
        )
        .systemCursor(.arrow)
    }
}

/// AppKit cursor rect provider for SwiftUI views on macOS.
struct CursorRectView: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.cursor = cursor
        return view
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {
        if nsView.cursor !== cursor {
            nsView.cursor = cursor
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }
}

final class CursorNSView: NSView {
    var cursor: NSCursor = .arrow

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: cursor)
    }
}

extension View {
    func systemCursor(_ cursor: NSCursor) -> some View {
        background(CursorRectView(cursor: cursor))
    }
}

// MARK: - Zen Stage Atmosphere, Top Loading Capsule & Floating Toast

private struct ZenWindowAtmosphere: View {
    let space: Space
    let isPrivate: Bool
    let isWindowMain: Bool
    let grayInactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if reduceTransparency {
                Theme.frame
            } else {
                ZenVisualEffectView(
                    material: .underWindowBackground,
                    blendingMode: .behindWindow,
                    followsActiveState: grayInactive
                )
            }

            if isPrivate {
                Color(hex: 0x0B0A0B, opacity: colorScheme == .dark ? 0.72 : 0.85)
            } else {
                let stops = spaceGradientColors
                let washAlpha = space.gradientOpacity ?? (colorScheme == .dark ? 0.32 : 0.24)
                LinearGradient(
                    colors: stops,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .opacity(isWindowMain || !grayInactive ? washAlpha : washAlpha * 0.55)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: space.id)

                let grainAlpha = space.grainIntensity ?? (colorScheme == .dark ? 0.08 : 0.05)
                if grainAlpha > 0.005 {
                    Image("FirstLightGrain")
                        .resizable(resizingMode: .tile)
                        .opacity(grainAlpha)
                        .blendMode(.overlay)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var spaceGradientColors: [Color] {
        if let custom = space.gradientColors, custom.count >= 2 {
            return Theme.ZenColor.oklabStops(between: custom[0], and: custom[1], steps: 6)
        }
        if let single = space.gradientColors?.first {
            return [Color(hex: single), Color(hex: single).opacity(0.65)]
        }
        let accent = Theme.spaceColor(space.colorHex)
        return [
            accent.opacity(0.38),
            Theme.frameWash.opacity(0.75),
            accent.opacity(0.18)
        ]
    }
}

private struct ZenTopLoadingBar: View {
    let progress: Double
    let accent: Color

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clamped = max(0.08, min(1.0, progress))
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Theme.chromeFill)
                .frame(width: 96, height: 3.5)

            Capsule()
                .fill(accent.opacity(0.85))
                .frame(width: max(14, 96 * CGFloat(clamped)), height: 3.5)
                .opacity(pulse ? 0.72 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: clamped)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

private struct ZenToastPill: View {
    let item: ToastCenter.ToastItem

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: item.icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(item.message)
                .font(Theme.font(size: 12, weight: .medium))
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            ZenVisualEffectView(material: .hudWindow, blendingMode: .withinWindow, followsActiveState: false)
                .clipShape(shape)
                .overlay { shape.fill(Theme.commandVeil) }
        }
        .overlay {
            shape.strokeBorder(Theme.borderHover, lineWidth: 0.5)
        }
        .shadow(color: Theme.shadowLift, radius: 10, y: 4)
    }
}



