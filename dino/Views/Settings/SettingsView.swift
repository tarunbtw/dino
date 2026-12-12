//
//  SettingsView.swift
//  dino
//
//  Zen-styled macOS Settings window matching zen-settings-window:
//  208pt vibrant left rail, #0A84FF active row selection, and 1px-divided grouped cards.
//

import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore
    var focusSearchTrigger: Int = 0

    var selectedSection: Section {
        get { Section(rawValue: settings.activeSection) ?? .general }
        nonmutating set { settings.activeSection = newValue.rawValue }
    }

    @ObservedObject var updater = Updater.shared
    @ObservedObject var extensionManager = ExtensionManager.shared
    @ObservedObject var historyStore = HistoryStore.shared
    @ObservedObject var downloadManager = DownloadManager.shared
    @State var historySearchQuery: String = ""
    @State var showingClearHistoryAlert: Bool = false
    @State var webStoreInput: String = ""
    @State var extensionErrorMessage: String? = nil
    @State var isInstallingExtension: Bool = false

    @State private var sectionFilter: String = ""
    @FocusState private var isSearchFocused: Bool

    let searchEngines: [(id: String, label: String)] = [
        ("duckduckgo", "DuckDuckGo"),
        ("google", "Google"),
        ("bing", "Bing"),
        ("kagi", "Kagi")
    ]

    enum Section: String, CaseIterable, Identifiable {
        case general = "General"
        case appearance = "Appearance"
        case spaces = "Spaces"
        case search = "Search"
        case agent = "Agent"
        case passwords = "Passwords"
        case bookmarks = "Bookmarks"
        case downloads = "Downloads"
        case history = "History"
        case extensions = "Extensions"

        var id: String { rawValue }

        static let primarySections: [Section] = [.general, .appearance, .spaces, .search, .agent]
        static let secondarySections: [Section] = [.passwords, .bookmarks, .downloads, .history, .extensions]

        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintpalette"
            case .spaces: return "square.stack"
            case .search: return "magnifyingglass"
            case .agent: return "cpu"
            case .passwords: return "key"
            case .bookmarks: return "bookmark"
            case .downloads: return "arrow.down.circle"
            case .history: return "clock"
            case .extensions: return "puzzlepiece.extension"
            }
        }

        var searchKeywords: String {
            switch self {
            case .general:
                return "general updates brew check automatically downloads folder import arc chrome safari html"
            case .appearance:
                return "appearance dark light system theme layout expanded collapsed compact sidebar right new tab monochrome traffic lights dim inactive backdrop"
            case .spaces:
                return "spaces workspaces containers cookies icon gradient opacity grain atmosphere tint"
            case .search:
                return "search engine google duckduckgo bing kagi suggestions omnibox keyword"
            case .agent:
                return "agent model provider api key vault encrypt ollama anthropic openai gemini"
            case .passwords:
                return "passwords autofill keychain credentials vault"
            case .bookmarks:
                return "bookmarks pins favorites links import"
            case .downloads:
                return "downloads folder files clear"
            case .history:
                return "history visits clear recent pages"
            case .extensions:
                return "extensions chrome web store mv3 crx unpacked developer"
            }
        }
    }

    private func matchesSearch(_ section: Section) -> Bool {
        let q = sectionFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return section.rawValue.lowercased().contains(q) || section.searchKeywords.contains(q)
    }

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "Version \(ver)"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarRail
                .frame(width: 208)
                .background {
                    ZenVisualEffectView(material: .sidebar, blendingMode: .withinWindow)
                        .overlay(Theme.settingsSidebarTint)
                }

            Rectangle()
                .fill(Theme.settingsDivider)
                .frame(width: 1)

            VStack(spacing: 0) {
                HStack {
                    Text(selectedSection.rawValue)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .frame(height: 50)

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch selectedSection {
                        case .general:
                            generalSection
                        case .appearance:
                            appearanceSection
                        case .spaces:
                            spacesSection
                        case .search:
                            searchSection
                        case .agent:
                            agentSection
                        case .passwords:
                            passwordsSection
                        case .bookmarks:
                            bookmarksSection
                        case .downloads:
                            downloadsSection
                        case .history:
                            historySection
                        case .extensions:
                            extensionsSection
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.settingsBg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: focusSearchTrigger) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: sectionFilter) { _, newValue in
            let q = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty, !matchesSearch(selectedSection),
               let firstMatch = Section.allCases.first(where: { matchesSearch($0) }) {
                selectedSection = firstMatch
            }
        }
    }

    private var sidebarRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Space below macOS window traffic lights (`--zen-space-50` style)
            Color.clear.frame(height: 46)

            // Search box (`#zen-settings-filter-box`)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.muted)

                TextField("Search", text: $sectionFilter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                    .focused($isSearchFocused)
                    .accessibilityIdentifier("dino.settings.search")

                if !sectionFilter.isEmpty {
                    Button {
                        sectionFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.settingsButtonBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSearchFocused ? Color.accentColor.opacity(0.85) : Theme.settingsDivider, lineWidth: isSearchFocused ? 1.5 : 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Section.primarySections) { section in
                        sidebarCategoryRow(section)
                    }

                    Rectangle()
                        .fill(Theme.settingsDivider)
                        .frame(height: 1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)

                    ForEach(Section.secondarySections) { section in
                        sidebarCategoryRow(section)
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 8)

            Text(appVersionLabel)
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
        }
    }

    @ViewBuilder
    private func sidebarCategoryRow(_ section: Section) -> some View {
        let isSelected = selectedSection == section
        let isMatch = matchesSearch(section)
        let isFiltering = !sectionFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if !isFiltering || isMatch {
            Button {
                selectedSection = section
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: section.icon)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(isSelected ? Color.white : Theme.muted)
                        .frame(width: 17, alignment: .center)

                    Text(section.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Color.white : Theme.ink)

                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(ZenSettingsNavButtonStyle(isSelected: isSelected))
            .accessibilityIdentifier("dino.settings.section.\(section.rawValue.lowercased())")
        }
    }

    // MARK: - Zen Grouped Card Helpers

    func zenGroup<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        ZenSettingsGroup(title: title, content: content)
    }

    func zenRow<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        ZenSettingsRow(title: title, subtitle: subtitle, trailing: trailing)
    }

    func zenDivider() -> some View {
        ZenSettingsDivider()
    }

    // Compatibility alias for section header spacing
    func header(title: String, subtitle: String) -> some View {
        EmptyView()
    }

    func card<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        ZenSettingsGroup(title: title, content: content)
    }
}

struct ZenSettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.ink.opacity(0.84))
                    .padding(.horizontal, 2)
            }

            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Theme.settingsCardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Theme.settingsDivider, lineWidth: 1)
            )
        }
    }
}

struct ZenSettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
    }
}

struct ZenSettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.settingsDivider)
            .frame(height: 1)
            .padding(.horizontal, 12)
    }
}

private struct ZenSettingsNavButtonStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(!isSelected && isHovered ? Theme.chromeFill : Color.clear)
            )
            .onHover { isHovered = $0 }
    }
}

struct ZenSettingsPillButton: View {
    let title: String
    var isPrimary: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isPrimary ? Color.white : Theme.ink)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isPrimary
                            ? Color.accentColor.opacity(isHovered ? 0.9 : 1.0)
                            : (isHovered ? Theme.chromeHover : Theme.settingsButtonBg)
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }
}
