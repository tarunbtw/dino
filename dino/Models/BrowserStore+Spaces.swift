//
//  BrowserStore+Spaces.swift
//  dino
//
//  Created for Dino Browser.
//  Encapsulates contextual workspaces (Spaces) and basecamp pinned tab management.
//

import SwiftUI
import Combine

extension BrowserStore {
    // MARK: - Pinned Tabs & Spaces (Contextual Workspaces)

    /// Toggles the pinned status of a tab.
    func togglePin(tabId: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        let tab = tabs[index]
        if tab.place == .basecamp || tab.isPinned {
            removeFromBasecamp(tab: tab)
        } else {
            addToBasecamp(tab: tab)
        }
    }

    /// Switches the active space, bringing its contextual tabs to view.
    func switchSpace(id: UUID) {
        guard spaces.contains(where: { $0.id == id }), activeSpaceId != id else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            activeSpaceId = id
        }
        let target = tabs.first(where: {
            $0.spaceId == id && !$0.isGhost && $0.place != .drifted
        }) ?? visibleTabs.first
        if let target {
            selectTab(id: target.id)
        } else {
            activeTabId = nil
            persistSession()
        }
    }

    /// Cycles to the previous space (or loops around).
    func switchPreviousSpace() {
        guard spaces.count > 1, let currentIndex = spaces.firstIndex(where: { $0.id == activeSpaceId }) else { return }
        let prevIndex = (currentIndex - 1 + spaces.count) % spaces.count
        switchSpace(id: spaces[prevIndex].id)
    }

    /// Cycles to the next space (or loops around).
    func switchNextSpace() {
        guard spaces.count > 1, let currentIndex = spaces.firstIndex(where: { $0.id == activeSpaceId }) else { return }
        let nextIndex = (currentIndex + 1) % spaces.count
        switchSpace(id: spaces[nextIndex].id)
    }

    /// Switches to the space at the given 0-based index.
    func switchSpace(at index: Int) {
        guard index >= 0 && index < spaces.count else { return }
        switchSpace(id: spaces[index].id)
    }

    /// Creates a new workspace with name, icon, color, and optional Zen atmosphere gradient.
    func createSpace(
        name: String,
        icon: String = "folder.fill",
        colorHex: String = "#8AB4F8",
        sharesWithId: UUID? = nil,
        gradientColors: [String]? = nil,
        gradientOpacity: Double? = nil,
        grainIntensity: Double? = nil
    ) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "New Space" : cleanName
        let newSpace = Space(
            id: UUID(),
            name: finalName,
            icon: icon,
            colorHex: colorHex,
            sharesWithId: sharesWithId,
            gradientColors: gradientColors,
            gradientOpacity: gradientOpacity,
            grainIntensity: grainIntensity
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            spaces.append(newSpace)
        }
        switchSpace(id: newSpace.id)
    }

    /// Mutates a workspace in place and persists session state.
    func updateSpace(id: UUID, _ mutate: (inout Space) -> Void) {
        guard let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        mutate(&spaces[idx])
        objectWillChange.send()
        persistSession()
    }

    /// Removes a workspace and reparents its tabs to the first space.
    func deleteSpace(id: UUID) {
        guard spaces.count > 1, let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = (activeSpaceId == id)
        let remainingSpaces = spaces.filter { $0.id != id }
        guard let fallbackId = remainingSpaces.first?.id else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            spaces.remove(at: idx)
            for tab in tabs where tab.spaceId == id {
                tab.spaceId = fallbackId
            }
            for gIdx in tabGroups.indices where tabGroups[gIdx].spaceId == id {
                tabGroups[gIdx] = TabGroup(
                    id: tabGroups[gIdx].id,
                    spaceId: fallbackId,
                    name: tabGroups[gIdx].name,
                    isFolded: tabGroups[gIdx].isFolded
                )
            }
        }
        if wasActive {
            switchSpace(id: fallbackId)
        } else {
            persistSession()
        }
    }
}
