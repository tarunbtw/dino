//
//  OmniboxModalView.swift
//  dino
//

import AppKit
import SwiftUI

struct OmniboxModalView: View {
    @ObservedObject var store: BrowserStore
    @Binding var isPresented: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text: String = ""
    @State private var selectedIndex: Int = -1
    @State private var liveSuggestions: [SearchSuggestion] = []
    @State private var suggestionTask: Task<Void, Never>? = nil
    @FocusState private var isFieldFocused: Bool
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var history = HistoryStore.shared

    struct CommandItem: Identifiable, Equatable {
        let id: String
        enum Kind { case search, action, url, tab, history }
        let kind: Kind
        let icon: String
        var favicon: NSImage? = nil
        let title: String
        var subtitle: String = ""
        var hint: String = ""
        let action: () -> Void

        static func == (lhs: CommandItem, rhs: CommandItem) -> Bool { lhs.id == rhs.id }
    }

    private func cleanDisplayURL(_ url: URL) -> String {
        var host = url.host ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = url.path
        if path.isEmpty || path == "/" {
            return host.isEmpty ? url.absoluteString : host
        }
        let trimmedPath = path.count > 36 ? String(path.prefix(36)) + "…" : path
        return "\(host)\(trimmedPath)"
    }

    private var items: [CommandItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if store.isPickingSplit {
                var list: [CommandItem] = []
                for tab in store.openTabs where tab.id != store.splitPickAnchor?.id && !tab.isBlank {
                    let host = tab.url?.host
                    list.append(CommandItem(
                        id: "tab:\(tab.id)",
                        kind: .tab,
                        icon: "arrow.right.circle",
                        favicon: tab.favicon ?? host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                        title: tab.title.isEmpty ? (host ?? "Tab") : tab.title,
                        subtitle: tab.url.map { cleanDisplayURL($0) } ?? "",
                        hint: "Split",
                        action: {
                            if let anchor = store.splitPickAnchor {
                                store.openSplit(tab, beside: anchor, on: store.splitPickSide.other)
                            }
                        }
                    ))
                }
                return list
            }

            // Zen-style quick access list on empty prompt: bookmarks + recent history (deduped, max 5)
            var list: [CommandItem] = []
            var seenURLs: Set<String> = []

            for bm in settings.bookmarks {
                guard seenURLs.insert(bm.url.lowercased()).inserted,
                      let url = URL(string: bm.url) else { continue }
                let host = url.host
                list.append(CommandItem(
                    id: "bm:\(bm.id)",
                    kind: .url,
                    icon: "bookmark",
                    favicon: host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                    title: bm.title.isEmpty ? cleanDisplayURL(url) : bm.title,
                    subtitle: cleanDisplayURL(url),
                    action: { openURL(url) }
                ))
                if list.count >= 5 { return list }
            }

            for item in history.items {
                guard seenURLs.insert(item.url.lowercased()).inserted,
                      let url = URL(string: item.url) else { continue }
                let host = url.host ?? item.host
                list.append(CommandItem(
                    id: "recent:\(item.id)",
                    kind: .history,
                    icon: "globe",
                    favicon: FaviconService.shared.cachedFavicon(for: host),
                    title: item.title.isEmpty ? cleanDisplayURL(url) : item.title,
                    subtitle: cleanDisplayURL(url),
                    action: { openURL(url) }
                ))
                if list.count >= 5 { break }
            }

            return list
        }

        let lower = trimmed.lowercased()
        var list: [CommandItem] = []
        var addedIDs: Set<String> = []

        func addUnique(_ item: CommandItem) {
            if addedIDs.insert(item.id).inserted {
                list.append(item)
            }
        }

        let isDirectAddress = URLParser.isAddress(trimmed)
        let searchURL = URL(string: "\(settings.searchEngineBaseURL)\(URLParser.encodeQueryComponent(trimmed))")

        if isDirectAddress {
            let candidate = (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("dino://")) ? trimmed : "https://\(trimmed)"
            if let url = URL(string: candidate) {
                let host = url.host
                addUnique(CommandItem(
                    id: "url:\(candidate)",
                    kind: .url,
                    icon: "globe",
                    favicon: host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                    title: trimmed,
                    subtitle: store.isPickingSplit ? "Open in Split" : cleanDisplayURL(url),
                    action: { openURL(url) }
                ))
            }

            addUnique(CommandItem(
                id: "search:\(trimmed)",
                kind: .search,
                icon: "magnifyingglass",
                title: trimmed,
                subtitle: store.isPickingSplit ? "Search in Split" : "Search with \(settings.searchEngineName)",
                action: { if let u = searchURL { openURL(u) } }
            ))
        } else {
            if !store.isPickingSplit, let navSuggestion = liveSuggestions.first(where: { $0.isNavigation && $0.url != nil }) {
                if let url = navSuggestion.url {
                    let displayTitle = navSuggestion.title ?? navSuggestion.text
                    let host = url.host
                    addUnique(CommandItem(
                        id: "tophit:\(url.absoluteString)",
                        kind: .url,
                        icon: "globe",
                        favicon: host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                        title: displayTitle,
                        subtitle: cleanDisplayURL(url),
                        action: { openURL(url) }
                    ))
                }
            } else if !store.isPickingSplit {
                let historyMatches = history.suggestions(for: trimmed, limit: 1)
                if let firstHist = historyMatches.first, let url = URL(string: firstHist.url) {
                    let displayTitle = firstHist.title.isEmpty ? firstHist.host : firstHist.title
                    addUnique(CommandItem(
                        id: "tophit:\(firstHist.url)",
                        kind: .url,
                        icon: "globe",
                        favicon: FaviconService.shared.cachedFavicon(for: firstHist.host),
                        title: displayTitle,
                        subtitle: cleanDisplayURL(url),
                        action: { openURL(url) }
                    ))
                }
            }

            addUnique(CommandItem(
                id: "search:\(trimmed)",
                kind: .search,
                icon: "magnifyingglass",
                title: trimmed,
                subtitle: store.isPickingSplit ? "Search in Split" : "Search with \(settings.searchEngineName)",
                action: { if let u = searchURL { openURL(u) } }
            ))
        }

        if !store.isPickingSplit && ("settings".contains(lower) || "preferences".contains(lower) || lower.contains("setting")) {
            addUnique(CommandItem(
                id: "action:settings",
                kind: .action,
                icon: "gearshape",
                title: "Settings",
                subtitle: "Open Dino preferences",
                hint: "⌘,",
                action: { store.openSettings() }
            ))
        }

        if !store.isPickingSplit && "new space".contains(lower) {
            addUnique(CommandItem(
                id: "action:new-space",
                kind: .action,
                icon: "plus.rectangle.on.rectangle",
                title: "New Space…",
                subtitle: "Create workspace",
                action: { store.createSpace(name: "New Space") }
            ))
        }

        if !store.isPickingSplit {
            for suggestion in liveSuggestions where suggestion.text.lowercased() != lower {
                if suggestion.isNavigation, let targetURL = suggestion.url {
                    let displayTitle = suggestion.title ?? suggestion.text
                    let host = targetURL.host
                    addUnique(CommandItem(
                        id: "nav:\(targetURL.absoluteString)",
                        kind: .url,
                        icon: "globe",
                        favicon: host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                        title: displayTitle,
                        subtitle: cleanDisplayURL(targetURL),
                        action: { openURL(targetURL) }
                    ))
                } else {
                    let sURL = URL(string: "\(settings.searchEngineBaseURL)\(URLParser.encodeQueryComponent(suggestion.text))")
                    addUnique(CommandItem(
                        id: "sugg:\(suggestion.text)",
                        kind: .search,
                        icon: "magnifyingglass",
                        title: suggestion.text,
                        subtitle: "Search with \(settings.searchEngineName)",
                        action: { if let u = sURL { openURL(u) } }
                    ))
                }
            }
        }

        if !store.isPickingSplit {
            let histItems = history.suggestions(for: trimmed, limit: 4)
            for item in histItems {
                if let url = URL(string: item.url) {
                    addUnique(CommandItem(
                        id: "hist:\(item.url)",
                        kind: .history,
                        icon: "clock",
                        favicon: FaviconService.shared.cachedFavicon(for: item.host),
                        title: item.title.isEmpty ? item.host : item.title,
                        subtitle: cleanDisplayURL(url),
                        action: { openURL(url) }
                    ))
                }
            }
        }

        for tab in store.tabs where !tab.isBlank && !tab.isGhost {
            if let anchor = store.splitPickAnchor, tab.id == anchor.id { continue }
            if tab.title.localizedCaseInsensitiveContains(lower) || (tab.url?.absoluteString.localizedCaseInsensitiveContains(lower) ?? false) {
                let host = tab.url?.host
                addUnique(CommandItem(
                    id: "tab:\(tab.id)",
                    kind: .tab,
                    icon: "arrow.right.circle",
                    favicon: tab.favicon ?? host.flatMap { FaviconService.shared.cachedFavicon(for: $0) },
                    title: tab.title.isEmpty ? (host ?? "Tab") : tab.title,
                    subtitle: tab.url.map { cleanDisplayURL($0) } ?? "",
                    hint: store.isPickingSplit ? "Open in Split" : "Switch to Tab",
                    action: {
                        if let anchor = store.splitPickAnchor {
                            store.openSplit(tab, beside: anchor, on: store.splitPickSide.other)
                        } else {
                            store.selectTab(id: tab.id)
                        }
                    }
                ))
                if list.count >= 6 { break }
            }
        }

        return Array(list.prefix(6))
    }

    var body: some View {
        let rows = items
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                let pageShape = RoundedRectangle(cornerRadius: Theme.pageCornerRadius, style: .continuous)
                if !store.isPickingSplit {
                    let hasExistingTabs = store.tabs.contains(where: { !$0.isBlank && !$0.isGhost })
                    pageShape
                        .fill(hasExistingTabs ? Theme.commandDim : Color.black.opacity(0.24))
                        .contentShape(pageShape)
                        .onTapGesture { dismiss() }
                } else {
                    pageShape
                        .fill(Color.clear)
                        .contentShape(pageShape)
                        .onTapGesture {
                            dismiss(cancelledByEscape: false)
                        }
                }

                // Centered Zen-style floating card
                VStack(spacing: 0) {
                    // Search Field
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.muted)

                        TextField("Search...", text: $text)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15.5, weight: .regular))
                            .foregroundStyle(Theme.ink)
                            .focused($isFieldFocused)
                            .accessibilityIdentifier("dino.omnibox.input")
                            .onSubmit { submit(rows: rows) }
                            .onExitCommand { dismiss(cancelledByEscape: true) }
                            .onChange(of: text) { _, newText in
                                let hasQuery = !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                selectedIndex = hasQuery ? 0 : (store.isPickingSplit ? 0 : -1)
                                suggestionTask?.cancel()
                                guard settings.searchSuggestions, SearchSuggestions.mayAsk(about: newText), !store.isPickingSplit else {
                                    liveSuggestions = []
                                    return
                                }
                                suggestionTask = Task {
                                    try? await Task.sleep(nanoseconds: 100_000_000)
                                    guard !Task.isCancelled else { return }
                                    let results = await SearchSuggestions.fetch(newText, engine: settings.searchEngine)
                                    guard !Task.isCancelled else { return }
                                    await MainActor.run {
                                        self.liveSuggestions = results
                                    }
                                }
                            }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)

                    if !rows.isEmpty {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 0.5)

                        VStack(spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                                let isSelected = index == selectedIndex
                                Button(action: {
                                    item.action()
                                    dismiss()
                                }) {
                                    HStack(spacing: 12) {
                                        resultIcon(for: item)

                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .font(.system(size: 13.5, weight: .regular))
                                                .foregroundStyle(Theme.ink)
                                                .lineLimit(1)
                                                .truncationMode(.tail)

                                            if !item.subtitle.isEmpty {
                                                Text("—")
                                                    .font(.system(size: 12.5, weight: .regular))
                                                    .foregroundStyle(Theme.faint)

                                                Text(item.subtitle)
                                                    .font(.system(size: 13.5, weight: .medium))
                                                    .foregroundStyle(Theme.ink.opacity(0.68))
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                        }

                                        Spacer(minLength: 12)

                                        if !item.hint.isEmpty {
                                            Text(item.hint)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Theme.faint)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                        .fill(Color.white.opacity(0.06))
                                                )
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 38)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isSelected ? Color.white.opacity(0.08) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { isHover in
                                    if isHover { selectedIndex = index }
                                }
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: isSelected)
                            }
                        }
                        .padding(6)
                    }
                }
                .frame(width: store.isPickingSplit ? min(440, max(260, (proxy.size.width / 2) - 32)) : min(640, max(300, proxy.size.width - 80)))
                .background {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color(hex: 0x1D1D1F).opacity(0.98))
                }
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.45), radius: 28, y: 12)
                .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)
                .frame(maxWidth: .infinity)
                .padding(.leading, store.isPickingSplit ? (store.splitPickSide == .left ? (proxy.size.width / 2) : 0) : 0)
                .padding(.trailing, store.isPickingSplit ? (store.splitPickSide == .right ? (proxy.size.width / 2) : 0) : 0)
                .padding(.top, max(72, (proxy.size.height - (rows.isEmpty ? 48 : 260)) * 0.42))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background {
            ArrowCatcher(
                onArrow: { offset in
                    let count = rows.count
                    guard count > 0 else { return }
                    if selectedIndex < 0 {
                        selectedIndex = offset > 0 ? 0 : count - 1
                    } else {
                        selectedIndex = min(max(selectedIndex + offset, 0), count - 1)
                    }
                }
            )
        }
        .onDisappear {
            suggestionTask?.cancel()
            suggestionTask = nil
        }
        .onAppear {
            let initialHasQuery: Bool
            if store.isEditingCurrentURL, let active = store.peekTab ?? store.activeTab, let url = active.url, !active.isBlank {
                text = url.absoluteString
                initialHasQuery = true
            } else {
                text = ""
                initialHasQuery = false
            }
            selectedIndex = (initialHasQuery || store.isPickingSplit) ? 0 : -1

            if !store.isShowingNewSpaceSheet && !store.isShowingArcImportModal && !store.isShowingExtensionsModal {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isFieldFocused = true
                    if store.isEditingCurrentURL {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    }
                }
            }
        }
        .onMoveCommand { direction in
            let count = items.count
            guard count > 0 else { return }
            switch direction {
            case .up:
                selectedIndex = selectedIndex <= 0 ? count - 1 : selectedIndex - 1
            case .down:
                selectedIndex = selectedIndex < 0 ? 0 : min(count - 1, selectedIndex + 1)
            default:
                break
            }
        }
    }

    @ViewBuilder
    private func resultIcon(for item: CommandItem) -> some View {
        if let favicon = item.favicon {
            Image(nsImage: favicon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        } else {
            Image(systemName: item.icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(width: 16, height: 16)
        }
    }

    private func submit(rows: [CommandItem]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if rows.indices.contains(selectedIndex) {
            rows[selectedIndex].action()
            dismiss()
        } else if !trimmed.isEmpty {
            if let first = rows.first {
                first.action()
            } else {
                let target = URLParser.parse(trimmed)
                openURL(target)
            }
            dismiss()
        }
    }

    private func openURL(_ url: URL) {
        if let anchor = store.splitPickAnchor {
            let newT = store.newTab(url: url, select: false)
            store.openSplit(newT, beside: anchor, on: store.splitPickSide.other)
            return
        }
        if store.isEditingCurrentURL, let target = store.peekTab ?? store.activeTab {
            target.load(url: url)
        } else if let active = store.activeTab, active.isBlank {
            active.load(url: url)
        } else {
            store.newTab(url: url, select: true)
        }
    }

    private func dismiss(cancelledByEscape: Bool = false) {
        suggestionTask?.cancel()
        suggestionTask = nil
        store.isEditingCurrentURL = false
        if store.isPickingSplit {
            if cancelledByEscape {
                store.cancelSplitPick()
            } else {
                store.commitSplitPickWithNewTab(selectAnchor: false)
            }
        } else {
            isPresented = false
            store.isAddressBarFocused = false
        }
    }
}

/// Intercepts ↑, ↓, Tab, Shift+Tab, and optional Return while typing or navigating modals.
struct ArrowCatcher: NSViewRepresentable {
    let onArrow: (Int) -> Void
    var onReturn: (() -> Void)? = nil
    var requireFieldEditorFocus: Bool = false

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onArrow = onArrow
        view.onReturn = onReturn
        view.requireFieldEditorFocus = requireFieldEditorFocus
    }

    final class CatcherView: NSView {
        var onArrow: ((Int) -> Void)?
        var onReturn: (() -> Void)?
        var requireFieldEditorFocus: Bool = false
        nonisolated(unsafe) private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let caught = MainActor.assumeIsolated { self?.catches(event) ?? false }
                return caught ? nil : event
            }
        }

        private func catches(_ event: NSEvent) -> Bool {
            guard let window, event.window === window,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
                return false
            }

            if requireFieldEditorFocus && (window.firstResponder as? NSTextView)?.isFieldEditor != true {
                return false
            }

            if (event.keyCode == 36 || event.keyCode == 76), let onReturn {
                onReturn()
                return true
            }

            let offset: Int
            if event.keyCode == 125 || event.keyCode == 48 { // Down arrow or Tab
                offset = (event.modifierFlags.contains(.shift) && event.keyCode == 48) ? -1 : 1
            } else if event.keyCode == 126 { // Up arrow
                offset = -1
            } else {
                offset = 0
            }
            guard offset != 0, let onArrow else { return false }
            onArrow(offset)
            return true
        }

        deinit {
            if let monitor {
                if Thread.isMainThread {
                    NSEvent.removeMonitor(monitor)
                } else {
                    DispatchQueue.main.async { NSEvent.removeMonitor(monitor) }
                }
            }
        }
    }
}
