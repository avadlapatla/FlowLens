import Foundation

/// Exports a frozen or live `NetworkSnapshot` to JSON or CSV for inspection and sharing.
public enum SnapshotExporter {
    public static func exportJSON(_ snapshot: NetworkSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    public static func exportCSV(_ snapshot: NetworkSnapshot) -> String {
        var rows: [String] = [
            "timestamp,process,pid,protocol,local_endpoint,remote_endpoint,interface,state,destination_org,destination_region,bytes_in_per_sec,bytes_out_per_sec,total_bytes_in,total_bytes_out"
        ]
        let iso = ISO8601DateFormatter().string(from: snapshot.timestamp)

        for proc in snapshot.processes {
            if proc.connections.isEmpty {
                rows.append([
                    csvEscape(iso),
                    csvEscape(proc.metadata.groupName),
                    "\(proc.primaryPID)",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    String(format: "%.1f", proc.bytesInPerSec),
                    String(format: "%.1f", proc.bytesOutPerSec),
                    "\(proc.totalBytesIn)",
                    "\(proc.totalBytesOut)"
                ].joined(separator: ","))
                continue
            }

            for conn in proc.connections {
                rows.append([
                    csvEscape(iso),
                    csvEscape(proc.metadata.groupName),
                    "\(conn.pid)",
                    conn.proto.rawValue,
                    csvEscape(conn.local.formatted),
                    csvEscape(conn.remote.formatted),
                    csvEscape(conn.interfaceName),
                    conn.state.rawValue,
                    csvEscape(conn.destinationOrg),
                    csvEscape(conn.destinationRegion),
                    String(format: "%.1f", conn.bytesInPerSec),
                    String(format: "%.1f", conn.bytesOutPerSec),
                    "\(conn.totalBytesIn)",
                    "\(conn.totalBytesOut)"
                ].joined(separator: ","))
            }
        }

        return rows.joined(separator: "\n") + "\n"
    }

    private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
