import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Explains a selected process, port, or destination using verified local facts first,
/// falling back to Apple's on-device `FoundationModels` (`@Generable` structured output) for unknown entries.
public actor ProcessExplainerService {
    private var cache: [String: ProcessExplanation] = [:]
    private let maxCacheEntries = 256

    public init() {}

    public func explain(node: FlowNode, process: ProcessTrafficSummary?) async -> ProcessExplanation? {
        let cacheKey = "\(node.id)|\(node.isListening)|\(process?.metadata.executablePath ?? "")"
        if let cached = cache[cacheKey] {
            return cached
        }

        // 1. Check curated local daemon/port catalog first (instant, zero model wake-up)
        let primaryPort = process?.listeningPorts.first
            ?? node.relatedConnections.first?.remote.port
            ?? node.relatedConnections.first?.local.port
        if let catalogHit = LocalKnowledgeBase.lookupProcess(
            name: node.title,
            rawName: process?.metadata.rawName,
            listeningPort: primaryPort
        ) {
            storeInCache(catalogHit, forKey: cacheKey)
            return catalogHit
        }

        // 2. Try on-device Apple FoundationModels for unfamiliar processes/destinations
        if let llmExplanation = await generateOnDeviceExplanation(node: node, process: process) {
            guard !Task.isCancelled else { return nil }
            storeInCache(llmExplanation, forKey: cacheKey)
            return llmExplanation
        }

        guard !Task.isCancelled else { return nil }

        // 3. Deterministic factual synthesis from verified local metadata
        let fallback = synthesizeDeterministicExplanation(node: node, process: process)
        storeInCache(fallback, forKey: cacheKey)
        return fallback
    }

    private func storeInCache(_ explanation: ProcessExplanation, forKey key: String) {
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = explanation
    }

    private func generateOnDeviceExplanation(
        node: FlowNode,
        process: ProcessTrafficSummary?
    ) async -> ProcessExplanation? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard case .available = model.availability else {
                return nil
            }

            let facts = buildSanitizedFactSheet(node: node, process: process)
            let instructions = """
            You summarize macOS processes, local ports, and network destinations for a read-only viewer.
            Write one neutral, factual plain-English sentence using only the verified metadata provided.
            Never claim traffic is malicious or suggest blocking it.
            """

            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: facts, generating: GeneratedProcessSummary.self)
                let text = response.content.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return ProcessExplanation(
                    summary: text,
                    category: response.content.category.rawValue,
                    sourceBadge: "Local · On-Device"
                )
            } catch is CancellationError {
                return nil
            } catch {
                if #available(macOS 27.0, *) {
                    if error is LanguageModelError {
                        return nil
                    }
                }
                return nil
            }
        }
        #endif
        return nil
    }

    private func buildSanitizedFactSheet(node: FlowNode, process: ProcessTrafficSummary?) -> String {
        var lines: [String] = []
        lines.append("Name: \(sanitize(node.title))")
        lines.append("Role: \(node.side == .source ? "Mac process" : "Network destination")")
        if let meta = process?.metadata {
            if let signing = meta.signingIdentity { lines.append("Code signature: \(sanitize(signing))") }
            if let bundleID = meta.bundleIdentifier { lines.append("Bundle ID: \(sanitize(bundleID))") }
            if let execPath = meta.executablePath { lines.append("Executable: \(sanitize(execPath))") }
            if let cwd = meta.shortWorkingDirectory { lines.append("Working directory: \(sanitize(cwd))") }
        }
        if let ports = process?.listeningPorts, !ports.isEmpty {
            lines.append("Listening ports: \(ports.prefix(5).map { ":\($0)" }.joined(separator: ", "))")
        }
        let orgs = Array(Set(node.relatedConnections.map(\.destinationOrg))).sorted().prefix(3)
        if !orgs.isEmpty {
            lines.append("Destination providers: \(orgs.map { sanitize($0) }.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }

    /// Strips control characters/newlines and caps length so untrusted metadata cannot break prompt structure.
    private func sanitize(_ value: String, maxLength: Int = 96) -> String {
        let cleaned = value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= maxLength {
            return cleaned
        }
        return String(cleaned.prefix(maxLength))
    }

    private func synthesizeDeterministicExplanation(
        node: FlowNode,
        process: ProcessTrafficSummary?
    ) -> ProcessExplanation {
        if node.side == .destination {
            return ProcessExplanation(
                summary: "\(node.title) is exchanging network traffic with \(max(1, node.relatedProcessIDs.count)) active app\(node.relatedProcessIDs.count == 1 ? "" : "s") on this Mac.",
                category: "Destination",
                sourceBadge: "Local · Verified"
            )
        }

        if let process, let port = process.listeningPorts.first {
            let scope = node.relatedConnections.contains(where: { !$0.local.isLoopback && !$0.local.isWildcard })
                ? "your local network"
                : "this Mac"
            let dirNote = process.metadata.shortWorkingDirectory.map { " in \($0)" } ?? ""
            return ProcessExplanation(
                summary: "\(node.title) is listening on local port \(port)\(dirNote), accepting connections on \(scope).",
                category: "Local Service",
                sourceBadge: "Local · Verified"
            )
        }

        if let signing = process?.metadata.signingIdentity {
            return ProcessExplanation(
                summary: "\(node.title) (\(signing)) is exchanging network data across \(max(1, node.connectionCount)) active connection\(node.connectionCount == 1 ? "" : "s").",
                category: "macOS App",
                sourceBadge: "Local · Verified"
            )
        }

        return ProcessExplanation(
            summary: "\(node.title) is currently exchanging network data across \(max(1, node.connectionCount)) active socket\(node.connectionCount == 1 ? "" : "s").",
            category: "Active Process",
            sourceBadge: "Local · Verified"
        )
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
private enum GeneratedProcessCategory: String {
    case macOSApp = "macOS App"
    case systemService = "System Service"
    case localService = "Local Service"
    case cloudSync = "Cloud Sync"
    case destination = "Destination"
}

@available(macOS 26.0, *)
@Generable
private struct GeneratedProcessSummary {
    @Guide(description: "One short factual sentence under 25 words")
    let summary: String
    let category: GeneratedProcessCategory
}
#endif
