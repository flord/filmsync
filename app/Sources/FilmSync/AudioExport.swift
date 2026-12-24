import AVFoundation

/// Writes a film's sound as a 48 kHz stereo WAV that lines up with the first video frame.
enum AudioExport {
  static func hasAudio(_ url: URL) async -> Bool {
    !((try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)) ?? []).isEmpty
  }

  static func run(from film: URL, to destination: URL) async throws {
    let asset = AVURLAsset(url: film)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty else {
      throw NSError(domain: "FilmSync", code: 2,
        userInfo: [NSLocalizedDescriptionKey: "This film has no audio."])
    }
    let sampleRate = 48000.0
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
      channels: 2, interleaved: true)!
    let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: format.settings)
    let reader = try AVAssetReader(asset: asset)
    reader.add(output)

    let file = try AVAudioFile(forWriting: destination, settings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    ], commonFormat: .pcmFormatFloat32, interleaved: true)

    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    var written: Int64 = 0
    while let sample = output.copyNextSampleBuffer() {
      let frames = CMSampleBufferGetNumSamples(sample)
      guard frames > 0 else { continue }
      // Sound that starts late, or has gaps, is padded so it stays in place against the picture.
      let start = Int64((CMSampleBufferGetPresentationTimeStamp(sample).seconds * sampleRate).rounded())
      while start - written > 1 {
        let n = AVAudioFrameCount(min(start - written, 48000))
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        silence.frameLength = n
        memset(silence.floatChannelData![0], 0, Int(n) * 8)
        try file.write(from: silence)
        written += Int64(n)
      }
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
      buffer.frameLength = AVAudioFrameCount(frames)
      let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
      guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
      try file.write(from: buffer)
      written += Int64(frames)
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
  }
}
