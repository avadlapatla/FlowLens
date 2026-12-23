import Foundation

public protocol NetworkStreamProtocol: Sendable {
    var streamName: String { get }
    func snapshots() -> AsyncStream<NetworkSnapshot>
}
