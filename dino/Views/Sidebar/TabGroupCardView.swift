//
//  TabGroupCardView.swift
//  dino
//
//  Zen-style foldable tab folder with two-plane accent-tinted folder glyph,
//  14pt nested tab indentation, and inline rename preservation.
//

import SwiftUI
import AppKit

struct TabGroupCardView: View {
    @ObservedObject var store: BrowserStore
    let group: TabGroup

    @State private var isHoveringHeader = false
    @State private var draft: String = ""
    @State private var draggingMemberOffset: CGFloat = 0

    private var isRenaming: Bool {
        store.renamingGroupId == group.id
    }

    var body: some View {
        let memberTabs = store.tabs(in: group)
        let spaceAccent = Theme.spaceColor(store.activeSpace.colorHex)
        let hasActiveChild = memberTabs.contains(where: { $0.id == store.activeTabId })
        let isDropTargeted = store.hoveredDropGroupId == group.id
            && store.draggingTabId != nil
            && !memberTabs.contains(where: { $0.id == store.draggingTabId })

        VStack(spacing: Theme.rowSpacing) {
            // Folder Header Row
            HStack(spacing: 8) {
                ZenFolderGlyph(
                    accent: spaceAccent,
                    isOpen: !group.isFolded,
                    hasActiveCollapsed: group.isFolded && hasActiveChild
                )
                .frame(width: 18, height: 18)

                if isRenaming {
                    GroupRenameTextField(
                        text: $draft,
                        onCommit: { store.renameGroup(id: group.id, name: draft) },
                        onCancel: { store.renamingGroupId = nil }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 18)
                    .onAppear {
                        draft = group.name
                    }
                } else {
                    Text(group.name)
                        .font(Theme.groupHeaderFont)
                        .foregroundStyle(isHoveringHeader || hasActiveChild ? Theme.ink : Theme.muted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.toggleFoldGroup(id: group.id)
                        }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                draft = group.name
                                store.renamingGroupId = group.id
                            }
                        )
                        .accessibilityIdentifier("dino.group.label")
                }

                Spacer(minLength: 4)

                if isHoveringHeader && !isRenaming {
                    Button {
                        store.removeGroup(id: group.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 18, height: 18)
                            .background(Theme.chromeHover, in: Circle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help("Ungroup Folder")
                } else if group.isFolded && !memberTabs.isEmpty {
                    Text("\(memberTabs.count)")
                        .font(Theme.font(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Theme.chromeFill, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Theme.rowHeight)
            .accessibilityElement(children: .contain)
            .background {
                RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                    .fill(
                        isDropTargeted
                            ? spaceAccent.opacity(0.20)
                            : (isHoveringHeader && !isRenaming ? Theme.chromeHover : Color.clear)
                    )
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous)
                        .strokeBorder(spaceAccent.opacity(0.65), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.tabRadius, style: .continuous))
            .onHover { isHoveringHeader = $0 }
            .animation(Theme.Motion.hover, value: isHoveringHeader)
            .contextMenu {
                Button("Rename Folder", systemImage: "pencil") {
                    draft = group.name
                    store.renamingGroupId = group.id
                }
                Button("New Tab in Folder", systemImage: "plus") {
                    let tab = store.newTab(url: nil, select: true)
                    tab.groupId = group.id
                    store.openNewTabOmnibox()
                }
                Divider()
                Button("Ungroup Tabs", systemImage: "rectangle.stack.badge.minus") {
                    store.removeGroup(id: group.id)
                }
                Button("Close Folder", systemImage: "trash", role: .destructive) {
                    for tab in memberTabs {
                        store.closeTab(id: tab.id)
                    }
                    store.removeGroup(id: group.id)
                }
            }

            // Nested Member Tabs (14pt indent per Zen spec)
            if !group.isFolded {
                VStack(spacing: Theme.rowSpacing) {
                    ForEach(memberTabs) { tab in
                        VerticalTabRowView(
                            store: store,
                            tab: tab,
                            isActive: tab.id == store.activeTabId,
                            isDragging: store.draggingTabId == tab.id,
                            offsetY: store.draggingTabId == tab.id ? draggingMemberOffset : 0,
                            onDragChanged: { translation, _ in
                                store.draggingTabId = tab.id
                                draggingMemberOffset = translation
                            },
                            onDragEnded: { translation, _ in
                                store.draggingTabId = nil
                                draggingMemberOffset = 0
                                if abs(translation) > 36 {
                                    store.moveTab(tabId: tab.id, toGroupId: nil)
                                }
                            }
                        )
                    }
                }
                .padding(.leading, 14)
                .clipped()
            }
        }
        .animation(Theme.Motion.compactSpring, value: isDropTargeted)
        .animation(Theme.Motion.compactSpring, value: group.isFolded)
    }
}

/// Zen-style two-plane layered folder icon tinted to the active Space accent.
private struct ZenFolderGlyph: View {
    let accent: Color
    let isOpen: Bool
    let hasActiveCollapsed: Bool

    var body: some View {
        ZStack {
            // Back folder plane
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(accent.opacity(0.55))
                .frame(width: 15, height: 12)
                .offset(y: -1.5)

            // Front flap (tilts subtly when expanded)
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(accent.opacity(0.32))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(accent.opacity(0.65), lineWidth: 0.75)
                )
                .frame(width: 15, height: isOpen ? 9.5 : 10.5)
                .offset(y: isOpen ? 2.0 : 1.0)
                .rotation3DEffect(.degrees(isOpen ? -16 : 0), axis: (x: 1, y: 0, z: 0))

            if hasActiveCollapsed {
                HStack(spacing: 1.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(Theme.ink)
                            .frame(width: 2, height: 2)
                    }
                }
                .offset(y: 1)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isOpen)
    }
}

private struct GroupRenameTextField: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField(string: text)
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        tf.textColor = NSColor(Theme.ink)
        tf.placeholderString = "Folder Name"
        tf.lineBreakMode = .byTruncatingTail
        tf.cell?.usesSingleLineMode = true
        tf.cell?.isScrollable = true
        tf.setAccessibilityIdentifier("dino.group.renameField")
        tf.delegate = context.coordinator
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = NSColor(Theme.ink)
        if nsView.currentEditor() == nil && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if !context.coordinator.didRequestFocus, let window = nsView.window {
            context.coordinator.didRequestFocus = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                if window.firstResponder !== nsView.currentEditor() {
                    window.makeFirstResponder(nsView)
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: GroupRenameTextField
        var didRequestFocus = false
        private var didFinish = false

        init(_ parent: GroupRenameTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !didFinish else { return }
            didFinish = true
            parent.onCommit()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                parent.text = control.stringValue
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                parent.onCancel()
                return true
            }
            return false
        }
    }
}
