import Foundation
import Network
import BTBridgeCore

/// TCP client to the broker. Connects outward, frames newline-delimited JSON,
/// and applies real backpressure (one in-flight send at a time). All callbacks
/// are delivered on the main actor.
@MainActor
final class TcpClient {
    var onCommand: ((BrokerCommand) -> Void)?
    var onStateChange: ((Bool) -> Void)?
    private(set) var isConnected = false

    private var connection: NWConnection?
    private var framer = LineFramer()
    private let queue = DispatchQueue(label: "btbridge.tcp")

    // Outbound backpressure: serialized sends, one in flight.
    private var sendBuffer: [Data] = []
    private var sending = false

    func connect(host: String, port: UInt16) {
        disconnect()
        framer = LineFramer()
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.handleState(state) }
        }
        conn.start(queue: queue)
        receiveLoop(conn)
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
        sendBuffer.removeAll()
        sending = false
        if isConnected { isConnected = false; onStateChange?(false) }
    }

    func send(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        sendBuffer.append(data)
        pump()
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isConnected = true
            onStateChange?(true)
            pump()
        case .failed, .cancelled:
            if isConnected { isConnected = false; onStateChange?(false) }
        default:
            break
        }
    }

    private func pump() {
        guard !sending, isConnected, let conn = connection, !sendBuffer.isEmpty else { return }
        sending = true
        let next = sendBuffer.removeFirst()
        conn.send(content: next, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in
                self?.sending = false
                self?.pump()
            }
        })
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                if let data, !data.isEmpty {
                    for line in self.framer.append(data) {
                        self.onCommand?(BrokerCommand(fromLine: line))
                    }
                }
                if isComplete || error != nil {
                    self.disconnect()
                    return
                }
                if let current = self.connection, current === conn {
                    self.receiveLoop(conn)
                }
            }
        }
    }
}
