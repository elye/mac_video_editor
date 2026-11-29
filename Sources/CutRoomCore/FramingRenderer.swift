import CoreImage

/// Camera coordinates use top-left normalized source space; Core Image uses bottom-left pixels.
public enum FramingRenderer {
    public static func apply(_ pose: FramingTransform, to image: CIImage, bounds: CGRect, fill: Bool = false) -> CIImage {
        let extent = image.extent
        let scale = (fill ? max(bounds.width / extent.width, bounds.height / extent.height)
                         : min(bounds.width / extent.width, bounds.height / extent.height)) * pose.zoom
        if pose.centerX == 0.5, pose.centerY == 0.5, pose.rotation == 0 {
            // Keep neutral seeded split frames pixel-identical to the original static zoom pipeline.
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(translationX: bounds.minX + (bounds.width - scaled.extent.width) / 2,
                                                            y: bounds.minY + (bounds.height - scaled.extent.height) / 2))
        }
        // A clockwise camera in top-left space rotates the source counterclockwise in CI space.
        let transform = CGAffineTransform(translationX: -(extent.minX + pose.centerX * extent.width),
                                          y: -(extent.minY + (1 - pose.centerY) * extent.height))
            .concatenating(CGAffineTransform(rotationAngle: pose.rotation * .pi / 180))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))
        return image.transformed(by: transform)
    }
}
