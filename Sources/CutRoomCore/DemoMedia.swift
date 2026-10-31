import AVFoundation
import CoreGraphics

public enum DemoMedia {
    public static func create(at url: URL, seconds: Double = 6, width: Int = 960, height: Int = 540, rotated: Bool = false, solidBlack: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        if rotated { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ProjectError.invalid("Cannot generate demo media.") }
        writer.startSession(atSourceTime: .zero)
        do {
            for frame in 0..<Int(seconds * 30) {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw writer.error ?? ProjectError.invalid("Demo encoder failed.") }
                    try await Task.sleep(for: .milliseconds(5))
                }
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let buffer else { throw ProjectError.invalid("Cannot allocate a demo frame.") }
                CVPixelBufferLockBaseAddress(buffer, [])
                guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else {
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                    throw ProjectError.invalid("Cannot draw a demo frame.")
                }
                if solidBlack {
                    context.setFillColor(CGColor(gray: 0, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                } else { drawLandscape(context, width: Double(width), height: Double(height), progress: Double(frame) / 30) }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else {
                    throw writer.error ?? ProjectError.invalid("Cannot encode a demo frame.")
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 30))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ProjectError.invalid("Demo generation failed.") }
        } catch {
            writer.cancelWriting()
            throw error
        }
    }

    private static func drawLandscape(_ context: CGContext, width: Double, height: Double, progress: Double) {
        context.setFillColor(CGColor(red: 0.63, green: 0.82, blue: 0.82, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for layer in 0..<4 {
            let depth = Double(layer)
            context.setFillColor(CGColor(red: 0.10 + depth * 0.018, green: 0.40 - depth * 0.065,
                                         blue: 0.43 - depth * 0.055, alpha: 1))
            context.beginPath()
            context.move(to: .zero)
            for step in 0...100 {
                let horizontal = Double(step) / 100 * width
                let wave = sin(Double(step) * 0.045 + depth * 1.8 + progress * (0.03 + depth * 0.02))
                let elevation = height * (0.5 - depth * 0.09) + wave * height * (0.13 - depth * 0.015)
                context.addLine(to: CGPoint(x: horizontal, y: elevation))
            }
            context.addLine(to: CGPoint(x: width, y: 0))
            context.closePath()
            context.fillPath()
        }
    }
}