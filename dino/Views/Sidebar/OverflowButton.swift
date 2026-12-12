//
//  OverflowButton.swift
//  dino
//
//  Zen-aligned monochrome footer action holding tidied/drifted tabs.
//

import SwiftUI

struct OverflowButton: View {
    @ObservedObject var store: BrowserStore
    @State private var showsPopover: Bool = false
    @State private var isHovering: Bool = false

    var body: some View {
        let drifted = store.driftedTabs
        let unseen = store.hasUnseenTidied

        if !drifted.isEmpty {
            Button {
                showsPopover.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: showsPopover ? "archivebox.fill" : "archivebox")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(showsPopover || isHovering ? Theme.ink : Theme.muted)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isHovering || showsPopover ? Theme.chromeHover : Color.clear)
                        )

                    if unseen {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 6, height: 6)
                            .offset(x: -3, y: 3)
                            .transition(.opacity)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(ZenPressableButtonStyle())
            .onHover { hovering in
                withAnimation(Theme.Motion.hover) { isHovering = hovering }
            }
            .help("Tidied tabs (\(drifted.count))")
            .popover(isPresented: $showsPopover, arrowEdge: .top) {
                OverflowPanel(store: store, isPresented: $showsPopover)
            }
            .transition(.opacity)
        }
    }
}

// MARK: - Overflow Panel Popover
private struct OverflowPanel: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool

    var body: some View {
        let drifted = store.driftedTabs
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tidied tabs")
                        .font(Theme.groupHeaderFont)
                        .foregroundStyle(Theme.ink)

                    Text("Tabs cleared or auto-archived from this space.")
                        .font(Theme.hintFont)
                        .foregroundStyle(Theme.muted)
                }

                Spacer(minLength: 8)

                Button("Restore All") {
                    store.restoreAllDrifted()
                    isPresented = false
                }
                .buttonStyle(.plain)
                .font(Theme.font(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }
            .padding(.bottom, 2)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(drifted) { tab in
                        DriftedRowView(tab: tab, onRestore: {
                            store.restoreDrifted(tab: tab)
                            if store.driftedTabs.isEmpty {
                                isPresented = false
                            }
                        }, onClose: {
                            store.closeTab(id: tab.id)
                            if store.driftedTabs.isEmpty {
                                isPresented = false
                            }
                        })
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(14)
        .frame(width: 290)
        .onAppear {
            store.markTidiedSeen()
        }
    }
}

private struct DriftedRowView: View {
    @ObservedObject var tab: Tab
    let onRestore: () -> Void
    let onClose: () -> Void
    @State private var isHovering: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            if let favicon = tab.favicon {
                Image(nsImage: favicon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 15, height: 15)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .frame(width: 15, height: 15)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(tab.title.isEmpty ? (tab.url?.host ?? "Tab") : tab.title)
                    .font(Theme.font(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if let host = tab.url?.host {
                    Text(host)
                        .font(Theme.hintFont)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isHovering {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Theme.chromeHover))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isHovering ? Theme.chromeFill : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: onRestore)
    }
}
