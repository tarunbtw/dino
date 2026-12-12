//
//  TabGroupCardView.swift
//  dino
//
//  Zen-style collapsible Tab Folder (`--zen-folder-indent: 14px`) with full-row click/double-click,
//  clean flat dual-tone folder glyph, in-folder drag reordering, drop target highlight, and preserved UI test hooks.
//

import SwiftUI

struct TabGroupCardView: View {
    @ObservedObject var store: BrowserStore
    let group: TabGroup

    @State private var isHovered: Bool = false
    @State private var draftName: String = ""
    @FocusState private var isNameFocused: Bool

    @State private var draggedTabId: UUID? = nil
    @State private var dragOffset: CGFloat = 0

    private var memberTabs: [Tab] {
        store.tabs(in: group)
    }

    private var isRenaming: Bool {
        store.renamingGroupId == group.id
    }

    private var hasActiveChild: Bool {
        memberTabs.contains { store.isVisibleOnScreen(tabId: $0.id) }
    }

    private var isDropTargeted: Bool {
        store.hoveredDropGroupId == group.id
            && store.draggingTabId != nil
            && !memberTabs.contains(where: { $0.id == store.draggingTabId })
    }

    var body: some View {
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)

        VStack(spacing: Theme.rowSpacing) {
            folderHeaderRow(spaceAccent: spaceAccent)

            if !group.isFolded {
                memberTabsList
            }
        }
        .onAppear { syncFocusOnAppear() }
        .onChange(of: store.renamingGroupId) { _, targetId in
            if targetId == group.id {
                draftName = group.name
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isNameFocused = true
                }
            }
        }
    }

    @ViewBuilder
    private func folderHeaderRow(spaceAccent: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
        let titleColor: Color = (group.isFolded && hasActiveChild) || isHovered ? Theme.ink : Theme.muted
        let fillColor: Color = isDropTargeted
            ? spaceAccent.opacity(0.18)
            : (isHovered ? Theme.chromeHover : (group.isFolded && hasActiveChild ? Theme.chromeFill : .clear))
        let strokeColor: Color = isDropTargeted
            ? spaceAccent.opacity(0.65)
            : (group.isFolded && hasActiveChild ? Theme.border : .clear)

        HStack(spacing: 8) {
            ZenFlatFolderGlyph(
                accent: spaceAccent,
                isOpen: !group.isFolded,
                hasActiveChild: group.isFolded && hasActiveChild
            )
            .frame(width: 18, height: 18)

            if isRenaming {
                TextField("Folder name", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(Theme.groupHeaderFont)
                    .foregroundStyle(Theme.ink)
                    .focused($isNameFocused)
                    .accessibilityIdentifier("dino.group.renameField")
                    .onSubmit { commitRename() }
                    .onExitCommand { cancelRename() }
                    .onChange(of: isNameFocused) { _, focused in
                        if !focused && isRenaming {
                            commitRename()
                        }
                    }
            } else {
                Text(group.name.isEmpty ? "New Folder" : group.name)
                    .font(Theme.groupHeaderFont)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("dino.group.label")
            }

            if !isRenaming {
                if isHovered {
                    Menu {
                        Button("New Tab in Folder", systemImage: "plus") {
                            newTabInFolder()
                        }
                        Button("Rename Folder", systemImage: "pencil") {
                            beginEditing()
                        }
                        Divider()
                        Button("Ungroup Tabs", systemImage: "folder.badge.minus") {
                            store.removeGroup(id: group.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                } else if !memberTabs.isEmpty {
                    Text("\(memberTabs.count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                        .padding(.trailing, 2)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(shape.fill(fillColor))
        .overlay(shape.strokeBorder(strokeColor, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(count: 2) { beginEditing() }
        .onTapGesture(count: 1) {
            guard !isRenaming else { return }
            withAnimation(Theme.Motion.compactSpring) {
                store.toggleFoldGroup(id: group.id)
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Rename Folder", systemImage: "pencil") { beginEditing() }
            Button(group.isFolded ? "Unfold Folder" : "Fold Folder", systemImage: group.isFolded ? "folder" : "folder.fill") {
                withAnimation(Theme.Motion.compactSpring) {
                    store.toggleFoldGroup(id: group.id)
                }
            }
            Button("New Tab in Folder", systemImage: "plus") {
                newTabInFolder()
            }
            Divider()
            Button("Ungroup Folder", systemImage: "folder.badge.minus") {
                store.removeGroup(id: group.id)
            }
        }
    }

    private var memberTabsList: some View {
        VStack(spacing: Theme.rowSpacing) {
            ForEach(Array(memberTabs.enumerated()), id: \.element.id) { index, tab in
                VerticalTabRowView(
                    store: store,
                    tab: tab,
                    isActive: store.isVisibleOnScreen(tabId: tab.id),
                    isDragging: draggedTabId == tab.id,
                    onSelect: { store.selectTab(id: tab.id) },
                    onClose: { store.closeTab(id: tab.id) },
                    onDragChanged: { translation, _ in
                        if draggedTabId == nil {
                            draggedTabId = tab.id
                            store.draggingTabId = tab.id
                        }
                        dragOffset = translation
                    },
                    onDragEnded: { translation, _ in
                        defer { store.draggingTabId = nil }
                        if abs(translation) > 20, memberTabs.count > 1 {
                            let step: CGFloat = Theme.rowHeight + Theme.rowSpacing
                            let shift = Int(round(translation / step))
                            let target = max(0, min(memberTabs.count - 1, index + shift))
                            if target != index {
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    if target < index {
                                        store.moveTab(id: tab.id, before: memberTabs[target].id)
                                    } else if target + 1 < memberTabs.count {
                                        store.moveTab(id: tab.id, before: memberTabs[target + 1].id)
                                    } else if let afterLast = store.tabs.firstIndex(where: { $0.id == memberTabs[target].id }),
                                              let fromIdx = store.tabs.firstIndex(where: { $0.id == tab.id }) {
                                        store.moveTab(from: fromIdx, to: afterLast)
                                    }
                                    draggedTabId = nil
                                    dragOffset = 0
                                }
                                return
                            }
                        }
                        withAnimation(Theme.Motion.compactSpring) {
                            draggedTabId = nil
                            dragOffset = 0
                        }
                    }
                )
                .offset(y: draggedTabId == tab.id ? dragOffset : 0)
                .zIndex(draggedTabId == tab.id ? 20 : 0)
                .padding(.leading, 14)
            }
        }
    }

    private func syncFocusOnAppear() {
        if store.renamingGroupId == group.id {
            draftName = group.name
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isNameFocused = true
            }
        }
    }

    private func beginEditing() {
        draftName = group.name
        store.renamingGroupId = group.id
        DispatchQueue.main.async {
            isNameFocused = true
        }
    }

    private func commitRename() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        store.renameGroup(id: group.id, name: trimmed)
    }

    private func cancelRename() {
        store.renamingGroupId = nil
        draftName = group.name
    }

    private func newTabInFolder() {
        if group.isFolded { store.toggleFoldGroup(id: group.id) }
        let tab = store.newTab(url: nil, select: true)
        store.moveTab(tabId: tab.id, toGroupId: group.id)
        store.openNewTabOmnibox()
    }
}

private struct ZenFlatFolderGlyph: View {
    let accent: Color
    let isOpen: Bool
    let hasActiveChild: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: isOpen ? "folder.fill" : "folder")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(isOpen || hasActiveChild ? accent : Theme.muted)

            if hasActiveChild {
                Circle()
                    .fill(accent)
                    .frame(width: 5, height: 5)
                    .offset(x: 1, y: 1)
            }
        }
    }
}
