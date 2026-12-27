import CoreImage
import SwiftUI
import CutRoomCore

struct FramingPreview: View {
    let image: CGImage
    let pose: FramingTransform
    let aspect: Double
    let fill: Bool
    var background: CIColor = .black
    private static let context = CIContext()

    var body: some View {
        let size = CGSize(width: min(160, 120 * aspect), height: min(120, 160 / aspect))
        let bounds = CGRect(origin: .zero, size: CGSize(width: (size.width * 2).rounded(), height: (size.height * 2).rounded()))
        let framed = FramingRenderer.apply(pose, to: CIImage(cgImage: image), bounds: bounds, fill: fill)
        let backgroundImage = CIImage(color: background).cropped(to: bounds)
        let output = Self.context.createCGImage(framed.composited(over: backgroundImage), from: bounds)
        Group {
            if let output {
                Image(decorative: output, scale: 2).resizable()
            } else {
                Text("Preview unavailable").font(.caption)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.black).clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel("Live camera framing preview")
        .background {
            if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                FramingControlProbe { _ in
                    NativeSmoke.framingPreviewImage = output
                    NativeSmoke.framingPreviewPose = pose
                }
            }
        }
    }
}
