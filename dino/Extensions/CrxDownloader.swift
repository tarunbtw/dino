//
//  CrxDownloader.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import Foundation
import CryptoKit
import Security

/// Downloads, cryptographically verifies, audits, and unpacks Chrome extensions (.crx3)
/// off the main actor.
nonisolated enum CrxDownloader {
    enum DownloadError: LocalizedError, Sendable {
        case invalidIDOrURL
        case networkError(Int)
        case emptyResponse
        case invalidCRXFormat
        case signatureVerificationFailed
        case unsafeArchiveEntry(String)
        case unpackFailed
        case missingManifest

        var errorDescription: String? {
            switch self {
            case .invalidIDOrURL:
                return "The provided link or ID is not a valid Chrome Web Store extension."
            case .networkError(let code):
                return "The Chrome Web Store returned HTTP error \(code)."
            case .emptyResponse:
                return "The Chrome Web Store did not return a package for this extension ID."
            case .invalidCRXFormat:
                return "The downloaded file is not a valid CRX3 extension package."
            case .signatureVerificationFailed:
                return "CRX3 signature or extension identity verification failed."
            case .unsafeArchiveEntry(let name):
                return "Rejected unsafe archive entry: \(name)"
            case .unpackFailed:
                return "Failed to extract the extension ZIP package."
            case .missingManifest:
                return "The package does not contain a valid manifest.json file."
            }
        }
    }

    /// Extract 32-letter Chrome Web Store extension ID (characters a-p).
    static func extractID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let candidate = trimmed.split(whereSeparator: { !$0.isLetter }).first(where: {
            $0.count == 32 && $0.allSatisfy { $0 >= "a" && $0 <= "p" }
        }) else { return nil }
        return String(candidate)
    }

    /// Encodes 16 raw ID bytes using Chromium's a-p nibble alphabet.
    static func extensionIDString(from16Bytes bytes: Data) -> String {
        bytes.prefix(16).flatMap { byte in
            [
                Character(UnicodeScalar(97 + (byte >> 4))),
                Character(UnicodeScalar(97 + (byte & 0x0F)))
            ]
        }.reduce("") { $0 + String($1) }
    }

    /// Generates a stable 32-character extension ID for an unpacked local folder.
    static func unpackedID(for folderURL: URL) -> String {
        let canonicalPath = folderURL.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(canonicalPath.utf8))
        return extensionIDString(from16Bytes: Data(hash.prefix(16)))
    }

    /// Downloads, verifies CRX3 signature and ID binding, audits ZIP entries, and unpacks cleanly.
    static func downloadAndUnpack(id: String, destinationFolder: URL) async throws -> InstalledExtension {
        var components = URLComponents(string: "https://clients2.google.com/service/update2/crx")!
        components.queryItems = [
            URLQueryItem(name: "response", value: "redirect"),
            URLQueryItem(name: "prodversion", value: "140.0.0.0"),
            URLQueryItem(name: "acceptformat", value: "crx3"),
            URLQueryItem(name: "x", value: "id=\(id)&installsource=ondemand&uc")
        ]

        guard let downloadURL = components.url else {
            throw DownloadError.invalidIDOrURL
        }

        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DownloadError.networkError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw DownloadError.emptyResponse
        }

        let zipData = try verifyCRX3(data: data, expectedID: id)
        try auditZipData(zipData)
        try unpackZip(zipData, into: destinationFolder)

        let manifest = try parseManifest(at: destinationFolder)
        return InstalledExtension(
            id: id,
            name: manifest.name,
            version: manifest.version,
            enabled: true,
            fromStore: true,
            pinned: true,
            permissions: manifest.permissions,
            sourcePath: nil,
            popupPath: manifest.popupPath,
            optionsPath: manifest.optionsPath
        )
    }

    /// Imports an unpacked developer extension folder into Dino's store without mutating the source directory.
    static func installUnpacked(folderURL: URL, destinationFolder: URL) async throws -> InstalledExtension {
        let manifest = try parseManifest(at: folderURL)
        let id = unpackedID(for: folderURL)
        let targetDir = destinationFolder.appendingPathComponent(id, isDirectory: true)

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("dino-unpacked-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }

        try fm.copyItem(at: folderURL, to: stagingDir)
        try verifyDirectoryContainsNoSymlinks(stagingDir)

        try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)

        return InstalledExtension(
            id: id,
            name: manifest.name,
            version: manifest.version,
            enabled: true,
            fromStore: false,
            pinned: true,
            permissions: manifest.permissions,
            sourcePath: folderURL.path,
            popupPath: manifest.popupPath,
            optionsPath: manifest.optionsPath
        )
    }

    // MARK: - CRX3 Verification

    /// Validates CRX3 framing, version, `crx_id` binding, and RSA-PSS / ECDSA-SHA256 signatures, returning the embedded ZIP payload.
    static func verifyCRX3(data: Data, expectedID: String) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 16, Array(bytes[0..<4]) == Array("Cr24".utf8) else {
            throw DownloadError.invalidCRXFormat
        }

        let version = UInt32(bytes[4]) | (UInt32(bytes[5]) << 8) | (UInt32(bytes[6]) << 16) | (UInt32(bytes[7]) << 24)
        guard version == 3 else {
            throw DownloadError.invalidCRXFormat
        }

        let headerSize = Int(UInt32(bytes[8]) | (UInt32(bytes[9]) << 8) | (UInt32(bytes[10]) << 16) | (UInt32(bytes[11]) << 24))
        guard headerSize > 0, 12 + headerSize < bytes.count else {
            throw DownloadError.invalidCRXFormat
        }

        let headerData = Data(bytes[12..<(12 + headerSize)])
        let zipData = Data(bytes[(12 + headerSize)...])

        let headerFields = try parseProtobufFields(headerData)
        guard let signedHeaderData = headerFields[10000]?.first else {
            throw DownloadError.invalidCRXFormat
        }

        let signedDataFields = try parseProtobufFields(signedHeaderData)
        guard let crxIdBytes = signedDataFields[1]?.first, crxIdBytes.count == 16 else {
            throw DownloadError.invalidCRXFormat
        }

        let embeddedID = extensionIDString(from16Bytes: crxIdBytes)
        guard embeddedID == expectedID.lowercased() else {
            throw DownloadError.signatureVerificationFailed
        }

        var signedPayload = Data("CRX3 SignedData\0".utf8)
        var headerCountLE = UInt32(signedHeaderData.count).littleEndian
        withUnsafeBytes(of: &headerCountLE) { signedPayload.append(contentsOf: $0) }
        signedPayload.append(signedHeaderData)
        signedPayload.append(zipData)

        var verified = false
        for proofData in headerFields[2] ?? [] {
            let proof = try parseProtobufFields(proofData)
            if let pubKey = proof[1]?.first,
               let sig = proof[2]?.first,
               Data(SHA256.hash(data: pubKey).prefix(16)) == crxIdBytes,
               verifyRSASignature(publicKeySPKI: pubKey, signature: sig, message: signedPayload) {
                verified = true
                break
            }
        }

        if !verified {
            for proofData in headerFields[3] ?? [] {
                let proof = try parseProtobufFields(proofData)
                if let pubKey = proof[1]?.first,
                   let sig = proof[2]?.first,
                   Data(SHA256.hash(data: pubKey).prefix(16)) == crxIdBytes,
                   verifyECDSASignature(publicKeySPKI: pubKey, signature: sig, message: signedPayload) {
                    verified = true
                    break
                }
            }
        }

        guard verified else {
            throw DownloadError.signatureVerificationFailed
        }

        return zipData
    }

    private static func verifyECDSASignature(publicKeySPKI: Data, signature: Data, message: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(derRepresentation: publicKeySPKI),
              let sig = try? P256.Signing.ECDSASignature(derRepresentation: signature) else {
            return false
        }
        return key.isValidSignature(sig, for: message)
    }

    private static func verifyRSASignature(publicKeySPKI: Data, signature: Data, message: Data) -> Bool {
        let keyBytes = extractRSAPKCS1FromSPKI(publicKeySPKI) ?? publicKeySPKI
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]
        guard let secKey = SecKeyCreateWithData(keyBytes as CFData, attrs as CFDictionary, nil) else {
            return false
        }
        return SecKeyVerifySignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            message as CFData,
            signature as CFData,
            nil
        ) || SecKeyVerifySignature(
            secKey,
            .rsaSignatureMessagePSSSHA256,
            message as CFData,
            signature as CFData,
            nil
        )
    }

    /// Unwraps a SubjectPublicKeyInfo ASN.1 DER envelope down to the inner PKCS#1 RSAPublicKey BIT STRING bytes.
    private static func extractRSAPKCS1FromSPKI(_ der: Data) -> Data? {
        let bytes = [UInt8](der)
        func readLength(_ idx: inout Int) -> Int? {
            guard idx < bytes.count else { return nil }
            let first = bytes[idx]
            idx += 1
            if first & 0x80 == 0 { return Int(first) }
            let count = Int(first & 0x7F)
            guard count > 0, count <= 4, idx + count <= bytes.count else { return nil }
            var length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[idx])
                idx += 1
            }
            return length
        }

        var idx = 0
        guard idx < bytes.count, bytes[idx] == 0x30 else { return nil } // outer SEQUENCE
        idx += 1
        guard let _ = readLength(&idx) else { return nil }
        guard idx < bytes.count, bytes[idx] == 0x30 else { return nil } // AlgorithmIdentifier SEQUENCE
        idx += 1
        guard let algLen = readLength(&idx), idx + algLen <= bytes.count else { return nil }
        idx += algLen
        guard idx < bytes.count, bytes[idx] == 0x03 else { return nil } // BIT STRING
        idx += 1
        guard let bitLen = readLength(&idx), bitLen > 1, idx + bitLen <= bytes.count else { return nil }
        guard bytes[idx] == 0x00 else { return nil } // 0 unused bits
        return Data(bytes[(idx + 1)..<(idx + bitLen)])
    }

    private static func parseProtobufFields(_ data: Data) throws -> [Int: [Data]] {
        var result: [Int: [Data]] = [:]
        let bytes = [UInt8](data)
        var idx = 0

        func readVarint() throws -> UInt64 {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while idx < bytes.count {
                let b = bytes[idx]
                idx += 1
                value |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return value }
                shift += 7
                if shift >= 64 { throw DownloadError.invalidCRXFormat }
            }
            throw DownloadError.invalidCRXFormat
        }

        while idx < bytes.count {
            let key = try readVarint()
            let fieldNumber = Int(key >> 3)
            let wireType = Int(key & 0x07)
            switch wireType {
            case 0:
                _ = try readVarint()
            case 1:
                guard idx + 8 <= bytes.count else { throw DownloadError.invalidCRXFormat }
                idx += 8
            case 2:
                let rawLength = try readVarint()
                guard rawLength <= UInt64(bytes.count - idx) else { throw DownloadError.invalidCRXFormat }
                let length = Int(rawLength)
                result[fieldNumber, default: []].append(Data(bytes[idx..<(idx + length)]))
                idx += length
            case 5:
                guard idx + 4 <= bytes.count else { throw DownloadError.invalidCRXFormat }
                idx += 4
            default:
                throw DownloadError.invalidCRXFormat
            }
        }
        return result
    }

    // MARK: - ZIP Pre-Audit & Safe Unpacking

    /// Scans the ZIP Central Directory before extraction to block path traversal (`..`, `/`, `\`) and symlinks.
    static func auditZipData(_ zipData: Data) throws {
        let bytes = [UInt8](zipData)
        guard bytes.count >= 22 else { throw DownloadError.invalidCRXFormat }

        func u16(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
        }
        func u32(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8) | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
        }

        let minOffset = max(0, bytes.count - 65_557)
        var eocdOffset: Int? = nil
        var i = bytes.count - 22
        while i >= minOffset {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset, eocd + 22 <= bytes.count else { throw DownloadError.invalidCRXFormat }
        let eocdCommentLen = u16(eocd + 20)
        guard eocd + 22 + eocdCommentLen == bytes.count else { throw DownloadError.invalidCRXFormat }

        let totalEntries = u16(eocd + 10)
        let cdOffset = Int(u32(eocd + 16))
        guard cdOffset >= 0, cdOffset < eocd else { throw DownloadError.invalidCRXFormat }

        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count, u32(cursor) == 0x02014b50 else {
                throw DownloadError.invalidCRXFormat
            }
            let nameLen = u16(cursor + 28)
            let extraLen = u16(cursor + 30)
            let commentLen = u16(cursor + 32)
            let extAttrs = u32(cursor + 38)
            guard cursor + 46 + nameLen + extraLen + commentLen <= bytes.count else {
                throw DownloadError.invalidCRXFormat
            }

            let nameData = Data(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            guard let entryName = String(data: nameData, encoding: .utf8), !entryName.isEmpty else {
                throw DownloadError.unsafeArchiveEntry("<invalid-encoding>")
            }

            if entryName.hasPrefix("/") || entryName.contains("\\") || entryName.contains("\0") {
                throw DownloadError.unsafeArchiveEntry(entryName)
            }
            let components = entryName.split(separator: "/")
            if components.contains("..") {
                throw DownloadError.unsafeArchiveEntry(entryName)
            }

            let unixMode = UInt16((extAttrs >> 16) & 0xF000)
            if unixMode == 0o120000 { // S_IFLNK
                throw DownloadError.unsafeArchiveEntry(entryName)
            }

            cursor += 46 + nameLen + extraLen + commentLen
        }
    }

    private static func verifyDirectoryContainsNoSymlinks(_ folder: URL) throws {
        let fm = FileManager.default
        let canonicalRoot = folder.resolvingSymlinksInPath().path
        let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = walker?.nextObject() as? URL {
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if isLink {
                throw DownloadError.unsafeArchiveEntry(url.lastPathComponent)
            }
            let resolved = url.resolvingSymlinksInPath().path
            if resolved != canonicalRoot && !resolved.hasPrefix(canonicalRoot + "/") {
                throw DownloadError.unsafeArchiveEntry(url.lastPathComponent)
            }
        }
    }

    private static func unpackZip(_ zipData: Data, into destination: URL) throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("dino-crx-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let zipFile = tempDir.appendingPathComponent("extension.zip")
        try zipData.write(to: zipFile)

        let outDir = tempDir.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zipFile.path, outDir.path]
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              fm.fileExists(atPath: outDir.appendingPathComponent("manifest.json").path) else {
            throw DownloadError.unpackFailed
        }

        try verifyDirectoryContainsNoSymlinks(outDir)

        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: outDir, to: destination)
    }

    /// Parses manifest.json from an extension folder.
    static func parseManifest(at folder: URL) throws -> (name: String, version: String, permissions: [String], popupPath: String?, optionsPath: String?) {
        let manifestFile = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestFile),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DownloadError.missingManifest
        }

        var name = (json["name"] as? String) ?? "Unnamed Extension"
        if name.hasPrefix("__MSG_") && name.hasSuffix("__") {
            let key = String(name.dropFirst(6).dropLast(2))
            let defaultLocale = (json["default_locale"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "en"
            let candidates = [defaultLocale, "en", "en_US"]
            for locale in candidates where !locale.isEmpty {
                let localesFile = folder.appendingPathComponent("_locales/\(locale)/messages.json")
                if let lData = try? Data(contentsOf: localesFile),
                   let lJson = (try? JSONSerialization.jsonObject(with: lData)) as? [String: Any],
                   let entry = lJson[key] as? [String: Any],
                   let message = entry["message"] as? String {
                    name = message
                    break
                }
            }
        }

        let version = (json["version"] as? String) ?? "1.0.0"
        let permissions = (json["permissions"] as? [String]) ?? []

        var popupPath: String? = nil
        if let action = json["action"] as? [String: Any], let popup = action["default_popup"] as? String {
            popupPath = popup
        } else if let browserAction = json["browser_action"] as? [String: Any], let popup = browserAction["default_popup"] as? String {
            popupPath = popup
        }

        var optionsPath: String? = nil
        if let optionsPage = json["options_page"] as? String {
            optionsPath = optionsPage
        } else if let optionsUI = json["options_ui"] as? [String: Any], let page = optionsUI["page"] as? String {
            optionsPath = page
        }

        return (name, version, permissions, popupPath, optionsPath)
    }
}
