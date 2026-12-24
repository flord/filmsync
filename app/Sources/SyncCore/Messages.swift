import Foundation

/// Messages from the Bitwig extension. See PROTOCOL.md.
public enum BridgeMessage: Equatable {
  public struct Position: Codable, Equatable {
    public var t: Int64
    public var sec, beats, startSec, startBeats: Double
    public var playing: Bool
    public var tempo: Double?
  }
  public struct State: Codable, Equatable {
    public var project: String?
    public var engine, loop: Bool
    public var loopStartBeats, loopBeats: Double
    public var tsNum, tsDen: Int
  }
  public struct Film: Codable, Equatable {
    public var video, start, tcStart, fps: String
    public init(video: String, start: String, tcStart: String, fps: String) {
      (self.video, self.start, self.tcStart, self.fps) = (video, start, tcStart, fps)
    }
  }
  public struct Pong: Codable, Equatable { public var t0: Double; public var t: Int64 }

  case hello, position(Position), state(State), film(Film), pong(Pong)
  case marked(String), error(String), other(String)

  private struct Header: Decodable { var type: String; var message, name: String? }

  public static func decode(_ line: Data) throws -> BridgeMessage {
    let d = JSONDecoder()
    let h = try d.decode(Header.self, from: line)
    switch h.type {
    case "hello": return .hello
    case "pos": return .position(try d.decode(Position.self, from: line))
    case "state": return .state(try d.decode(State.self, from: line))
    case "film": return .film(try d.decode(Film.self, from: line))
    case "pong": return .pong(try d.decode(Pong.self, from: line))
    case "marked": return .marked(h.name ?? "")
    case "error": return .error(h.message ?? "")
    default: return .other(h.type)
    }
  }
}

/// Splits a byte stream into lines, keeping any partial line for the next call.
public struct LineBuffer {
  private var pending = Data()
  public init() {}

  public mutating func append(_ data: Data) -> [Data] {
    pending.append(data)
    var lines: [Data] = []
    while let nl = pending.firstIndex(of: 0x0A) {
      if nl > pending.startIndex { lines.append(Data(pending[pending.startIndex..<nl])) }
      pending = Data(pending[(nl + 1)...])
    }
    return lines
  }
}
