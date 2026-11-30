import AVFoundation

/// Reads the audio track once: finds the quiet stretches and writes a speech-friendly copy for transcription.
enum AudioAnalysis {
    struct Result {
        var quiet: [Analyzer.Quiet]
        /// 16 kHz mono WAV of the audio, or nil when the video has no sound.
        var speechFile: URL?
        var isSilent: Bool
    }

    static let sampleRate = 16_000.0
    static let window = 0.02
    /// Shortest silence worth reporting.
    static let minQuiet = 0.25

    static func analyze(_ media: LoadedMedia) async throws -> Result {
        guard let track = media.audioTrack else { return Result(quiet: [], speechFile: nil, isSilent: true) }
        return try await Task.detached(priority: .userInitiated) {
            try read(asset: media.asset, track: track, duration: media.duration)
        }.value
    }

    private static func read(asset: AVAsset, track: AVAssetTrack, duration: Double) throws -> Result {
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MediaError.exportFailed("Could not read the audio.") }

        var samples: [Int16] = []
        samples.reserveCapacity(Int(duration * sampleRate) + 1024)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            chunk.withUnsafeMutableBytes { pointer in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: pointer.baseAddress!)
            }
            samples.append(contentsOf: chunk)
        }
        if reader.status == .failed { throw reader.error ?? MediaError.exportFailed("Could not read the audio.") }
        guard !samples.isEmpty else { return Result(quiet: [], speechFile: nil, isSilent: true) }

        // Loudness per 20 ms window.
        let size = Int(sampleRate * window)
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / size + 1)
        var index = 0
        var peak: Float = 0
        while index < samples.count {
            let end = min(index + size, samples.count)
            var sum: Float = 0
            for i in index..<end {
                let value = Float(samples[i]) / 32768
                sum += value * value
            }
            let rms = (sum / Float(end - index)).squareRoot()
            levels.append(rms)
            peak = max(peak, rms)
            index = end
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cutroom-speech-\(UUID().uuidString).wav")
        try writeWAV(samples, to: url)

        guard peak > 0.004 else { return Result(quiet: [], speechFile: url, isSilent: true) }

        // Threshold sits a little above the room noise, well below speech.
        let sorted = levels.sorted()
        let floor = sorted[Int(Double(sorted.count - 1) * 0.10)]
        let loud = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let threshold = max(0.0025, min(floor + (loud - floor) * 0.12, loud * 0.25))

        var quiet: [Analyzer.Quiet] = []
        var runStart: Int?
        var blips = 0
        for (i, level) in levels.enumerated() {
            if level < threshold {
                if runStart == nil { runStart = i }
                blips = 0
            } else if let start = runStart {
                // A single louder window (a click, a breath) doesn't end the silence.
                blips += 1
                if blips > 1 {
                    let end = i - blips + 1
                    if Double(end - start) * window >= minQuiet {
                        quiet.append(Analyzer.Quiet(start: Double(start) * window, end: Double(end) * window))
                    }
                    runStart = nil
                    blips = 0
                }
            }
        }
        if let start = runStart, Double(levels.count - start) * window >= minQuiet {
            quiet.append(Analyzer.Quiet(start: Double(start) * window, end: min(duration, Double(levels.count) * window)))
        }
        return Result(quiet: quiet, speechFile: url, isSilent: false)
    }

    private static func writeWAV(_ samples: [Int16], to url: URL) throws {
        var data = Data()
        let byteCount = UInt32(samples.count * 2)
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        samples.withUnsafeBufferPointer { data.append(UnsafeBufferPointer(start: UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: UInt8.self), count: Int(byteCount))) }
        try data.write(to: url)
    }
}
