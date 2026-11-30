import XCTest
@testable import CutRoomCore

final class TextClipTests: XCTestCase {
    func testDefaultDotOnSplitSegmentAndReset() throws {
        var title = TextClip(start: 2, duration: 4)
        title.text = "Keep this title"
        title.materializeCenterFrame()
        _ = try title.split(at: 1)
        XCTAssertTrue(title.keyframes.isEmpty)
        let center = title.editableFrames[0]
        XCTAssertEqual(center.time, 0.5)
        title.materializeCenterFrame()
        try title.setAnimations(id: center.id, enter: .pop, exit: .fade)
        var project = Project()
        project.textClips = [title]
        XCTAssertNoThrow(try project.validate())
        _ = try title.setKeyframe(at: 0.8, pose: TextPose(zoom: 3))
        title.resetAppearance()
        XCTAssertEqual(title.keyframes, [TextKeyframe(id: center.id, time: 0.5, pose: TextPose())])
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
        XCTAssertEqual(decoded.version, 10)
    }

    func testInvalidTextDoesNotEnterProject() throws {
        let clip = TextClip(start: 0, duration: 1)
        var project = Project()
        let edits: [(inout TextClip) -> Void] = [
            { $0.start = -.infinity }, { $0.duration = .nan }, { $0.start = -1 },
            { $0.start = .greatestFiniteMagnitude }, { $0.duration = 0 },
            { $0.x = -0.01 }, { $0.y = .infinity }, { $0.size = 0.26 },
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
        for effect in TextAnimation.allCases {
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
