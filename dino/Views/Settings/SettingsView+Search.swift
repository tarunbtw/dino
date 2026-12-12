//
//  SettingsView+Search.swift
//  dino
//
//  Zen-styled Search pane matching zen-settings `Search`:
//  Default search engine picker, search suggestions toggle & engine keyword list.
//

import SwiftUI

extension SettingsView {
    private static let engineMeta: [(id: String, name: String, keyword: String, icon: String)] = [
        ("google", "Google", "@google", "g.circle"),
        ("duckduckgo", "DuckDuckGo", "@duckduckgo", "shield.lefthalf.filled"),
        ("bing", "Bing", "@bing", "b.circle"),
        ("kagi", "Kagi", "@kagi", "sparkle.magnifyingglass")
    ]

    var searchSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            zenGroup(title: "") {
                zenRow(title: "Default search engine") {
                    Menu {
                        ForEach(searchEngines, id: \.id) { engine in
                            Button {
                                settings.searchEngine = engine.id
                            } label: {
                                if settings.searchEngine == engine.id {
                                    Label(engine.label, systemImage: "checkmark")
                                } else {
                                    Text(engine.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(settings.searchEngineLabel)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.settingsButtonBg)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                zenDivider()

                zenRow(
                    title: "Show search suggestions",
                    subtitle: "Show privacy-preserving suggestions while typing in the Omnibox"
                ) {
                    Toggle("", isOn: $settings.searchSuggestions)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            zenGroup(title: "Search Engines") {
                ForEach(Array(Self.engineMeta.enumerated()), id: \.element.id) { index, engine in
                    if index > 0 {
                        zenDivider()
                    }
                    let isDefault = settings.searchEngine == engine.id

                    HStack(spacing: 12) {
                        Image(systemName: engine.icon)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(isDefault ? Color.accentColor : Theme.muted)
                            .frame(width: 22)

                        Text(engine.name)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)

                        Spacer()

                        Text(engine.keyword)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.muted)

                        ZenSettingsPillButton(
                            title: isDefault ? "Default" : "Set Default",
                            isPrimary: false,
                            isDisabled: isDefault
                        ) {
                            settings.searchEngine = engine.id
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                }
            }
        }
    }
}
