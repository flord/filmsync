import Foundation
import Network
import SyncCore

/// Keeps a connection to the Bitwig extension, reconnecting whenever it drops.
@MainActor final class BridgeClient {
  var onMessage: (BridgeMessage) -> Void = { _ in }
  var onConnected: (Bool) -> Void = { _ in }

  private var connection: NWConnection?
  private var buffer = LineBuffer()
  private var ready = false
  private let port: NWEndpoint.Port

  init(port: UInt16 = 47800) { self.port = NWEndpoint.Port(rawValue: port)! }

  func start() {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let c = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: nil, tcp: tcp))
    connection = c
    buffer = LineBuffer()
    c.stateUpdateHandler = { [weak self] state in
      MainActor.assumeIsolated {
        guard let self, self.connection === c else { return }
        switch state {
        case .ready:
          self.ready = true
          self.onConnected(true)
          self.receive(on: c)
        case .waiting, .failed: self.retry(c)
        default: break
        }
      }
    }
    c.start(queue: .main)
  }

  func send(_ command: String, _ values: [String: Any] = [:]) {
    guard ready, let connection else { return }
    var object = values
    object["cmd"] = command
    guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
    data.append(0x0A)
    connection.send(content: data, completion: .contentProcessed { _ in })
  }

  private func receive(on c: NWConnection) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, self.connection === c else { return }
        for line in self.buffer.append(data ?? Data()) {
          if let m = try? BridgeMessage.decode(line) { self.onMessage(m) }
        }
        if done || error != nil { self.retry(c) } else { self.receive(on: c) }
      }
    }
  }

  private func retry(_ c: NWConnection) {
    c.cancel()
    connection = nil
    if ready { ready = false; onConnected(false) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      MainActor.assumeIsolated { if self?.connection == nil { self?.start() } }
    }
  }
}
