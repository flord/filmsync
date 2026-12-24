import AVFoundation
import SyncCore
import VideoToolbox

/// Measurement log for tools/sync_report.py. Off unless FILMSYNC_LOG names a file.
/// Reads the frame number from the barcode in the test clip, in the pixels actually on screen.
@MainActor final class SyncLog {
  static weak var layer: AVPlayerLayer?

  private let handle: FileHandle
  private weak var engine: Engine?
  private var transfer: VTPixelTransferSession?
  private var small: CVPixelBuffer?

  static func fromEnvironment() -> SyncLog? {
    guard let path = ProcessInfo.processInfo.environment["FILMSYNC_LOG"] else { return nil }
    FileManager.default.createFile(atPath: path, contents: nil)
    return FileHandle(forWritingAtPath: path).map(SyncLog.init)
  }

  private init(_ handle: FileHandle) {
    self.handle = handle
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
    CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
      [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &small)
  }

  func trace(_ engine: Engine) {
    self.engine = engine
    let timer = Timer(timeInterval: 0.012, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let engine = self.engine, engine.playing else { return }
        let now = hostNow()
        guard let f = self.shownFrame() else { return }
        self.write(["kind": "trace", "t": now, "shown": f])
      }
    }
    RunLoop.main.add(timer, forMode: .common)
  }

  /// 12 blocks along the bottom edge, least significant first, white for 1. See make_clip.sh.
  private func shownFrame() -> Int? {
    guard let shown = Self.layer?.displayedPixelBuffer(), let transfer, let small,
      VTPixelTransferSessionTransferImage(transfer, from: shown, to: small) == noErr else { return nil }
    CVPixelBufferLockBaseAddress(small, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(small, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(small)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(small)
    return (0..<12).reduce(0) { n, bit in
      base[700 * row + (40 + bit * 80) * 4 + 1] > 127 ? n | (1 << bit) : n
    }
  }

  func record(error: Double, target: Double, engine: Engine) {
    write(["kind": "play", "t": hostNow(), "target": target, "error": error,
      "expected": engine.rate.frame(at: engine.filmTime()),
      "shown": shownFrame().map { $0 as Any } ?? NSNull()])
  }

  func corrected(by error: Double) { write(["kind": "step", "t": hostNow(), "error": error]) }

  func rested(expected: Int, engine: Engine) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
      MainActor.assumeIsolated {
        // Skip it if Bitwig has moved on meanwhile: there is nothing at rest to compare.
        let still = engine.rate.frame(at: engine.restingPosition - engine.filmStart)
        guard !engine.playing, still == expected else { return }
        self.write(["kind": "rest", "t": hostNow(), "expected": expected,
          "position": engine.restingPosition,
          "shown": self.shownFrame().map { $0 as Any } ?? NSNull()])
      }
    }
  }

  private func write(_ values: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: values) else { return }
    data.append(0x0A)
    handle.write(data)
  }
}
