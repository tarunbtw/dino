//
//  SettingsView.swift
//  dino
//
//  Zen-styled two-column in-browser settings window (dino://settings)
//  with vibrant left navigation rail, live section filtering, and crisp cards.
//

import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: SettingsStore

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

    let searchEngines: [(id: String, label: String)] = [
        ("duckduckgo", "DuckDuckGo (Privacy)"),
        ("google", "Google"),
        ("bing", "Bing"),
        ("kagi", "Kagi")
    ]

    enum Section: String, CaseIterable, Identifiable {
        case general = "General"
        case spaces = "Spaces"
        case passwords = "Passwords"
        case agent = "Agent"
        case history = "History"
        case bookmarks = "Bookmarks"
        case downloads = "Downloads"
        case extensions = "Extensions"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .spaces: return "square.stack"
            case .passwords: return "key.fill"
            case .agent: return "cpu"
            case .history: return "clock.arrow.circlepath"
            case .bookmarks: return "bookmark"
            case .downloads: return "arrow.down.circle"
            case .extensions: return "puzzlepiece.extension"
            }
        }

        var searchKeywords: String {
            switch self {
            case .general:
                return "general appearance dark light system theme sidebar compact collapsed expanded layout traffic lights backdrop search engine updates arc import"
            case .spaces:
                return "spaces workspaces containers cookies icon gradient colors grain opacity atmosphere"
            case .passwords:
                return "passwords autofill keychain credentials vault"
            case .agent:
                return "agent mcp cdp socket cli automation skill headless developer"
            case .history:
                return "history visits clear recent pages"
            case .bookmarks:
                return "bookmarks pins favorites links"
            case .downloads:
                return "downloads folder quarantine files"
            case .extensions:
                return "extensions chrome web store mv3 crx popup"
            }
        }
    }

    private var filteredSections: [Section] {
        let query = sectionFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Section.allCases }
        return Section.allCases.filter {
            $0.rawValue.lowercased().contains(query) || $0.searchKeywords.contains(query)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarRail
                .frame(width: 212)
                .background {
                    ZenVisualEffectView(material: .sidebar, blendingMode: .withinWindow)
                        .overlay(Theme.chromeFill.opacity(0.35))
                }

            Rectangle()
                .fill(Theme.border)
                .frame(width: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch selectedSection {
                    case .general:
                        generalSection
                    case .spaces:
                        spacesSection
                    case .passwords:
                        passwordsSection
                    case .agent:
                        agentSection
                    case .history:
                        historySection
                    case .bookmarks:
                        bookmarksSection
                    case .downloads:
                        downloadsSection
                    case .extensions:
                        extensionsSection
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 32)
                .frame(maxWidth: 720, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: sectionFilter) { _, newValue in
            let q = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty, !filteredSections.contains(selectedSection), let first = filteredSections.first {
                selectedSection = first
            }
        }
    }

    private var sidebarRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(Theme.font(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16)
                .padding(.top, 22)
                .padding(.bottom, 12)

            // Search Settings Field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)

                TextField("Search settings…", text: $sectionFilter)
                    .textFieldStyle(.plain)
                    .font(Theme.font(size: 12))
                    .foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("dino.settings.search")

                if !sectionFilter.isEmpty {
                    Button {
                        sectionFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.chromeFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 3) {
                    if filteredSections.isEmpty {
                        Text("No matching sections")
                            .font(Theme.font(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(filteredSections) { section in
                            let isSelected = selectedSection == section
                            Button {
                                withAnimation(Theme.Motion.hover) {
                                    selectedSection = section
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: section.icon)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(isSelected ? Theme.accent : Theme.muted)
                                        .frame(width: 18)

                                    Text(section.rawValue)
                                        .font(Theme.font(size: 13, weight: isSelected ? .semibold : .regular))

                                    Spacer()
                                }
                                .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? Theme.accent.opacity(0.16) : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSelected ? Theme.accent.opacity(0.32) : Color.clear, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(ZenPressableButtonStyle())
                            .padding(.horizontal, 10)
                            .accessibilityIdentifier("dino.settings.section.\(section.rawValue.lowercased())")
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack {
                Text("dino://settings")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.71")")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(Theme.font(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.panelTitleFont)
                .foregroundStyle(Theme.ink)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.font(size: 13))
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}
