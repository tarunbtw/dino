//
//  ExtensionsModalView.swift
//  dino
//
//  Firn-style centered modal command bar for extensions (⌘E).
//  Follows the exact card geometry, typography, and simplicity of OmniboxModalView.
//

import SwiftUI
import AppKit
import WebKit

struct ExtensionsModalView: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool

    @ObservedObject private var manager = ExtensionManager.shared
    @State private var text: String = ""
    @State private var selectedIndex: Int = 0
    @State private var ignoreHoverUntilPointerMoves: Bool = false
    @FocusState private var isFieldFocused: Bool

    private var filteredExtensions: [InstalledExtension] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            return manager.installed
        }
        return manager.installed.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) ||
            $0.id.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        let items = filteredExtensions
        let totalCount = items.count + 2 // extensions + 2 action items (Manage & Web Store)

        GeometryReader { proxy in
            let topPadding = max(36, proxy.size.height * 0.18)
            let maxListHeight = max(120, proxy.size.height - topPadding - 110)

            ZStack(alignment: .top) {
                // Dimming backdrop
                Theme.commandDim
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }

                // Centered modal card matching OmniboxModalView
                VStack(spacing: 0) {
                    // Search Field
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.muted)

                        TextField("Search extensions", text: $text)
                            .textFieldStyle(.plain)
                            .font(Theme.font(size: 16))
                            .foregroundStyle(Theme.ink)
                            .focused($isFieldFocused)
                            .accessibilityIdentifier("dino.extensions.search")
                            .onSubmit { submit(items: items) }
                            .onExitCommand { dismiss() }
                            .onChange(of: text) {
                                selectedIndex = 0
                            }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)

                    Rectangle()
                        .fill(Theme.border)
                        .frame(height: 0.5)
                        .padding(.horizontal, 12)

                    // Rows List
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            if items.isEmpty && !manager.installed.isEmpty {
                                // Filter had no match
                                HStack(spacing: 10) {
                                    Image(systemName: "questionmark.circle")
                                        .font(.system(size: 14))
                                        .frame(width: 16, height: 16)
                                        .foregroundStyle(Theme.faint)

                                    Text("No matching extensions")
                                        .font(Theme.tabFont)
                                        .foregroundStyle(Theme.faint)

                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 36)
                            } else if manager.installed.isEmpty {
                                // No extensions installed
                                HStack(spacing: 10) {
                                    Image(systemName: "puzzlepiece.extension")
                                        .font(.system(size: 14))
                                        .frame(width: 16, height: 16)
                                        .foregroundStyle(Theme.faint)

                                    Text("No extensions installed")
                                        .font(Theme.tabFont)
                                        .foregroundStyle(Theme.faint)

                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 36)
                            }

                            // Installed Extensions Rows
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, ext in
                                let isSelected = index == selectedIndex
                                extensionRow(ext: ext, isSelected: isSelected, index: index)
                            }

                            // Action 1: Manage Extensions in Settings
                            let manageIndex = items.count
                            actionRow(
                                icon: "gearshape",
                                title: "Manage Extensions…",
                                hint: "⌘,",
                                isSelected: selectedIndex == manageIndex,
                                index: manageIndex
                            ) {
                                dismiss()
                                store.openSettings(section: "Extensions")
                            }

                            // Action 2: Open Chrome Web Store
                            let storeIndex = items.count + 1
                            actionRow(
                                icon: "arrow.down.circle",
                                title: "Open Chrome Web Store",
                                hint: "Web Store",
                                isSelected: selectedIndex == storeIndex,
                                index: storeIndex
                            ) {
                                dismiss()
                                store.newTab(url: URL(string: "https://chromewebstore.google.com")!, select: true)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: min(320, maxListHeight))
                }
                .frame(width: min(560, max(280, proxy.size.width - 64)))
                .background {
                    let cardShape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
                    CommandBarGlass(shape: cardShape, color: Theme.spaceColor(store.activeSpace.colorHex))
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 24, y: 8)
                .padding(.top, topPadding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background {
            ArrowCatcher { offset in
                guard totalCount > 0 else { return }
                ignoreHoverUntilPointerMoves = true
                selectedIndex = min(max(selectedIndex + offset, 0), totalCount - 1)
            }
        }
        .onAppear {
            selectedIndex = 0
            text = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isFieldFocused = true
            }
        }
        .onMoveCommand { direction in
            guard totalCount > 0 else { return }
            switch direction {
            case .up:
                selectedIndex = max(0, selectedIndex - 1)
            case .down:
                selectedIndex = min(totalCount - 1, selectedIndex + 1)
            default:
                break
            }
        }
    }

    // MARK: - Extension Row
    @ViewBuilder
    private func extensionRow(ext: InstalledExtension, isSelected: Bool, index: Int) -> some View {
        let context = manager.contexts[ext.id]
        let action = context?.action(for: nil)

        HStack(spacing: 10) {
            Button(action: {
                activate(ext)
            }) {
                HStack(spacing: 10) {
                    if let nsImage = action?.icon(for: CGSize(width: 16, height: 16)) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 14))
                            .frame(width: 16, height: 16)
                            .foregroundStyle(ext.enabled ? Theme.muted : Theme.faint)
                    }

                    Text(ext.name)
                        .font(Theme.font(size: 13))
                        .foregroundStyle(ext.enabled ? Theme.ink : Theme.muted)
                        .lineLimit(1)

                    Spacer(minLength: 12)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Pin / Unpin button
            Button(action: {
                manager.togglePinned(id: ext.id)
            }) {
                Image(systemName: ext.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(ext.pinned ? Theme.ink : Theme.faint)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(ext.pinned ? "Unpin from toolbar" : "Pin to toolbar")

            // Enable / Disable switch
            Toggle("", isOn: Binding(
                get: { ext.enabled },
                set: { _ in manager.toggleEnabled(id: ext.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Theme.spaceColor(store.activeSpace.colorHex).opacity(0.68) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHover in
            if isHover && !ignoreHoverUntilPointerMoves { selectedIndex = index }
        }
        .onContinuousHover { _ in ignoreHoverUntilPointerMoves = false }
        .contextMenu {
            if ext.optionsPath != nil || manager.contexts[ext.id]?.optionsPageURL != nil {
                Button("Options") {
                    dismiss()
                    manager.openOptionsPage(for: ext.id)
                }
            }
            Button(ext.pinned ? "Unpin from Toolbar" : "Pin to Toolbar") {
                manager.togglePinned(id: ext.id)
            }
            Divider()
            Button(ext.enabled ? "Disable" : "Enable") {
                manager.toggleEnabled(id: ext.id)
            }
            Button("Remove Extension", role: .destructive) {
                manager.remove(id: ext.id)
            }
        }
    }

    // MARK: - Action Row
    @ViewBuilder
    private func actionRow(icon: String, title: String, hint: String, isSelected: Bool, index: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(isSelected ? Color.white : Theme.muted)

                Text(title)
                    .font(Theme.font(size: 13))
                    .foregroundStyle(isSelected ? Color.white : Theme.ink)
                    .lineLimit(1)

                Spacer(minLength: 12)

                if !hint.isEmpty {
                    Text(hint)
                        .font(Theme.font(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Theme.faint)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Theme.spaceColor(store.activeSpace.colorHex).opacity(0.68) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHover in
            if isHover && !ignoreHoverUntilPointerMoves { selectedIndex = index }
        }
        .onContinuousHover { _ in ignoreHoverUntilPointerMoves = false }
    }

    private func submit(items: [InstalledExtension]) {
        if selectedIndex < items.count {
            activate(items[selectedIndex])
        } else if selectedIndex == items.count {
            dismiss()
            store.openSettings(section: "Extensions")
        } else if selectedIndex == items.count + 1 {
            dismiss()
            store.newTab(url: URL(string: "https://chromewebstore.google.com")!, select: true)
        }
    }

    private func activate(_ ext: InstalledExtension) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            manager.activate(ext.id)
        }
    }

    private func dismiss() {
        isPresented = false
        store.isShowingExtensionsModal = false
    }
}
