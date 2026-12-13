//
//  DinoAgentRuntime.swift
//  dino
//
//  Created for Dino Browser.
//  In-app autonomous ReAct agent runtime.
//  Orchestrates Goal -> Perception -> LLM -> Safety Gate -> Action -> Settle -> Verify.
//  Zero external dependencies.
//

import Foundation
import SwiftUI
import AppKit
import Combine
import WebKit

enum AgentRuntimeStatus: Equatable {
    case idle
    case running(goal: String, step: Int)
    case paused(reason: String)
    case waitingHITL(reason: String, question: String?)
    case completed(summary: String)
    case failed(error: String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

struct AgentStepLog: Identifiable, Hashable {
    let id = UUID()
    let timestamp = Date()
    let stepNumber: Int
    let thought: String
    let actionDescription: String
    let isSuccess: Bool
}

struct AgentChatMessage: Identifiable, Hashable {
    enum Sender {
        case user
        case agent
        case action
        case error
    }

    let id = UUID()
    let timestamp = Date()
    let sender: Sender
    let text: String
    var details: String? = nil
}

struct AgentChatSession: Identifiable, Hashable {
    let id: UUID
    var title: String
    let createdAt: Date
    var messages: [AgentChatMessage]
    var stepLogs: [AgentStepLog]
}

@MainActor
final class DinoAgentRuntime: ObservableObject {
    static let shared = DinoAgentRuntime()

    @Published var status: AgentRuntimeStatus = .idle
    @Published var currentThought: String = ""
    @Published var stepLogs: [AgentStepLog] = []
    @Published var messages: [AgentChatMessage] = []
    @Published var sessions: [AgentChatSession] = []
    @Published var activeSessionId: UUID? = nil
    @Published var activeGoal: String = ""
    @Published var stepCount: Int = 0

    private var activeTask: Task<Void, Never>? = nil
    private var history: [[String: Any]] = []
    private weak var currentTab: Tab? = nil
    private weak var browserStore: BrowserStore? = nil
    private let maxSteps = 25
    private var lastActionSignature: String = ""
    private var repeatActionCount: Int = 0
    private var consecutiveScrollCount: Int = 0

    private init() {}

    // MARK: - Mission Lifecycle

    func startTask(goal: String, tab: Tab, store: BrowserStore? = nil) {
        guard !status.isRunning else { return }
        let cleanGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanGoal.isEmpty else { return }

        self.browserStore = store

        if let id = activeSessionId, let idx = sessions.firstIndex(where: { $0.id == id }) {
            if sessions[idx].messages.isEmpty {
                sessions[idx].title = String(cleanGoal.prefix(28))
            }
        } else {
            let initialTitle = String(cleanGoal.prefix(28))
            let session = AgentChatSession(id: UUID(), title: initialTitle, createdAt: Date(), messages: [], stepLogs: [])
            sessions.insert(session, at: 0)
            activeSessionId = session.id
        }

        self.activeGoal = cleanGoal
        self.currentTab = tab
        self.stepCount = 0
        self.stepLogs = []
        self.history = []
        self.lastActionSignature = ""
        self.repeatActionCount = 0
        self.consecutiveScrollCount = 0
        let userMsg = AgentChatMessage(sender: .user, text: cleanGoal)
        self.messages.append(userMsg)
        self.syncCurrentSession()

        self.currentThought = "Analyzing page context and user goal..."
        self.status = .running(goal: cleanGoal, step: 0)

        tab.isAgentDriving = true

        activeTask = Task { [weak self] in
            await self?.runReActLoop(goal: cleanGoal, tab: tab)
        }
    }

    func newSession() {
        syncCurrentSession()
        abort()
        messages.removeAll()
        stepLogs.removeAll()
        history.removeAll()
        activeGoal = ""
        activeSessionId = nil
    }

    func clearSession() {
        newSession()
    }

    func selectSession(_ session: AgentChatSession) {
        guard session.id != activeSessionId else { return }
        syncCurrentSession()
        abort()
        activeSessionId = session.id
        messages = session.messages
        stepLogs = session.stepLogs
        activeGoal = session.messages.first(where: { $0.sender == .user })?.text ?? ""
        history.removeAll()
    }

    func deleteSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        if activeSessionId == id {
            newSession()
        }
    }

    func clearAllSessions() {
        abort()
        sessions.removeAll()
        messages.removeAll()
        stepLogs.removeAll()
        history.removeAll()
        activeGoal = ""
        activeSessionId = nil
    }

    func syncCurrentSession() {
        guard let id = activeSessionId, let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].messages = messages
        sessions[idx].stepLogs = stepLogs
    }

    func pause() {
        guard case .running = status else { return }
        activeTask?.cancel()
        activeTask = nil
        status = .paused(reason: "Paused by user")
        currentThought = "Execution paused."
        currentTab?.isAgentDriving = false
    }

    func resume() {
        guard case .paused = status, let tab = currentTab, !activeGoal.isEmpty else { return }
        status = .running(goal: activeGoal, step: stepCount)
        tab.isAgentDriving = true
        activeTask = Task { [weak self] in
            await self?.runReActLoop(goal: self?.activeGoal ?? "", tab: tab)
        }
    }

    func abort() {
        activeTask?.cancel()
        activeTask = nil
        currentTab?.isAgentDriving = false
        if let tab = currentTab {
            Task {
                _ = try? await tab.webView.evaluateJavaScript("if (window.__dino && window.__dino.hideVirtualCursor) window.__dino.hideVirtualCursor();")
            }
        }
        status = .idle
        currentThought = ""
    }

    func resolveHITL(with response: String? = nil) {
        guard case .waitingHITL = status, let tab = currentTab else { return }
        if let response = response, !response.isEmpty {
            history.append(["role": "user", "text": "Human Response: \(response)"])
        }
        status = .running(goal: activeGoal, step: stepCount)
        tab.isAgentDriving = true
        activeTask = Task { [weak self] in
            await self?.runReActLoop(goal: self?.activeGoal ?? "", tab: tab)
        }
    }

    // MARK: - Cognitive ReAct Loop

    private func runReActLoop(goal: String, tab: Tab) async {
        while stepCount < maxSteps {
            let drivingTab = self.currentTab ?? tab
            if Task.isCancelled {
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return
            }

            stepCount += 1
            status = .running(goal: goal, step: stepCount)

            // 1. Check for Anti-Bot challenge (Turnstile, reCAPTCHA, 2FA)
            let botStatus = await drivingTab.checkHitlStatus()
            if botStatus.detected && !botStatus.resolved {
                status = .waitingHITL(reason: "Security challenge detected (\(botStatus.type ?? "Verification")). Please clear it in the page.", question: nil)
                currentThought = "Waiting for human to complete security check..."
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return
            }

            // 2. Settle page & capture DOM
            let domSnapshot: String
            var refMetadata: [String: (label: String, role: String?)] = [:]
            if drivingTab.isBlank || drivingTab.url == nil || drivingTab.url?.absoluteString == "about:blank" {
                domSnapshot = "<page url=\"about:blank\">Empty page. No interactive elements present. To fulfill the user's request, call navigate(url: \"https://...\") to open the target website.</page>"
            } else {
                _ = try? await drivingTab.waitForStability(quietMs: 150, timeoutMs: 2500)
                if Task.isCancelled {
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }
                do {
                    let treeResult = try await drivingTab.getSemanticTree(viewportOnly: true)
                    for el in treeResult.elements {
                        let combined = [el.text, el.alt ?? "", el.value ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
                        refMetadata[el.id] = (label: combined, role: el.role)
                    }
                    if let s = treeResult.summary, !s.isEmpty {
                        domSnapshot = s
                    } else if !treeResult.elements.isEmpty {
                        domSnapshot = treeResult.elements.map { "[\($0.id)] <\($0.tag) role=\"\($0.role ?? "")\"> \($0.text)" }.joined(separator: "\n")
                    } else {
                        domSnapshot = "Page loaded with no interactable elements."
                    }
                } catch {
                    if Task.isCancelled {
                        drivingTab.isAgentDriving = false
                        self.currentTab?.isAgentDriving = false
                        return
                    }
                    appendLog(step: stepCount, thought: "Failed to read DOM", action: "Error reading page", isSuccess: false)
                    status = .failed(error: "Could not inspect page: \(error.localizedDescription)")
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }
            }

            let activeURL = drivingTab.url
            let pageTitle = drivingTab.title

            // 4. Request reasoning & next tool call from LLM Client
            currentThought = "Evaluating actions for step \(stepCount)..."
            let stepResponse: AgentStepResponse
            do {
                stepResponse = try await DinoLLMClient.shared.nextStep(
                    goal: goal,
                    history: history,
                    currentDOM: domSnapshot,
                    activeURL: activeURL,
                    pageTitle: pageTitle
                )
                try Task.checkCancellation()
            } catch is CancellationError {
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return
            } catch {
                if Task.isCancelled {
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }
                let errText = error.localizedDescription
                appendLog(step: stepCount, thought: "LLM Error", action: errText, isSuccess: false)
                status = .failed(error: errText)
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return
            }

            self.currentThought = stepResponse.thought

            // 5. Execute Tool Call
            guard let toolCall = stepResponse.toolCall else {
                if !stepResponse.thought.isEmpty {
                    history.append(["role": "assistant", "text": stepResponse.thought])
                }
                let directResponse = stepResponse.thought.trimmingCharacters(in: .whitespacesAndNewlines)
                if !directResponse.isEmpty {
                    // Conversational response without tool execution (e.g. greeting or direct answer)
                    messages.append(AgentChatMessage(sender: .agent, text: directResponse))
                    syncCurrentSession()
                    status = .completed(summary: directResponse)
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Refining plan...", isSuccess: true)
                try? await Task.sleep(nanoseconds: 500_000_000)
                continue
            }

            let toolName = toolCall.name
            let toolId = toolCall.id
            let args = toolCall.arguments
            history.append([
                "role": "assistant",
                "thought": stepResponse.thought,
                "toolId": toolId,
                "toolName": toolName,
                "toolArgs": args
            ])

            func recordToolResult(_ text: String, isError: Bool = false) {
                history.append([
                    "role": "user",
                    "toolUseId": toolId,
                    "toolResultName": toolName,
                    "content": text,
                    "isError": isError
                ])
            }

            // Stagnation / Loop Guard: Detect identical repeated actions
            let currentSignature = "\(toolName):\(args)"
            if currentSignature == lastActionSignature {
                repeatActionCount += 1
            } else {
                repeatActionCount = 1
                lastActionSignature = currentSignature
            }

            // Consecutive Scroll Guard: Prevent pointless vertical feed scrolling on web portals
            if toolName == "scroll" {
                consecutiveScrollCount += 1
                if consecutiveScrollCount >= 3 {
                    let failMsg = "Action 'scroll' executed 3 times without finding target section. Halting to prevent token loop. In web portals and dashboards, sections like attendance or profile are in the navigation menu (☰) or sidebar."
                    appendLog(step: stepCount, thought: stepResponse.thought, action: failMsg, isSuccess: false)
                    status = .failed(error: failMsg)
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }
            } else {
                consecutiveScrollCount = 0
            }

            if repeatActionCount >= 3 {
                let failMsg = "Action '\(toolName)' repeated 3 times without effect. Halting mission to prevent token loop."
                appendLog(step: stepCount, thought: stepResponse.thought, action: failMsg, isSuccess: false)
                status = .failed(error: failMsg)
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return
            }

            switch toolName {
            case "complete":
                let summary = ((args["summary"] as? String) ?? stepResponse.thought).trimmingCharacters(in: .whitespacesAndNewlines)
                stepLogs.append(AgentStepLog(stepNumber: stepCount, thought: stepResponse.thought, actionDescription: summary, isSuccess: true))
                if !summary.isEmpty {
                    messages.append(AgentChatMessage(sender: .agent, text: summary))
                }
                syncCurrentSession()
                _ = try? await drivingTab.webView.evaluateJavaScript("if (window.__dino && window.__dino.hideVirtualCursor) window.__dino.hideVirtualCursor();")
                status = .completed(summary: summary)
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return

            case "ask_user":
                let question = (args["question"] as? String) ?? "Please provide input."
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Asked user: \(question)", isSuccess: true)
                status = .waitingHITL(reason: "Input needed", question: question)
                drivingTab.isAgentDriving = false
                self.currentTab?.isAgentDriving = false
                return

            case "new_tab":
                guard let urlStr = args["url"] as? String else {
                    recordToolResult("Missing required 'url' argument.", isError: true)
                    continue
                }
                let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = (clean.hasPrefix("http://") || clean.hasPrefix("https://")) ? clean : "https://\(clean)"
                guard let targetURL = URL(string: normalized) else {
                    recordToolResult("Invalid URL: \(clean)", isError: true)
                    continue
                }
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Opened \(targetURL.host ?? normalized)", isSuccess: true)

                let nextTab: Tab
                if let store = self.browserStore {
                    let freshTab = store.newTab(url: targetURL, select: true)
                    self.currentTab = freshTab
                    freshTab.isAgentDriving = true
                    nextTab = freshTab
                } else {
                    drivingTab.load(url: targetURL)
                    nextTab = drivingTab
                }
                recordToolResult("Opened new tab at \(normalized) and switched focus to it.")
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await nextTab.waitForNavigationSettled(timeout: 2.5)

            case "click":
                guard let rawRef = args["ref"] as? String else {
                    recordToolResult("Missing required 'ref' argument.", isError: true)
                    continue
                }
                let ref = rawRef.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n"))
                let meta = refMetadata[ref]
                let domContext = (meta?.label.isEmpty == false) ? meta!.label : ((args["reason"] as? String) ?? "")

                // Security Gate: Check actual target DOM label and reason for high-stakes action
                if DinoDOMSanitizer.isHighStakesAction(elementText: domContext, role: meta?.role) {
                    recordToolResult("Paused for human confirmation before clicking '\(domContext.isEmpty ? ref : domContext)'.", isError: false)
                    status = .waitingHITL(reason: "High-stakes action detected: '\(domContext.isEmpty ? ref : domContext)'. Confirm to proceed.", question: nil)
                    drivingTab.isAgentDriving = false
                    self.currentTab?.isAgentDriving = false
                    return
                }

                let targetLabel = domContext.trimmingCharacters(in: .whitespacesAndNewlines)
                let clickSummary = targetLabel.isEmpty ? "Clicked element" : "Clicked \"\(targetLabel.prefix(28))\""
                appendLog(step: stepCount, thought: stepResponse.thought, action: clickSummary, isSuccess: true)
                let action = DinoAction(action: "click", target: ref)
                var result = (try? await drivingTab.performAction(action)) ?? DinoActionResult(success: false, message: "Execution error")
                // Automatic hardware fallback if synthetic DOM click failed or was unhandled
                if !result.success, let nativeRes = try? await drivingTab.driver.performNativeAction(action), nativeRes.success {
                    result = nativeRes
                }
                if result.success {
                    recordToolResult("Clicked element [\(ref)].")
                } else {
                    let errMsg = result.message.isEmpty ? "Could not click element." : result.message
                    appendLog(step: stepCount, thought: stepResponse.thought, action: "Click failed: \(errMsg)", isSuccess: false)
                    recordToolResult("Click failed on [\(ref)]: \(errMsg). Try another element or action.", isError: true)
                }
                try? await Task.sleep(nanoseconds: 700_000_000)

            case "type":
                guard let rawRef = args["ref"] as? String, let text = args["text"] as? String else {
                    recordToolResult("Missing required 'ref' or 'text' argument.", isError: true)
                    continue
                }
                let ref = rawRef.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n"))
                let pressEnter = (args["pressEnter"] as? Bool)
                    ?? (args["press_enter"] as? Bool)
                    ?? (args["submit"] as? Bool)
                    ?? (args["enter"] as? Bool)
                    ?? false

                appendLog(step: stepCount, thought: stepResponse.thought, action: "Typed \"\(text.prefix(24))\"", isSuccess: true)
                let action = DinoAction(action: "type", target: ref, text: text, submit: pressEnter)
                let result = (try? await drivingTab.performAction(action)) ?? DinoActionResult(success: false, message: "Execution error")
                if result.success {
                    recordToolResult("Typed into [\(ref)]\(pressEnter ? " and submitted" : "").")
                } else {
                    let errMsg = result.message.isEmpty ? "Could not type into element." : result.message
                    appendLog(step: stepCount, thought: stepResponse.thought, action: "Type failed: \(errMsg)", isSuccess: false)
                    recordToolResult("Typing failed on [\(ref)]: \(errMsg). Try clicking the search button or navigating directly to the URL.", isError: true)
                }
                try? await Task.sleep(nanoseconds: 800_000_000)

            case "scroll":
                let direction = (args["direction"] as? String) ?? "down"
                let amount = (args["amount"] as? Int) ?? 400
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Scrolled \(direction)", isSuccess: true)
                let action = DinoAction(action: "scroll", direction: direction, amount: CGFloat(amount))
                let result = (try? await drivingTab.performAction(action)) ?? DinoActionResult(success: false, message: "Scroll failed")
                let scrollFeedback = !result.success
                    ? "Scroll failed: \(result.message)"
                    : (consecutiveScrollCount >= 2
                        ? "Scrolled \(direction) \(amount)px. NOTE: You have scrolled multiple times. If you are searching for a specific portal feature or sub-page, check the navigation menu (☰) or sidebar drawer instead."
                        : "Scrolled \(direction).")
                recordToolResult(scrollFeedback, isError: !result.success)

            case "navigate":
                guard let urlStr = args["url"] as? String else {
                    recordToolResult("Missing required 'url' argument.", isError: true)
                    continue
                }
                let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = (clean.hasPrefix("http://") || clean.hasPrefix("https://")) ? clean : "https://\(clean)"
                guard let targetURL = URL(string: normalized) else {
                    recordToolResult("Invalid URL: \(clean)", isError: true)
                    continue
                }
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Visited \(targetURL.host ?? normalized)", isSuccess: true)
                drivingTab.load(url: targetURL)
                recordToolResult("Navigated to \(normalized).")
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await drivingTab.waitForNavigationSettled(timeout: 2.5)

            case "press_key", "key":
                guard let key = (args["key"] as? String) ?? (args["name"] as? String) else {
                    recordToolResult("Missing required 'key' argument.", isError: true)
                    continue
                }
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Pressed \(key)", isSuccess: true)
                let action = DinoAction(action: "press", key: key)
                let result = (try? await drivingTab.performAction(action)) ?? DinoActionResult(success: false, message: "Key press failed")
                if result.success {
                    recordToolResult("Pressed key \(key).")
                } else {
                    appendLog(step: stepCount, thought: stepResponse.thought, action: "Key press failed: \(result.message)", isSuccess: false)
                    recordToolResult("Key press failed: \(result.message)", isError: true)
                }
                try? await Task.sleep(nanoseconds: 400_000_000)

            case "hover":
                guard let rawRef = args["ref"] as? String else {
                    recordToolResult("Missing required 'ref' argument.", isError: true)
                    continue
                }
                let ref = rawRef.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n"))
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Hovered element", isSuccess: true)
                let action = DinoAction(action: "hover", target: ref)
                let result = (try? await drivingTab.performAction(action)) ?? DinoActionResult(success: false, message: "Hover failed")
                if result.success {
                    recordToolResult("Hovered over [\(ref)].")
                } else {
                    appendLog(step: stepCount, thought: stepResponse.thought, action: "Hover failed: \(result.message)", isSuccess: false)
                    recordToolResult("Hover failed on [\(ref)]: \(result.message)", isError: true)
                }
                try? await Task.sleep(nanoseconds: 500_000_000)

            case "wait":
                let sec = (args["seconds"] as? Double) ?? (args["duration"] as? Double) ?? 2.0
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Waited", isSuccess: true)
                try? await Task.sleep(nanoseconds: UInt64(min(sec, 10.0) * 1_000_000_000))
                recordToolResult("Waited \(sec)s.")

            default:
                appendLog(step: stepCount, thought: stepResponse.thought, action: "Unknown tool: \(toolName)", isSuccess: false)
                recordToolResult("Unknown tool '\(toolName)'. Available tools: click, type, press_key, hover, scroll, wait, navigate, new_tab, ask_user, complete.", isError: true)
            }

            // Brief pause between steps for rendering & visual tracking
            try? await Task.sleep(nanoseconds: 350_000_000)
        }

        if stepCount >= maxSteps {
            status = .failed(error: "Maximum step limit reached (\(maxSteps) steps).")
            let drivingTab = self.currentTab ?? tab
            drivingTab.isAgentDriving = false
            self.currentTab?.isAgentDriving = false
        }
    }

    private func appendLog(step: Int, thought: String, action: String, isSuccess: Bool) {
        let entry = AgentStepLog(stepNumber: step, thought: thought, actionDescription: action, isSuccess: isSuccess)
        stepLogs.append(entry)
        if !action.isEmpty && !action.hasPrefix("Refining") {
            messages.append(AgentChatMessage(sender: isSuccess ? .action : .error, text: action, details: nil))
        }
        syncCurrentSession()
    }
}
