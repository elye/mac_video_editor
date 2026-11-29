import XCTest
@testable import CutRoomCore

final class FramingTests: XCTestCase {
    func project(kind: MediaKind = .image) -> Project {
        var project = Project()
        let media = MediaItem(name: "Fixture", path: "fixture.png", duration: 10, kind: kind)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 10)]
        return project
    }

    func testSplittingUnkeyedPicturesAndVideosSeedsOnlyLinkedBoundary() throws {
        for kind in [MediaKind.image, .video] {
            var project = project(kind: kind)
            project.clips[0].zoom = 2
            let original = project.clips[0]
            try project.split(at: 4)
            let left = project.clips[0], right = project.clips[1]
            XCTAssertEqual(left.framingKeyframes!.map(\.time), [0, 4])
            XCTAssertEqual(right.framingKeyframes!.map(\.time), [4, 10])
            XCTAssertEqual(left.framingTransform(at: 2), original.framingTransform(at: 2))
            XCTAssertEqual(right.framingTransform(at: 7), original.framingTransform(at: 7))
            XCTAssertNil(left.framingKeyframes!.first?.linkID)
            XCTAssertNil(right.framingKeyframes!.last?.linkID)
            XCTAssertNotNil(left.framingKeyframes!.last?.linkID)
            XCTAssertEqual(left.framingKeyframes!.last?.linkID, right.framingKeyframes!.first?.linkID)
            try project.setFramingKeyframe(clipID: right.id, at: 4, transform: .init(centerX: 0.2, zoom: 3))
            XCTAssertEqual(project.clips[0].framingTransform(at: 4), project.clips[1].framingTransform(at: 4))
            try project.setFramingKeyframe(clipID: left.id, at: 4, transform: .init(centerY: 0.8, zoom: 4))
            XCTAssertEqual(project.clips[0].framingTransform(at: 4), project.clips[1].framingTransform(at: 4))
            XCTAssertEqual(project.clips[1].framingTransform(at: 10).zoom, 2)
            var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 10)
            overlay.clip.zoom = 1.5
            project.overlays = [overlay]
            try project.splitOverlay(overlay.id, at: 3)
            XCTAssertEqual(project.overlays[0].clip.framingKeyframes!.last?.linkID, project.overlays[1].clip.framingKeyframes!.first?.linkID)
            try project.validate()
        }
    }

    func testLinearSourceTimeInterpolationAndSpeedTrim() throws {
        var project = project(kind: .video)
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: FramingTransform(centerX: 0.2, zoom: 1, rotation: -90))
        try project.setFramingKeyframe(clipID: id, at: 10, transform: FramingTransform(centerX: 0.8, zoom: 3, rotation: 90))
        project.clips[0].sourceIn = 2
        project.clips[0].speed = 2
        let mapping = TimeMapping(sourceIn: 2, speed: 2, start: 0)
        let pose = project.clips[0].framingTransform(at: mapping.sourceTime(atProjectTime: 1.5))
        XCTAssertEqual(pose.centerX, 0.5, accuracy: 1e-10)
        XCTAssertEqual(pose.zoom, 2)
        XCTAssertEqual(pose.rotation, 0)
        XCTAssertEqual(project.clips[0].framingTransform(at: 20).zoom, 3)
        try project.validate()
    }

    func testRepeatedSplitsPreservePathAndOnlyBoundaryLinks() throws {
        var project = project()
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: FramingTransform(centerX: 0.1, zoom: 1))
        try project.setFramingKeyframe(clipID: id, at: 7, transform: FramingTransform(centerX: 0.7, zoom: 4))
        try project.setFramingKeyframe(clipID: id, at: 10, transform: FramingTransform(centerX: 0.9, zoom: 2))
        let original = project.clips[0]
        try project.split(at: 4)
        try project.split(at: 6)
        for clip in project.clips {
            for time in stride(from: clip.sourceIn, through: clip.sourceOut, by: 0.25) {
                XCTAssertEqual(clip.framingTransform(at: time).zoom, original.framingTransform(at: time).zoom, accuracy: 1e-10)
            }
            XCTAssertTrue(try XCTUnwrap(clip.framingKeyframes).allSatisfy { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut })
        }
        let boundary = try XCTUnwrap(project.clips[0].framingKeyframes?.last)
        let pose = FramingTransform(centerX: 0.3, centerY: 0.8, zoom: 5, rotation: 45)
        try project.updateFramingKeyframe(clipID: id, keyframeID: boundary.id, transform: pose)
        XCTAssertEqual(project.clips[1].framingTransform(at: 4), pose)
        XCTAssertEqual(project.clips[2].framingTransform(at: 6), original.framingTransform(at: 6))
        let rightBoundary = try XCTUnwrap(project.clips[1].framingKeyframes?.first)
        try project.updateFramingKeyframe(clipID: project.clips[1].id, keyframeID: rightBoundary.id, transform: .init(zoom: 6))
        XCTAssertEqual(project.clips[0].framingTransform(at: 4).zoom, 6)
        try project.unlinkFramingKeyframe(clipID: id, keyframeID: boundary.id)
        try project.updateFramingKeyframe(clipID: id, keyframeID: boundary.id, transform: .init(zoom: 2))
        XCTAssertEqual(project.clips[1].framingTransform(at: 4).zoom, 6)
        try project.removeFramingKeyframe(clipID: id, keyframeID: boundary.id)
        try project.validate()
    }

    func testOverlayAndMainLinkedTransformsKeepIndependentTimes() throws {
        var project = project()
        let link = UUID()
        project.clips[0].framingKeyframes = [FramingKeyframe(time: 0, transform: .init(), linkID: link)]
        var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 10)
        overlay.clip.framingKeyframes = [FramingKeyframe(time: 3, transform: .init(), linkID: link)]
        project.overlays = [overlay]
        try project.updateFramingKeyframe(clipID: overlay.id, keyframeID: overlay.clip.framingKeyframes![0].id, transform: .init(zoom: 3))
        XCTAssertEqual(project.clips[0].framingKeyframes![0].time, 0)
        XCTAssertEqual(project.clips[0].framingTransform(at: 0).zoom, 3)
        try project.splitOverlay(overlay.id, at: 4)
        XCTAssertEqual(project.overlays.count, 2)
        XCTAssertEqual(project.overlays[1].start, 4)
        XCTAssertEqual(project.overlays[0].clip.framingKeyframes!.last?.linkID, project.overlays[1].clip.framingKeyframes!.first?.linkID)
        try project.validate()
    }

    func testStillDurationAndRangeInsertionBeyondNominalDuration() throws {
        var project = project()
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 3))
        project.clips[0].speed = 2
        try project.setStillDuration(clipID: id, duration: 12)
        XCTAssertEqual(project.clips[0].sourceOut, 24)
        XCTAssertEqual(project.clips[0].framingTransform(at: 24).zoom, 3)
        try project.insertVideoRange(mediaID: project.media[0].id, sourceIn: 12, sourceOut: 18, at: 2)
        XCTAssertEqual(project.clips.count, 3)
        XCTAssertEqual(project.clips[0].framingKeyframes!.last?.linkID, project.clips[2].framingKeyframes!.first?.linkID)
        try project.validate()
        let before = project
        XCTAssertThrowsError(try project.setStillDuration(clipID: id, duration: -.infinity))
        XCTAssertThrowsError(try project.setStillDuration(clipID: id, duration: Double.greatestFiniteMagnitude))
        XCTAssertEqual(project, before)
        project.audio = [AudioClip(mediaID: project.media[0].id, sourceOut: 1)]
        XCTAssertThrowsError(try project.validate())
    }

    func testTrimmedHiddenAnchorsSurviveSplitsWithoutStaleBoundaryCopies() throws {
        var project = project(kind: .video)
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(zoom: 1, rotation: -120))
        try project.setFramingKeyframe(clipID: id, at: 5, transform: .init(centerX: 0.8, zoom: 4, rotation: 20))
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 2, rotation: 120))
        project.clips[0].sourceIn = 2
        project.clips[0].sourceOut = 8
        project.clips[0].speed = 1.5
        let original = project.clips[0]
        try project.split(at: 1)
        try project.split(at: 2)
        XCTAssertEqual(project.clips[0].framingKeyframes!.first?.time, 0, "Retain incoming offscreen anchor")
        XCTAssertEqual(project.clips[2].framingKeyframes!.last?.time, 10, "Retain outgoing offscreen anchor")
        for clip in project.clips {
            for time in stride(from: clip.sourceIn, through: clip.sourceOut, by: 0.1) {
                XCTAssertEqual(clip.framingTransform(at: time).zoom, original.framingTransform(at: time).zoom, accuracy: 1e-10)
                XCTAssertEqual(clip.framingTransform(at: time).rotation, original.framingTransform(at: time).rotation, accuracy: 1e-10)
            }
        }
        let middle = project.clips[1]
        let middleStart = middle.framingKeyframes!.first!
        try project.updateFramingKeyframe(clipID: middle.id, keyframeID: middleStart.id, transform: .init(zoom: 7))
        XCTAssertEqual(project.clips[0].framingTransform(at: 3.5).zoom, 7)
        XCTAssertEqual(project.clips[1].framingTransform(at: 3.5).zoom, 7)
        XCTAssertEqual(project.clips[1].framingTransform(at: 4.25).zoom, 5.5, accuracy: 1e-10)
        XCTAssertEqual(project.clips[2].framingTransform(at: 5).zoom, 4, "Editing the first cut must not affect the second cut")
        XCTAssertFalse(project.clips[2].framingKeyframes!.contains { $0.linkID == middleStart.linkID })
    }

    func testStillStretchKeepsHiddenAnchorsAndLinkedPeerTimesIndependent() throws {
        var project = project()
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(zoom: 1))
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        project.clips[0].sourceIn = 2
        project.clips[0].sourceOut = 8
        let before = project.clips[0]
        try project.setStillDuration(clipID: id, duration: 12)
        XCTAssertEqual(project.clips[0].sourceOut, 14)
        XCTAssertEqual(project.clips[0].framingKeyframes!.first?.time, 0)
        XCTAssertEqual(project.clips[0].framingKeyframes!.last?.time, 16)
        for fraction in stride(from: 0.0, through: 1, by: 0.1) {
            XCTAssertEqual(project.clips[0].framingTransform(at: 2 + 12 * fraction).zoom,
                           before.framingTransform(at: 2 + 6 * fraction).zoom, accuracy: 1e-10)
        }
        try project.split(at: 6)
        let peer = project.clips[1]
        let leftEnd = project.clips[0].framingKeyframes!.last!
        try project.setStillDuration(clipID: id, duration: 9)
        XCTAssertEqual(project.clips[0].framingKeyframes!.last?.time, 11)
        XCTAssertEqual(project.clips[1].framingKeyframes, peer.framingKeyframes)
        let pose = FramingTransform(centerY: 0.3, zoom: 6)
        try project.updateFramingKeyframe(clipID: id, keyframeID: leftEnd.id, transform: pose)
        XCTAssertEqual(project.clips[1].framingTransform(at: peer.sourceIn), pose)
        XCTAssertEqual(project.clips[1].framingKeyframes!.first?.time, 8)
        try project.setStillDuration(clipID: id, duration: 3)
        XCTAssertEqual(project.clips[0].framingKeyframes!.last?.time, 5)
        XCTAssertEqual(project.clips[1].framingTransform(at: peer.sourceIn), pose)
        try project.validate()
    }

    func testDuplicateMoveRemoveAndResetDoNotMutateLinkedPeers() throws {
        var project = project()
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(zoom: 2))
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 4))
        try project.split(at: 4)
        let boundary = project.clips[0].framingKeyframes!.last!
        let peer = project.clips[1]
        let duplicate = project.clips[0].independentFramingCopy()
        XCTAssertNotEqual(duplicate.id, id)
        XCTAssertTrue(duplicate.framingKeyframes!.allSatisfy { $0.linkID == nil })
        XCTAssertTrue(Set(duplicate.framingKeyframes!.map(\.id)).isDisjoint(with: project.clips[0].framingKeyframes!.map(\.id)))
        project.clips.append(duplicate)
        let before = project
        XCTAssertThrowsError(try project.moveFramingKeyframe(clipID: id, keyframeID: boundary.id, to: 0))
        XCTAssertEqual(project, before)
        try project.moveFramingKeyframe(clipID: id, keyframeID: boundary.id, to: 3)
        XCTAssertEqual(project.clips[1], peer, "Local key times are not linked")
        try project.removeFramingKeyframe(clipID: id, keyframeID: boundary.id)
        var detachedPeer = peer
        detachedPeer.framingKeyframes![0].linkID = nil
        XCTAssertEqual(project.clips[1], detachedPeer)
        try project.resetFraming(clipID: peer.id)
        XCTAssertNil(project.clips[1].framingKeyframes)
        XCTAssertEqual(project.clips[2], duplicate)
        try project.validate()
    }

    func testLinkQueriesAndCleanupAfterUnlinkResetAndLaneDeletion() throws {
        for action in ["unlink", "reset", "delete"] {
            var project = project()
            try project.split(at: 4)
            let left = project.clips[0], right = project.clips[1]
            let leftKey = left.framingKeyframes!.last!, rightKey = right.framingKeyframes!.first!
            XCTAssertEqual(project.framingLinkPeerCount(clipID: left.id, keyframeID: leftKey.id), 1)
            XCTAssertEqual(project.framingLinkPeerCount(clipID: right.id, keyframeID: rightKey.id), 1)
            switch action {
            case "unlink": try project.unlinkFramingKeyframe(clipID: left.id, keyframeID: leftKey.id)
            case "reset": try project.resetFraming(clipID: left.id)
            default: project.clips.removeFirst()
            }
            XCTAssertEqual(project.framingLinkPeerCount(clipID: right.id, keyframeID: rightKey.id), 0)
            project.removeOrphanedFramingLinks()
            let remaining = try XCTUnwrap(project.clips.first { $0.id == right.id })
            XCTAssertNil(remaining.framingKeyframes!.first?.linkID)
            XCTAssertEqual(remaining.framingTransform(at: 4), right.framingTransform(at: 4))
        }
        var project = project()
        var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 10)
        let link = UUID()
        project.clips[0].framingKeyframes = [FramingKeyframe(time: 0, transform: .init(), linkID: link)]
        overlay.clip.framingKeyframes = [FramingKeyframe(time: 5, transform: .init(), linkID: link)]
        project.overlays = [overlay]
        let point = project.clips[0].framingKeyframes![0]
        XCTAssertEqual(project.framingLinkPeerCount(clipID: project.clips[0].id, keyframeID: point.id), 1)
        project.overlays.removeAll()
        XCTAssertEqual(project.framingLinkPeerCount(clipID: project.clips[0].id, keyframeID: point.id), 0)
        project.removeOrphanedFramingLinks()
        XCTAssertNil(project.clips[0].framingKeyframes![0].linkID)
    }

    func testInvalidTimesAndMismatchedLinksAreRejected() throws {
        var project = project()
        let link = UUID()
        project.clips[0].framingKeyframes = [FramingKeyframe(time: 0, transform: .init(), linkID: link),
                                           FramingKeyframe(time: 1, transform: .init(zoom: 2), linkID: link)]
        XCTAssertThrowsError(try project.validate())
        project.clips[0].framingKeyframes![1].linkID = nil
        try project.validate()
        project.clips[0].framingKeyframes![1].time = 0
        XCTAssertThrowsError(try project.validate())
        project.clips[0].framingKeyframes![1].time = .infinity
        XCTAssertThrowsError(try project.validate())
        project.clips[0].framingKeyframes![1].time = 1
        project.clips[0].framingKeyframes![1].transform.rotation = 181
        XCTAssertThrowsError(try project.validate())
    }

    func testValidationAtomicityAndLegacyDecode() throws {
        var project = project(kind: .video)
        let id = project.clips[0].id
        project.clips[0].zoom = 2
        let before = project
        XCTAssertThrowsError(try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(centerX: .nan)))
        XCTAssertEqual(project, before)
        XCTAssertThrowsError(try project.setFramingKeyframe(clipID: id, at: 11, transform: .init()))
        XCTAssertThrowsError(try project.setStillDuration(clipID: id, duration: 12))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 6
        let loaded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(loaded.version, 7)
        XCTAssertNil(loaded.clips[0].framingKeyframes)
        XCTAssertEqual(loaded.clips[0].framingTransform(at: 3).zoom, 2)
        try project.setFramingKeyframe(clipID: id, at: 5, transform: .init(zoom: 3))
        XCTAssertEqual(project.clips[0].framingTransform(at: 0).zoom, 2)
        XCTAssertEqual(project.clips[0].framingTransform(at: 10).zoom, 2)
        let encoded = try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: encoded), project)
        project.clips[0].framingKeyframes![0].transform.zoom = 9
        XCTAssertThrowsError(try project.validate())
    }
}
