import AppKit
import SwiftUI

enum FlowLensTheme {
    // Obsidian canvas & glass surfaces
    static let canvasBackground = Color(red: 0.031, green: 0.043, blue: 0.071)   // #080B12
    static let panelSurface = Color(red: 0.059, green: 0.078, blue: 0.125)       // #0F1420
    static let cardSurface = Color(red: 0.082, green: 0.106, blue: 0.165)        // #151B2A
    static let cardHover = Color(red: 0.105, green: 0.135, blue: 0.210)
    static let hairlineBorder = Color.white.opacity(0.09)
    static let specularHighlight = Color.white.opacity(0.18)

    // Flow accents
    static let downloadCyan = Color(red: 0.220, green: 0.741, blue: 0.973)       // #38BDF8
    static let downloadElectric = Color(red: 0.133, green: 0.827, blue: 0.933)   // #22D3EE
    static let uploadAmber = Color(red: 0.961, green: 0.620, blue: 0.043)        // #F59E0B
    static let uploadCoral = Color(red: 0.984, green: 0.443, blue: 0.522)        // #FB7185
    static let listenGreen = Color(red: 0.204, green: 0.827, blue: 0.600)        // #34D399

    // Typography inks
    static let primaryText = Color(red: 0.973, green: 0.980, blue: 0.988)        // #F8FAFC
    static let secondaryText = Color(red: 0.580, green: 0.639, blue: 0.722)      // #94A3B8
    static let tertiaryText = Color(red: 0.400, green: 0.460, blue: 0.550)

    static let iridescentBorder = LinearGradient(
        colors: [
            downloadCyan.opacity(0.75),
            Color(red: 0.65, green: 0.54, blue: 0.98).opacity(0.75),
            uploadCoral.opacity(0.75)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let prismGradient = LinearGradient(
        colors: [downloadElectric, Color(red: 0.56, green: 0.46, blue: 0.98), uploadAmber],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Resolves native macOS `.app` icons on the main actor with bounded positive + negative caching.
@MainActor
final class AppIconCache {
    static let shared = AppIconCache()

    private enum CacheEntry {
        case image(NSImage)
        case missing
    }

    private var cache: [String: CacheEntry] = [:]
    private let maxEntries = 256

    func icon(bundleIdentifier: String?, executablePath: String?) -> NSImage? {
        let key = bundleIdentifier ?? executablePath ?? ""
        guard !key.isEmpty else { return nil }

        if let entry = cache[key] {
            switch entry {
            case .image(let img): return img
            case .missing: return nil
            }
        }

        let resolved = lookupIcon(bundleIdentifier: bundleIdentifier, executablePath: executablePath)
        if cache.count >= maxEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = resolved.map { .image($0) } ?? .missing
        return resolved
    }

    private func lookupIcon(bundleIdentifier: String?, executablePath: String?) -> NSImage? {
        if let bundleID = bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }

        if let execPath = executablePath,
           let appURL = enclosingAppURL(from: execPath) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }

        return nil
    }

    private func enclosingAppURL(from path: String) -> URL? {
        var url = URL(fileURLWithPath: path)
        var outermost: URL?
        while url.pathComponents.count > 1 {
            if url.pathExtension == "app" {
                outermost = url
            }
            url.deleteLastPathComponent()
        }
        return outermost
    }
}

struct FlowLensPrismMark: View {
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(FlowLensTheme.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .stroke(FlowLensTheme.prismGradient, lineWidth: 1.2)
                )
            Image(systemName: "triangle.fill")
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(FlowLensTheme.prismGradient)
                .shadow(color: FlowLensTheme.downloadCyan.opacity(0.6), radius: 4)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
