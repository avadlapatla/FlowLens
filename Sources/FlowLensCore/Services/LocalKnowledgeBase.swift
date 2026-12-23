import Foundation

public struct ProcessExplanation: Sendable, Equatable {
    public let summary: String
    public let category: String
    public let sourceBadge: String

    public init(summary: String, category: String, sourceBadge: String) {
        self.summary = summary
        self.category = category
        self.sourceBadge = sourceBadge
    }
}

/// Curated offline catalog of common macOS system daemons, everyday apps, and developer ports.
/// Provides instant, accurate, zero-hallucination explanations even without an LLM.
public enum LocalKnowledgeBase {
    public static func lookupProcess(name: String, rawName: String? = nil, listeningPort: Int? = nil) -> ProcessExplanation? {
        let candidates = [name.lowercased(), rawName?.lowercased()].compactMap { $0 }

        for key in candidates {
            if let hit = processCatalog[key] {
                return hit
            }
        }

        // Prefix/contains matches for grouped names
        let lower = name.lowercased()
        if lower.contains("icloud") {
            return ProcessExplanation(
                summary: "iCloud Drive syncs your Documents, Desktop, and app files securely with Apple's servers over encrypted HTTPS.",
                category: "Cloud Sync",
                sourceBadge: "Local · Catalog"
            )
        }
        if lower.contains("chrome") {
            return ProcessExplanation(
                summary: "Google Chrome loads web pages, media streams, and background tab updates across CDNs and web servers.",
                category: "Web Browser",
                sourceBadge: "Local · Catalog"
            )
        }
        if lower.contains("safari") {
            return ProcessExplanation(
                summary: "Safari fetches websites, media, and iCloud tab sync data over encrypted web connections.",
                category: "Web Browser",
                sourceBadge: "Local · Catalog"
            )
        }
        if lower.contains("spotify") {
            return ProcessExplanation(
                summary: "Spotify streams encrypted audio tracks, album artwork, and playback state from its global media CDN.",
                category: "Media Streaming",
                sourceBadge: "Local · Catalog"
            )
        }
        if lower.contains("figma") {
            return ProcessExplanation(
                summary: "Figma syncs live multiplayer canvas edits, design libraries, and asset uploads with Figma's cloud servers.",
                category: "Design Tool",
                sourceBadge: "Local · Catalog"
            )
        }
        if lower.contains("docker") {
            return ProcessExplanation(
                summary: "Docker Engine manages local container networking, image pulls from registries, and forwarded local ports.",
                category: "Container Runtime",
                sourceBadge: "Local · Catalog"
            )
        }

        if let port = listeningPort, let portHit = portCatalog[port] {
            return portHit
        }

        return nil
    }

    public static func lookupPort(_ port: Int) -> ProcessExplanation? {
        portCatalog[port]
    }

    private static let processCatalog: [String: ProcessExplanation] = [
        "apsd": ProcessExplanation(
            summary: "Apple Push Notification daemon maintains a single low-power connection to deliver notifications for Messages, Mail, and apps.",
            category: "macOS System",
            sourceBadge: "Local · Catalog"
        ),
        "apple push": ProcessExplanation(
            summary: "Apple Push Notification service maintains a quiet persistent connection so apps receive timely push alerts.",
            category: "macOS System",
            sourceBadge: "Local · Catalog"
        ),
        "mdnsresponder": ProcessExplanation(
            summary: "macOS Bonjour and DNS resolver translates domain names into IP addresses and discovers local printers, AirPlay, and Macs.",
            category: "System DNS",
            sourceBadge: "Local · Catalog"
        ),
        "bonjour / dns": ProcessExplanation(
            summary: "macOS Bonjour and DNS service resolves website addresses and discovers nearby AirPlay, printers, and local devices.",
            category: "System DNS",
            sourceBadge: "Local · Catalog"
        ),
        "rapportd": ProcessExplanation(
            summary: "macOS Continuity daemon handles Handoff, Universal Clipboard, and nearby Apple device discovery over your local network.",
            category: "Continuity",
            sourceBadge: "Local · Catalog"
        ),
        "continuity & handoff": ProcessExplanation(
            summary: "Continuity & Handoff connects your Mac with nearby iPhone and iPad devices for Universal Clipboard and AirDrop.",
            category: "Continuity",
            sourceBadge: "Local · Catalog"
        ),
        "sharingd": ProcessExplanation(
            summary: "macOS Sharing daemon powers AirDrop, Handoff, and Instant Hotspot with nearby Apple devices.",
            category: "Continuity",
            sourceBadge: "Local · Catalog"
        ),
        "airdrop & sharing": ProcessExplanation(
            summary: "AirDrop & Sharing coordinates peer-to-peer transfers and nearby Apple device sharing on your local network.",
            category: "Continuity",
            sourceBadge: "Local · Catalog"
        ),
        "cloudd": ProcessExplanation(
            summary: "iCloud daemon syncs Documents, Desktop, Photos metadata, and app data securely with Apple's iCloud servers.",
            category: "Cloud Sync",
            sourceBadge: "Local · Catalog"
        ),
        "nsurlsessiond": ProcessExplanation(
            summary: "macOS background transfer service completes downloads and uploads for Apple and third-party apps reliably in the background.",
            category: "Background Sync",
            sourceBadge: "Local · Catalog"
        ),
        "trustd": ProcessExplanation(
            summary: "Apple Security Trust checks TLS/SSL certificates to confirm that encrypted websites and signed apps are valid.",
            category: "Security",
            sourceBadge: "Local · Catalog"
        ),
        "controlcenter": ProcessExplanation(
            summary: "macOS Control Center listens on local AirPlay ports so nearby Apple devices can stream audio or screen mirroring.",
            category: "macOS System",
            sourceBadge: "Local · Catalog"
        ),
        "node": ProcessExplanation(
            summary: "Local Node.js runtime serving web or API requests on your machine, typically during frontend or backend development.",
            category: "Local Dev Server",
            sourceBadge: "Local · Catalog"
        ),
        "vite": ProcessExplanation(
            summary: "Vite frontend development server serving live-reloading web assets locally to your browser.",
            category: "Local Dev Server",
            sourceBadge: "Local · Catalog"
        ),
        "postgres": ProcessExplanation(
            summary: "PostgreSQL database server listening locally for SQL connections from development apps and database clients.",
            category: "Local Database",
            sourceBadge: "Local · Catalog"
        ),
        "redis-server": ProcessExplanation(
            summary: "Redis in-memory key-value store serving local caching, queues, and session state for development services.",
            category: "Local Cache",
            sourceBadge: "Local · Catalog"
        )
    ]

    private static let portCatalog: [Int: ProcessExplanation] = [
        53: ProcessExplanation(summary: "Port 53 handles standard DNS domain name lookups.", category: "DNS", sourceBadge: "Local · Port DB"),
        80: ProcessExplanation(summary: "Port 80 serves unencrypted HTTP web traffic.", category: "Web", sourceBadge: "Local · Port DB"),
        443: ProcessExplanation(summary: "Port 443 carries encrypted HTTPS and QUIC web traffic.", category: "Encrypted Web", sourceBadge: "Local · Port DB"),
        3000: ProcessExplanation(summary: "Port 3000 is commonly used by local Node.js, Next.js, or Rails development servers.", category: "Local Dev Server", sourceBadge: "Local · Port DB"),
        5000: ProcessExplanation(summary: "Port 5000 on macOS is used by AirPlay Receiver or local Python/Flask development servers.", category: "AirPlay / Dev", sourceBadge: "Local · Port DB"),
        5173: ProcessExplanation(summary: "Port 5173 is the default local development server port for Vite.", category: "Local Dev Server", sourceBadge: "Local · Port DB"),
        5223: ProcessExplanation(summary: "Port 5223 is used by Apple Push Notification service (APNs) for encrypted push alerts.", category: "Apple Push", sourceBadge: "Local · Port DB"),
        5353: ProcessExplanation(summary: "Port 5353 carries multicast DNS (Bonjour) discovery for local printers, AirPlay, and Macs.", category: "Local Discovery", sourceBadge: "Local · Port DB"),
        5432: ProcessExplanation(summary: "Port 5432 is the standard port for a PostgreSQL relational database server.", category: "Database", sourceBadge: "Local · Port DB"),
        6379: ProcessExplanation(summary: "Port 6379 is the standard port for a Redis in-memory data store.", category: "Cache / Queue", sourceBadge: "Local · Port DB"),
        7000: ProcessExplanation(summary: "Port 7000 on macOS is used by AirPlay Receiver for local media casting.", category: "AirPlay", sourceBadge: "Local · Port DB"),
        8080: ProcessExplanation(summary: "Port 8080 is commonly used by local web proxies, Docker containers, or HTTP dev servers.", category: "Local HTTP", sourceBadge: "Local · Port DB")
    ]
}
