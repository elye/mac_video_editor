import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public actor MovieExporter {
    public init() {}

    public func write(_ bundle: RenderBundle, to url: URL, settings: ExportSettings, progress: @Sendable (Double) async -> Void) async throws {
        try settings.validate()
        try Task.checkCancellation()
        if settings.format == .gif {
            try await writeGIF(bundle, to: url, settings: settings, progress: progress)
            return
        }
        let reader = try AVAssetReader(asset: bundle.composition)
        guard let fileType = settings.format.fileType, let codec = settings.format.codec else {
            throw ProjectError.invalid("The selected export format is not a movie format.")
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        let duration = try await bundle.composition.load(.duration)
        let videoTracks = try await bundle.composition.loadTracks(withMediaType: .video)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        videoOutput.videoComposition = bundle.videoComposition
        videoOutput.alwaysCopiesSampleData = false
        var encoding: [String: Any] = [AVVideoCodecKey: codec,
                                      AVVideoWidthKey: Int(bundle.videoComposition.renderSize.width),
                                      AVVideoHeightKey: Int(bundle.videoComposition.renderSize.height)]
        if settings.format != .proRes {
            var compression: [String: Any] = [AVVideoAverageBitRateKey: Int(settings.videoMbps * 1_000_000), AVVideoMaxKeyFrameIntervalKey: settings.frameRate * 2]
            if codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            encoding[AVVideoCompressionPropertiesKey] = compression
        }
        encoding[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                              AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                              AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        guard writer.canApply(outputSettings: encoding, forMediaType: .video) else { throw ProjectError.invalid("This Mac cannot encode the selected video format/settings.") }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: encoding)
        var outputs: [AVAssetReaderOutput] = [videoOutput]
        var inputs = [videoInput]
        let audioTracks = try await bundle.composition.loadTracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2])
            audioOutput.audioMix = bundle.audioMix
            audioOutput.audioTimePitchAlgorithm = .spectral
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: settings.audioKbps * 1000])
            outputs.append(audioOutput)
            inputs.append(audioInput)
        }
        for (output, input) in zip(outputs, inputs) {
            guard reader.canAdd(output), writer.canAdd(input) else { throw ProjectError.invalid("The selected export format cannot encode this project.") }
            reader.add(output)
            writer.add(input)
        }
        writer.shouldOptimizeForNetworkUse = true
        do {
            guard writer.startWriting() else { throw writer.error ?? ProjectError.invalid("Cannot start video encoding.") }
            writer.startSession(atSourceTime: .zero)
            guard reader.startReading() else { throw reader.error ?? ProjectError.invalid("Cannot read the rendered timeline.") }
            var finished = Array(repeating: false, count: inputs.count)
            var lastProgress = Date.distantPast
            var position = 0.0
            while finished.contains(false) {
                try Task.checkCancellation()
                var advanced = false
                for index in inputs.indices where !finished[index] && inputs[index].isReadyForMoreMediaData {
                    if let sample = outputs[index].copyNextSampleBuffer() {
                        guard inputs[index].append(sample) else { throw writer.error ?? ProjectError.invalid("Encoding a media sample failed.") }
                        if index == 0 { position = CMSampleBufferGetPresentationTimeStamp(sample).seconds }
                    } else {
                        guard reader.status != .failed else { throw reader.error ?? ProjectError.invalid("Reading media failed.") }
                        inputs[index].markAsFinished()
                        finished[index] = true
                    }
                    advanced = true
                }
                guard writer.status != .failed else { throw writer.error ?? ProjectError.invalid("Video encoding failed.") }
                if Date().timeIntervalSince(lastProgress) > 0.1 {
                    await progress(min(0.99, max(0, position / max(0.001, duration.seconds))))
                    lastProgress = Date()
                }
                if !advanced { try await Task.sleep(for: .milliseconds(2)) }
            }
            try Task.checkCancellation()
            writer.endSession(atSourceTime: duration)
            await writer.finishWriting()
            try Task.checkCancellation()
            guard writer.status == .completed else { throw writer.error ?? ProjectError.invalid("Finalizing the movie failed.") }
            await progress(1)
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
    }

    private func writeGIF(_ bundle: RenderBundle, to url: URL, settings: ExportSettings, progress: @Sendable (Double) async -> Void) async throws {
        let reader = try AVAssetReader(asset: bundle.composition)
        let duration = try await bundle.composition.load(.duration)
        let videoTracks = try await bundle.composition.loadTracks(withMediaType: .video)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: videoTracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = bundle.videoComposition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ProjectError.invalid("Cannot prepare rendered frames for GIF export.") }
        reader.add(output)

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 0, nil) else {
            throw ProjectError.invalid("Cannot create the GIF output file.")
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)

        let context = CIContext()
        let delay = 1.0 / Double(settings.frameRate)
        let frameProperties: CFDictionary = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ] as CFDictionary

        guard reader.startReading() else {
            throw reader.error ?? ProjectError.invalid("Cannot read the rendered timeline for GIF export.")
        }
        do {
            var frameCount = 0
            var lastProgress = Date.distantPast
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else {
                    throw ProjectError.invalid("A rendered GIF frame has no image data.")
                }
                let image = CIImage(cvPixelBuffer: pixelBuffer)
                let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
                guard let cgImage = context.createCGImage(image, from: bounds) else {
                    throw ProjectError.invalid("Cannot convert a rendered frame for GIF export.")
                }
                CGImageDestinationAddImage(destination, cgImage, frameProperties)
                frameCount += 1

                if Date().timeIntervalSince(lastProgress) > 0.1 {
                    let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    await progress(min(0.99, max(0, seconds / max(0.001, duration.seconds))))
                    lastProgress = Date()
                }
            }
            guard reader.status == .completed, frameCount > 0 else {
                throw reader.error ?? ProjectError.invalid("No rendered frames were available for GIF export.")
            }
            try Task.checkCancellation()
            guard CGImageDestinationFinalize(destination) else {
                throw ProjectError.invalid("Cannot finalize the GIF file.")
            }
            await progress(1)
        } catch {
            reader.cancelReading()
            throw error
        }
    }
}