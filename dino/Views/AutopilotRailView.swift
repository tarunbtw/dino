//
//  AutopilotRailView.swift
//  dino
//

import AppKit
import SwiftUI

struct AutopilotRailView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject private var runtime = DinoAgentRuntime.shared
    @ObservedObject private var vault = DinoModelVault.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var instructionInput: String = ""
    @State private var hitlInput: String = ""
    @FocusState private var isComposerFocused: Bool

    private static let alertCoral = Color(hex: 0xF28B82)
    private static let cardFill = Color(hex: 0x1D1D1F)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(spacing: 0) {
            topHeaderBar

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)

            if runtime.messages.isEmpty && !runtime.status.isRunning {
                restingCanvasState
            } else {
                conversationFeedView
            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)

            bottomComposerBar
        }
        .frame(width: 316, height: 376)
        .background(shape.fill(Self.cardFill.opacity(0.98)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.45), radius: 24, y: 10)
        .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isComposerFocused = true
            }
        }
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 6) {
            Menu {
                Button(action: { runtime.newSession() }) {
                    Label("New Chat", systemImage: "plus")
                }

                if !runtime.sessions.isEmpty {
                    Divider()
                    ForEach(runtime.sessions) { session in
                        Button(action: { runtime.selectSession(session) }) {
                            HStack {
                                Text(session.title)
                                if runtime.activeSessionId == session.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }

                    Divider()
                    Button(role: .destructive, action: {
                        if let activeId = runtime.activeSessionId {
                            runtime.deleteSession(id: activeId)
                        } else {
                            runtime.clearSession()
                        }
                    }) {
                        Label("Delete Chat", systemImage: "trash")
                    }

                    Button(role: .destructive, action: {
                        runtime.clearAllSessions()
                    }) {
                        Label("Clear All", systemImage: "trash.fill")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(currentSessionLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Chats")

            Spacer()

            headerIconButton(icon: "gearshape", help: "Agent Settings") {
                store.openSettings(section: "Agent")
            }

            headerIconButton(icon: "minus", help: "Minimize") {
                withAnimation(reduceMotion ? nil : Theme.glide) {
                    store.isAutopilotMinimized = true
                }
            }

            headerIconButton(icon: "xmark", help: "Close (⌘⇧A)") {
                withAnimation(reduceMotion ? nil : Theme.glide) {
                    store.isAutopilotRailVisible = false
                    store.isAutopilotMinimized = false
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func headerIconButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        AutopilotHeaderIconButton(icon: icon, help: help, reduceMotion: reduceMotion, action: action)
    }

    private var currentSessionLabel: String {
        if let id = runtime.activeSessionId,
           let session = runtime.sessions.first(where: { $0.id == id }) {
            return session.title.isEmpty ? "Chat" : String(session.title.prefix(16))
        }
        return "New chat"
    }

    // MARK: - Resting State

    private var restingCanvasState: some View {
        VStack(spacing: 10) {
            Spacer()

            VStack(spacing: 5) {
                Text("Agent")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink)

                Text("\(vault.activeProvider.displayName) · \(vault.selectedModel)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 20)

                if vault.activeProvider.requiresAPIKey && !vault.hasKey(for: vault.activeProvider) {
                    Button {
                        store.openSettings(section: "Agent")
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Self.alertCoral)
                                .frame(width: 5, height: 5)
                            Text(vault.isLocked ? "Unlock API vault" : "Add \(vault.activeProvider.displayName) key")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Self.alertCoral)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Self.alertCoral.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Conversation Feed

    private enum FeedItem: Identifiable {
        case user(AgentChatMessage)
        case actionGroup(id: UUID, actions: [AgentChatMessage])
        case agent(AgentChatMessage)
        case error(AgentChatMessage)

        var id: UUID {
            switch self {
            case .user(let m): return m.id
            case .actionGroup(let id, _): return id
            case .agent(let m): return m.id
            case .error(let m): return m.id
            }
        }
    }

    private var groupedFeedItems: [FeedItem] {
        var items: [FeedItem] = []
        var pendingActions: [AgentChatMessage] = []
        var groupID: UUID? = nil

        for message in runtime.messages {
            if message.sender == .action {
                if pendingActions.isEmpty {
                    groupID = message.id
                }
                pendingActions.append(message)
            } else {
                if !pendingActions.isEmpty, let gid = groupID {
                    items.append(.actionGroup(id: gid, actions: pendingActions))
                    pendingActions.removeAll()
                    groupID = nil
                }
                switch message.sender {
                case .user: items.append(.user(message))
                case .agent: items.append(.agent(message))
                case .error: items.append(.error(message))
                case .action: break
                }
            }
        }

        if !pendingActions.isEmpty, let gid = groupID {
            items.append(.actionGroup(id: gid, actions: pendingActions))
        }

        return items
    }

    private var conversationFeedView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(groupedFeedItems) { item in
                        switch item {
                        case .user(let message):
                            userChatBubble(message: message)
                                .id(message.id)
                        case .actionGroup(let id, let actions):
                            CollapsibleStepGroupView(
                                actions: actions,
                                isRunning: runtime.status.isRunning && runtime.messages.last?.sender == .action,
                                reduceMotion: reduceMotion
                            )
                            .id(id)
                        case .agent(let message):
                            agentChatBubble(message: message)
                                .id(message.id)
                        case .error(let message):
                            errorChatBubble(message: message)
                                .id(message.id)
                        }
                    }

                    if runtime.status.isRunning && (runtime.messages.last?.sender != .action) {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(runtime.stepCount > 0 ? "Working (step \(runtime.stepCount))…" : "Working…")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                        .id("thinking_indicator")
                    }

                    if case .waitingHITL(let reason, let question) = runtime.status {
                        hitlInterventionCard(reason: reason, question: question)
                            .id("hitl_card")
                    }
                }
                .padding(12)
            }
            .onChange(of: runtime.messages.count) { _, _ in
                if let last = runtime.messages.last {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func userChatBubble(message: AgentChatMessage) -> some View {
        HStack(alignment: .top) {
            Spacer(minLength: 36)

            Text(message.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                )
                .textSelection(.enabled)
        }
    }

    private func agentChatBubble(message: AgentChatMessage) -> some View {
        Text(message.text)
            .font(.system(size: 12.5))
            .foregroundStyle(Theme.ink.opacity(0.95))
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
    }

    private func errorChatBubble(message: AgentChatMessage) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(Self.alertCoral)
                .padding(.top, 2)

            Text(message.text)
                .font(.system(size: 11.5))
                .foregroundStyle(Self.alertCoral)

            Spacer()
        }
        .padding(8)
        .background(Self.alertCoral.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Self.alertCoral.opacity(0.25), lineWidth: 0.75)
        )
    }

    // MARK: - HITL Card

    private func hitlInterventionCard(reason: String, question: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Self.alertCoral)
                Text("Confirmation Required")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Self.alertCoral)
            }

            Text(question ?? reason)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.ink)

            if question != nil {
                HStack(spacing: 6) {
                    TextField("Response…", text: $hitlInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink)
                        .padding(6)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit { submitHITL() }

                    Button("Send") { submitHITL() }
                        .buttonStyle(SettingsActionButtonStyle(prominent: true))
                }
            } else {
                HStack(spacing: 8) {
                    Button("Approve") { runtime.resolveHITL() }
                        .buttonStyle(SettingsActionButtonStyle(prominent: true))

                    Button("Cancel") { runtime.abort() }
                        .buttonStyle(SettingsActionButtonStyle())
                }
            }
        }
        .padding(10)
        .background(Self.alertCoral.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Self.alertCoral.opacity(0.3), lineWidth: 0.75)
        )
    }

    private func submitHITL() {
        let text = hitlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        hitlInput = ""
        runtime.resolveHITL(with: text.isEmpty ? nil : text)
    }

    // MARK: - Bottom Composer Bar

    private var bottomComposerBar: some View {
        HStack(spacing: 8) {
            TextField("Ask…", text: $instructionInput)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink)
                .focused($isComposerFocused)
                .disabled(runtime.status.isRunning)
                .onSubmit {
                    submitInstruction()
                }

            if runtime.status.isRunning {
                Button(action: { runtime.abort() }) {
                    ZStack {
                        Circle()
                            .fill(Self.alertCoral)
                            .frame(width: 22, height: 22)

                        Image(systemName: "stop.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Self.cardFill)
                    }
                }
                .buttonStyle(.plain)
                .help("Stop")
            } else {
                let canSend = !instructionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: { submitInstruction() }) {
                    ZStack {
                        Circle()
                            .fill(canSend ? Color.accentColor : Color.white.opacity(0.12))
                            .frame(width: 22, height: 22)

                        Image(systemName: "arrow.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : Theme.muted)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Send")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Mission Dispatch

    private func submitInstruction(_ customText: String? = nil) {
        let text = (customText ?? instructionInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let tab: Tab
        if let active = store.activeTab {
            tab = active
        } else {
            tab = store.newTab(url: nil, select: true)
        }

        if vault.activeProvider.requiresAPIKey && !vault.hasKey(for: vault.activeProvider) {
            runtime.messages.append(AgentChatMessage(sender: .error, text: vault.isLocked ? "Unlock API vault in Settings → Agent." : "Add \(vault.activeProvider.displayName) API key in Settings → Agent."))
            return
        }

        instructionInput = ""
        runtime.startTask(goal: text, tab: tab, store: store)
    }
}

// MARK: - Header Icon Button

private struct AutopilotHeaderIconButton: View {
    let icon: String
    let help: String
    let reduceMotion: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? Theme.ink : Theme.muted)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovered ? Color.white.opacity(0.10) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(IconPressStyle(reduceMotion: reduceMotion))
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .help(help)
    }
}

private struct IconPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Collapsible Step Group

struct CollapsibleStepGroupView: View {
    let actions: [AgentChatMessage]
    let isRunning: Bool
    var reduceMotion: Bool = false
    @State private var isExpanded: Bool = false
    @State private var isHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            }) {
                HStack(spacing: 6) {
                    if isRunning {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }

                    let stepLabel = actions.count == 1 ? "1 action" : "\(actions.count) actions"
                    Text(isRunning ? "Working…" : stepLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isHovered ? Theme.ink.opacity(0.85) : Theme.muted)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.faint)

                    Spacer()
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(index + 1).")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.faint)
                                .frame(width: 14, alignment: .trailing)

                            Text(action.text)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 18)
                .padding(.bottom, 4)
            }
        }
    }
}

// MARK: - Minimized Floating Corner Button

struct AutopilotMinimizedButton: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject private var runtime = DinoAgentRuntime.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: {
            withAnimation(reduceMotion ? nil : Theme.glide) {
                store.isAutopilotMinimized = false
            }
        }) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(isHovered ? Color(hex: 0x262629) : Color(hex: 0x1D1D1F))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(isHovered ? 0.18 : 0.11), lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(0.4), radius: 10, y: 4)

                Image(systemName: "cpu")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(runtime.status.isRunning ? Color.accentColor : Theme.ink)
                    .frame(width: 34, height: 34)

                if runtime.status.isRunning {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .overlay(
                            Circle()
                                .stroke(Color(hex: 0x1D1D1F), lineWidth: 1.5)
                        )
                }
            }
        }
        .buttonStyle(IconPressStyle(reduceMotion: reduceMotion))
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .help(runtime.status.isRunning ? "Agent running (Step \(runtime.stepCount))" : "Agent (⌘⇧A)")
    }
}
