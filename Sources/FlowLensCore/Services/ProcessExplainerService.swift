import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Explains a selected process, port, or destination calmly and factually using verified local metadata
/// plus Apple's on-device `FoundationModels` when available (with instant offline fallback).
public actor ProcessExplainerService {
    private var cache: [String: ProcessExplanation] = [:]

    public init() {}

    public func explain(node: FlowNode, process: ProcessTrafficSummary?) async -> ProcessExplanation {
        let cacheKey = "\(node.id)|\(node.isListening)|\(process?.metadata.executablePath ?? "")"
        if let cached = cache[cacheKey] {
            return cached
        }

        // 1. Try on-device Apple FoundationModels enriched with verified local facts
        if let llmExplanation = await generateOnDeviceExplanation(node: node, process: process) {
            cache[cacheKey] = llmExplanation
            return llmExplanation
        }

        // 2. Fallback to curated local daemon/port catalog
        let primaryPort = process?.listeningPorts.first ?? node.relatedConnections.first?.remote.port ?? node.relatedConnections.first?.local.port
        if let catalogHit = LocalKnowledgeBase.lookupProcess(
            name: node.title,
            rawName: process?.metadata.rawName,
            listeningPort: primaryPort
        ) {
            cache[cacheKey] = catalogHit
            return catalogHit
        }

        // 3. Deterministic factual synthesis from verified local facts
        let fallback = synthesizeDeterministicExplanation(node: node, process: process)
        cache[cacheKey] = fallback
        return fallback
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

            let facts = buildVerifiedFactSheet(node: node, process: process)
            let instructions = """
            You are FlowLens, a calm, factual macOS network visualizer assistant.
            Explain in ONE concise, plain-English sentence (maximum 26 words) what this macOS process, port, or network destination typically does.
            Rules:
            - Be reassuring, neutral, and factual.
            - NEVER claim traffic is malicious, suspicious, a threat, or recommend blocking it.
            - Rely strictly on the verified metadata provided; do not invent details.
            """

            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: facts)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return ProcessExplanation(
                    summary: text,
                    category: node.isListening ? "Local Service" : (node.side == .destination ? "Network Destination" : "macOS App"),
                    sourceBadge: "Local · On-Device AI"
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private func buildVerifiedFactSheet(node: FlowNode, process: ProcessTrafficSummary?) -> String {
        var lines: [String] = []
        lines.append("Name: \(node.title)")
        lines.append("Role: \(node.side == .source ? "Mac process/app" : "Network destination")")
        if let meta = process?.metadata {
            if let signing = meta.signingIdentity { lines.append("Code signature: \(signing)") }
            if let bundleID = meta.bundleIdentifier { lines.append("Bundle ID: \(bundleID)") }
            if let execPath = meta.executablePath { lines.append("Executable: \(execPath)") }
            if let cwd = meta.shortWorkingDirectory { lines.append("Project directory: \(cwd)") }
        }
        if let ports = process?.listeningPorts, !ports.isEmpty {
            lines.append("Listening ports: \(ports.map { ":\($0)" }.joined(separator: ", "))")
        }
        let sampleHosts = Array(Set(node.relatedConnections.compactMap { $0.reverseHostname ?? $0.destinationOrg })).prefix(3)
        if !sampleHosts.isEmpty {
            lines.append("Observed destinations: \(sampleHosts.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }

    private func synthesizeDeterministicExplanation(
        node: FlowNode,
        process: ProcessTrafficSummary?
    ) -> ProcessExplanation {
        if node.side == .destination {
            return ProcessExplanation(
                summary: "\(node.title) is receiving or serving network traffic for \(max(1, node.relatedProcessIDs.count)) active app\(node.relatedProcessIDs.count == 1 ? "" : "s") on your Mac.",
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
