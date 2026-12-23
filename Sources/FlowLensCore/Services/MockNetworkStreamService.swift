import Foundation

/// Generates realistic, smoothly oscillating simulated network traffic for both Flow and Local Ports modes.
public final class MockNetworkStreamService: NetworkStreamProtocol, @unchecked Sendable {
    public let streamName = "Mock Traffic"
    private let intervalSeconds: TimeInterval

    public init(intervalSeconds: TimeInterval = 1.5) {
        self.intervalSeconds = intervalSeconds
    }

    public func snapshots() -> AsyncStream<NetworkSnapshot> {
        let interval = intervalSeconds
        return AsyncStream { continuation in
            let task = Task {
                var tick: Int = 0
                var totalsIn: [String: UInt64] = [
                    "iCloud Drive": 1_240_000_000,
                    "Google Chrome": 520_000_000,
                    "Spotify": 284_000_000,
                    "Figma": 96_000_000,
                    "Docker": 44_000_000,
                    "node": 18_400_000,
                    "postgres": 9_100_000,
                    "vite": 5_600_000,
                    "redis-server": 2_300_000
                ]
                var totalsOut: [String: UInt64] = [
                    "iCloud Drive": 210_000_000,
                    "Google Chrome": 64_000_000,
                    "Spotify": 12_000_000,
                    "Figma": 148_000_000,
                    "Docker": 18_000_000,
                    "node": 14_200_000,
                    "postgres": 7_400_000,
                    "vite": 4_100_000,
                    "redis-server": 1_900_000
                ]

                while !Task.isCancelled {
                    let phase = Double(tick) * 0.45
                    let snap = Self.makeSnapshot(
                        phase: phase,
                        interval: interval,
                        totalsIn: &totalsIn,
                        totalsOut: &totalsOut
                    )
                    continuation.yield(snap)
                    tick += 1
                    try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func makeSnapshot(
        phase: Double,
        interval: TimeInterval,
        totalsIn: inout [String: UInt64],
        totalsOut: inout [String: UInt64]
    ) -> NetworkSnapshot {
        func wave(_ base: Double, amp: Double, freq: Double, offset: Double = 0) -> Double {
            max(0, base + sin(phase * freq + offset) * amp + cos(phase * freq * 0.5 + offset) * (amp * 0.35))
        }

        // 1. iCloud Drive (heavy download + steady upload to Apple)
        let icloudIn = wave(10_800_000, amp: 2_600_000, freq: 0.7)
        let icloudOut = wave(1_380_000, amp: 420_000, freq: 0.9, offset: 1.1)
        totalsIn["iCloud Drive", default: 0] &+= UInt64(icloudIn * interval)
        totalsOut["iCloud Drive", default: 0] &+= UInt64(icloudOut * interval)

        let icloudMeta = ProcessMetadata(
            pid: 512,
            rawName: "cloudd",
            displayName: "iCloud Drive",
            groupName: "iCloud Drive",
            bundleIdentifier: "com.apple.cloudd",
            executablePath: "/System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd",
            signingIdentity: "Signed by Apple",
            isAppleSigned: true,
            iconSymbolFallback: "icloud.fill"
        )
        let icloudConns = [
            SocketConnection(
                id: "mock-icloud-1",
                pid: 512,
                processName: "iCloud Drive",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 54210),
                remote: NetworkEndpoint(host: "17.253.144.10", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: icloudIn * 0.72,
                bytesOutPerSec: icloudOut * 0.65,
                totalBytesIn: UInt64(Double(totalsIn["iCloud Drive", default: 0]) * 0.72),
                totalBytesOut: UInt64(Double(totalsOut["iCloud Drive", default: 0]) * 0.65),
                destinationOrg: "Apple",
                destinationRegion: "United States",
                reverseHostname: "icloud-content.com"
            ),
            SocketConnection(
                id: "mock-icloud-2",
                pid: 512,
                processName: "iCloud Drive",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 54218),
                remote: NetworkEndpoint(host: "17.57.144.184", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: icloudIn * 0.28,
                bytesOutPerSec: icloudOut * 0.35,
                totalBytesIn: UInt64(Double(totalsIn["iCloud Drive", default: 0]) * 0.28),
                totalBytesOut: UInt64(Double(totalsOut["iCloud Drive", default: 0]) * 0.35),
                destinationOrg: "Apple",
                destinationRegion: "United States",
                reverseHostname: "gateway.icloud.com"
            )
        ]

        // 2. Google Chrome (multi-destination fan-out: Cloudflare, AWS, Google)
        let chromeCloudflareIn = wave(3_100_000, amp: 950_000, freq: 1.1, offset: 0.4)
        let chromeAWSIn = wave(1_150_000, amp: 380_000, freq: 0.8, offset: 2.0)
        let chromeGoogleIn = wave(780_000, amp: 240_000, freq: 1.3, offset: 3.1)
        let chromeOut = wave(360_000, amp: 110_000, freq: 1.0, offset: 0.8)
        let chromeTotalIn = chromeCloudflareIn + chromeAWSIn + chromeGoogleIn
        totalsIn["Google Chrome", default: 0] &+= UInt64(chromeTotalIn * interval)
        totalsOut["Google Chrome", default: 0] &+= UInt64(chromeOut * interval)

        let chromeMeta = ProcessMetadata(
            pid: 1842,
            rawName: "Google Chrome H",
            displayName: "Google Chrome",
            groupName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            signingIdentity: "Signed by Google LLC",
            isAppleSigned: false,
            iconSymbolFallback: "globe"
        )
        let chromeConns = [
            SocketConnection(
                id: "mock-chrome-cf",
                pid: 1842,
                processName: "Google Chrome",
                proto: .udp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 55102),
                remote: NetworkEndpoint(host: "104.18.32.7", port: 443),
                interfaceName: "en0",
                state: .udp,
                bytesInPerSec: chromeCloudflareIn,
                bytesOutPerSec: chromeOut * 0.5,
                totalBytesIn: 310_000_000,
                totalBytesOut: 32_000_000,
                destinationOrg: "Cloudflare",
                destinationRegion: "Global",
                reverseHostname: "edge.cloudflare.net"
            ),
            SocketConnection(
                id: "mock-chrome-aws",
                pid: 1844,
                processName: "Google Chrome",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 55119),
                remote: NetworkEndpoint(host: "52.94.236.248", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: chromeAWSIn,
                bytesOutPerSec: chromeOut * 0.3,
                totalBytesIn: 140_000_000,
                totalBytesOut: 18_000_000,
                destinationOrg: "AWS",
                destinationRegion: "US-West",
                reverseHostname: "d2k8.cloudfront.net"
            ),
            SocketConnection(
                id: "mock-chrome-goog",
                pid: 1848,
                processName: "Google Chrome",
                proto: .udp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 55131),
                remote: NetworkEndpoint(host: "142.250.191.46", port: 443),
                interfaceName: "en0",
                state: .udp,
                bytesInPerSec: chromeGoogleIn,
                bytesOutPerSec: chromeOut * 0.2,
                totalBytesIn: 70_000_000,
                totalBytesOut: 14_000_000,
                destinationOrg: "Google",
                destinationRegion: "United States",
                reverseHostname: "sfo07s17-in-f14.1e100.net"
            )
        ]

        // 3. Spotify
        let spotifyIn = wave(1_640_000, amp: 390_000, freq: 0.55, offset: 1.7)
        let spotifyOut = wave(48_000, amp: 16_000, freq: 0.7)
        totalsIn["Spotify", default: 0] &+= UInt64(spotifyIn * interval)
        totalsOut["Spotify", default: 0] &+= UInt64(spotifyOut * interval)

        let spotifyMeta = ProcessMetadata(
            pid: 2210,
            rawName: "Spotify",
            displayName: "Spotify",
            groupName: "Spotify",
            bundleIdentifier: "com.spotify.client",
            executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
            signingIdentity: "Signed by Spotify",
            isAppleSigned: false,
            iconSymbolFallback: "music.note"
        )
        let spotifyConns = [
            SocketConnection(
                id: "mock-spotify-1",
                pid: 2210,
                processName: "Spotify",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 56011),
                remote: NetworkEndpoint(host: "35.186.224.25", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: spotifyIn,
                bytesOutPerSec: spotifyOut,
                totalBytesIn: totalsIn["Spotify", default: 0],
                totalBytesOut: totalsOut["Spotify", default: 0],
                destinationOrg: "Spotify CDN",
                destinationRegion: "Europe",
                reverseHostname: "audio-ak-spotify-com.akamaized.net"
            )
        ]

        // 4. Figma (upload-dominant to Cloudflare & AWS)
        let figmaIn = wave(210_000, amp: 70_000, freq: 1.0, offset: 2.3)
        let figmaOut = wave(690_000, amp: 230_000, freq: 0.9, offset: 0.5)
        totalsIn["Figma", default: 0] &+= UInt64(figmaIn * interval)
        totalsOut["Figma", default: 0] &+= UInt64(figmaOut * interval)

        let figmaMeta = ProcessMetadata(
            pid: 3104,
            rawName: "Figma",
            displayName: "Figma",
            groupName: "Figma",
            bundleIdentifier: "com.figma.Desktop",
            executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
            signingIdentity: "Signed by Figma, Inc.",
            isAppleSigned: false,
            iconSymbolFallback: "paintbrush.pointed.fill"
        )
        let figmaConns = [
            SocketConnection(
                id: "mock-figma-1",
                pid: 3104,
                processName: "Figma",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 57200),
                remote: NetworkEndpoint(host: "54.230.18.92", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: figmaIn * 0.6,
                bytesOutPerSec: figmaOut * 0.75,
                totalBytesIn: 60_000_000,
                totalBytesOut: 110_000_000,
                destinationOrg: "AWS",
                destinationRegion: "US-West",
                reverseHostname: "multiplayer.figma.com"
            ),
            SocketConnection(
                id: "mock-figma-2",
                pid: 3104,
                processName: "Figma",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 57209),
                remote: NetworkEndpoint(host: "104.18.21.44", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: figmaIn * 0.4,
                bytesOutPerSec: figmaOut * 0.25,
                totalBytesIn: 36_000_000,
                totalBytesOut: 38_000_000,
                destinationOrg: "Cloudflare",
                destinationRegion: "Global",
                reverseHostname: "static.figma.com"
            )
        ]

        // 5. Docker Engine (both remote pull & local :8080 LAN binding)
        let dockerIn = wave(195_000, amp: 80_000, freq: 0.6, offset: 3.4)
        let dockerOut = wave(62_000, amp: 24_000, freq: 0.8)
        totalsIn["Docker", default: 0] &+= UInt64(dockerIn * interval)
        totalsOut["Docker", default: 0] &+= UInt64(dockerOut * interval)

        let dockerMeta = ProcessMetadata(
            pid: 892,
            rawName: "com.docker.back",
            displayName: "Docker Engine",
            groupName: "Docker",
            bundleIdentifier: "com.docker.docker",
            executablePath: "/Applications/Docker.app/Contents/MacOS/Docker",
            signingIdentity: "Signed by Docker Inc",
            isAppleSigned: false,
            iconSymbolFallback: "shippingbox.fill"
        )
        let dockerConns = [
            SocketConnection(
                id: "mock-docker-remote",
                pid: 892,
                processName: "Docker Engine",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 58012),
                remote: NetworkEndpoint(host: "52.201.44.12", port: 443),
                interfaceName: "en0",
                state: .established,
                bytesInPerSec: dockerIn * 0.7,
                bytesOutPerSec: dockerOut * 0.7,
                totalBytesIn: totalsIn["Docker", default: 0],
                totalBytesOut: totalsOut["Docker", default: 0],
                destinationOrg: "AWS",
                destinationRegion: "US-West",
                reverseHostname: "registry-1.docker.io"
            ),
            SocketConnection(
                id: "mock-docker-listen",
                pid: 892,
                processName: "Docker Engine",
                proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.14", port: 8080),
                remote: NetworkEndpoint(host: "*", port: nil),
                interfaceName: "en0",
                state: .listen,
                bytesInPerSec: dockerIn * 0.3,
                bytesOutPerSec: dockerOut * 0.3,
                totalBytesIn: 8_200_000,
                totalBytesOut: 4_100_000,
                destinationOrg: "LAN",
                destinationRegion: "192.168.1.14"
            )
        ]

        // 6. Local Dev Services (node :3000, postgres :5432, vite :5173, redis :6379)
        let nodeIn = wave(420_000, amp: 130_000, freq: 1.2)
        let nodeOut = wave(310_000, amp: 90_000, freq: 1.0, offset: 0.9)
        totalsIn["node", default: 0] &+= UInt64(nodeIn * interval)
        totalsOut["node", default: 0] &+= UInt64(nodeOut * interval)

        let nodeMeta = ProcessMetadata(
            pid: 4821,
            rawName: "node",
            displayName: "node",
            groupName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "~/work/flowlens-web",
            iconSymbolFallback: "terminal.fill"
        )
        let nodeConns = [
            SocketConnection(
                id: "mock-node-listen",
                pid: 4821,
                processName: "node",
                proto: .tcp4,
                local: NetworkEndpoint(host: "127.0.0.1", port: 3000),
                remote: NetworkEndpoint(host: "*", port: nil),
                interfaceName: "lo0",
                state: .listen,
                bytesInPerSec: nodeIn * 0.4,
                bytesOutPerSec: nodeOut * 0.4,
                totalBytesIn: totalsIn["node", default: 0] / 2,
                totalBytesOut: totalsOut["node", default: 0] / 2,
                destinationOrg: "localhost",
                destinationRegion: "127.0.0.1"
            ),
            SocketConnection(
                id: "mock-node-estab",
                pid: 4821,
                processName: "node",
                proto: .tcp4,
                local: NetworkEndpoint(host: "127.0.0.1", port: 3000),
                remote: NetworkEndpoint(host: "127.0.0.1", port: 54192),
                interfaceName: "lo0",
                state: .established,
                bytesInPerSec: nodeIn * 0.6,
                bytesOutPerSec: nodeOut * 0.6,
                totalBytesIn: totalsIn["node", default: 0] / 2,
                totalBytesOut: totalsOut["node", default: 0] / 2,
                destinationOrg: "localhost",
                destinationRegion: "127.0.0.1"
            )
        ]

        let pgIn = wave(145_000, amp: 45_000, freq: 0.9, offset: 1.5)
        let pgOut = wave(120_000, amp: 40_000, freq: 0.8)
        let pgMeta = ProcessMetadata(
            pid: 1104,
            rawName: "postgres",
            displayName: "postgres",
            groupName: "postgres",
            executablePath: "/opt/homebrew/opt/postgresql@16/bin/postgres",
            workingDirectory: "/opt/homebrew/var/postgresql@16",
            iconSymbolFallback: "cylinder.split.1x2.fill"
        )
        let pgConns = [
            SocketConnection(
                id: "mock-pg-listen",
                pid: 1104,
                processName: "postgres",
                proto: .tcp4,
                local: NetworkEndpoint(host: "127.0.0.1", port: 5432),
                remote: NetworkEndpoint(host: "*", port: nil),
                interfaceName: "lo0",
                state: .listen,
                bytesInPerSec: pgIn,
                bytesOutPerSec: pgOut,
                totalBytesIn: totalsIn["postgres", default: 0],
                totalBytesOut: totalsOut["postgres", default: 0],
                destinationOrg: "localhost",
                destinationRegion: "127.0.0.1"
            )
        ]

        let viteIn = wave(92_000, amp: 35_000, freq: 1.4, offset: 2.1)
        let viteOut = wave(168_000, amp: 52_000, freq: 1.3, offset: 0.3)
        let viteMeta = ProcessMetadata(
            pid: 5109,
            rawName: "vite",
            displayName: "vite",
            groupName: "vite",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "~/work/flowlens-docs",
            iconSymbolFallback: "bolt.fill"
        )
        let viteConns = [
            SocketConnection(
                id: "mock-vite-listen",
                pid: 5109,
                processName: "vite",
                proto: .tcp6,
                local: NetworkEndpoint(host: "::1", port: 5173),
                remote: NetworkEndpoint(host: "*", port: nil),
                interfaceName: "lo0",
                state: .listen,
                bytesInPerSec: viteIn,
                bytesOutPerSec: viteOut,
                totalBytesIn: totalsIn["vite", default: 0],
                totalBytesOut: totalsOut["vite", default: 0],
                destinationOrg: "Loopback IPv6",
                destinationRegion: "::1"
            )
        ]

        let redisIn = wave(38_000, amp: 14_000, freq: 1.1, offset: 0.7)
        let redisOut = wave(34_000, amp: 12_000, freq: 1.1, offset: 1.7)
        let redisMeta = ProcessMetadata(
            pid: 1240,
            rawName: "redis-server",
            displayName: "redis-server",
            groupName: "redis-server",
            executablePath: "/opt/homebrew/bin/redis-server",
            iconSymbolFallback: "cylinder.split.1x2.fill"
        )
        let redisConns = [
            SocketConnection(
                id: "mock-redis-listen",
                pid: 1240,
                processName: "redis-server",
                proto: .tcp4,
                local: NetworkEndpoint(host: "127.0.0.1", port: 6379),
                remote: NetworkEndpoint(host: "*", port: nil),
                interfaceName: "lo0",
                state: .listen,
                bytesInPerSec: redisIn,
                bytesOutPerSec: redisOut,
                totalBytesIn: totalsIn["redis-server", default: 0],
                totalBytesOut: totalsOut["redis-server", default: 0],
                destinationOrg: "localhost",
                destinationRegion: "127.0.0.1"
            )
        ]

        let processes: [ProcessTrafficSummary] = [
            ProcessTrafficSummary(
                id: "iCloud Drive",
                pids: [512],
                metadata: icloudMeta,
                bytesInPerSec: icloudIn,
                bytesOutPerSec: icloudOut,
                totalBytesIn: totalsIn["iCloud Drive", default: 0],
                totalBytesOut: totalsOut["iCloud Drive", default: 0],
                connections: icloudConns
            ),
            ProcessTrafficSummary(
                id: "Google Chrome",
                pids: [1842, 1844, 1848],
                metadata: chromeMeta,
                bytesInPerSec: chromeTotalIn,
                bytesOutPerSec: chromeOut,
                totalBytesIn: totalsIn["Google Chrome", default: 0],
                totalBytesOut: totalsOut["Google Chrome", default: 0],
                connections: chromeConns
            ),
            ProcessTrafficSummary(
                id: "Spotify",
                pids: [2210],
                metadata: spotifyMeta,
                bytesInPerSec: spotifyIn,
                bytesOutPerSec: spotifyOut,
                totalBytesIn: totalsIn["Spotify", default: 0],
                totalBytesOut: totalsOut["Spotify", default: 0],
                connections: spotifyConns
            ),
            ProcessTrafficSummary(
                id: "Figma",
                pids: [3104],
                metadata: figmaMeta,
                bytesInPerSec: figmaIn,
                bytesOutPerSec: figmaOut,
                totalBytesIn: totalsIn["Figma", default: 0],
                totalBytesOut: totalsOut["Figma", default: 0],
                connections: figmaConns
            ),
            ProcessTrafficSummary(
                id: "Docker",
                pids: [892],
                metadata: dockerMeta,
                bytesInPerSec: dockerIn,
                bytesOutPerSec: dockerOut,
                totalBytesIn: totalsIn["Docker", default: 0],
                totalBytesOut: totalsOut["Docker", default: 0],
                connections: dockerConns
            ),
            ProcessTrafficSummary(
                id: "node",
                pids: [4821],
                metadata: nodeMeta,
                bytesInPerSec: nodeIn,
                bytesOutPerSec: nodeOut,
                totalBytesIn: totalsIn["node", default: 0],
                totalBytesOut: totalsOut["node", default: 0],
                connections: nodeConns
            ),
            ProcessTrafficSummary(
                id: "postgres",
                pids: [1104],
                metadata: pgMeta,
                bytesInPerSec: pgIn,
                bytesOutPerSec: pgOut,
                totalBytesIn: totalsIn["postgres", default: 0],
                totalBytesOut: totalsOut["postgres", default: 0],
                connections: pgConns
            ),
            ProcessTrafficSummary(
                id: "vite",
                pids: [5109],
                metadata: viteMeta,
                bytesInPerSec: viteIn,
                bytesOutPerSec: viteOut,
                totalBytesIn: totalsIn["vite", default: 0],
                totalBytesOut: totalsOut["vite", default: 0],
                connections: viteConns
            ),
            ProcessTrafficSummary(
                id: "redis-server",
                pids: [1240],
                metadata: redisMeta,
                bytesInPerSec: redisIn,
                bytesOutPerSec: redisOut,
                totalBytesIn: totalsIn["redis-server", default: 0],
                totalBytesOut: totalsOut["redis-server", default: 0],
                connections: redisConns
            )
        ]

        let totalIn = processes.reduce(0.0) { $0 + $1.bytesInPerSec }
        let totalOut = processes.reduce(0.0) { $0 + $1.bytesOutPerSec }

        return NetworkSnapshot(
            timestamp: Date(),
            intervalSeconds: interval,
            processes: processes,
            totalBytesInPerSec: totalIn,
            totalBytesOutPerSec: totalOut,
            isMock: true
        )
    }
}
