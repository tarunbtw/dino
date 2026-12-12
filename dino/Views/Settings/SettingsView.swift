//
//  SettingsView.swift
//  dino
//

import SwiftUI

// MARK: - Settings Layout Constants & Shared Components

enum SettingsLayout {
    static let sidebarWidth: CGFloat = 220
    static let contentMaxWidth: CGFloat = 660
    static let sidebarBackground = Color.white.opacity(0.03)
    static let canvasBackground = Color(hex: 0x1E1E1E)
    static let cardFill = Color.white.opacity(0.045)
    static let cardBorder = Color.white.opacity(0.085)
    static let rowMinHeight: CGFloat = 44
}

struct SettingsSectionHeader: View {
    let title: String
    var subtitle: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.ink)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    }
}

struct SettingsDivider: View {
    var inset: CGFloat = 14

    var body: some View {
        Rectangle()
            .fill(SettingsLayout.cardBorder)
            .frame(height: 1)
            .padding(.horizontal, inset)
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 20, alignment: .center)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 16)

            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: SettingsLayout.rowMinHeight)
    }
}

struct SettingsActionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var prominent: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        SettingsActionButtonLabel(
            configuration: configuration,
            prominent: prominent,
            destructive: destructive,
            reduceMotion: reduceMotion
        )
    }
}

private struct SettingsActionButtonLabel: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    let destructive: Bool
    let reduceMotion: Bool
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }

    private var foregroundColor: Color {
        if prominent { return .white }
        if destructive { return Color.red.opacity(0.92) }
        return Theme.ink
    }

    private var backgroundColor: Color {
        if prominent {
            return Color.accentColor.opacity(configuration.isPressed ? 0.85 : (isHovering ? 0.92 : 1.0))
        }
        if destructive {
            return Color.red.opacity(isHovering ? 0.16 : 0.10)
        }
        return Color.white.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.11 : 0.07))
    }

    private var borderColor: Color {
        if prominent { return Color.accentColor.opacity(0.4) }
        if destructive { return Color.red.opacity(0.28) }
        return SettingsLayout.cardBorder
    }
}

struct SpaceGlyphBadge: View {
    let icon: String
    let colorHex: String
    var size: CGFloat = 24

    var body: some View {
        let color = Theme.spaceColor(colorHex)
        ZStack {
            Circle()
                .fill(color.opacity(0.18))
            Circle()
                .strokeBorder(color.opacity(0.35), lineWidth: 0.75)
            Image(systemName: icon)
                .font(.system(size: size * 0.48, weight: .medium))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Search Index

struct SettingsSearchItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let section: SettingsView.Section
    let keywords: [String]
}

// MARK: - Main Settings View

struct SettingsView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var selectedSection: Section {
        get { Section(rawValue: settings.activeSection) ?? .general }
        nonmutating set { settings.activeSection = newValue.rawValue }
    }

    @ObservedObject var updater = Updater.shared
    @ObservedObject var extensionManager = ExtensionManager.shared
    @ObservedObject var historyStore = HistoryStore.shared
    @ObservedObject var downloadManager = DownloadManager.shared
    @ObservedObject var contentBlocker = ContentBlockerService.shared
    @ObservedObject var zapperStore = ZapperStore.shared
    @ObservedObject var agentServer = DinoAgentServer.shared

    @State var sidebarSearchQuery: String = ""
    @State var historySearchQuery: String = ""
    @State var shortcutsSearchQuery: String = ""
    @State var showingClearHistoryAlert: Bool = false
    @State var webStoreInput: String = ""
    @State var extensionErrorMessage: String? = nil
    @State var isInstallingExtension: Bool = false

    let searchEngines: [(id: String, label: String)] = [
        ("duckduckgo", "DuckDuckGo (Privacy)"),
        ("google", "Google"),
        ("kagi", "Kagi"),
        ("bing", "Bing")
    ]

    enum SectionGroup {
        case core
        case data
        case footer
    }

    enum Section: String, CaseIterable, Identifiable {
        case general = "General"
        case appearance = "Appearance"
        case search = "Search"
        case spaces = "Spaces"
        case passwords = "Passwords"
        case history = "History"
        case bookmarks = "Bookmarks"
        case downloads = "Downloads"
        case shortcuts = "Shortcuts"
        case agent = "Agent"
        case extensions = "Extensions"
        case privacy = "Privacy & Security"
        case about = "About Dino"

        var id: String { rawValue }

        var group: SectionGroup {
            switch self {
            case .general, .appearance, .search, .spaces, .passwords, .history, .bookmarks, .downloads, .shortcuts, .agent, .extensions:
                return .core
            case .privacy:
                return .data
            case .about:
                return .footer
            }
        }

        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintbrush"
            case .search: return "magnifyingglass"
            case .spaces: return "rectangle.stack"
            case .shortcuts: return "command"
            case .agent: return "cpu"
            case .extensions: return "puzzlepiece.extension"
            case .privacy: return "lock.shield"
            case .passwords: return "key"
            case .history: return "clock"
            case .bookmarks: return "bookmark"
            case .downloads: return "arrow.down.circle"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarRail

            Rectangle()
                .fill(SettingsLayout.cardBorder)
                .frame(width: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !trimmedSidebarSearch.isEmpty {
                        searchResultsSection
                    } else {
                        sectionContent
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 48)
                .frame(maxWidth: SettingsLayout.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .id(trimmedSidebarSearch.isEmpty ? selectedSection.rawValue : "settings-search")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SettingsLayout.canvasBackground)
        }
        .background(SettingsLayout.canvasBackground)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .general:
            generalSection
        case .appearance:
            appearanceSection
        case .search:
            searchSection
        case .spaces:
            spacesSection
        case .shortcuts:
            shortcutsSection
        case .agent:
            agentSection
        case .extensions:
            extensionsSection
        case .privacy:
            privacySection
        case .passwords:
            passwordsSection
        case .history:
            historySection
        case .bookmarks:
            bookmarksSection
        case .downloads:
            downloadsSection
        case .about:
            aboutSection
        }
    }

    // MARK: - Sidebar Rail

    private var trimmedSidebarSearch: String {
        sidebarSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingSections: [Section] {
        let query = trimmedSidebarSearch.lowercased()
        guard !query.isEmpty else { return Section.allCases }
        let hitSections = Set(matchingSearchItems.map(\.section))
        return Section.allCases.filter {
            $0.rawValue.lowercased().contains(query) || hitSections.contains($0)
        }
    }

    private var sidebarRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            sidebarSearchField
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    sidebarGroupView(.core)

                    sidebarSeparator

                    sidebarGroupView(.data)
                }
                .padding(.horizontal, 12)
            }

            Spacer(minLength: 10)

            sidebarSeparator
                .padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 5) {
                sidebarGroupView(.footer)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
        .frame(width: SettingsLayout.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(SettingsLayout.sidebarBackground)
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.muted)

            TextField("Search", text: $sidebarSearchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
                .onExitCommand {
                    sidebarSearchQuery = ""
                }

            if !sidebarSearchQuery.isEmpty {
                Button(action: { sidebarSearchQuery = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func sidebarGroupView(_ group: SectionGroup) -> some View {
        let items = matchingSections.filter { $0.group == group }
        ForEach(items) { section in
            SidebarCategoryButton(
                section: section,
                isSelected: trimmedSidebarSearch.isEmpty && selectedSection == section,
                reduceMotion: reduceMotion
            ) {
                sidebarSearchQuery = ""
                selectedSection = section
            }
        }
    }

    private var sidebarSeparator: some View {
        Rectangle()
            .fill(SettingsLayout.cardBorder)
            .frame(height: 1)
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
    }

    // MARK: - Search Results Canvas

    private var matchingSearchItems: [SettingsSearchItem] {
        let query = trimmedSidebarSearch.lowercased()
        guard !query.isEmpty else { return [] }
        return Self.searchIndex.filter { item in
            item.title.lowercased().contains(query)
                || item.subtitle.lowercased().contains(query)
                || item.section.rawValue.lowercased().contains(query)
                || item.keywords.contains(where: { $0.lowercased().contains(query) })
        }
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSectionHeader(
                title: "Search Results",
                subtitle: "Settings matching \"\(trimmedSidebarSearch)\""
            )

            if matchingSearchItems.isEmpty {
                card(title: "No Matches") {
                    SettingsRow(
                        title: "No settings matched \"\(trimmedSidebarSearch)\"",
                        subtitle: "Try searching for default browser, reader, search engine, shortcuts, privacy, or updates.",
                        icon: "magnifyingglass"
                    ) {
                        Button("Clear") {
                            sidebarSearchQuery = ""
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                    }
                }
            } else {
                card(title: "Matching Settings (\(matchingSearchItems.count))") {
                    VStack(spacing: 0) {
                        ForEach(Array(matchingSearchItems.enumerated()), id: \.element.id) { index, item in
                            Button {
                                sidebarSearchQuery = ""
                                selectedSection = item.section
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: item.section.icon)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(Theme.muted)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Theme.ink)
                                        Text("\(item.section.rawValue) · \(item.subtitle)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Theme.muted)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.faint)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .frame(minHeight: SettingsLayout.rowMinHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < matchingSearchItems.count - 1 {
                                SettingsDivider()
                            }
                        }
                    }
                }
            }
        }
    }

    static let searchIndex: [SettingsSearchItem] = [
        SettingsSearchItem(id: "gen-downloads", title: "Download Location", subtitle: "View and open your downloads folder", section: .general, keywords: ["download", "folder", "files", "path"]),
        SettingsSearchItem(id: "gen-import", title: "Import from Arc & Bookmarks", subtitle: "Bring over spaces, pins, and bookmarks", section: .general, keywords: ["arc", "chrome", "safari", "import", "bookmarks"]),
        SettingsSearchItem(id: "gen-updates", title: "Software Updates", subtitle: "Automatic updates and version checks", section: .general, keywords: ["update", "version", "install", "relaunch"]),
        SettingsSearchItem(id: "app-sidebar", title: "Sidebar Width & Collapse", subtitle: "Adjust width or toggle compact mode", section: .appearance, keywords: ["sidebar", "width", "collapse", "appearance", "ui"]),
        SettingsSearchItem(id: "app-backdrop", title: "Empty Tab Backdrop", subtitle: "Solid theme or custom image / GIF", section: .appearance, keywords: ["wallpaper", "backdrop", "background", "gif", "theme"]),
        SettingsSearchItem(id: "src-engine", title: "Default Search Engine", subtitle: "DuckDuckGo, Google, Kagi, or Bing", section: .search, keywords: ["search", "duckduckgo", "google", "kagi", "bing", "omnibox"]),
        SettingsSearchItem(id: "src-suggestions", title: "Search Suggestions", subtitle: "Autocomplete suggestions in the command bar", section: .search, keywords: ["autocomplete", "suggestions", "omnibox"]),
        SettingsSearchItem(id: "spc-manage", title: "Manage Spaces", subtitle: "Customize icons, colors, cookie sharing, or remove spaces", section: .spaces, keywords: ["space", "profile", "cookies", "color", "icon"]),
        SettingsSearchItem(id: "key-shortcuts", title: "Keyboard Shortcuts", subtitle: "Tabs, navigation, splits, spaces, and tools", section: .shortcuts, keywords: ["shortcut", "keybinding", "hotkey", "command", "tab", "split"]),
        SettingsSearchItem(id: "agt-models", title: "Agent Model & API Keys", subtitle: "Configure LLM provider and model for Autopilot", section: .agent, keywords: ["agent", "ai", "llm", "model", "api", "autopilot"]),
        SettingsSearchItem(id: "ext-store", title: "Chrome & Web Extensions", subtitle: "Install from Chrome Web Store or unpacked folder", section: .extensions, keywords: ["extension", "chrome", "web store", "crx", "unpacked"]),
        SettingsSearchItem(id: "prv-blocker", title: "Content Blocker", subtitle: "Native tracker and ad blocking in WebKit", section: .privacy, keywords: ["privacy", "adblock", "tracker", "content blocker", "rules"]),
        SettingsSearchItem(id: "prv-zapper", title: "Element Zapper Rules", subtitle: "Per-site hidden elements and reset", section: .privacy, keywords: ["zapper", "hide", "selector", "element"]),
        SettingsSearchItem(id: "prv-socket", title: "Local Agent Server & Socket", subtitle: "Automation port, domain policy, and Unix socket", section: .privacy, keywords: ["server", "socket", "automation", "policy", "security"]),
        SettingsSearchItem(id: "pwd-vault", title: "Saved Passwords", subtitle: "macOS Keychain credentials & autofill", section: .passwords, keywords: ["password", "keychain", "credential", "login", "autofill"]),
        SettingsSearchItem(id: "hst-browse", title: "Browsing History", subtitle: "Search or clear visited pages", section: .history, keywords: ["history", "visited", "clear", "recent"]),
        SettingsSearchItem(id: "bmk-saved", title: "Saved Bookmarks", subtitle: "Manage saved pages and import bookmarks", section: .bookmarks, keywords: ["bookmark", "favorite", "saved"]),
        SettingsSearchItem(id: "dwn-list", title: "Downloads", subtitle: "Recent downloaded files and folder shortcut", section: .downloads, keywords: ["download", "file", "finder"]),
        SettingsSearchItem(id: "abt-dino", title: "About Dino", subtitle: "Version, build number, updates, and project links", section: .about, keywords: ["about", "version", "build", "webkit", "github", "license"])
    ]

    // MARK: - Shared Card & Header Chrome

    func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.ink.opacity(0.84))
                    .padding(.leading, 2)
            }

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SettingsLayout.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(SettingsLayout.cardBorder, lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    func header(title: String, subtitle: String) -> some View {
        SettingsSectionHeader(title: title, subtitle: subtitle)
    }
}

// MARK: - Sidebar Category Button

private struct SidebarCategoryButton: View {
    let section: SettingsView.Section
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: section.icon)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Theme.muted)
                    .frame(width: 18, alignment: .center)

                Text(section.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Theme.ink.opacity(0.9))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(backgroundColor)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(SidebarRowPressStyle(reduceMotion: reduceMotion))
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
    }

    private var backgroundColor: Color {
        if isSelected {
            return Color.accentColor
        }
        if isHovering {
            return Color.white.opacity(0.06)
        }
        return Color.clear
    }
}

private struct SidebarRowPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
