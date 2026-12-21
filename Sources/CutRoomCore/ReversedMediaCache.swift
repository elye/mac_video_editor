import AVFoundation
import CryptoKit
import CoreGraphics

struct ReversedMediaFiles {
    let videoURL: URL
    let audioURL: URL?
}

enum ReversedMediaCache {
    private static let sampleRate = 48_000
    private static let channelCount = 2
    private static let bytesPerFrame = channelCount * MemoryLayout<Int16>.size

    static func media(at sourceURL: URL, range: CMTimeRange) async throws -> ReversedMediaFiles {
        let attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = attributes[.size] as? Int64 ?? 0
        let startTick = Int64((range.start.seconds * 600).rounded())
        let durationTick = Int64((range.duration.seconds * 600).rounded())
        let identity = "\(sourceURL.standardizedFileURL.path)|\(modified)|\(size)|\(startTick)|\(durationTick)"
        let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CutRoom/ReversedMedia", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let videoURL = directory.appendingPathComponent("\(digest).mov")
        let audioURL = directory.appendingPathComponent("\(digest).m4a")
        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else { throw ProjectError.invalid("No video track is available to reverse.") }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let cachedVideo = FileManager.default.fileExists(atPath: videoURL.path)
        let cachedAudio = audioTrack == nil || FileManager.default.fileExists(atPath: audioURL.path)
        if cachedVideo && cachedAudio { return ReversedMediaFiles(videoURL: videoURL, audioURL: audioTrack == nil ? nil : audioURL) }

        let suffix = UUID().uuidString
        let temporaryVideo = directory.appendingPathComponent("\(digest)-\(suffix).mov")
        let temporaryAudio = directory.appendingPathComponent("\(digest)-\(suffix).m4a")
        let temporaryWave = directory.appendingPathComponent("\(digest)-\(suffix).wav")
        do {
            let assetDuration = try await asset.load(.duration).seconds
            let lower = max(0, range.start.seconds)
            let upper = min(assetDuration, range.end.seconds)
            guard upper > lower else { throw ProjectError.invalid("The selected video range cannot be reversed.") }
            let safeRange = CMTimeRange(start: CMTime(seconds: lower, preferredTimescale: 600),
                                        end: CMTime(seconds: upper, preferredTimescale: 600))
            if !cachedVideo {
                try await writeReversedVideo(asset: asset, track: videoTrack, range: safeRange, to: temporaryVideo)
                try FileManager.default.moveItem(at: temporaryVideo, to: videoURL)
            }
            if let audioTrack, !cachedAudio {
                try await writeReversedAudio(asset: asset, track: audioTrack, range: safeRange, to: temporaryWave)
                try await encodeAudio(at: temporaryWave, to: temporaryAudio)
                try FileManager.default.removeItem(at: temporaryWave)
                try FileManager.default.moveItem(at: temporaryAudio, to: audioURL)
            }
            return ReversedMediaFiles(videoURL: videoURL, audioURL: audioTrack == nil ? nil : audioURL)
        } catch {
            try? FileManager.default.removeItem(at: temporaryVideo)
            try? FileManager.default.removeItem(at: temporaryAudio)
            try? FileManager.default.removeItem(at: temporaryWave)
            throw error
        }
    }

    private static func writeReversedVideo(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, to url: URL) async throws {
        let naturalSize = try await track.load(.naturalSize)
        let width = Int(abs(naturalSize.width).rounded())
        let height = Int(abs(naturalSize.height).rounded())
        guard width > 0, height > 0 else { throw ProjectError.invalid("The video dimensions are invalid.") }
        let sourceTransform = try await track.load(.preferredTransform)
        let nominalRate = Double(try await track.load(.nominalFrameRate))
        let frameRate = min(120, max(1, nominalRate.isFinite && nominalRate > 0 ? nominalRate.rounded() : 30))
        let frameCount = max(1, Int(ceil(range.duration.seconds * frameRate)))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.transform = sourceTransform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw ProjectError.invalid("Cannot create a reversed video track.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ProjectError.invalid("Cannot start reversing video.") }
        writer.startSession(atSourceTime: .zero)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = false
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            for frame in 0..<frameCount {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    guard writer.status != .failed else { throw writer.error ?? ProjectError.invalid("Reversed video encoding failed.") }
                    try await Task.sleep(for: .milliseconds(3))
                }
                let offset = min(range.duration.seconds, (Double(frame) + 0.5) / frameRate)
                let sourceTime = CMTime(seconds: max(range.start.seconds, range.end.seconds - offset), preferredTimescale: 60_000)
                let image = try await generator.image(at: sourceTime).image
                guard let pool = adaptor.pixelBufferPool else { throw ProjectError.invalid("Cannot allocate a reversed video frame.") }
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
                      let pixelBuffer else { throw ProjectError.invalid("Cannot allocate a reversed video frame.") }
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
                guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else {
                    throw ProjectError.invalid("Cannot draw a reversed video frame.")
                }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                let presentationTime = CMTime(seconds: Double(frame) / frameRate, preferredTimescale: 60_000)
                guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                    throw writer.error ?? ProjectError.invalid("Cannot encode a reversed video frame.")
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(seconds: Double(frameCount) / frameRate, preferredTimescale: 60_000))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ProjectError.invalid("Cannot finish reversing video.") }
        } catch {
            writer.cancelWriting()
            throw error
        }
    }

    private static func encodeAudio(at sourceURL: URL, to outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ProjectError.invalid("Cannot encode reversed audio.")
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        await exporter.export()
        guard exporter.status == .completed else {
            throw exporter.error ?? ProjectError.invalid("Cannot finish encoding reversed audio.")
        }
    }

    private static func writeReversedAudio(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, to url: URL) async throws {
        let rawURL = url.deletingPathExtension().appendingPathExtension("pcm")
        FileManager.default.createFile(atPath: rawURL.path, contents: nil)
        let raw = try FileHandle(forWritingTo: rawURL)
        defer {
            try? raw.close()
            try? FileManager.default.removeItem(at: rawURL)
        }
        let expectedFrames = max(0, Int((range.duration.seconds * Double(sampleRate)).rounded()))
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { throw ProjectError.invalid("Cannot decode audio for reversal.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ProjectError.invalid("Cannot read audio for reversal.") }
        var writtenFrames = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let sampleStart = Int(((CMSampleBufferGetPresentationTimeStamp(sample).seconds - range.start.seconds) * Double(sampleRate)).rounded())
            if sampleStart > writtenFrames {
                let silenceFrames = min(expectedFrames - writtenFrames, sampleStart - writtenFrames)
                if silenceFrames > 0 { try raw.write(contentsOf: Data(repeating: 0, count: silenceFrames * bytesPerFrame)) }
                writtenFrames += max(0, silenceFrames)
            }
            let sampleFrames = CMSampleBufferGetNumSamples(sample)
            let skipFrames = max(0, writtenFrames - sampleStart)
            let count = min(sampleFrames - skipFrames, expectedFrames - writtenFrames)
            guard count > 0, let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var bytes = [UInt8](repeating: 0, count: count * bytesPerFrame)
            let status = CMBlockBufferCopyDataBytes(block, atOffset: skipFrames * bytesPerFrame,
                                                    dataLength: bytes.count, destination: &bytes)
            guard status == kCMBlockBufferNoErr else { throw ProjectError.invalid("Cannot decode audio samples for reversal.") }
            try raw.write(contentsOf: Data(bytes))
            writtenFrames += count
        }
        guard reader.status == .completed else { throw reader.error ?? ProjectError.invalid("Audio decoding failed during reversal.") }
        if writtenFrames < expectedFrames {
            try raw.write(contentsOf: Data(repeating: 0, count: (expectedFrames - writtenFrames) * bytesPerFrame))
        }
        try raw.close()
        try writeReversedWave(from: rawURL, to: url, frameCount: expectedFrames)
    }

    private static func writeReversedWave(from rawURL: URL, to outputURL: URL, frameCount: Int) throws {
        let dataLength = frameCount * bytesPerFrame
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        appendUInt32(UInt32(36 + dataLength), to: &header)
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        appendUInt32(16, to: &header)
        appendUInt16(1, to: &header)
        appendUInt16(UInt16(channelCount), to: &header)
        appendUInt32(UInt32(sampleRate), to: &header)
        appendUInt32(UInt32(sampleRate * bytesPerFrame), to: &header)
        appendUInt16(UInt16(bytesPerFrame), to: &header)
        appendUInt16(16, to: &header)
        header.append(contentsOf: Array("data".utf8))
        appendUInt32(UInt32(dataLength), to: &header)
        FileManager.default.createFile(atPath: outputURL.path, contents: header)
        let input = try FileHandle(forReadingFrom: rawURL)
        let output = try FileHandle(forWritingTo: outputURL)
        try output.seekToEnd()
        defer {
            try? input.close()
            try? output.close()
        }
        let framesPerChunk = 16_384
        var remaining = frameCount
        while remaining > 0 {
            let count = min(framesPerChunk, remaining)
            let firstFrame = remaining - count
            try input.seek(toOffset: UInt64(firstFrame * bytesPerFrame))
            guard let bytes = try input.read(upToCount: count * bytesPerFrame), bytes.count == count * bytesPerFrame else {
                throw ProjectError.invalid("Cannot read temporary audio samples for reversal.")
            }
            var reversed = Data(count: bytes.count)
            for frame in 0..<count {
                let source = (count - frame - 1) * bytesPerFrame
                let destination = frame * bytesPerFrame
                reversed.replaceSubrange(destination..<(destination + bytesPerFrame), with: bytes[source..<(source + bytesPerFrame)])
            }
            try output.write(contentsOf: reversed)
            remaining = firstFrame
        }
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        var littleEndian = value.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &littleEndian, Array.init))
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var littleEndian = value.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &littleEndian, Array.init))
    }
}
