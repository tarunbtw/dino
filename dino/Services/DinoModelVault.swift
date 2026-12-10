//
//  DinoModelVault.swift
//  dino
//
//  Created for Dino Browser.
//  Zero-prompt, user-private model API key vault for Google Gemini, Anthropic Claude,
//  OpenAI, and Local Ollama.
//  Stored in ~/Library/Application Support/dino/agent_vault.json with POSIX 0600 permissions
//  (user-private, encrypted at rest by FileVault).
//  Zero Keychain authorization dialogs across binary updates and ad-hoc builds.
//

import Foundation
import Combine
import CryptoKit
import CommonCrypto
import Security

enum DinoModelProvider: String,CaseIterable, Identifiable, Codable {
    case openrouter = "openrouter"
    case gemini = "gemini"
    case claude = "claude"
    case openai = "openai"
    case ollama = "ollama"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openrouter: return "OpenRouter"
        case .gemini: return "Google Gemini"
        case .claude: return "Anthropic Claude"
        case .openai: return "OpenAI"
        case .ollama: return "Local Ollama"
        }
    }

    var defaultModel: String {
        switch self {
        case .openrouter: return "nvidia/nemotron-3.5-super-vl:free"
        case .gemini: return "gemini-2.5-flash"
        case .claude: return "claude-3-5-sonnet-20241022"
        case .openai: return "gpt-4o"
        case .ollama: return "llama3.2"
        }
    }

    var availableModels: [String] {
        switch self {
        case .openrouter: return [
            "nvidia/nemotron-3.5-super-vl:free",
            "google/gemini-2.5-flash",
            "openai/gpt-4o",
            "anthropic/claude-3.7-sonnet",
            "meta-llama/llama-3.3-70b-instruct",
            "deepseek/deepseek-chat"
        ]
        case .gemini: return ["gemini-2.5-flash", "gemini-flash-latest", "gemini-2.0-flash", "gemini-1.5-flash"]
        case .claude: return ["claude-3-5-sonnet-20241022", "claude-3-5-haiku-20241022", "claude-3-opus-20240229"]
        case .openai: return ["gpt-4o", "gpt-4o-mini", "o1-mini", "o1-preview"]
        case .ollama: return ["llama3.2", "mistral", "qwen2.5-coder", "deepseek-r1"]
        }
    }

    var requiresAPIKey: Bool {
        self != .ollama
    }
}

final class DinoModelVault: ObservableObject {
    static let shared = DinoModelVault()

    private struct EncryptedEnvelope: Codable {
        let version: Int
        let salt: Data
        let sealed: Data
    }

    private var memoryCache: [DinoModelProvider: String] = [:]
    private var isLoaded: Bool = false
    private let customVaultURL: URL?
    private var activeSymmetricKey: SymmetricKey? = nil
    private var activeSalt: Data? = nil

    @Published private(set) var isEncrypted: Bool = false
    @Published private(set) var isLocked: Bool = false

    private var vaultURL: URL {
        customVaultURL ?? FileManager.dinoApplicationSupportDirectory.appendingPathComponent("agent_vault.json")
    }

    init(storageURL: URL? = nil) {
        self.customVaultURL = storageURL
        loadVault()
    }

    // MARK: - Active Selection & Preferences

    var activeProvider: DinoModelProvider {
        get {
            if let raw = UserDefaults.standard.string(forKey: "dino_agent_provider"),
               let p = DinoModelProvider(rawValue: raw) {
                return p
            }
            return .gemini
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "dino_agent_provider")
            objectWillChange.send()
        }
    }

    var selectedModel: String {
        get {
            if let custom = UserDefaults.standard.string(forKey: "dino_agent_model_\(activeProvider.rawValue)"),
               !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return custom.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return activeProvider.defaultModel
        }
        set {
            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty {
                UserDefaults.standard.removeObject(forKey: "dino_agent_model_\(activeProvider.rawValue)")
            } else {
                UserDefaults.standard.set(clean, forKey: "dino_agent_model_\(activeProvider.rawValue)")
            }
            objectWillChange.send()
        }
    }

    var ollamaEndpoint: String {
        get {
            UserDefaults.standard.string(forKey: "dino_ollama_endpoint") ?? "http://localhost:11434/v1"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "dino_ollama_endpoint")
            objectWillChange.send()
        }
    }

    // MARK: - Key Storage & Retrieval (Zero-Prompt, User-Private 0600)

    func key(for provider: DinoModelProvider) -> String? {
        guard provider.requiresAPIKey else { return nil }

        // 1. Environment variable override
        switch provider {
        case .openrouter:
            if let env = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"], !env.isEmpty { return env }
        case .gemini:
            if let env = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !env.isEmpty { return env }
        case .claude:
            if let env = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !env.isEmpty { return env }
        case .openai:
            if let env = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !env.isEmpty { return env }
        default:
            break
        }

        // 2. In-memory cache
        if !isLoaded {
            loadVault()
        }
        return memoryCache[provider]
    }

    func hasKey(for provider: DinoModelProvider) -> Bool {
        if !provider.requiresAPIKey { return true }
        return key(for: provider) != nil
    }

    @discardableResult
    func saveKey(_ secret: String, for provider: DinoModelProvider) -> Bool {
        guard !isLocked else { return false }
        let clean = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return deleteKey(for: provider)
        }

        memoryCache[provider] = clean
        persistVault()
        objectWillChange.send()
        return true
    }

    @discardableResult
    func deleteKey(for provider: DinoModelProvider) -> Bool {
        guard !isLocked else { return false }
        memoryCache.removeValue(forKey: provider)
        persistVault()
        objectWillChange.send()
        return true
    }

    func isConfigured(provider: DinoModelProvider) -> Bool {
        hasKey(for: provider)
    }

    // MARK: - Optional AES-GCM Vault Encryption

    @discardableResult
    func enableEncryption(passphrase: String) -> Bool {
        guard !isLocked, !passphrase.isEmpty else { return false }
        guard let salt = Self.randomBytes(count: 16),
              let key = Self.deriveSymmetricKey(passphrase: passphrase, salt: salt) else {
            return false
        }
        activeSalt = salt
        activeSymmetricKey = key
        isEncrypted = true
        isLocked = false
        persistVault()
        objectWillChange.send()
        return true
    }

    @discardableResult
    func unlock(passphrase: String) -> Bool {
        guard isEncrypted else { return true }
        guard !passphrase.isEmpty,
              FileManager.default.fileExists(atPath: vaultURL.path),
              let data = try? Data(contentsOf: vaultURL),
              let env = try? JSONDecoder().decode(EncryptedEnvelope.self, from: data),
              env.version == 2,
              let key = Self.deriveSymmetricKey(passphrase: passphrase, salt: env.salt),
              let sealedBox = try? AES.GCM.SealedBox(combined: env.sealed),
              let plaintext = try? AES.GCM.open(sealedBox, using: key),
              let dict = (try? JSONSerialization.jsonObject(with: plaintext)) as? [String: String] else {
            return false
        }

        memoryCache.removeAll()
        for (raw, value) in dict {
            if let provider = DinoModelProvider(rawValue: raw) {
                memoryCache[provider] = value
            }
        }
        activeSalt = env.salt
        activeSymmetricKey = key
        isLocked = false
        objectWillChange.send()
        return true
    }

    func lock() {
        guard isEncrypted else { return }
        activeSymmetricKey = nil
        memoryCache.removeAll()
        isLocked = true
        objectWillChange.send()
    }

    @discardableResult
    func disableEncryption(passphrase: String) -> Bool {
        if isLocked && !unlock(passphrase: passphrase) {
            return false
        }
        if !isLocked, isEncrypted {
            guard let salt = activeSalt,
                  let checkKey = Self.deriveSymmetricKey(passphrase: passphrase, salt: salt),
                  checkKey == activeSymmetricKey else {
                return false
            }
        }
        activeSymmetricKey = nil
        activeSalt = nil
        isEncrypted = false
        isLocked = false
        persistVault()
        objectWillChange.send()
        return true
    }

    private static func randomBytes(count: Int) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
        return Data(bytes)
    }

    private static func deriveSymmetricKey(passphrase: String, salt: Data) -> SymmetricKey? {
        guard let passData = passphrase.data(using: .utf8) else { return nil }
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = salt.withUnsafeBytes { saltPtr in
            passData.withUnsafeBytes { passPtr in
                let passBase = passPtr.bindMemory(to: Int8.self).baseAddress
                let saltBase = saltPtr.bindMemory(to: UInt8.self).baseAddress
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passBase,
                    passData.count,
                    saltBase,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    100_000,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        return SymmetricKey(data: derived)
    }

    // MARK: - Persistence (User-Private POSIX 0600)

    private func loadVault() {
        isLoaded = true
        let url = vaultURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return
        }

        if let env = try? JSONDecoder().decode(EncryptedEnvelope.self, from: data), env.version == 2 {
            activeSalt = env.salt
            isEncrypted = true
            isLocked = true
            memoryCache.removeAll()
            return
        }

        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else {
            return
        }

        for (raw, key) in dict {
            if let provider = DinoModelProvider(rawValue: raw) {
                memoryCache[provider] = key
            }
        }
    }

    private func persistVault() {
        var rawDict: [String: String] = [:]
        for (provider, key) in memoryCache {
            rawDict[provider.rawValue] = key
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: rawDict, options: [.prettyPrinted]) else { return }

        let outputData: Data
        if isEncrypted {
            guard let salt = activeSalt ?? Self.randomBytes(count: 16),
                  let key = activeSymmetricKey,
                  let sealed = try? AES.GCM.seal(jsonData, using: key),
                  let combined = sealed.combined else {
                return
            }
            activeSalt = salt
            let env = EncryptedEnvelope(version: 2, salt: salt, sealed: combined)
            guard let envData = try? JSONEncoder().encode(env) else { return }
            outputData = envData
        } else {
            outputData = jsonData
        }

        let url = vaultURL
        let folder = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700
            ])
        }

        // Save with 0600 permissions (read/write only by user)
        FileManager.default.createFile(atPath: url.path, contents: outputData, attributes: [
            .posixPermissions: 0o600
        ])
    }
}
