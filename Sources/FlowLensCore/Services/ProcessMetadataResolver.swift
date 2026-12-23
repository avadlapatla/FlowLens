import Darwin
import Foundation
import Security

/// Resolves truncated `nettop` process names (15-char `MAXCOMLEN`) into full macOS app names,
/// parent app groups, bundle identifiers, executable paths, working directories, and code-signing authorities.
/// Thread-safe and free of AppKit calls so it can safely run on background parsing queues.
public final class ProcessMetadataResolver: @unchecked Sendable {
    public static let shared = ProcessMetadataResolver()

    private struct CacheKey: Hashable {
        let pid: Int32
        let rawName: String
        let startTimeSeconds: UInt64
    }

    private struct CacheEntry {
        let metadata: ProcessMetadata
        let cachedAt: Date
        let isComplete: Bool
    }

    private let lock = NSLock()
    private var cache: [CacheKey: CacheEntry] = [:]

    public init() {}

    public func resolve(pid: Int32, rawName: String) -> ProcessMetadata {
        let startSec = processStartTime(for: pid)
        let key = CacheKey(pid: pid, rawName: rawName, startTimeSeconds: startSec)
        let now = Date()

        lock.lock()
        if let entry = cache[key] {
            // Re-probe incomplete/transient entries after 15s; keep complete entries until PID exits/restarts
            if entry.isComplete || now.timeIntervalSince(entry.cachedAt) < 15.0 {
                lock.unlock()
                return entry.metadata
            }
        }
        lock.unlock()

        let metadata = computeMetadata(pid: pid, rawName: rawName)
        let isComplete = metadata.executablePath != nil || metadata.signingIdentity != nil

        lock.lock()
        if cache.count >= 512 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = CacheEntry(metadata: metadata, cachedAt: now, isComplete: isComplete)
        lock.unlock()

        return metadata
    }

    private func computeMetadata(pid: Int32, rawName: String) -> ProcessMetadata {
        let execPath = executablePath(for: pid)
        let cwd = workingDirectory(for: pid)

        var displayName = rawName
        var bundleID: String?

        if let execPath {
            let binaryName = URL(fileURLWithPath: execPath).lastPathComponent
            if !binaryName.isEmpty {
                displayName = binaryName
            }
            if let appBundle = enclosingAppBundle(for: execPath),
               let bundle = Bundle(url: appBundle) {
                bundleID = bundle.bundleIdentifier
                if let appName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
                   !appName.isEmpty {
                    displayName = appName
                }
            }
        }

        let signing = signingInfo(for: pid)
        let groupName = normalizedGroupName(displayName: displayName, rawName: rawName, bundleID: bundleID)
        let fallbackSymbol = iconSymbol(for: groupName, isApple: signing.isApple)

        return ProcessMetadata(
            pid: pid,
            rawName: rawName,
            displayName: displayName,
            groupName: groupName,
            bundleIdentifier: bundleID,
            executablePath: execPath,
            workingDirectory: cwd,
            signingIdentity: signing.authority,
            isAppleSigned: signing.isApple,
            iconSymbolFallback: fallbackSymbol
        )
    }

    private func processStartTime(for pid: Int32) -> UInt64 {
        var bsdInfo = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.stride
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, Int32(size))
        guard result == size else { return 0 }
        return bsdInfo.pbi_start_tvsec
    }

    private func executablePath(for pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let result = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard result > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(result)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func workingDirectory(for pid: Int32) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = MemoryLayout<proc_vnodepathinfo>.stride
        let result = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, Int32(size))
        guard result == size else { return nil }

        let path = withUnsafeBytes(of: vnodeInfo.pvi_cdir.vip_path) { rawBuffer -> String in
            let bytes = rawBuffer.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return path.isEmpty || path == "/" ? nil : path
    }

    private func enclosingAppBundle(for executablePath: String) -> URL? {
        var url = URL(fileURLWithPath: executablePath)
        var outermostApp: URL?
        while url.pathComponents.count > 1 {
            if url.pathExtension == "app" {
                outermostApp = url
            }
            url.deleteLastPathComponent()
        }
        return outermostApp
    }

    private func signingInfo(for pid: Int32) -> (authority: String?, isApple: Bool) {
        let attributes: [CFString: Any] = [kSecGuestAttributePid: pid]
        var secCode: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &secCode) == errSecSuccess,
              let code = secCode else {
            return (nil, false)
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let sCode = staticCode else {
            return (nil, false)
        }

        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any] else {
            return (nil, false)
        }

        let identifier = info[kSecCodeInfoIdentifier as String] as? String ?? ""
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leaf = certs.first {
            var commonName: CFString?
            if SecCertificateCopyCommonName(leaf, &commonName) == errSecSuccess,
               let cn = commonName as String? {
                if cn.contains("Apple") || identifier.hasPrefix("com.apple.") {
                    return ("Signed by Apple", true)
                }
                let cleaned = cn
                    .replacingOccurrences(of: "Developer ID Application: ", with: "")
                    .replacingOccurrences(of: "Apple Distribution: ", with: "")
                return ("Signed by \(cleaned)", false)
            }
        }

        if identifier.hasPrefix("com.apple.") {
            return ("Signed by Apple", true)
        }
        return (nil, false)
    }

    private func normalizedGroupName(displayName: String, rawName: String, bundleID: String?) -> String {
        let lower = displayName.lowercased()
        let rawLower = rawName.lowercased()

        if lower == "cloudd" || lower == "bird" || lower == "fileproviderd" || rawLower.hasPrefix("cloudd") {
            return "iCloud Drive"
        }
        if lower == "apsd" { return "Apple Push" }
        if lower == "mdnsresponder" { return "Bonjour / DNS" }
        if lower == "nsurlsessiond" { return "macOS Background Sync" }
        if lower == "trustd" { return "Apple Security Trust" }
        if lower == "rapportd" { return "Continuity & Handoff" }
        if lower == "sharingd" { return "AirDrop & Sharing" }
        if lower == "controlcenter" { return "Control Center" }
        if lower.contains("google chrome") { return "Google Chrome" }
        if lower.contains("docker") || lower.contains("com.docker") { return "Docker" }
        if lower.contains("figma") { return "Figma" }
        if lower.contains("spotify") { return "Spotify" }
        if lower.contains("slack") { return "Slack" }
        if lower.contains("safari") || bundleID == "com.apple.Safari" { return "Safari" }
        if lower.contains("firefox") { return "Firefox" }
        if lower.contains("arc") && bundleID?.contains("browsercompany") == true { return "Arc" }
        if lower.contains("code helper") || bundleID == "com.microsoft.VSCode" { return "VS Code" }

        return displayName
    }

    private func iconSymbol(for name: String, isApple: Bool) -> String {
        let lower = name.lowercased()
        if lower.contains("icloud") { return "icloud.fill" }
        if lower.contains("chrome") || lower.contains("safari") || lower.contains("firefox") || lower.contains("arc") {
            return "globe"
        }
        if lower.contains("spotify") || lower.contains("music") { return "music.note" }
        if lower.contains("docker") { return "shippingbox.fill" }
        if lower.contains("node") || lower.contains("vite") || lower.contains("python") || lower.contains("ruby") {
            return "terminal.fill"
        }
        if lower.contains("postgres") || lower.contains("redis") || lower.contains("mysql") {
            return "cylinder.split.1x2.fill"
        }
        if lower.contains("figma") { return "paintbrush.pointed.fill" }
        if lower.contains("bonjour") || lower.contains("dns") { return "dot.radiowaves.left.and.right" }
        if lower.contains("continuity") || lower.contains("airdrop") || lower.contains("push") {
            return "antenna.radiowaves.left.and.right"
        }
        return isApple ? "apple.logo" : "app.fill"
    }
}
