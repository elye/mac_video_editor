import XCTest
import CoreImage
import AppKit
@testable import CutRoomCore

final class TextClipTests: XCTestCase {
    func testRichTextRoundTripAndRendering() throws {
        let text = NSMutableAttributedString(string: "Base styled\nnext line", attributes: [
            .font: NSFont.systemFont(ofSize: 24),
            .foregroundColor: NSColor.white
        ])
        text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 24), range: NSRange(location: 5, length: 6))
        text.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 5, length: 6))
        text.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 12, length: 4))
        text.addAttribute(.superscript, value: 1, range: NSRange(location: 17, length: 4))
        let data = try RichTextDocument.write(text)
        let decoded = try RichTextDocument.read(data)
        XCTAssertEqual(decoded.string, text.string)
        XCTAssertNotNil(decoded.attribute(.underlineStyle, at: 5, effectiveRange: nil))
        XCTAssertNotNil(decoded.attribute(.strikethroughStyle, at: 12, effectiveRange: nil))
        XCTAssertNotNil(decoded.attribute(.superscript, at: 17, effectiveRange: nil))
        var title = TextClip(start: 0, duration: 2)
        title.text = decoded.string
        title.richText = data
        var project = Project()
        project.textClips = [title]
        try project.validate()
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        let renderer = TextClipRenderer()
        let image = try renderer.glyphs(for: title, canvas: CGSize(width: 640, height: 360))
        XCTAssertGreaterThan(image.extent.width, 0)
        XCTAssertGreaterThan(image.extent.height, 0)
        project.textClips[0].text = "Different"
        XCTAssertThrowsError(try project.validate())
    }

    func testRichTextRejectsAttachmentsAndOversizedDocuments() throws {
        let text = NSAttributedString(attachment: NSTextAttachment())
        XCTAssertThrowsError(try RichTextDocument.write(text))
        XCTAssertThrowsError(try RichTextDocument.write(NSAttributedString(string: String(repeating: "a", count: 513))))
        XCTAssertThrowsError(try RichTextDocument.read(Data(repeating: 0, count: RichTextDocument.maximumBytes + 1)))
        XCTAssertThrowsError(try RichTextDocument.read(Data("not an RTF document".utf8)))
    }

    func testRichTextDecorationAndBaselineAreRendered() throws {
        let renderer = TextClipRenderer()
        let canvas = CGSize(width: 400, height: 300)
        let context = CIContext()
        func pixels(_ key: NSAttributedString.Key?, value: Int = 1) throws -> [UInt8] {
            let styled = NSMutableAttributedString(string: "ABC", attributes: [
                .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white
            ])
            if let key { styled.addAttribute(key, value: value, range: NSRange(location: 1, length: 1)) }
            var title = TextClip(start: 0, duration: 2)
            title.text = styled.string
            title.richText = try RichTextDocument.write(styled)
            let image = try XCTUnwrap(renderer.image(for: title, at: 1, canvas: canvas, poseOverride: nil))
            var bytes = [UInt8](repeating: 0, count: 400 * 300 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 400 * 4, bounds: CGRect(origin: .zero, size: canvas),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        let plain = try pixels(nil)
        XCTAssertTrue(try pixels(.underlineStyle) != plain)
        XCTAssertTrue(try pixels(.strikethroughStyle) != plain)
        XCTAssertTrue(try pixels(.superscript) != plain)
        XCTAssertTrue(try pixels(.superscript, value: -1) != plain)
    }

    func testRichTextColorAndAlignmentAreRendered() throws {
        let renderer = TextClipRenderer()
        let canvas = CGSize(width: 400, height: 300)
        let context = CIContext()
        func raster(_ alignment: NSTextAlignment) throws -> (Int, Int, [UInt8]) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            let styled = NSAttributedString(string: "MMMMMMMM\nI", attributes: [
                .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.red, .paragraphStyle: paragraph
            ])
            var title = TextClip(start: 0, duration: 2)
            title.text = styled.string
            title.richText = try RichTextDocument.write(styled)
            let image = try renderer.glyphs(for: title, canvas: canvas)
            let width = Int(image.extent.width), height = Int(image.extent.height)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            context.render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return (width, height, bytes)
        }
        func shortLineLeft(_ raster: (Int, Int, [UInt8])) throws -> Int {
            var rows: [[Int]] = [], active = false
            for y in 0..<raster.1 {
                let columns = (0..<raster.0).filter { raster.2[(y * raster.0 + $0) * 4 + 3] > 100 }
                if columns.isEmpty { active = false }
                else {
                    if !active { rows.append([]) }
                    rows[rows.count - 1].append(contentsOf: columns)
                    active = true
                }
            }
            XCTAssertEqual(rows.count, 2)
            return try XCTUnwrap(rows.min(by: { $0.count < $1.count })?.min())
        }
        let left = try raster(.left), right = try raster(.right)
        XCTAssertTrue(stride(from: 0, to: left.2.count, by: 4).contains {
            left.2[$0] > 150 && left.2[$0 + 1] < 80 && left.2[$0 + 2] < 80 && left.2[$0 + 3] > 150
        })
        XCTAssertLessThan(try shortLineLeft(left), try shortLineLeft(right))
    }

    func testTextParagraphAndDecorationSettingsRoundTripAndDefault() throws {
        var title = TextClip(start: 0, duration: 4)
        title.text = "First line\nSecond line"
        title.alignment = .right
        title.lineSpacing = 0.5
        title.outlineWidth = 0.08
        title.outlineColor = .yellow
        title.shadowEnabled = true
        title.shadowColor = .white
        let encoded = try JSONEncoder().encode(title)
        XCTAssertEqual(try JSONDecoder().decode(TextClip.self, from: encoded), title)
        XCTAssertEqual(try title.split(at: 2).alignment, .right)

        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["alignment", "lineSpacing", "outlineWidth", "outlineColor", "shadowEnabled", "shadowColor"] {
            old.removeValue(forKey: key)
        }
        let decoded = try JSONDecoder().decode(TextClip.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(decoded.alignment, .center)
        XCTAssertEqual(decoded.lineSpacing, 0)
        XCTAssertEqual(decoded.outlineWidth, 0)
        XCTAssertFalse(decoded.shadowEnabled)

        var project = Project()
        title.lineSpacing = -1
        project.textClips = [title]
        XCTAssertThrowsError(try project.validate())
        title.lineSpacing = 0
        title.outlineWidth = 0.21
        project.textClips = [title]
        XCTAssertThrowsError(try project.validate())
        title.resetAppearance()
        XCTAssertEqual(title.text, "First line\nSecond line")
        XCTAssertEqual(title.alignment, .center)
        XCTAssertEqual(title.lineSpacing, 0)
        XCTAssertEqual(title.outlineWidth, 0)
        XCTAssertFalse(title.shadowEnabled)
    }

    func testMultilineAlignmentSpacingAndDecorationsChangeRenderedGlyphs() throws {
        var title = TextClip(start: 0, duration: 2)
        title.text = "MMMMMMMM\nI"
        title.size = 0.15
        let renderer = TextClipRenderer(), canvas = CGSize(width: 400, height: 300), context = CIContext()
        func raster() throws -> (width: Int, height: Int, bytes: [UInt8]) {
            let image = try renderer.glyphs(for: title, canvas: canvas)
            let width = Int(image.extent.width), height = Int(image.extent.height)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            context.render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return (width, height, bytes)
        }
        func shortLineLeft(_ raster: (width: Int, height: Int, bytes: [UInt8])) throws -> Int {
            var rows: [[Int]] = [], active = false
            for y in 0..<raster.height {
                let columns = (0..<raster.width).filter { raster.bytes[(y * raster.width + $0) * 4 + 3] > 100 }
                if columns.isEmpty { active = false }
                else {
                    if !active { rows.append([]) }
                    rows[rows.count - 1].append(contentsOf: columns)
                    active = true
                }
            }
            XCTAssertEqual(rows.count, 2)
            return try XCTUnwrap(rows.min(by: { $0.count < $1.count })?.min())
        }
        title.alignment = .left
        let left = try shortLineLeft(raster())
        title.alignment = .center
        let center = try shortLineLeft(raster())
        title.alignment = .right
        let right = try shortLineLeft(raster())
        XCTAssertLessThan(left, center)
        XCTAssertLessThan(center, right)

        let base = try raster()
        title.lineSpacing = 0.5
        let spaced = try raster()
        XCTAssertEqual(Double(spaced.height - base.height), 0.5 * title.size * canvas.height, accuracy: 2)

        title.lineSpacing = 0
        title.outlineWidth = 0.1
        title.outlineColor = .yellow
        let outlined = try raster()
        XCTAssertGreaterThan(outlined.width, base.width)
        XCTAssertTrue(stride(from: 0, to: outlined.bytes.count, by: 4).contains {
            outlined.bytes[$0] > 150 && outlined.bytes[$0 + 1] > 150 && outlined.bytes[$0 + 2] < 80 && outlined.bytes[$0 + 3] > 150
        })
        title.outlineWidth = 0
        title.shadowEnabled = true
        title.shadowColor = .yellow
        let shadow = try raster()
        XCTAssertGreaterThan(shadow.width, base.width)
        XCTAssertTrue(stride(from: 0, to: shadow.bytes.count, by: 4).contains {
            shadow.bytes[$0] > 20 && shadow.bytes[$0 + 1] > 20 && shadow.bytes[$0 + 2] < 10 && shadow.bytes[$0 + 3] > 20
        })
    }

    func testJustificationExpandsWrappedLines() throws {
        var title = TextClip(start: 0, duration: 2)
        title.size = 0.12
        title.text = "One two three four five six seven eight nine ten eleven twelve thirteen fourteen"
        let renderer = TextClipRenderer(), canvas = CGSize(width: 300, height: 240), context = CIContext()
        func pixels() throws -> [UInt8] {
            let image = try renderer.image(for: title, at: 1, canvas: canvas, poseOverride: nil)!
            var bytes = [UInt8](repeating: 0, count: 300 * 240 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 300 * 4, bounds: CGRect(origin: .zero, size: canvas),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        title.alignment = .left
        let left = try pixels()
        title.alignment = .justified
        let justified = try pixels()
        func widestLine(_ bytes: [UInt8]) -> Int {
            var spans: [Set<Int>] = [], active = false
            for y in 0..<240 {
                let columns = (0..<300).filter { bytes[(y * 300 + $0) * 4 + 3] > 100 }
                if columns.isEmpty { active = false }
                else {
                    if !active { spans.append([]) }
                    spans[spans.count - 1].formUnion(columns)
                    active = true
                }
            }
            return spans.compactMap { columns in
                guard let first = columns.min(), let last = columns.max() else { return nil }
                return last - first
            }.max() ?? 0
        }
        XCTAssertGreaterThan(widestLine(justified), widestLine(left) + 2)
        let compact = try renderer.glyphs(for: title, canvas: canvas).extent.height
        title.lineSpacing = 0.5
        let spaced = try renderer.glyphs(for: title, canvas: canvas).extent.height
        XCTAssertGreaterThan(spaced, compact + 5)
    }

    func testApplyingPoseToAllFramesPreservesSplitContinuationMotion() throws {
        var original = TextClip(start: 0, duration: 4)
        original.keyframes = [
            TextKeyframe(time: 0, pose: TextPose(x: 0.1, y: 0.2, zoom: 1)),
            TextKeyframe(time: 4, pose: TextPose(x: 0.5, y: 0.6, zoom: 2))
        ]
        let right = try original.split(at: 2)
        let before = original
        let selected = original.pose(at: 1)
        var changed = selected
        changed.x += 0.1
        changed.zoom *= 2
        try original.applyPoseToAllFrames(from: selected, to: changed)
        for time in stride(from: 0.0, through: 2.0, by: 0.25) {
            XCTAssertEqual(original.pose(at: time).x, before.pose(at: time).x + 0.1, accuracy: 1e-9)
            XCTAssertEqual(original.pose(at: time).zoom, before.pose(at: time).zoom * 2, accuracy: 1e-9)
        }
        XCTAssertEqual(right.pose(at: 0).x, before.pose(at: 2).x, accuracy: 1e-9)
        XCTAssertEqual(try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(original)), original)
        var project = Project()
        project.textClips = [original]
        try project.validate()
    }

    func testContentFramingIndicatorAndLegacyDecoding() throws {
        var title = TextClip(start: 0, duration: 4)
        var project = Project()
        project.textClips = [title]
        XCTAssertFalse(title.contentFramingClip.hasVisibleFramingChanges)
        try project.setFramingKeyframe(clipID: title.id, at: 2, transform: FramingTransform())
        XCTAssertFalse(project.textClips[0].contentFramingClip.hasVisibleFramingChanges)
        try project.setFramingKeyframe(clipID: title.id, at: 2, transform: FramingTransform(centerX: 0.3, zoom: 2))
        XCTAssertTrue(project.textClips[0].contentFramingClip.hasVisibleFramingChanges)
        title.contentFramingZoom = 1.5
        XCTAssertTrue(title.contentFramingClip.hasVisibleFramingChanges)
        title.contentFramingZoom = nil
        let legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(title)) as? [String: Any])
        XCTAssertNil(legacy["contentFramingKeyframes"])
        let decoded = try JSONDecoder().decode(TextClip.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(decoded.contentFramingClip.hasVisibleFramingChanges)
        XCTAssertEqual(decoded.contentFramingClip.framingTransform(at: 1), FramingTransform())
        var oldProject = Project()
        oldProject.textClips = [decoded]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(oldProject)) as? [String: Any])
        json["version"] = 21
        let migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(migrated.version, Project.currentVersion)
        XCTAssertEqual(migrated.textClips, oldProject.textClips)
        try migrated.validate()
    }

    func testContentFramingSplitResizeLinksAndRoundTrip() throws {
        var project = Project()
        let first = TextClip(start: 0, duration: 4)
        let next = TextClip(start: 4, duration: 2)
        project.textClips = [first, next]
        let start = try project.setFramingKeyframe(clipID: first.id, at: 0, transform: FramingTransform(centerX: 0.25, zoom: 1.5))
        let end = try project.setFramingKeyframe(clipID: first.id, at: 4, transform: FramingTransform(centerX: 0.75, zoom: 2, rotation: 20))
        try project.setFramingEasing(clipID: first.id, keyframeID: start, incoming: .spring, outgoing: .spring)
        try project.setFramingEasing(clipID: first.id, keyframeID: end, incoming: .spring, outgoing: .spring)
        try project.linkFramingBoundary(clipID: first.id, direction: .next, useOtherTransform: false)
        let original = project.textClips[0].contentFramingClip
        let split = try project.textClips[0].split(at: 1.5)
        project.textClips.insert(split, at: 1)
        project.normalizeFramingLinks()
        XCTAssertEqual(project.textClips.count, 3)
        let left = project.textClips[0].contentFramingClip
        let right = project.textClips[1].contentFramingClip
        XCTAssertEqual(left.framingKeyframes?.last?.linkID, right.framingKeyframes?.first?.linkID)
        XCTAssertNotNil(left.framingKeyframes?.last?.linkID)
        XCTAssertEqual(right.framingKeyframes?.last?.linkID, project.textClips[2].contentFramingClip.framingKeyframes?.first?.linkID)
        for time in [0.0, 0.7, 1.5, 2.2, 4.0] {
            let actual = time < 1.5 ? left.framingTransform(at: time) : right.framingTransform(at: time - 1.5)
            let expected = original.framingTransform(at: time)
            XCTAssertEqual(actual.centerX, expected.centerX, accuracy: 1e-8)
            XCTAssertEqual(actual.zoom, expected.zoom, accuracy: 1e-8)
            XCTAssertEqual(actual.rotation, expected.rotation, accuracy: 1e-8)
        }
        try project.validate()
        let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened.textClips, project.textClips)
        let copied = right.independentFramingCopy()
        XCTAssertTrue(try XCTUnwrap(copied.framingKeyframes).allSatisfy { $0.linkID == nil })
        let linkedID = try XCTUnwrap(right.framingKeyframes?.first?.id)
        let changed = FramingTransform(centerX: 0.4, zoom: 2)
        try project.updateFramingKeyframe(clipID: right.id, keyframeID: linkedID, transform: changed)
        XCTAssertEqual(project.textClips[0].contentFramingClip.framingTransform(at: 1.5), changed)
        var resized = project.textClips[1]
        let before = resized.contentFramingClip.framingTransform(at: 1)
        try resized.resize(to: resized.duration * 2)
        XCTAssertEqual(resized.contentFramingClip.framingTransform(at: 2), before)
        resized.text = "A longer title"
        resized.fontName = "Helvetica"
        XCTAssertEqual(resized.contentFramingClip.framingTransform(at: 2), before)
        resized.resetAppearance()
        XCTAssertFalse(resized.contentFramingClip.hasVisibleFramingChanges)
    }
    func testClipAnimationIsIndependentOfPositionFramesAndSurvivesSplit() throws {
        var title = TextClip(start: 3, duration: 4)
        title.resetAppearance()
        var animation = GIFAnimation.noEffects
        animation.entrance = .fade
        animation.entranceDuration = 1
        animation.emphasis = .pulse
        animation.emphasisStart = 1
        animation.emphasisDuration = 1
        animation.exit = .pop
        animation.exitDuration = 1
        title.clipAnimation = animation
        let before = title.presentation(at: 0.25)
        _ = try title.setKeyframe(at: 0.3, pose: TextPose())
        _ = try title.setKeyframe(at: 2, pose: TextPose())
        XCTAssertEqual(title.presentation(at: 0.25), before)
        XCTAssertEqual(before.opacity, 0.15625, accuracy: 1e-9)
        XCTAssertEqual(title.presentation(at: 1.5).pose.zoom, 1.25, accuracy: 1e-9)
        XCTAssertEqual(title.presentation(at: 3.5).opacity, 0.5, accuracy: 1e-9)
        XCTAssertEqual(title.presentation(at: 0, poseOverride: TextPose()).opacity, 1)

        let restored = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        XCTAssertEqual(restored.clipAnimation, animation)
        XCTAssertEqual(restored.presentation(at: 1.5), title.presentation(at: 1.5))
        let right = try title.split(at: 2)
        XCTAssertEqual(title.clipAnimation?.entrance, .fade)
        XCTAssertEqual(title.clipAnimation?.exit, GIFEdgeAnimation.none)
        XCTAssertEqual(right.clipAnimation?.entrance, GIFEdgeAnimation.none)
        XCTAssertEqual(right.clipAnimation?.exit, .pop)
        XCTAssertEqual(title.clipAnimation?.emphasis, .pulse)
        XCTAssertEqual(right.clipAnimation?.emphasis, .pulse)

        var project = Project()
        project.textClips = [title, right]
        try project.validate()
        project.textClips[0].clipAnimation?.emphasisDuration = 0
        XCTAssertThrowsError(try project.validate())
    }

    func testClipFlyAnimationPlacesRenderedTextOutsideCanvas() throws {
        let renderer = TextClipRenderer()
        let canvas = CGSize(width: 640, height: 360)
        for edge in [GIFEdgeAnimation.flyLeft, .flyRight, .flyUp, .flyDown] {
            var title = TextClip(start: 0, duration: 3)
            title.text = "A long animated title"
            title.zoom = 2
            title.rotation = 35
            var animation = GIFAnimation.noEffects
            animation.entrance = edge
            title.clipAnimation = animation
            let extent = try XCTUnwrap(renderer.image(for: title, at: 0, canvas: canvas, poseOverride: nil)).extent
            switch edge {
            case .flyLeft: XCTAssertLessThan(extent.maxX, 0)
            case .flyRight: XCTAssertGreaterThan(extent.minX, canvas.width)
            case .flyUp: XCTAssertGreaterThan(extent.minY, canvas.height)
            case .flyDown: XCTAssertLessThan(extent.maxY, 0)
            default: XCTFail("Expected a fly animation")
            }
        }
    }

    func testLegacyFrameEffectsRemainUnchangedUntilClipAnimationIsEnabled() throws {
        var legacy = TextClip(start: 0, duration: 4)
        legacy.resetAppearance()
        let key = try XCTUnwrap(legacy.keyframes.first)
        try legacy.editFrameEffects(id: key.id, entering: true) { $0 = [TextEffect(.wipeRight, duration: 1)] }
        let original = legacy.presentation(at: 0.25)
        let reopened = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(reopened.clipAnimation)
        XCTAssertTrue(reopened.hasLegacyTextEffects)
        XCTAssertEqual(reopened.presentation(at: 0.25), original)
        legacy.clipAnimation = .noEffects
        XCTAssertEqual(legacy.presentation(at: 0.25).visibleRect.width, 1)
        XCTAssertNotEqual(legacy.presentation(at: 0.25), original)
    }

    func testTextFontRoundTripsAndDefaultsForOlderProjects() throws {
        var title = TextClip(start: 0, duration: 2)
        title.fontName = "Georgia-Bold"
        let encoded = try JSONEncoder().encode(title)
        XCTAssertEqual(try JSONDecoder().decode(TextClip.self, from: encoded).fontName, "Georgia-Bold")

        var olderTitle = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        olderTitle.removeValue(forKey: "fontName")
        let olderData = try JSONSerialization.data(withJSONObject: olderTitle)
        XCTAssertEqual(try JSONDecoder().decode(TextClip.self, from: olderData).fontName, TextClip.defaultFontName)
        title.resetAppearance()
        XCTAssertEqual(title.fontName, TextClip.defaultFontName)
    }

    func testTextFontChangesRenderedGlyphLayout() throws {
        var title = TextClip(start: 0, duration: 2)
        title.text = "iiiiiiii"
        let renderer = TextClipRenderer(), canvas = CGSize(width: 1920, height: 1080)
        let defaultWidth = try renderer.glyphs(for: title, canvas: canvas).extent.width
        title.fontName = "Menlo-Bold"
        let monospacedWidth = try renderer.glyphs(for: title, canvas: canvas).extent.width
        XCTAssertNotEqual(defaultWidth, monospacedWidth)
    }

    func testSpringOvershootsMotionButBoundsFadeAndWipe() throws {
        var title = TextClip(start: 0, duration: 4)
        try title.applyTitlePreset(.slide, seconds: 1, curve: .spring)
        let stack = title.endpointEffects(entering: true) + [TextEffect(.wipeLeft, duration: 1, curve: .spring, gradient: .letter),
                                                             TextEffect(.pop, duration: 1, curve: .spring)]
        try title.editFrameEffects(id: title.editableFrames[0].id, entering: true) { $0 = stack }
        title = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        for t in [1.0 / 3, 4 - 1.0 / 3] {
            let p = title.presentation(at: t)
            XCTAssertGreaterThan(p.pose.zoom, 1)
            XCTAssertGreaterThan((p.pose.x - 0.5) * (t < 1 ? 1 : -1), 0)
            XCTAssertEqual(p.opacity, 1)
            XCTAssertEqual(p.wipeFade?.progress, 1)
        }
        XCTAssertLessThan(title.presentation(at: 2.0 / 3).opacity, 1)
        XCTAssertEqual(title.presentation(at: 1).pose, TextPose())
        title.keyframes[0].pose.x = 0.2; title.keyframes[1].pose.x = 0.8
        title.keyframes[0].depart = .spring; title.keyframes[1].arrive = .spring
        XCTAssertGreaterThan(title.pose(at: 4.0 / 3).x, 0.8)
        XCTAssertEqual(title.pose(at: 4).x, 0.8)
    }

    func testUnpairPreservesPlaybackAndRePairUsesChosenEndpoint() throws {
        var title = TextClip(start: 0, duration: 4)
        try title.applyTitlePreset(.wipe, seconds: 1, curve: .linear)
        let before = title
        title.setTitlePairing(false, keepEnter: true)
        title = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        XCTAssertFalse(title.pairsTitleEffects)
        for time in [0.25, 2, 3.75] { XCTAssertEqual(title.presentation(at: time), before.presentation(at: time)) }
        try title.applyTitlePreset(.slide, seconds: 0.6, curve: .exponential, entering: false)
        XCTAssertEqual(title.endpointEffects(entering: true), before.endpointEffects(entering: true))
        XCTAssertFalse(title.endpointEffectsMatch)
        for keepEnter in [true, false] {
            var linked = title
            linked.setTitlePairing(true, keepEnter: keepEnter)
            XCTAssertTrue(linked.pairsTitleEffects)
            XCTAssertEqual(linked.titlePreset, keepEnter ? .wipe : .slide)
            XCTAssertEqual(linked.endpointEffects(entering: keepEnter), title.endpointEffects(entering: keepEnter))
            let end = try XCTUnwrap(linked.editableFrames.last)
            try linked.editFrameEffects(id: end.id, entering: false) { $0 = [TextEffect(.slideDown, duration: 0.9)] }
            XCTAssertEqual(linked.endpointEffects(entering: true), [TextEffect(.slideUp, duration: 0.9)])
        }
    }

    func testPairedPresetDirectionsThroughoutAndPopNeverReboundsOnExit() throws {
        var title = TextClip(start: 0, duration: 4)
        for preset in [TextTitlePreset.pop, .slide, .wipe] {
            try title.applyTitlePreset(preset, seconds: 1, curve: .ease)
            var lastZoom = 0.0
            for step in 0...16 {
                let t = Double(step) / 16
                let p = title.presentation(at: t)
                var expected = p
                if preset == .slide { expected.pose.x = 1 - p.pose.x }
                let exit = title.presentation(at: 4 - t)
                XCTAssertEqual(exit.pose.x, expected.pose.x, accuracy: 1e-12)
                expected.pose.x = exit.pose.x
                XCTAssertEqual(exit, expected)
                if preset == .pop {
                    XCTAssertGreaterThan(p.pose.zoom, lastZoom)
                    XCTAssertLessThanOrEqual(p.pose.zoom, 1)
                    lastZoom = p.pose.zoom
                }
            }
        }
    }

    func testTitlePresetsPairEndpointsAndRecognizeCustomTiming() throws {
        var title = TextClip(start: 2, duration: 4)
        let pose = TextPose(x: 0.3, rotation: 20)
        _ = try title.setKeyframe(at: 2, pose: pose)
        for (preset, entrance, exit) in [
            (TextTitlePreset.pop, [TextAnimation.pop, .fade], [TextAnimation.pop, .fade]),
            (.slide, [.slideRight, .fade], [.slideRight, .fade]),
            (.wipe, [.wipeRight], [.wipeLeft]), (.fade, [.fade], [.fade])
        ] {
            try title.applyTitlePreset(preset, seconds: 0.8, curve: .exponential)
            XCTAssertEqual(title.titlePreset, preset)
            let a = title.keyframes[0].effects(entering: true), b = title.keyframes[2].effects(entering: false)
            XCTAssertEqual(a.map(\.animation), entrance); XCTAssertEqual(b.map(\.animation), exit)
            if preset == .slide {
                XCTAssertLessThan(title.presentation(at: 0.4).pose.x, pose.x)
                XCTAssertGreaterThan(title.presentation(at: 3.6).pose.x, pose.x)
            } else if preset == .wipe {
                XCTAssertEqual(title.presentation(at: 0.4).wipeFade?.edge, .left)
                XCTAssertEqual(title.presentation(at: 3.6).wipeFade?.edge, .left)
            }
            XCTAssertTrue((a + b).allSatisfy { $0.duration == 0.8 && $0.curve == .exponential && $0.gradient == (preset == .wipe ? .letter : nil) })
            XCTAssertEqual(title.keyframes[1].pose, pose)
            var changed = b
            changed[0].duration = 1
            title.keyframes[2].setEffects(changed, entering: false)
            let reopened = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
            XCTAssertNil(reopened.titlePreset)
            XCTAssertEqual(reopened.keyframes[0].effects(entering: true), a)
        }
    }

    func testStackedEffectsKeepIndependentTimingAfterReopenAndSplit() throws {
        var title = TextClip(start: 0, duration: 4)
        title.resetAppearance()
        let layers = [TextEffect(.slideRight, duration: 2, curve: .ease),
                      TextEffect(.wipeDown, duration: 1, gradient: .word),
                      TextEffect(.fade, duration: 0.5)]
        title.keyframes[0].setEffects(layers, entering: true)
        title.keyframes[1].setEffects(layers, entering: false)
        let reopened = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        for t in [0.25, 3.75] {
            let p = reopened.presentation(at: t)
            XCTAssertEqual(p.opacity, 0.5, accuracy: 1e-10)
            XCTAssertEqual(p.wipeFade?.progress, 0.25)
            XCTAssertEqual(p.wipeFade?.grouping, .word)
            XCTAssertEqual(p.pose.x, 0.5 + (t < 1 ? -1 : 1) * 0.15 * 0.875 * 0.875, accuracy: 1e-10)
        }
        XCTAssertEqual(reopened.presentation(at: 0.75).opacity, 1)
        let right = try title.split(at: 0.25)
        XCTAssertEqual(right.presentation(at: 0.5), reopened.presentation(at: 0.75))
        var project = Project()
        project.textClips = [reopened]
        try project.validate()
        project.textClips[0].keyframes[0].setEffects([TextEffect(.slideUp), TextEffect(.slideDown)], entering: true)
        XCTAssertThrowsError(try project.validate())
    }

    func testSlideAndWipeProgressAndOptionalFadeShareTheSelectedEffectCurve() throws {
        var title = TextClip(start: 0, duration: 4)
        title.resetAppearance()
        for style in [TextAnimation.Style.slide, .wipe] {
            for enter in [true, false] {
                for edge in TextAnimation.Edge.allCases {
                    let effect = TextAnimation(style: style, edge: edge, enter: enter)
                    XCTAssertEqual(effect.edge(enter: enter), edge)
                    XCTAssertEqual(effect.style, style)
                }
            }
            title.keyframes[0].enter = TextAnimation(style: style, edge: .left, enter: true)
            title.keyframes[1].exit = TextAnimation(style: style, edge: .right, enter: false)
            title.keyframes[0].enterDuration = 1; title.keyframes[1].exitDuration = 1
            for (curve, remaining) in [(FramingEasing.linear, 0.5), (.ease, 0.25), (.exponential, 31.0 / 1023)] {
                title.keyframes[0].enterCurve = curve; title.keyframes[1].exitCurve = curve
                title.keyframes[0].fadeOnEnter = true; title.keyframes[1].fadeOnExit = false
                let enter = title.presentation(at: 0.5), exit = title.presentation(at: 3.5)
                XCTAssertEqual(exit.opacity, 1)
                if style == .slide {
                    XCTAssertEqual(enter.opacity, 1 - remaining, accuracy: 1e-10)
                    XCTAssertEqual(enter.pose.x, 0.5 - 0.15 * remaining, accuracy: 1e-10)
                    XCTAssertEqual(exit.pose.x, 0.5 + 0.15 * remaining, accuracy: 1e-10)
                } else {
                    XCTAssertEqual(try XCTUnwrap(enter.wipeFade).progress, 1 - remaining, accuracy: 1e-10)
                    XCTAssertEqual(exit.visibleRect.width, 1 - remaining, accuracy: 1e-10)
                }
                title.keyframes[1].fadeOnExit = true
                let reopened = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
                let faded = reopened.presentation(at: 3.5)
                XCTAssertEqual(faded.wipeFade?.progress ?? faded.opacity, 1 - remaining, accuracy: 1e-10)
            }
        }
    }

    func testWipeFadeVariesLinearlyAcrossGlyphInkOnBothEntryAndExit() throws {
        var title = TextClip(start: 0, duration: 4)
        title.text = "L L"
        title.resetAppearance()
        title.size = 0.4
        title.keyframes[0].enterDuration = 1; title.keyframes[1].exitDuration = 1
        title.keyframes[0].fadeOnEnter = true; title.keyframes[1].fadeOnExit = true
        let renderer = TextClipRenderer(), canvas = CGSize(width: 320, height: 180), context = CIContext()
        let bounds = try renderer.glyphs(for: title, canvas: canvas).extent
        func pixels(_ time: Double) throws -> [UInt8] {
            let image = try XCTUnwrap(renderer.image(for: title, at: time, canvas: canvas, poseOverride: nil))
            var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 320 * 4, bounds: CGRect(origin: .zero, size: canvas),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        let full = try pixels(2)
        let ink = (0..<(320 * 180)).filter { full[$0 * 4 + 3] == 255 }
        XCTAssertGreaterThan(ink.count, 100)
        for edge in TextAnimation.Edge.allCases {
            title.keyframes[0].enter = TextAnimation(style: .wipe, edge: edge, enter: true)
            title.keyframes[1].exit = TextAnimation(style: .wipe, edge: edge, enter: false)
            for time in [0.5, 3.5] {
                let faded = try pixels(time)
                var maxError = 0.0
                for i in ink {
                    let x = (Double(i % 320) + 0.5 - 160) / bounds.width
                    let y = (Double(i / 320) + 0.5 - 90) / bounds.height
                    let offset: Double
                    switch edge {
                    case .left: offset = -x
                    case .right: offset = x
                    case .top: offset = -y
                    case .bottom: offset = y
                    }
                    maxError = max(maxError, abs(Double(faded[i * 4 + 3]) / 255 - (0.5 + offset)))
                }
                XCTAssertLessThan(maxError, 0.03, "\(edge) at \(time)s")
            }
        }
    }

    func testGroupedWipeCompletesOneLetterOrWordAtATime() throws {
        var title = TextClip(start: 0, duration: 4)
        title.resetAppearance()
        title.text = "LL LL"; title.size = 0.3
        title.keyframes[0].enter = .wipeRight; title.keyframes[1].exit = .wipeRight
        title.keyframes[0].enterDuration = 1; title.keyframes[1].exitDuration = 1
        title.keyframes[0].fadeOnEnter = true; title.keyframes[1].fadeOnExit = true
        title.keyframes[0].enterWipeGrouping = .letter; title.keyframes[1].exitWipeGrouping = .word
        title = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        let renderer = TextClipRenderer(), canvas = CGSize(width: 320, height: 180), context = CIContext()
        func pixels(_ time: Double) throws -> [UInt8] {
            let image = try XCTUnwrap(renderer.image(for: title, at: time, canvas: canvas, poseOverride: nil))
            var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 320 * 4, bounds: CGRect(origin: .zero, size: canvas),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        let full = try pixels(2)
        var letters = [[Int]](), inkInPreviousColumn = false
        for x in 0..<320 {
            let ink = (0..<180).map { ($0 * 320 + x) * 4 + 3 }.filter { full[$0] == 255 }
            if !ink.isEmpty {
                if !inkInPreviousColumn { letters.append([]) }
                letters[letters.count - 1] += ink
            }
            inkInPreviousColumn = !ink.isEmpty
        }
        XCTAssertEqual(letters.count, 4)
        func means(_ time: Double) throws -> [Int] {
            let frame = try pixels(time)
            return letters.map { ink in ink.reduce(0) { $0 + Int(frame[$1]) } / ink.count }
        }
        XCTAssertEqual(try means(0.25), [255, 0, 0, 0])
        XCTAssertEqual(try means(3.5), [0, 0, 255, 255])
        let partial = try means(3.75)
        XCTAssertEqual(Array(partial.prefix(2)), [0, 0])
        XCTAssertGreaterThan(try XCTUnwrap(partial.last), partial[2])
        XCTAssertGreaterThan(partial[2], 0)
        try title.applyTitlePreset(.wipe, seconds: 1, curve: .linear)
        XCTAssertEqual(try means(0.25), [255, 0, 0, 0])
        XCTAssertEqual(try means(0.5), [255, 255, 0, 0])
        XCTAssertEqual(try means(3.25), [255, 255, 255, 0])
        XCTAssertEqual(try means(3.75), [255, 0, 0, 0])
    }

    func testIndependentBoundaryLinksFollowTheVisibleRowAndSurviveReload() throws {
        var a = TextClip(start: 0, duration: 2), b = TextClip(start: 2, duration: 2), c = TextClip(start: 4, duration: 2)
        a.resetAppearance(); b.resetAppearance(); c.resetAppearance()
        a.keyframes[1].pose = TextPose(x: 0.1, y: 0.8, zoom: 2, rotation: 30)
        b.size = a.size * 2
        b.keyframes[0].enter = .wipeDown
        var p = Project()
        p.textClips = [a, TextClip(start: 0.5, duration: 5), b, c]
        XCTAssertEqual(p.textNeighbor(b.id, direction: .previous)?.id, a.id)
        try p.setTextBoundaryLink(b.id, direction: .previous, linked: true, useOther: true)
        try p.setTextBoundaryLink(b.id, direction: .next, linked: true)
        XCTAssertEqual(p.textClips[2].keyframes[0].pose, TextPose(x: 0.1, y: 0.8, zoom: 1, rotation: 30))
        XCTAssertEqual(p.textClips[2].keyframes[0].enter, .wipeDown)
        p = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        p.textClips[2].keyframes[0].pose.rotation = -45
        try p.syncTextBoundaries(from: b.id)
        XCTAssertEqual(p.textClips[0].keyframes[1].pose.rotation, -45)
        XCTAssertEqual(p.textClips[3].keyframes[0].pose.zoom, 2)
        try p.validate()
        try p.setTextBoundaryLink(b.id, direction: .previous, linked: false)
        XCTAssertNil(p.textClips[0].linkedNextTextID)
        XCTAssertEqual(p.textClips[2].linkedNextTextID, c.id)
        p.textClips.removeLast()
        p.normalizeTextBoundaryLinks()
        XCTAssertNil(p.textClips[2].linkedNextTextID)
        try p.validate()
    }

    func testDirectionalEffectsRenderDuringIndependentEnterAndExitDurations() throws {
        var title = TextClip(start: 0, duration: 4)
        title.text = "MMMM"
        title.resetAppearance()
        let renderer = TextClipRenderer(), canvas = CGSize(width: 320, height: 180)
        let context = CIContext()
        func ink(at time: Double) throws -> CGPoint {
            let image = try XCTUnwrap(renderer.image(for: title, at: time, canvas: canvas, poseOverride: nil))
            var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 320 * 4, bounds: CGRect(origin: .zero, size: canvas),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            var x = 0, y = 0, count = 0
            for i in 0..<(320 * 180) where bytes[4 * i + 3] > 128 {
                x += i % 320; y += i / 320; count += 1
            }
            XCTAssertGreaterThan(count, 0)
            return CGPoint(x: Double(x) / Double(max(1, count)), y: Double(y) / Double(max(1, count)))
        }
        let full = try ink(at: 2)
        for effect in [TextAnimation.slideLeft, .slideRight, .slideUp, .slideDown, .wipeLeft, .wipeRight, .wipeUp, .wipeDown] {
            title.keyframes[0].enter = effect; title.keyframes[0].enterDuration = 1.5
            title.keyframes[1].exit = effect; title.keyframes[1].exitDuration = 0.6
            let entrance = try ink(at: 0.75), exit = try ink(at: 3.7)
            let horizontal = [.slideLeft, .slideRight, .wipeLeft, .wipeRight].contains(effect)
            let direction: Double = [.slideLeft, .slideUp, .wipeLeft, .wipeUp].contains(effect) ? -1 : 1
            XCTAssertLessThan((horizontal ? entrance.x - full.x : entrance.y - full.y) * direction, -1, "\(effect) entry")
            XCTAssertGreaterThan((horizontal ? exit.x - full.x : exit.y - full.y) * direction, 1, "\(effect) exit")
            XCTAssertEqual(try ink(at: 3.25), full)
        }
    }

    func testMixedMotionCurvesAndLegacyLinearDecode() throws {
        var title = TextClip(start: 0, duration: 4)
        title.resetAppearance()
        title.keyframes[0].pose.x = 0; title.keyframes[1].pose.x = 1
        title.keyframes[0].depart = .exponential
        title.keyframes[1].arrive = .linear
        XCTAssertEqual(title.pose(at: 1).x, 0.5 * 31 / 1023, accuracy: 1e-10)
        XCTAssertEqual(title.pose(at: 3).x, 0.75)
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(title)) as? [String: Any])
        var keys = try XCTUnwrap(data["keyframes"] as? [[String: Any]])
        for i in keys.indices {
            for field in ["arrive", "depart", "enterDuration", "exitDuration"] { keys[i].removeValue(forKey: field) }
        }
        data["keyframes"] = keys
        let old = try JSONDecoder().decode(TextClip.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(old.pose(at: 1).x, 0.25)
        let reloaded = try JSONDecoder().decode(TextClip.self, from: JSONEncoder().encode(title))
        XCTAssertEqual(reloaded, title)
    }

    func testDefaultDotOnSplitSegmentAndReset() throws {
        var title = TextClip(start: 2, duration: 4)
        title.text = "Keep this title"
        title.resetAppearance()
        _ = try title.split(at: 1)
        XCTAssertEqual(title.editableFrames.map(\.time), [0, 1])
        let endpoint = title.editableFrames[1]
        try title.materializeFrame(id: endpoint.id)
        try title.setAnimations(id: endpoint.id, enter: .pop, exit: .fade)
        var project = Project()
        project.textClips = [title]
        XCTAssertNoThrow(try project.validate())
        _ = try title.setKeyframe(at: 0.8, pose: TextPose(zoom: 3))
        title.resetAppearance()
        XCTAssertEqual(title.keyframes.map(\.time), [0, 1])
        XCTAssertTrue(title.keyframes.allSatisfy { $0.pose == TextPose() && $0.enter == .none && $0.exit == .none })
        XCTAssertEqual(title.text, "Keep this title")
        XCTAssertEqual(title.start, 2)
        XCTAssertEqual(title.duration, 1)
        XCTAssertEqual(title.presentation(at: 0).opacity, 1)
    }

    func testLocalKeyframesInterpolateAndEditByID() throws {
        var title = TextClip(start: 12, duration: 4)
        let a = TextPose(x: 0.1, y: 0.2, zoom: 1, rotation: -60)
        let b = TextPose(x: 0.9, y: 0.8, zoom: 3, rotation: 120)
        let second = try title.setKeyframe(at: 3, pose: b)
        let first = try title.setKeyframe(at: 1, pose: a)
        XCTAssertEqual(title.keyframes.map(\.id), [first, second])
        XCTAssertEqual(title.pose(at: 0), a)
        XCTAssertEqual(title.pose(at: 2), TextPose(x: 0.5, y: 0.5, zoom: 2, rotation: 30))
        XCTAssertEqual(title.pose(at: 4), b)
        try title.setAnimations(id: first, enter: .fade, exit: .slideUp)
        XCTAssertEqual(try title.setKeyframe(at: 1, pose: b), first)
        XCTAssertEqual(title.keyframes[0].enter, .fade)
        XCTAssertEqual(title.presentation(at: 0).opacity, 0)
        try title.removeKeyframe(id: first)
        XCTAssertEqual(title.pose(at: 0), b)
        try title.resize(to: 2)
        XCTAssertEqual(title.keyframes.first?.time, 1.5)
        XCTAssertThrowsError(try title.setKeyframe(at: 2.1, pose: a))
        XCTAssertThrowsError(try title.setKeyframe(at: 0, pose: TextPose(zoom: 0)))
    }

    func testSplitPreservesAnimatedPresentationAndStorage() throws {
        var keyed = TextClip(start: 7, duration: 3)
        for (t, x, enter, exit) in [(0.0, 0.2, TextAnimation.pop, TextAnimation.fade),
                                     (1.0, 0.7, .slideUp, .pop), (2.5, 0.4, .fade, .slideUp)] {
            let id = try keyed.setKeyframe(at: t, pose: TextPose(x: x, zoom: 1 + x, rotation: x * 100))
            try keyed.setAnimations(id: id, enter: enter, exit: exit)
        }
        for original in [keyed] + TextAnimation.allCases.map({ effect in
            var title = TextClip(start: 7, duration: 3); title.animation = effect; return title
        }) {
            var left = original
            var middle = try left.split(at: 0.12)
            let right = try middle.split(at: 1.0)
            var project = Project()
            project.textClips = [left, middle, right]
            try project.validate()
            let loaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
            XCTAssertEqual(loaded, project)
            for frame in 0..<300 {
                let t = original.start + Double(frame) / 100
                let piece = try XCTUnwrap(loaded.textClips.last(where: { $0.start <= t }))
                let before = original.presentation(at: t - original.start)
                let after = piece.presentation(at: t - piece.start)
                XCTAssertEqual(before.pose.x, after.pose.x, accuracy: 1e-10)
                XCTAssertEqual(before.pose.y, after.pose.y, accuracy: 1e-10)
                XCTAssertEqual(before.pose.zoom, after.pose.zoom, accuracy: 1e-10)
                XCTAssertEqual(before.pose.rotation, after.pose.rotation, accuracy: 1e-10)
                XCTAssertEqual(before.opacity, after.opacity, accuracy: 1e-10)
            }
        }
    }
    func testDocumentDurationOrderingAndMigration() throws {
        var project = Project()
        var late = TextClip(start: 4, duration: 2)
        late.animation = .pop
        late.text = "End"
        project.textClips = [late, TextClip(start: 1, duration: 5)]
        XCTAssertEqual(project.duration, 6)
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../.build/test-\(UUID()).cutroom").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: package) }
        try ProjectStorage.save(project, to: package)
        XCTAssertEqual(try ProjectStorage.load(from: package), project)
        let media = MediaItem(name: "Main", path: "video.mov", duration: 2, kind: .video)
        project.media = [media]
        var clip = Clip(mediaID: media.id, sourceOut: 2)
        clip.title = "Original"
        project.clips = [clip]
        XCTAssertEqual(project.duration, 2)
        XCTAssertNoThrow(try project.validate())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 8
        json.removeValue(forKey: "textClips")
        let decoded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(decoded.textClips.isEmpty)
        XCTAssertEqual(decoded.clips.first?.title, "Original")
        XCTAssertEqual(decoded.version, Project.currentVersion)
    }

    func testInvalidTextDoesNotEnterProject() throws {
        let clip = TextClip(start: 0, duration: 1)
        var project = Project()
        let edits: [(inout TextClip) -> Void] = [
            { $0.start = -.infinity }, { $0.duration = .nan }, { $0.start = -1 },
            { $0.start = .greatestFiniteMagnitude }, { $0.duration = 0 },
            { $0.x = -0.01 }, { $0.y = .infinity }, { $0.size = 0.26 }, { $0.fontName = "" },
            { $0.text = String(repeating: "A", count: 513) }
        ]
        for edit in edits {
            project.textClips = [clip]
            edit(&project.textClips[0])
            XCTAssertThrowsError(try project.validate())
        }
        project.textClips = [clip, clip]
        XCTAssertThrowsError(try project.validate())
    }

    func testVersionNineTitleKeepsItsEntryAndFadeOnlyExit() throws {
        var title = TextClip(start: 2, duration: 1)
        title.y = 0.3
        for effect in [TextAnimation.none, .fade, .slideUp, .pop] {
            title.animation = effect
            var project = Project(); project.textClips = [title]
            var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
            data["version"] = 9
            var old = try XCTUnwrap((data["textClips"] as? [[String: Any]])?.first)
            for key in ["keyframes", "zoom", "rotation", "continuation"] { old.removeValue(forKey: key) }
            data["textClips"] = [old]
            let migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: data))
            let clip = try XCTUnwrap(migrated.textClips.first)
            let first = clip.presentation(at: 0.175), last = clip.presentation(at: 0.825)
            XCTAssertEqual(first.opacity, effect == .fade ? 0.5 : 1, accuracy: 1e-10)
            XCTAssertEqual(last.opacity, first.opacity, accuracy: 1e-10)
            XCTAssertEqual(first.pose.y, 0.3 + (effect == .slideUp ? 0.15 / 4 : 0), accuracy: 1e-10)
            XCTAssertEqual(first.pose.zoom, effect == .pop ? 1 - 0.45 / 4 + 0.16 : 1, accuracy: 1e-10)
            XCTAssertEqual(last.pose, TextPose(y: 0.3))
        }
    }

    func testMalformedFramesRejectedAndPlaybackBaseComparison() throws {
        var title = TextClip(start: 0, duration: 2)
        let key = TextKeyframe(time: 1, pose: TextPose())
        var project = Project()
        for keys in [[key, key], [TextKeyframe(time: 2.1, pose: TextPose())],
                     [TextKeyframe(time: 1, pose: TextPose(rotation: .infinity))]] {
            title.keyframes = keys; project.textClips = [title]
            XCTAssertThrowsError(try project.validate())
        }
        title.keyframes = [key]; project.textClips = [title]
        var other = project
        other.textClips[0].text = "Changed"
        XCTAssertTrue(project.hasSamePlaybackBase(as: other))
        other.textClips[0].start = 1
        XCTAssertFalse(project.hasSamePlaybackBase(as: other))
        project.clips = [Clip(mediaID: UUID(), sourceOut: 2)]
        other.clips = project.clips
        XCTAssertTrue(project.hasSamePlaybackBase(as: other))
        other.clips[0].title = "Embedded in video"
        XCTAssertFalse(project.hasSamePlaybackBase(as: other))
    }

    func testTextEndIsLimitedTo24Hours() throws {
        var project = Project()
        project.textClips = [TextClip(start: 86_399, duration: 1)]
        XCTAssertNoThrow(try project.validate())
        for clip in [TextClip(start: 86_400, duration: 1.0 / 600),
                     TextClip(start: 1e12, duration: 1), TextClip(start: 0, duration: 1e12)] {
            project.textClips = [clip]
            XCTAssertThrowsError(try project.validate()) {
                XCTAssertEqual($0.localizedDescription, "Text clips must end within 24 hours of the project start.")
            }
        }
    }
}
