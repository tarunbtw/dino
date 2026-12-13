//
//  SettingsView+Search.swift
//  dino
//

import SwiftUI

extension SettingsView {
    var searchSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            header(title: "Search", subtitle: "")

            // Default engine & suggestions
            card(title: "Default Search Engine") {
                VStack(spacing: 0) {
                    SettingsRow(
                        title: "Search Engine",
                        subtitle: "Used when searching from the address bar or new tab command bar.",
                        icon: "magnifyingglass"
                    ) {
                        Picker("", selection: $settings.searchEngine) {
                            ForEach(searchEngines, id: \.id) { engine in
                                Text(engine.label).tag(engine.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 195)
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: "Search Suggestions",
                        subtitle: "Show live autocomplete suggestions as you type queries.",
                        icon: "text.magnifyingglass"
                    ) {
                        Toggle("", isOn: $settings.searchSuggestions)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}
