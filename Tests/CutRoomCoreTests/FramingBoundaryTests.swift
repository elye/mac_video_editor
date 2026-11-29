import XCTest
@testable import CutRoomCore

final class FramingBoundaryTests: XCTestCase {
    private func fixture() -> Project {
        var project = Project()
        let media = MediaItem(name: "Picture", path: "fixture.png", duration: 10, kind: .image)
        project.media = [media]
        project.clips = (0..<3).map { _ in Clip(mediaID: media.id, sourceOut: 10) }
        return project
    }

    func testIndependentPreviousAndNextPairsAndAtomicFailure() throws {
        for useOther in [false, true] {
            var project = fixture()
            let ids = project.clips.map(\.id)
            project.clips[0].zoom = 2
            project.clips[1].zoom = 3
            project.clips[2].zoom = 2.5
            try project.linkFramingBoundary(clipID: ids[1], direction: .previous, useOtherTransform: useOther)
            try project.linkFramingBoundary(clipID: ids[1], direction: .next, useOtherTransform: useOther)
            let start = project.clips[1].framingKeyframes!.first!
            let end = project.clips[1].framingKeyframes!.last!
            XCTAssertEqual(start.transform.zoom, useOther ? 2 : 3)
            XCTAssertEqual(end.transform.zoom, useOther ? 2.5 : 3)
            XCTAssertNotEqual(start.linkID, end.linkID)
            XCTAssertEqual(project.linkedFramingNeighbor(clipID: ids[1], direction: .previous)?.id, ids[0])
            XCTAssertEqual(project.linkedFramingNeighbor(clipID: ids[1], direction: .next)?.id, ids[2])
            try project.updateFramingKeyframe(clipID: ids[1], keyframeID: start.id, transform: .init(zoom: 6))
            XCTAssertEqual(project.clips[0].framingTransform(at: 10).zoom, 6)
            XCTAssertEqual(project.clips[2].framingTransform(at: 0).zoom, end.transform.zoom)
            try project.unlinkFramingKeyframe(clipID: ids[1], keyframeID: start.id)
            XCTAssertNil(project.linkedFramingNeighbor(clipID: ids[1], direction: .previous))
            XCTAssertNil(project.clips[0].framingKeyframes!.last!.linkID)
            XCTAssertEqual(project.linkedFramingNeighbor(clipID: ids[1], direction: .next)?.id, ids[2])
            let before = project
            XCTAssertThrowsError(try project.linkFramingBoundary(clipID: ids[0], direction: .previous, useOtherTransform: false))
            XCTAssertEqual(project, before)
        }
    }

    func testLinkAPIRejectsIntermediateWrongEndsNonNeighborsAndOtherLanes() throws {
        var project = fixture()
        let ids = project.clips.map(\.id)
        for id in ids { try project.setFramingKeyframe(clipID: id, at: 5, transform: .init()) }
        project.overlays = [OverlayClip(mediaID: project.media[0].id, sourceOut: 10)]
        let overlayID = project.overlays[0].id
        try project.setFramingKeyframe(clipID: overlayID, at: 0, transform: .init())
        let a = project.clips[0].framingKeyframes!, b = project.clips[1].framingKeyframes!
        let invalid = [(ids[0], a[1].id, ids[1], b[0].id),
                       (ids[0], a[0].id, ids[1], b[0].id),
                       (ids[0], a[2].id, ids[1], b[2].id),
                       (ids[0], a[2].id, ids[2], project.clips[2].framingKeyframes![0].id),
                       (ids[0], a[2].id, overlayID, project.overlays[0].clip.framingKeyframes![0].id)]
        for (clip, key, other, otherKey) in invalid {
            let before = project
            XCTAssertThrowsError(try project.linkFramingKeyframes(clipID: clip, keyframeID: key, otherClipID: other, otherKeyframeID: otherKey, useOtherTransform: false))
            XCTAssertEqual(project, before)
        }
    }

    func testNormalizationSplitsLegacyGroupsAndRemovesReorderedTrimmedAndCrossLaneLinks() throws {
        var project = fixture()
        let group = UUID()
        for index in project.clips.indices {
            project.clips[index].framingKeyframes = [0.0, 5, 10].map { .init(time: $0, transform: .init(), linkID: group) }
        }
        var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 10)
        overlay.clip.framingKeyframes = [.init(time: 0, transform: .init(), linkID: group)]
        project.overlays = [overlay]
        project.normalizeFramingLinks()
        XCTAssertNil(project.clips[0].framingKeyframes![0].linkID)
        XCTAssertNil(project.clips[1].framingKeyframes![1].linkID)
        XCTAssertNil(project.overlays[0].clip.framingKeyframes![0].linkID)
        XCTAssertNotEqual(project.clips[1].framingKeyframes![0].linkID, project.clips[1].framingKeyframes![2].linkID)
        let normalized = project
        project.normalizeFramingLinks()
        XCTAssertEqual(project, normalized)
        project.clips.swapAt(0, 2)
        project.normalizeFramingLinks()
        XCTAssertTrue(project.clips.flatMap { $0.framingKeyframes! }.allSatisfy { $0.linkID == nil })
        try project.linkFramingBoundary(clipID: project.clips[1].id, direction: .previous, useOtherTransform: false)
        project.clips[1].sourceIn = 1
        project.normalizeFramingLinks()
        XCTAssertTrue(project.clips.flatMap { $0.framingKeyframes! }.allSatisfy { $0.linkID == nil })
    }

    func testOverlayNeighborsUseStableStartOrderWithoutReorderingStorage() throws {
        var project = fixture()
        project.overlays = [8.0, 0, 0].map { start in
            var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 2)
            overlay.start = start
            return overlay
        }
        let ids = project.overlays.map(\.id)
        XCTAssertEqual(project.framingNeighbor(clipID: ids[1], direction: .next)?.id, ids[2])
        XCTAssertEqual(project.framingNeighbor(clipID: ids[2], direction: .next)?.id, ids[0])
        try project.linkFramingBoundary(clipID: ids[2], direction: .next, useOtherTransform: false)
        project.normalizeFramingLinks()
        XCTAssertEqual(project.overlays.map(\.id), ids)
        XCTAssertEqual(project.linkedFramingNeighbor(clipID: ids[0], direction: .previous)?.id, ids[2])
    }

    func testSimplifyPreservesPresetSplitSlicesButClearsCustomAndInvalidLinks() throws {
        var project = fixture()
        project.clips = [project.clips[0]]
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init())
        try project.setFramingKeyframe(clipID: id, at: 10, transform: .init(zoom: 5))
        try project.split(at: 3)
        let before = project
        project.simplifyFraming()
        XCTAssertEqual(project, before)
        let key = project.clips[1].framingKeyframes![0].id
        try project.setFramingCurve(clipID: project.clips[1].id, keyframeID: key, points: [])
        project.normalizeFramingLinks()
        XCTAssertEqual(project.clips[1].framingKeyframes![0].outgoingCurve, [])
        project.simplifyFraming()
        XCTAssertNil(project.clips[1].framingKeyframes![0].outgoingCurve)
        XCTAssertEqual(project.clips[1].framingTransform(at: 4.75).zoom, 2.13, accuracy: 1e-12)
        XCTAssertNotNil(project.clips[0].framingKeyframes![0].outgoingTimingSlice)
    }

    func testLoadConvertsCustomBeforeValidationAndPreservesValidPairs() throws {
        var project = fixture()
        try project.linkFramingBoundary(clipID: project.clips[1].id, direction: .previous, useOtherTransform: false)
        project.clips[0].framingKeyframes![0].outgoingCurve = [.init(time: 2, progress: -1)]
        project.clips[0].framingKeyframes![0].outgoingEasing = .exponential
        let invalidGroup = UUID()
        project.clips[1].framingKeyframes![1].linkID = invalidGroup
        project.clips[2].framingKeyframes = [.init(time: 5, transform: .init(zoom: 4), linkID: invalidGroup)]
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/framing-load-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory.appendingPathComponent("fixture.png"))
        try JSONEncoder().encode(project).write(to: directory.appendingPathComponent("project.json"))
        let loaded = try ProjectStorage.load(from: directory)
        XCTAssertNil(loaded.clips[0].framingKeyframes![0].outgoingCurve)
        XCTAssertEqual(loaded.clips[0].framingKeyframes![0].outgoingEasing, .exponential)
        XCTAssertNotNil(loaded.linkedFramingNeighbor(clipID: loaded.clips[0].id, direction: .next))
        XCTAssertNil(loaded.clips[1].framingKeyframes![1].linkID)
        XCTAssertNil(loaded.clips[2].framingKeyframes![0].linkID)
        try loaded.validate()
    }

    func testStillDurationPinsBoundaryDespiteArithmeticDriftAndVisibilityToleratesRoundoff() throws {
        var project = fixture()
        project.clips[0].sourceIn = 0.1
        project.clips[0].sourceOut = 0.4
        let id = project.clips[0].id
        try project.linkFramingBoundary(clipID: id, direction: .next, useOtherTransform: false)
        let endpointID = project.clips[0].framingKeyframes!.last!.id
        project.clips[0].framingKeyframes![1].time += 5e-7
        XCTAssertEqual(project.clips[0].visibleFramingKeyframes.count, 2)
        try project.setStillDuration(clipID: id, duration: 0.7)
        let end = try XCTUnwrap(project.clips[0].visibleFramingKeyframes.last)
        XCTAssertEqual(end.id, endpointID)
        XCTAssertEqual(end.time, project.clips[0].sourceOut)
        XCTAssertNotNil(project.linkedFramingNeighbor(clipID: id, direction: .next))
        for duration in [1.0 / 3, 7.123456789, 0.3, 2.7] {
            try project.setStillDuration(clipID: id, duration: duration)
            XCTAssertEqual(project.clips[0].visibleFramingKeyframes.last!.time, project.clips[0].sourceOut)
            XCTAssertEqual(project.clips[0].visibleFramingKeyframes.last!.id, endpointID)
        }
    }
}
