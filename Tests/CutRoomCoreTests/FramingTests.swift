import XCTest
@testable import CutRoomCore

final class FramingTests: XCTestCase {
    func testLegacyTextIdentifierCollisionDoesNotReplaceVisualClip() throws {
        var project = project()
        var title = TextClip(start: 0, duration: 2)
        title.id = project.clips[0].id
        let other = TextClip(start: 2, duration: 2)
        project.textClips = [title, other]
        try project.setFramingKeyframe(clipID: other.id, at: 1, transform: .init(zoom: 2))
        let visual = project.clips[0]
        project.normalizeFramingLinks()
        project.simplifyFraming()
        XCTAssertEqual(project.clips[0], visual)
        try project.validate()
        XCTAssertThrowsError(try project.setFramingKeyframe(clipID: title.id, at: 0, transform: .init(zoom: 2)))
        XCTAssertThrowsError(try project.linkFramingBoundary(clipID: other.id, direction: .previous, useOtherTransform: false))
        XCTAssertEqual(project.clips[0], visual)
    }

    func project(kind: MediaKind = .image) -> Project {
        var project = Project()
        let media = MediaItem(name: "Fixture", path: "fixture.png", duration: 10, kind: kind)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 10)]
        return project
    }

    func testLinkingMaterializesTrimmedBoundaryWithoutChangingSelectedMotion() throws {
        for direction in [FramingLinkDirection.previous, .next] {
            var project = project()
            let id = project.clips[0].id
            try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
            try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
            project.clips[0].sourceIn = 2
            project.clips[0].sourceOut = 8
            let original = project.clips[0]
            let other = Clip(mediaID: project.media[0].id, sourceOut: 10)
            project.clips.insert(other, at: direction == .previous ? 0 : 1)
            try project.linkFramingBoundary(clipID: id, direction: direction, useOtherTransform: false)
            let clip = project.clips.first { $0.id == id }!
            for time in stride(from: 2.0, through: 8, by: 0.125) {
                XCTAssertEqual(clip.framingTransform(at: time).zoom, original.framingTransform(at: time).zoom, accuracy: 1e-12)
            }
            XCTAssertEqual(project.linkedFramingNeighbor(clipID: id, direction: direction)?.id, other.id)
        }
    }

    func testEasingDefaultsLegacyDecodeAndIndependentIncomingOutgoing() throws {
        var project = project()
        let id = project.clips[0].id
        let first = try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        let last = try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        let a = project.clips[0].framingKeyframes![0]
        let b = project.clips[0].framingKeyframes![1]
        XCTAssertEqual(a.incomingEasing, .ease)
        XCTAssertEqual(a.outgoingEasing, .ease)
        XCTAssertEqual(project.clips[0].framingProgress(from: a, to: b, fraction: 0.25), 0.125)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any])
        json.removeValue(forKey: "outgoingEasing")
        json.removeValue(forKey: "incomingEasing")
        let legacy = try JSONDecoder().decode(FramingKeyframe.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(legacy.incomingEasing, .linear)
        XCTAssertEqual(legacy.outgoingEasing, .linear)
        XCTAssertEqual(project.clips[0].framingProgress(from: legacy, to: legacy, fraction: 0.25), 0.25)
        try project.setFramingEasing(clipID: id, keyframeID: first, incoming: .exponential, outgoing: .linear)
        try project.setFramingEasing(clipID: id, keyframeID: last, incoming: .exponential, outgoing: .linear)
        let clip = project.clips[0]
        XCTAssertEqual(clip.framingTransform(at: 2.5).zoom, 2)
        XCTAssertEqual(clip.framingTransform(at: 7.5).zoom, 5 - 2 * 31.0 / 1023, accuracy: 1e-12)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
    }

    func testCustomCurveInterpolationValidationAndCloneIdentities() throws {
        var project = project()
        let id = project.clips[0].id
        let key = try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        let dots = [FramingCurvePoint(time: 0.2, progress: 0.6), FramingCurvePoint(time: 0.8, progress: 0.6)]
        try project.setFramingCurve(clipID: id, keyframeID: key, points: dots)
        let clip = project.clips[0], a = clip.framingKeyframes![0], b = clip.framingKeyframes![1]
        for (fraction, progress) in [(-1.0, 0.0), (0.0, 0.0), (0.1, 0.3), (0.5, 0.6), (0.9, 0.8), (1.0, 1.0), (2.0, 1.0)] {
            XCTAssertEqual(clip.framingProgress(from: a, to: b, fraction: fraction), progress, accuracy: 1e-12)
        }
        XCTAssertEqual(clip.framingTransform(at: 5).zoom, 3.4, accuracy: 1e-12)
        let copy = clip.independentFramingCopy()
        XCTAssertTrue(Set(copy.framingKeyframes![0].outgoingCurve!.map(\.id)).isDisjoint(with: dots.map(\.id)))
        XCTAssertEqual(copy.framingTransform(at: 5), clip.framingTransform(at: 5))
        let invalid: [[FramingCurvePoint]] = [
            [.init(time: .nan, progress: 0.5)], [.init(time: 0.5, progress: .infinity)],
            [.init(time: 0, progress: 0)], [.init(time: 1, progress: 1)],
            [.init(time: 0.5, progress: -0.1)], [.init(time: 0.5, progress: 1.1)],
            [.init(time: 0.2, progress: 0.8), .init(time: 0.8, progress: 0.2)],
            [.init(time: 0.5, progress: 0.2), .init(time: 0.5, progress: 0.8)], [dots[0], dots[0]]
        ]
        for points in invalid {
            let before = project
            XCTAssertThrowsError(try project.setFramingCurve(clipID: id, keyframeID: key, points: points))
            XCTAssertEqual(project, before)
        }
        try project.setFramingCurve(clipID: id, keyframeID: key, points: [])
        XCTAssertEqual(project.clips[0].framingTransform(at: 2.5).zoom, 2)
        try project.setFramingCurve(clipID: id, keyframeID: key, points: nil)
        XCTAssertEqual(project.clips[0].framingTransform(at: 2.5).zoom, 1.5)
    }

    func testChangingEasingClearsOnlyChangedAdjacentSegmentsAndNeverLinkedPeers() throws {
        var project = project()
        let id = project.clips[0].id
        let first = try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        let middle = try project.setFramingKeyframe(clipID: id, at: 5, transform: .init(zoom: 3))
        let last = try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        let curve = [FramingCurvePoint(time: 0.4, progress: 0.7)]
        for key in [first, middle, last] { try project.setFramingCurve(clipID: id, keyframeID: key, points: curve) }
        var other = project.clips[0].independentFramingCopy()
        other.framingKeyframes![1].time = 4
        project.clips.append(other)
        // Legacy arbitrary-link fixture: timing edits must never propagate to another key.
        let legacyLink = UUID()
        project.clips[0].framingKeyframes![1].linkID = legacyLink
        project.clips[1].framingKeyframes![1].linkID = legacyLink
        let peer = project.clips[1]
        let before = project
        try project.setFramingEasing(clipID: id, keyframeID: middle, incoming: .ease, outgoing: .ease)
        XCTAssertEqual(project, before, "Resubmitting unchanged presets must keep custom curves")
        try project.setFramingEasing(clipID: id, keyframeID: middle, incoming: .linear, outgoing: .ease)
        XCTAssertNil(project.clips[0].framingKeyframes![0].outgoingCurve)
        XCTAssertEqual(project.clips[0].framingKeyframes![1].outgoingCurve, curve)
        try project.setFramingCurve(clipID: id, keyframeID: first, points: curve)
        try project.setFramingEasing(clipID: id, keyframeID: middle, incoming: .linear, outgoing: .exponential)
        XCTAssertEqual(project.clips[0].framingKeyframes![0].outgoingCurve, curve)
        XCTAssertNil(project.clips[0].framingKeyframes![1].outgoingCurve)
        XCTAssertEqual(project.clips[0].framingKeyframes![2].outgoingCurve, curve)
        XCTAssertEqual(project.clips[1], peer, "Links share poses, not motion settings or times")
    }

    func testLegacyProjectKeysDecodeLinearAndTimingSlicesAreValidated() throws {
        var project = project()
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 7
        var clips = json["clips"] as! [[String: Any]]
        var keys = clips[0]["framingKeyframes"] as! [[String: Any]]
        for index in keys.indices {
            keys[index].removeValue(forKey: "incomingEasing")
            keys[index].removeValue(forKey: "outgoingEasing")
        }
        clips[0]["framingKeyframes"] = keys
        json["clips"] = clips
        let loaded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(loaded.version, Project.currentVersion)
        XCTAssertEqual(loaded.clips[0].framingTransform(at: 2.5).zoom, 2)
        try project.split(at: 3)
        let slice = try XCTUnwrap(project.clips[0].framingKeyframes![0].outgoingTimingSlice)
        XCTAssertEqual(slice.lower, 0)
        XCTAssertEqual(slice.upper, 0.3)
        project.clips[0].framingKeyframes![0].outgoingTimingSlice!.upper = .nan
        XCTAssertThrowsError(try project.validate())
        project.clips[0].framingKeyframes![0].outgoingTimingSlice!.upper = -0.1
        XCTAssertThrowsError(try project.validate())
    }

    func testAllPresetAndCustomCurvesSurviveRepeatedSplitsStretchAndRoundTrip() throws {
        for outgoing in FramingEasing.allCases {
            for incoming in FramingEasing.allCases {
                for custom in [false, true] {
                    var project = project()
                    let id = project.clips[0].id
                    let first = try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(centerX: 0.2, zoom: 1, rotation: -70))
                    let last = try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(centerX: 0.8, zoom: 7, rotation: 150))
                    try project.setFramingEasing(clipID: id, keyframeID: first, incoming: .ease, outgoing: outgoing)
                    try project.setFramingEasing(clipID: id, keyframeID: last, incoming: incoming, outgoing: .ease)
                    if custom {
                        try project.setFramingCurve(clipID: id, keyframeID: first, points: [.init(time: 0.2, progress: 0), .init(time: 0.4, progress: 0.7), .init(time: 0.7, progress: 0.7)])
                    }
                    let original = project.clips[0]
                    for time in [1.0, 3.0, 5.0, 6.0, 8.0] { try project.split(at: time) }
                    project = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
                    let beforeCleanup = project
                    project.normalizeFramingLinks()
                    if !custom { project.simplifyFraming() }
                    XCTAssertEqual(project, beforeCleanup, "Valid split pairs and internal preset timing slices survive cleanup")
                    for clip in project.clips {
                        for time in stride(from: clip.sourceIn, through: clip.sourceOut, by: 0.125) {
                            XCTAssertEqual(clip.framingTransform(at: time).zoom, original.framingTransform(at: time).zoom, accuracy: 1e-10)
                            XCTAssertEqual(clip.framingTransform(at: time).rotation, original.framingTransform(at: time).rotation, accuracy: 1e-10)
                        }
                    }
                    var stretched = self.project()
                    stretched.clips = [original]
                    stretched.clips[0].mediaID = stretched.media[0].id
                    stretched.clips[0].sourceIn = 2
                    stretched.clips[0].sourceOut = 8
                    try stretched.setStillDuration(clipID: id, duration: 12)
                    for fraction in stride(from: 0.0, through: 1, by: 0.025) {
                        XCTAssertEqual(stretched.clips[0].framingTransform(at: 2 + 12 * fraction).zoom,
                                       original.framingTransform(at: 2 + 6 * fraction).zoom, accuracy: 1e-10)
                    }
                    let dots = project.clips.flatMap { ($0.framingKeyframes ?? []).flatMap { ($0.outgoingCurve ?? []).map(\.id) } }
                    XCTAssertEqual(Set(dots).count, dots.count)
                }
            }
        }
    }

    func testOverlaySplitAtExistingKeyAndInsideCurvesPreservesPosesAndSettings() throws {
        for custom in [false, true] {
            var project = project()
            let overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 10)
            project.overlays = [overlay]
            let first = try project.setFramingKeyframe(clipID: overlay.id, at: 0, transform: .init())
            let middle = try project.setFramingKeyframe(clipID: overlay.id, at: 5, transform: .init(zoom: 5))
            try project.setFramingKeyframe(clipID: overlay.id, at: 10, transform: .init(zoom: 2))
            XCTAssertEqual(project.overlays[0].clip.framingKeyframes![1].incomingEasing, .ease)
            XCTAssertEqual(project.overlays[0].clip.framingKeyframes![1].outgoingEasing, .ease)
            if custom {
                for id in [first, middle] {
                    try project.setFramingCurve(clipID: overlay.id, keyframeID: id, points: [.init(time: 0.25, progress: 1), .init(time: 0.75, progress: 1)])
                }
            } else {
                try project.setFramingEasing(clipID: overlay.id, keyframeID: first, incoming: .linear, outgoing: .exponential)
            }
            let original = project.overlays[0].clip
            try project.splitOverlay(overlay.id, at: 5)
            let rightID = project.overlays[1].id
            try project.splitOverlay(overlay.id, at: 3)
            try project.splitOverlay(rightID, at: 8)
            for item in project.overlays {
                for sourceTime in stride(from: item.clip.sourceIn, through: item.clip.sourceOut, by: 0.125) {
                    XCTAssertEqual(item.clip.framingTransform(at: sourceTime).zoom, original.framingTransform(at: sourceTime).zoom, accuracy: 1e-10)
                }
            }
            let dotIDs = project.overlays.flatMap { ($0.clip.framingKeyframes ?? []).flatMap { ($0.outgoingCurve ?? []).map(\.id) } }
            XCTAssertEqual(Set(dotIDs).count, dotIDs.count)
            try project.validate()
        }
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
        XCTAssertNil(project.clips[0].framingKeyframes!.last?.linkID)
        XCTAssertNil(project.clips[2].framingKeyframes!.first?.linkID)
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
        XCTAssertEqual(project.clips[1].framingTransform(at: 4.25).zoom, 4.75, accuracy: 1e-10, "The cut retains the original ease-out timing rather than restarting or linearizing it")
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
        XCTAssertEqual(loaded.version, Project.currentVersion)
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
