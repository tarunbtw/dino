//
//  TabGroupCardView.swift
//  dino
//
//  Foldable Tab Group Card ported from Firn's sidebar tab groups.
//  Keeps intentional collections together; immune to tab drift.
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
        let isDropTargeted = store.hoveredDropGroupId == group.id
            && store.draggingTabId != nil
            && !memberTabs.contains(where: { $0.id == store.draggingTabId })
        VStack(spacing: 2) {
            // Group Header
            HStack(spacing: 6) {
                // Smooth rotating fold chevron
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.faint)
                    .rotationEffect(.degrees(group.isFolded ? -90 : 0))
                    .frame(width: 14, height: 14)
                    .animation(.spring(response: 0.22, dampingFraction: 0.88), value: group.isFolded)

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
                        .foregroundStyle(Theme.ink)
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

                // Close Group Button on Hover, or Tab Count Badge
                if isHoveringHeader && !isRenaming {
                    Button(action: {
                        store.removeGroup(id: group.id)
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .help("Close Group")
                } else if group.isFolded {
                    // Tab Count Badge when folded
                    Text("\(memberTabs.count)")
                        .font(Theme.hintFont)
                        .foregroundStyle(Theme.faint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.hover, in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .accessibilityElement(children: .contain)
            .background(isHoveringHeader && !isRenaming ? Theme.hover.opacity(0.8) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { isHoveringHeader = $0 }
            .contextMenu {
                Button("Rename Group", systemImage: "pencil") {
                    draft = group.name
                    store.renamingGroupId = group.id
                }
                Button("New Tab in Group", systemImage: "plus") {
                    let tab = store.newTab(url: nil, select: true)
                    tab.groupId = group.id
                    store.openNewTabOmnibox()
                }
                Divider()
                Button("Ungroup", systemImage: "rectangle.stack.badge.minus") {
                    store.removeGroup(id: group.id)
                }
                Button("Close Group", systemImage: "trash", role: .destructive) {
                    for tab in memberTabs {
                        store.closeTab(id: tab.id)
                    }
                    store.removeGroup(id: group.id)
                }
            }

            // Member Tabs (shown only when not folded)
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
                .padding(.leading, 4)
                .clipped()
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDropTargeted ? Theme.spaceColor(store.activeSpace.colorHex).opacity(0.18) : Theme.hover.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Theme.spaceColor(store.activeSpace.colorHex).opacity(0.6) : Theme.activeTabHairline.opacity(0.35),
                    lineWidth: isDropTargeted ? 1.0 : 0.5
                )
        )
        .animation(.spring(response: 0.22, dampingFraction: 0.88), value: isDropTargeted)
        .animation(.spring(response: 0.24, dampingFraction: 0.88), value: group.isFolded)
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
        tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        tf.textColor = NSColor(hex: 0xE8EAED)
        tf.placeholderString = "Group Name"
        tf.lineBreakMode = .byTruncatingTail
        tf.cell?.usesSingleLineMode = true
        tf.cell?.isScrollable = true
        tf.setAccessibilityIdentifier("dino.group.renameField")
        tf.delegate = context.coordinator
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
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
