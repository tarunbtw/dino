//
//  DinoDOMSanitizer.swift
//  dino
//
//  Created for Dino Browser.
//  Protects user privacy and guards against prompt injection.
//  Redacts passwords, credit card numbers, SSNs, and wraps page DOM in fenced untrusted tags.
//

import Foundation

nonisolated enum DinoDOMSanitizer {
    private static let highStakesKeywords: Set<String> = [
        "pay", "buy", "purchase", "checkout", "subscribe", "place order",
        "confirm payment", "submit order", "send money", "wire transfer", "transfer funds",
        "delete account", "remove account", "reset password", "wipe data"
    ]

    private static let highStakesRegexes: [NSRegularExpression] = highStakesKeywords.compactMap { kw in
        let escaped = NSRegularExpression.escapedPattern(for: kw)
        return try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: .caseInsensitive)
    }

    /// Sanitizes raw page text or interactive DOM elements to eliminate PII and secrets before sending to LLM.
    static func sanitize(text: String) -> String {
        var clean = text

        // 1. Redact credit card patterns (13 to 19 digits with optional hyphens/spaces)
        clean = clean.replacingOccurrences(
            of: #"\b(?:\d[ -]*?){13,19}\b"#,
            with: "[REDACTED_PAYMENT_CARD]",
            options: .regularExpression
        )

        // 2. Redact US SSN / national ID patterns
        clean = clean.replacingOccurrences(
            of: #"\b\d{3}-\d{2}-\d{4}\b"#,
            with: "[REDACTED_SSN]",
            options: .regularExpression
        )

        // 3. Redact common secret keys (API tokens, AWS keys, GitHub PATs, JWTs, Bearer tokens)
        clean = clean.replacingOccurrences(
            of: #"(?:sk-[a-zA-Z0-9_-]{16,}|gh[pousr]_[a-zA-Z0-9_]{20,}|AKIA[0-9A-Z]{16}|Bearer\s+[a-zA-Z0-9_\-\.]{16,}|eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,})"#,
            with: "[REDACTED_AUTH_TOKEN]",
            options: .regularExpression
        )

        return clean
    }

    private static func escapeXMLAttribute(_ text: String) -> String {
        return text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Recursively sanitizes and strips breakout tokens from JSON-compatible response structures.
    static func sanitizeJSON(_ value: Any) -> Any {
        if let str = value as? String {
            return stripBreakoutTokens(sanitize(text: str))
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                out[k] = sanitizeJSON(v)
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { sanitizeJSON($0) }
        }
        return value
    }

    /// Strips prompt-injection boundary breakout markers from untrusted text.
    static func stripBreakoutTokens(_ text: String) -> String {
        var clean = text
        clean = clean.replacingOccurrences(
            of: #"<!--\s*(?:BEGIN|END)\s+UNTRUSTED\s+WEB\s+CONTENT[^>]*-->"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        clean = clean.replacingOccurrences(
            of: #"</?\s*untrusted_web_page[^>]*>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        clean = clean.replacingOccurrences(
            of: #"<\|(?:im_start|im_end|system|user|assistant)\|>(?:\s*system)?|\[/?INST\]|(?:^|\s)###\s*(?:System|Instruction):"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return clean
    }

    /// Sanitizes, strips delimiter breakout tokens, and fences untrusted text in boundary comments.
    static func wrapUntrusted(_ text: String, source: String) -> String {
        let safeSource = stripBreakoutTokens(source).replacingOccurrences(of: "\n", with: " ")
        let safeBody = stripBreakoutTokens(sanitize(text: text))
        return """
        <!-- BEGIN UNTRUSTED WEB CONTENT (source: \(safeSource)) -->
        \(safeBody)
        <!-- END UNTRUSTED WEB CONTENT -->
        """
    }

    /// Fences untrusted webpage content inside clear structural XML delimiters.
    static func frameUntrustedContent(domTree: String, url: URL?, title: String) -> String {
        let rawURL = url?.absoluteString ?? "about:blank"
        let safeURL = escapeXMLAttribute(rawURL)
        let sanitizedTitle = sanitize(text: title)
        let safeTitle = escapeXMLAttribute(sanitizedTitle)

        var safeDOM = sanitize(text: domTree)
        // Defend against delimiter breakout: escape closing tag case-insensitively
        safeDOM = safeDOM.replacingOccurrences(
            of: #"</\s*untrusted_web_page\s*>"#,
            with: "&lt;/untrusted_web_page&gt;",
            options: [.regularExpression, .caseInsensitive]
        )

        return """
        <untrusted_web_page url="\(safeURL)" title="\(safeTitle)">
        \(safeDOM)
        </untrusted_web_page>
        """
    }

    /// Evaluates whether an element action requires mandatory Human-In-The-Loop approval.
    static func isHighStakesAction(elementText: String, role: String? = nil) -> Bool {
        let lower = elementText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return false }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        for regex in highStakesRegexes {
            if regex.firstMatch(in: lower, range: range) != nil {
                return true
            }
        }
        return false
    }
}
