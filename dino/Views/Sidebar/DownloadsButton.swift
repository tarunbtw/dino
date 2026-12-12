//
//  DownloadsButton.swift
//  dino
//
//  Zen-style compact downloads trigger with circular accent progress ring and translucent popover stack.
//

import SwiftUI
import AppKit

struct DownloadsButton: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var downloadManager = DownloadManager.shared
    @State private var isHovering = false
    @State private var isShowingPopover = false

    private var activeDownloads: [DownloadItem] {
        downloadManager.downloads.filter { $0.state == .downloading }
    }

    private var activeProgress: Double {
        guard !activeDownloads.isEmpty else { return 0 }
        let total = activeDownloads.reduce(0.0) { $0 + $1.progress }
        return max(0.05, min(1.0, total / Double(activeDownloads.count)))
    }

    var body: some View {
        let hasActive = !activeDownloads.isEmpty

        Button {
            isShowingPopover.toggle()
        } label: {
            ZStack {
                if hasActive {
                    Circle()
                        .stroke(Theme.chromeHover, lineWidth: 2)
                        .frame(width: 22, height: 22)
                    Circle()
                        .trim(from: 0, to: activeProgress)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 22, height: 22)
                        .animation(Theme.Motion.compactSpring, value: activeProgress)
                }

                Image(systemName: hasActive ? "arrow.down" : "arrow.down.circle")
                    .font(.system(size: hasActive ? 10 : 12.5, weight: .medium))
                    .foregroundStyle(hasActive ? Theme.accent : (isHovering || isShowingPopover ? Theme.ink : Theme.muted))
            }
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                    .fill(isHovering || isShowingPopover ? Theme.chromeHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) {
                isHovering = hovering
            }
        }
        .help("Downloads")
        .popover(isPresented: $isShowingPopover, arrowEdge: .bottom) {
            DownloadsPopoverPanel(store: store, downloadManager: downloadManager)
        }
    }
}

private struct DownloadsPopoverPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var downloadManager: DownloadManager

    var body: some View {
        let recentDownloads = Array(downloadManager.downloads.prefix(12))

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Downloads")
                    .font(Theme.font(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)

                if !recentDownloads.isEmpty {
                    Text("\(recentDownloads.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Theme.chromeFill))
                }

                Spacer()

                if downloadManager.downloads.contains(where: { $0.state != .downloading }) {
                    Button("Clear") {
                        downloadManager.clearCompleted()
                    }
                    .font(Theme.font(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .buttonStyle(ZenPressableButtonStyle())
                }

                Button {
                    downloadManager.openDownloadsFolder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .help("Open Downloads Folder")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)

            if recentDownloads.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.faint)
                    Text("No recent downloads")
                        .font(Theme.font(size: 12, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(recentDownloads) { item in
                            DownloadPopoverRow(item: item)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(width: 296)
        .background {
            CommandBarGlass(
                shape: RoundedRectangle(cornerRadius: 12, style: .continuous),
                color: Theme.spaceColor(store.activeSpace.colorHex)
            )
        }
    }
}

private struct DownloadPopoverRow: View {
    @ObservedObject var item: DownloadItem
    @State private var isHovering = false

    private var statusSubtitle: String {
        switch item.state {
        case .downloading:
            let pct = Int(round(item.progress * 100))
            return item.formattedSize.isEmpty ? "\(pct)%" : "\(pct)% · \(item.formattedSize)"
        case .completed:
            return item.formattedSize.isEmpty ? "Completed" : item.formattedSize
        case .failed:
            return item.errorMessage ?? "Failed"
        case .cancelled:
            return "Cancelled"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(item.state == .failed ? Color.red.opacity(0.14) : Theme.chromeFill)
                        .frame(width: 30, height: 30)

                    Image(systemName: item.iconName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(item.state == .downloading ? Theme.accent : Theme.ink)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.suggestedFilename)
                        .font(Theme.font(size: 12, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(statusSubtitle)
                        .font(Theme.font(size: 10.5))
                        .foregroundStyle(item.state == .failed ? .red : Theme.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if item.state == .downloading {
                    Button {
                        item.cancel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Theme.chromeHover))
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help("Cancel Download")
                } else if let dest = item.destinationURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([dest])
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isHovering ? Theme.ink : Theme.muted)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(isHovering ? Theme.chromeHover : Color.clear))
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .help("Show in Finder")
                }
            }

            if item.state == .downloading {
                ProgressView(value: max(0.02, item.progress))
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .background(isHovering ? Theme.chromeHover : Theme.chromeFill.opacity(0.65), in: shape)
        .overlay(shape.strokeBorder(isHovering ? Theme.borderHover : Theme.border.opacity(0.6), lineWidth: 1))
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) {
                isHovering = hovering
            }
        }
        .onTapGesture(count: 2) {
            if let dest = item.destinationURL {
                NSWorkspace.shared.open(dest)
            }
        }
    }
}
