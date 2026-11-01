import AVFoundation

public actor MovieExporter {
    public init() {}

    public func write(_ bundle: RenderBundle, to url: URL, settings: ExportSettings, progress: @Sendable (Double) async -> Void) async throws {
        try settings.validate()
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: bundle.composition)
        let writer = try AVAssetWriter(outputURL: url, fileType: settings.format.fileType)
        let duration = try await bundle.composition.load(.duration)
        let videoTracks = try await bundle.composition.loadTracks(withMediaType: .video)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        videoOutput.videoComposition = bundle.videoComposition
        videoOutput.alwaysCopiesSampleData = false
        var encoding: [String: Any] = [AVVideoCodecKey: settings.format.codec,
                                      AVVideoWidthKey: Int(bundle.videoComposition.renderSize.width),
                                      AVVideoHeightKey: Int(bundle.videoComposition.renderSize.height)]
        if settings.format != .proRes {
            var compression: [String: Any] = [AVVideoAverageBitRateKey: Int(settings.videoMbps * 1_000_000), AVVideoMaxKeyFrameIntervalKey: settings.frameRate * 2]
            if settings.format.codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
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
}