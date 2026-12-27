import XCTest
@testable import CutRoomCore

final class ProjectTests: XCTestCase {
    func testArtBoundaryLinksFollowRowsAndSynchronizeIndependentEnds() throws {
        let media = MediaItem(name: "Art", path: "/tmp/art.png", duration: 10, kind: .image)
        var project = Project()
        project.media = [media]
        project.overlays = [0.0, 2, 4].map { start in
            var art = OverlayClip(mediaID: media.id, sourceOut: 2)
            art.start = start
            art.gifAnimation = .noEffects
            art.x = 0.1 + start / 10
            return art
        }
        let ids = project.overlays.map(\.id)
        try project.setArtBoundaryLink(ids[1], direction: .previous, linked: true)
        try project.setArtBoundaryLink(ids[1], direction: .next, linked: true, useOther: true)
        XCTAssertEqual(project.overlays[0].linkedNextArtID, ids[1])
        XCTAssertEqual(project.overlays[1].linkedNextArtID, ids[2])
        XCTAssertTrue(project.overlays[1].artBoundaryMatches(project.overlays[0], direction: .previous))
        XCTAssertTrue(project.overlays[1].artBoundaryMatches(project.overlays[2], direction: .next))
        let otherEnd = project.overlays[1].artPose(at: 1)
        let pose = ArtPose(x: 0.7, y: 0.2, width: 0.4, height: 0.5, rotation: 30)
        try project.overlays[1].setArtBoundaryPose(pose, at: 0)
        try project.syncArtBoundaries(from: ids[1])
        XCTAssertEqual(project.overlays[0].artPose(at: 1), pose)
        XCTAssertEqual(project.overlays[1].artPose(at: 1), otherEnd)
        try project.validate()
        let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.overlays, project.overlays)
        try project.setArtBoundaryLink(ids[1], direction: .previous, linked: false)
        XCTAssertNil(project.overlays[0].linkedNextArtID)
        XCTAssertEqual(project.overlays[1].linkedNextArtID, ids[2])
        project.overlays[2].start = 1
        project.normalizeArtBoundaryLinks()
        XCTAssertNil(project.overlays[1].linkedNextArtID)
        try project.validate()
        XCTAssertThrowsError(try project.setArtBoundaryLink(UUID(), direction: .next, linked: true))
    }

    func testSplittingArtLinksCutAndKeepsMotion() throws {
        let media = MediaItem(name: "Art", path: "/tmp/art.png", duration: 10, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = .noEffects
        let a = ArtPose(x: 0.1, y: 0.1, width: 0.2, height: 0.3, rotation: 0)
        let b = ArtPose(x: 0.8, y: 0.4, width: 0.6, height: 0.7, rotation: 90)
        art.artKeyframes = [.init(time: 0, pose: a), .init(time: 1, pose: b)]
        var project = Project()
        project.media = [media]
        project.overlays = [art]
        try project.splitOverlay(art.id, at: 1.5)
        let left = project.overlays[0], right = project.overlays[1]
        XCTAssertEqual(left.linkedNextArtID, right.id)
        XCTAssertTrue(left.artBoundaryMatches(right, direction: .next))
        try project.syncArtBoundaries(from: left.id)
        try project.setArtBoundaryLink(left.id, direction: .next, linked: false)
        try project.setArtBoundaryLink(left.id, direction: .next, linked: true)
        XCTAssertEqual(project.overlays[0].artKeyframes, left.artKeyframes)
        XCTAssertEqual(project.overlays[1].artKeyframes, right.artKeyframes)
        for time in [0.0, 1, 1.5, 2.5, 3.9] {
            let piece = time < 1.5 ? left : right
            XCTAssertEqual(piece.artPose(at: (time - piece.start) / piece.duration).x,
                           art.artPose(at: time / art.duration).x, accuracy: 1e-9)
        }
        let pose = ArtPose(x: 0.2, y: 0.3, width: 0.5, height: 0.4, rotation: -15)
        try project.overlays[0].setArtBoundaryPose(pose, at: 1)
        try project.syncArtBoundaries(from: left.id)
        XCTAssertEqual(project.overlays[1].artPose(at: 0), pose)
        try project.validate()
    }

    func testArtRowsPackClipsAndKeepSplitPiecesTogether() throws {
        let media = MediaItem(name: "Art", path: "/tmp/art.png", duration: 10, kind: .image)
        func art(_ start: Double, _ duration: Double) -> OverlayClip {
            var clip = OverlayClip(mediaID: media.id, sourceOut: duration)
            clip.start = start
            clip.gifAnimation = GIFAnimation()
            return clip
        }
        var project = Project()
        project.media = [media]
        let long = art(0, 10)
        let overlapping = art(0, 5)
        let later = art(10, 2)
        var ordinary = OverlayClip(mediaID: media.id, sourceOut: 1)
        ordinary.start = 12
        project.overlays = [long, overlapping, later, ordinary]
        XCTAssertEqual(project.overlayTimelineRows.map { $0.map(\.id) },
                       [[ordinary.id], [overlapping.id, later.id], [long.id]])

        var animation = GIFAnimation()
        animation.entrance = .pop
        animation.exit = .flyRight
        animation.emphasis = .bounce
        project.overlays[0].gifAnimation = animation
        try project.splitOverlay(long.id, at: 5)
        let left = project.overlays[0], right = project.overlays[1]
        XCTAssertEqual(left.gifAnimation?.entrance, .pop)
        XCTAssertEqual(left.gifAnimation?.exit, GIFEdgeAnimation.none)
        XCTAssertEqual(right.gifAnimation?.entrance, GIFEdgeAnimation.none)
        XCTAssertEqual(right.gifAnimation?.exit, .flyRight)
        XCTAssertEqual(left.gifAnimation?.emphasis, .bounce)
        XCTAssertEqual(right.gifAnimation?.emphasis, .bounce)
        XCTAssertTrue(project.overlayTimelineRows.contains { $0.map(\.id).contains(left.id) && $0.map(\.id).contains(right.id) })
        let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.overlayTimelineRows, project.overlayTimelineRows)

        project.overlays[1].start = 4
        XCTAssertFalse(project.overlayTimelineRows.contains { $0.map(\.id).contains(left.id) && $0.map(\.id).contains(right.id) })
        var overlappingSplit = project
        try overlappingSplit.splitOverlay(left.id, at: 2.5)
        let newRightID = overlappingSplit.overlays[1].id
        XCTAssertTrue(overlappingSplit.overlayTimelineRows.contains {
            $0.map(\.id).contains(left.id) && $0.map(\.id).contains(newRightID)
        })
        project.overlays[1].start = 5
        XCTAssertTrue(project.overlayTimelineRows.contains { $0.map(\.id).contains(left.id) && $0.map(\.id).contains(right.id) })

        try project.splitOverlay(ordinary.id, at: 12.5)
        XCTAssertNil(project.overlays.first { $0.id == ordinary.id }?.gifAnimation)
        XCTAssertNil(project.overlays.first { $0.id == ordinary.id }?.artTrackGroupID)
    }

    func testAudioTimelineRowsPackNonoverlappingClipsAndKeepNeighborsOnTheirRow() {
        let mediaID = UUID()
        var first = AudioClip(mediaID: mediaID, sourceOut: 5)
        first.sourceIn = 1
        var overlapping = AudioClip(mediaID: mediaID, sourceOut: 1)
        overlapping.start = 2
        var second = AudioClip(mediaID: mediaID, sourceOut: 3)
        second.start = 4
        var third = AudioClip(mediaID: mediaID, sourceOut: 2)
        third.start = 7

        var project = Project()
        project.audio = [second, overlapping, third, first]
        XCTAssertEqual(AudioClip.timelineRows(project.audio).map { $0.map(\.id) },
                       [[first.id, second.id, third.id], [overlapping.id]])
        XCTAssertEqual(project.audioNeighbor(first.id, direction: .next)?.id, second.id)
        XCTAssertEqual(project.audioNeighbor(second.id, direction: .previous)?.id, first.id)
        XCTAssertNil(project.audioNeighbor(overlapping.id, direction: .next))
        XCTAssertNil(project.audioNeighbor(third.id, direction: .next))
        XCTAssertNil(project.audioNeighbor(UUID(), direction: .previous))
        XCTAssertEqual(project.audio.map(\.id), [second.id, overlapping.id, third.id, first.id])
        XCTAssertTrue(AudioClip.timelineRows([]).isEmpty)

        let equalStart = AudioClip(mediaID: mediaID, sourceOut: 2)
        XCTAssertEqual(AudioClip.timelineRows([first, equalStart, second]).map { $0.map(\.id) },
                       [[first.id, second.id], [equalStart.id]])
    }

    func fixture() -> Project {
        var project = Project()
        let media = MediaItem(name: "Test", path: "/tmp/test.mov", duration: 10, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 10)]
        return project
    }

    func testRemoveUnusedMediaOfEachKind() throws {
        var project = Project()
        let items = [
            MediaItem(name: "Video", path: "/tmp/video.mov", duration: 5, kind: .video),
            MediaItem(name: "Photo", path: "/tmp/photo.png", duration: 5, kind: .image),
            MediaItem(name: "Music", path: "/tmp/music.mp3", duration: 5, kind: .audio)
        ]
        project.media = items
        for item in items {
            try project.removeMedia(item.id)
            XCTAssertFalse(project.media.contains { $0.id == item.id })
        }
        try project.removeMedia(UUID())
        try project.validate()
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
    }

    func testCannotRemoveMediaReferencedByAnyTimelineLane() throws {
        var project = fixture()
        let item = try XCTUnwrap(project.media.first)
        let original = project
        XCTAssertThrowsError(try project.removeMedia(item.id))
        XCTAssertEqual(project, original)

        project.clips = []
        project.audio = [AudioClip(mediaID: item.id, sourceOut: 5)]
        XCTAssertThrowsError(try project.removeMedia(item.id))
        XCTAssertEqual(project.audio.count, 1)

        project.audio = []
        project.overlays = [OverlayClip(mediaID: item.id, sourceOut: 5)]
        XCTAssertThrowsError(try project.removeMedia(item.id))
        XCTAssertEqual(project.overlays.count, 1)
        XCTAssertEqual(project.media, [item])

        project.overlays = []
        try project.removeMedia(item.id)
        XCTAssertTrue(project.media.isEmpty)
    }

    func testMusicTimelineEnvelopeClipsDisplayWithoutTrimmingSourcePoints() {
        var music = AudioClip(mediaID: UUID(), sourceOut: 290)
        music.sourceIn = 5
        music.start = 3
        music.volumePoints = [VolumePoint(time: 5, gain: 1), VolumePoint(time: 25, gain: 2)]
        let visible = music.timelineEnvelope(projectDuration: 13)
        XCTAssertEqual(visible.sourceIn, 5)
        XCTAssertEqual(visible.sourceOut, 15)
        XCTAssertEqual(visible.duration, 10)
        XCTAssertEqual(visible.volumePoints, music.volumePoints)
        XCTAssertEqual(visible.envelopeGain(at: visible.sourceOut), 1.5)
        XCTAssertEqual(music.sourceOut, 290)
        XCTAssertEqual(music.timelineEnvelope(projectDuration: 400), music)
        XCTAssertEqual(music.timelineEnvelope(projectDuration: 3).duration, 0)
        XCTAssertEqual(music.timelineEnvelope(projectDuration: 2).duration, 0)

        var project = Project()
        project.audio = [music]
        XCTAssertEqual(music.timelineEnvelope(projectDuration: project.duration), music)
    }

    func testCustomSpeedRequiresCompleteValidDecimalAndPersists() throws {
        for text in ["", " ", ".", "1.", "-1", "NaN", "inf", "1e0", "1,25", "1.2x", "0.249", "4.01"] {
            XCTAssertNil(ClipSpeed.parse(text), text)
        }
        for (text, expected) in [("0.25", 0.25), (" 1.37 ", 1.37), ("4", 4.0)] {
            XCTAssertEqual(ClipSpeed.parse(text), expected)
        }
        var project = fixture()
        project.clips[0].speed = 1.37
        var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 3)
        overlay.clip.speed = 0.73
        project.overlays = [overlay]
        try project.validate()
        let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened, project)
        XCTAssertEqual(reopened.clips[0].duration, 10 / 1.37)
        project.overlays[0].clip.speed = 4.01
        XCTAssertThrowsError(try project.validate())
        project.overlays = []
        project.clips[0].speed = 0.249
        XCTAssertThrowsError(try project.validate())
    }

    func testAudioMixCompatibilityRejectsTimingAndVisualChanges() {
        let original = fixture()
        var edited = original
        edited.clips[0].volume = 0
        edited.clips[0].volumePoints = [VolumePoint(time: 1, gain: 0.3)]
        XCTAssertTrue(original.canReusePreview(for: edited))
        for key in [\Clip.speed, \Clip.sourceIn, \Clip.fadeIn, \Clip.exposure] {
            var changed = edited
            changed.clips[0][keyPath: key] += 0.1
            XCTAssertFalse(original.canReusePreview(for: changed))
        }
        edited.clips.append(edited.clips[0])
        XCTAssertFalse(original.canReusePreview(for: edited))
    }

    func testSplitRespectsSourceTrimAndSpeed() throws {
        var project = fixture()
        project.clips[0].sourceIn = 2
        project.clips[0].speed = 2
        try project.split(at: 1.5)
        XCTAssertEqual(project.clips.count, 2)
        XCTAssertEqual(project.clips[0].sourceOut, 5)
        XCTAssertEqual(project.clips[1].sourceIn, 5)
        XCTAssertEqual(project.duration, 4)
        XCTAssertNotEqual(project.clips[0].id, project.clips[1].id)
        try project.validate()
    }

    func testReverseTrimRoundTripsAndOldProjectsDefaultToForward() throws {
        var project = fixture()
        project.clips[0].isReversed = true
        let encoded = try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: encoded), project)

        var oldDocument = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        oldDocument["version"] = 17
        var clips = try XCTUnwrap(oldDocument["clips"] as? [[String: Any]])
        clips[0].removeValue(forKey: "isReversed")
        oldDocument["clips"] = clips
        let oldProject = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: oldDocument))
        XCTAssertFalse(oldProject.clips[0].isReversed)
    }

    func testReverseSplitKeepsTimelineOrderAndSourceRanges() throws {
        var project = fixture()
        project.clips[0].sourceIn = 1
        project.clips[0].sourceOut = 9
        project.clips[0].speed = 2
        project.clips[0].isReversed = true
        try project.split(at: 1.5)
        XCTAssertEqual(project.clips.map(\.sourceIn), [6, 1])
        XCTAssertEqual(project.clips.map(\.sourceOut), [9, 6])
        XCTAssertEqual(project.clips.map(\.isReversed), [true, true])
        XCTAssertEqual(project.schedule[0].clip.sourceOut, 9)
        XCTAssertEqual(project.schedule[1].clip.sourceOut, 6)
        try project.validate()
    }

    func testRangeInsertionPreservesRetimingTransitionsAndSourceAnchors() throws {
        var project = fixture()
        project.clips[0].sourceIn = 2
        project.clips[0].speed = 2
        project.clips[0].fadeIn = 0.2
        project.clips[0].fadeOut = 0.3
        project.clips[0].volumePoints = [VolumePoint(time: 2, gain: 0), VolumePoint(time: 10, gain: 2)]
        let original = project.clips[0]
        let tail = Clip(mediaID: original.mediaID, sourceOut: 4)
        project.clips.append(tail)
        let transition = ClipTransition(from: original.id, to: tail.id, durationFrames: 15)
        project.transitions = [transition]
        project.lyrics = [LyricTrack(clipID: original.id, cues: [LyricCue(start: 4, end: 8, text: "Source anchored")])]
        var music = AudioClip(mediaID: original.mediaID, sourceOut: 4)
        music.start = 1
        project.audio = [music]
        var overlay = OverlayClip(mediaID: original.mediaID, sourceOut: 2)
        overlay.start = 2
        project.overlays = [overlay]
        let before = project

        let insertedID = try project.insertVideoRange(mediaID: original.mediaID, sourceIn: 6, sourceOut: 7, at: 1.5)
        XCTAssertEqual(project.clips.count, 4)
        XCTAssertEqual(project.clips.map(\.sourceIn), [2, 6, 5, 0])
        XCTAssertEqual(project.clips.map(\.sourceOut), [5, 7, 10, 4])
        XCTAssertEqual(project.clips.map(\.speed), [2, 1, 2, 1])
        XCTAssertEqual(project.clips[1].id, insertedID)
        XCTAssertEqual(project.clips[0].id, original.id)
        XCTAssertEqual(project.clips[0].fadeIn, 0.2)
        XCTAssertEqual(project.clips[0].fadeOut, 0)
        XCTAssertEqual(project.clips[2].fadeIn, 0)
        XCTAssertEqual(project.clips[2].fadeOut, 0.3)
        XCTAssertEqual(project.start(of: insertedID), 1.5)
        XCTAssertEqual(project.start(of: tail.id), before.start(of: tail.id) + 1)
        XCTAssertEqual(project.duration, before.duration + 1)
        var expectedTransition = transition
        expectedTransition.from = project.clips[2].id
        XCTAssertEqual(project.transitions, [expectedTransition])
        XCTAssertEqual(project.audio, before.audio)
        XCTAssertEqual(project.overlays, before.overlays)
        XCTAssertEqual(project.clips[0].volumePoints, original.volumePoints)
        XCTAssertEqual(project.clips[2].volumePoints, original.volumePoints)
        let mapping = project.schedule[2].timeMapping
        XCTAssertEqual(mapping.sourceTime(atProjectTime: 3), 6)
        XCTAssertEqual(mapping.projectTime(atSourceTime: 6), 3)
        XCTAssertEqual(project.clips[2].audioEnvelope.envelopeGain(at: mapping.sourceTime(atProjectTime: 3)), 1)
        XCTAssertEqual(project.timedLyrics.map(\.start), [1, 2.5])
        XCTAssertEqual(project.timedLyrics.map(\.end), [1.5, 4])
        XCTAssertEqual(project.lyrics[0].cues, project.lyrics[1].cues)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        try project.validate()
    }

    func testRangeInsertionRejectsInvalidEditsAtomically() throws {
        var project = fixture()
        try project.split(at: 5)
        project.transitions = [ClipTransition(from: project.clips[0].id, to: project.clips[1].id, durationFrames: 30)]
        let before = project
        let mediaID = project.media[0].id
        for time in [Double.nan, .infinity, -1, 10, 4, 4.5, 0.01, 3.5] {
            XCTAssertThrowsError(try project.insertVideoRange(mediaID: mediaID, sourceIn: 1, sourceOut: 2, at: time))
            XCTAssertEqual(project, before, "Invalid time/overlap/shortened transition must not partially split")
        }
        for (start, end) in [(Double.nan, 2.0), (0, .infinity), (-1, 2), (2, 2), (3, 2), (0, 11), (0, 0.0001)] {
            XCTAssertThrowsError(try project.insertVideoRange(mediaID: mediaID, sourceIn: start, sourceOut: end, at: 2))
            XCTAssertEqual(project, before)
        }
        XCTAssertThrowsError(try project.insertVideoRange(mediaID: UUID(), sourceIn: 0, sourceOut: 1, at: 2))
        XCTAssertEqual(project, before)
        let audio = MediaItem(name: "Music", path: "/tmp/music.wav", duration: 10, kind: .audio)
        project.media.append(audio)
        let withAudio = project
        XCTAssertThrowsError(try project.insertVideoRange(mediaID: audio.id, sourceIn: 0, sourceOut: 1, at: 2))
        XCTAssertEqual(project, withAudio)
    }

    func testRangeInsertionAtCutsEndsAndQuantizedTime() throws {
        var project = fixture()
        let mediaID = project.media[0].id
        project.clips = []
        let first = try project.insertVideoRange(mediaID: mediaID, sourceIn: 1, sourceOut: 3, at: 0)
        let last = try project.insertVideoRange(mediaID: mediaID, sourceIn: 4, sourceOut: 6, at: 2)
        let middle = try project.insertVideoRange(mediaID: mediaID, sourceIn: 6, sourceOut: 7, at: 2)
        let opening = try project.insertVideoRange(mediaID: mediaID, sourceIn: 8, sourceOut: 9, at: 0)
        XCTAssertEqual(project.clips.map(\.id), [opening, first, middle, last])
        XCTAssertEqual(project.duration, 6)
        let quantized = try project.insertVideoRange(mediaID: mediaID, sourceIn: 0, sourceOut: 1, at: 1.5001)
        XCTAssertEqual(project.start(of: quantized), 1.5)
        XCTAssertEqual(project.clips[1].sourceOut, 1.5)
        XCTAssertEqual(project.clips[3].sourceIn, 1.5)
        XCTAssertEqual(project.duration, 7)
        try project.validate()
    }

    func testInsertionChoicesPreserveTransitions() throws {
        var project = fixture()
        try project.split(at: 5)
        project.transitions = [ClipTransition(from: project.clips[0].id, to: project.clips[1].id, durationFrames: 30)]
        let original = project
        let mediaID = project.media[0].id
        XCTAssertThrowsError(try project.videoInsertionNeedsChoice(at: 4.5))
        XCTAssertTrue(try project.videoInsertionNeedsChoice(at: 2))
        XCTAssertFalse(try project.videoInsertionNeedsChoice(at: 0))
        XCTAssertThrowsError(try project.insertVideoRange(mediaID: mediaID, sourceIn: 0, sourceOut: 1, at: 2, placement: .after))
        XCTAssertEqual(project, original)
        XCTAssertThrowsError(try project.insertVideoRange(mediaID: mediaID, sourceIn: 0, sourceOut: 1, at: 6, placement: .before))
        XCTAssertEqual(project, original)
        try project.insertVideoRange(mediaID: mediaID, sourceIn: 0, sourceOut: 1, at: 2, placement: .before)
        XCTAssertEqual(project.transitions, original.transitions)
        XCTAssertEqual(project.clips[1].id, original.clips[0].id)
        try project.validate()
    }

    func testInsertionAtFloatingPointTimelineEnd() throws {
        var project = fixture()
        let mediaID = project.media[0].id
        project.clips = [Clip(mediaID: mediaID, sourceOut: 0.1), Clip(mediaID: mediaID, sourceOut: 0.2)]
        let end = try XCTUnwrap(project.schedule.last?.end)
        XCTAssertFalse(try project.videoInsertionNeedsChoice(at: end))
        try project.insertVideoRange(mediaID: mediaID, sourceIn: 0, sourceOut: 1, at: end)
        XCTAssertEqual(project.clips.count, 3)
    }

    func testSplitRejectsEdgesWithoutMutation() {
        var project = fixture()
        let original = project
        XCTAssertThrowsError(try project.split(at: 0))
        XCTAssertThrowsError(try project.split(at: 10))
        XCTAssertEqual(project, original)
    }

    func testBoundarySelectsNextClip() throws {
        var project = fixture()
        try project.split(at: 4)
        XCTAssertEqual(project.clip(at: 4)?.id, project.clips[1].id)
        XCTAssertNil(project.clip(at: 10))
        XCTAssertEqual(project.start(of: project.clips[1].id), 4)
    }

    func testVersionedRoundTrip() throws {
        let project = fixture()
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded, project)
        try decoded.validate()
    }

    func testMusicVolumePointsAndMigration() throws {
        var project = fixture()
        var music = AudioClip(mediaID: project.media[0].id, sourceOut: 10)
        music.volumePoints = [VolumePoint(time: 0, gain: 1), VolumePoint(time: 4, gain: 0), VolumePoint(time: 8, gain: 2)]
        XCTAssertEqual(music.envelopeGain(at: 2), 0.5)
        XCTAssertEqual(music.envelopeGain(at: 6), 1)
        music.sourceIn = 2
        XCTAssertEqual(music.envelopeGain(at: music.sourceIn), 0.5)
        project.audio = [music]
        try project.validate()
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 2
        var audio = try XCTUnwrap(json["audio"] as? [[String: Any]])
        audio[0].removeValue(forKey: "volumePoints")
        json["audio"] = audio
        let migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(migrated.version, Project.currentVersion)
        XCTAssertEqual(migrated.audio[0].envelopeGain(at: 2), 1)
        project.audio[0].volumePoints?.append(VolumePoint(time: 4, gain: 1))
        XCTAssertThrowsError(try project.validate())
    }

    func testVideoAutomationAndMusicSplit() throws {
        var project = fixture()
        project.clips[0].volumePoints = [VolumePoint(time: 0, gain: 0), VolumePoint(time: 10, gain: 2)]
        try project.split(at: 4)
        XCTAssertEqual(project.clips[0].audioEnvelope.envelopeGain(at: 4), 0.8)
        XCTAssertEqual(project.clips[1].audioEnvelope.envelopeGain(at: 4), 0.8)
        var music = AudioClip(mediaID: project.media[0].id, sourceOut: 9)
        music.sourceIn = 1
        music.start = 2
        music.fadeIn = 1
        music.fadeOut = 1
        music.volumePoints = project.clips[0].volumePoints
        project.audio = [music]
        try project.splitAudio(music.id, at: 5)
        XCTAssertEqual(project.audio[0].sourceOut, 4)
        XCTAssertEqual(project.audio[1].sourceIn, 4)
        XCTAssertEqual(project.audio[1].start, 5)
        XCTAssertEqual(project.audio[0].fadeOut, 0)
        XCTAssertEqual(project.audio[1].fadeIn, 0)
        XCTAssertEqual(project.audio[0].volumePoints, project.audio[1].volumePoints)
        try project.validate()
        let original = project
        XCTAssertThrowsError(try project.splitAudio(music.id, at: 2))
        XCTAssertEqual(project, original)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 3
        var clips = try XCTUnwrap(json["clips"] as? [[String: Any]])
        for index in clips.indices { clips[index].removeValue(forKey: "volumePoints") }
        json["clips"] = clips
        let migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(migrated.version, Project.currentVersion)
        XCTAssertNil(migrated.clips[0].volumePoints)
        XCTAssertEqual(migrated.audio, project.audio)
    }

    func testOverlayPersistenceAndValidation() throws {
        var project = fixture()
        var overlay = OverlayClip(mediaID: project.media[0].id, sourceOut: 5)
        overlay.start = 2
        overlay.apply(.left)
        project.overlays = [overlay]
        try project.validate()
        XCTAssertEqual(project.duration, 10)
        XCTAssertEqual(overlay.width, 0.5)
        XCTAssertEqual(overlay.split, .left)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        project.overlays[0].opacity = 2
        XCTAssertThrowsError(try project.validate())
        project.overlays = [overlay, overlay]
        XCTAssertThrowsError(try project.validate())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fixture())) as? [String: Any])
        json["version"] = 4
        json.removeValue(forKey: "overlays")
        let migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(migrated.overlays.isEmpty)
        XCTAssertEqual(migrated.version, Project.currentVersion)
    }

    func testInvalidValuesAreRejected() {
        var project = fixture()
        project.clips[0].speed = 0
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.clips[0].sourceOut = 11
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.version = 99
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.media.append(project.media[0])
        XCTAssertThrowsError(try project.validate())
    }

    func testTransitionScheduleAndSplitGuard() throws {
        var project = fixture()
        try project.split(at: 5)
        let first = project.clips[0].id
        let second = project.clips[1].id
        project.transitions = [ClipTransition(from: first, to: second, style: .dissolve, durationFrames: 30)]
        try project.validate()
        XCTAssertEqual(project.duration, 9, accuracy: 0.001)
        XCTAssertEqual(project.start(of: second), 4, accuracy: 0.001)
        XCTAssertEqual(project.activeClips(at: 4.5).count, 2)
        XCTAssertEqual(project.activeClips(at: 5).map(\.id), [second])
        XCTAssertThrowsError(try project.split(at: 4.5))
        try project.split(at: 2)
        XCTAssertEqual(project.transitions[0].from, project.clips[1].id)
        try project.validate()
    }

    func testTransitionsRejectInvalidBoundariesAndDurations() throws {
        var project = fixture()
        try project.split(at: 5)
        let boundary = ClipTransition(from: project.clips[0].id, to: project.clips[1].id, style: .dipBlack)
        project.transitions = [boundary]
        project.transitions[0].durationFrames = 76
        XCTAssertThrowsError(try project.validate())
        project.transitions[0].durationFrames = 0
        XCTAssertThrowsError(try project.validate())
        project.transitions = [boundary, boundary]
        XCTAssertThrowsError(try project.validate())
        project.transitions = [boundary]
        project.clips.swapAt(0, 1)
        XCTAssertThrowsError(try project.validate())
        project.removeOrphanedTransitions()
        XCTAssertTrue(project.transitions.isEmpty)
    }

    func testConsecutiveTransitionsAndSpeedLimits() throws {
        var project = fixture()
        try project.split(at: 3)
        try project.split(at: 6)
        project.clips[1].speed = 2
        XCTAssertEqual(project.maximumTransitionFrames(after: project.clips[0].id), 22)
        project.transitions = [
            ClipTransition(from: project.clips[0].id, to: project.clips[1].id, durationFrames: 22),
            ClipTransition(from: project.clips[1].id, to: project.clips[2].id, durationFrames: 22)
        ]
        try project.validate()
        for frame in 0..<300 {
            XCTAssertLessThanOrEqual(project.activeClips(at: Double(frame) / 30).count, 2)
        }
    }

    func testLegacyProjectMigrationAndTransitionRoundTrip() throws {
        let original = fixture()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json["version"] = 1
        json.removeValue(forKey: "transitions")
        var migrated = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(migrated.version, Project.currentVersion)
        XCTAssertTrue(migrated.transitions.isEmpty)
        XCTAssertEqual(migrated.clips, original.clips)
        try migrated.split(at: 5)
        migrated.transitions = [ClipTransition(from: migrated.clips[0].id, to: migrated.clips[1].id, style: .dipWhite)]
        let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(migrated))
        XCTAssertEqual(restored, migrated)
        try restored.validate()
    }

    func testMusicOnlyLyricsFollowSourceTiming() throws {
        var project = fixture()
        project.clips = []
        var audio = AudioClip(mediaID: project.media[0].id, sourceOut: 8)
        audio.start = 2
        audio.sourceIn = 1
        project.audio = [audio]
        project.lyrics = [LyricTrack(clipID: audio.id, cues: [LyricCue(start: 2, end: 4, text: "Original test words")])]
        try project.validate()
        XCTAssertEqual(project.duration, 9)
        XCTAssertEqual(project.timedLyrics.first?.start, 3)
        XCTAssertEqual(project.timedLyrics.first?.end, 5)
        try project.splitAudio(audio.id, at: 4)
        XCTAssertEqual(project.lyrics.count, 2)
        XCTAssertEqual(project.timedLyrics.map(\.start), [3, 4])
        XCTAssertEqual(project.timedLyrics.map(\.end), [4, 5])
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        project.lyrics[0].cues[0].end = 20
        XCTAssertThrowsError(try project.validate())
        project.audio = []
        project.removeOrphanedLyrics()
        XCTAssertTrue(project.lyrics.isEmpty)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fixture())) as? [String: Any])
        json["version"] = 5
        json.removeValue(forKey: "lyrics")
        XCTAssertTrue(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json)).lyrics.isEmpty)
    }

    func testLocalLyricParsingAndGrouping() throws {
        let cues = try LyricText.parseLRC("[ar:Local test]\n[offset:100]\n[00:01.00][00:03.00]Original words\n[00:04.00]\n[00:05.00]Last line", duration: 7)
        XCTAssertEqual(cues.map(\.start), [1.1, 3.1, 5.1])
        XCTAssertEqual(cues.map(\.end), [3.1, 4.1, 7])
        XCTAssertThrowsError(try LyricText.parseLRC("No timestamps", duration: 10))
        XCTAssertThrowsError(try LyricText.parseLRC("[00:99.00]Bad time", duration: 200))
        let grouped = LyricText.groupWords([LyricCue(start: 1, end: 1.2, text: "A"), LyricCue(start: 1.3, end: 1.6, text: "morning"), LyricCue(start: 3, end: 3.5, text: "song")])
        XCTAssertEqual(grouped.map(\.text), ["A morning", "song"])
        XCTAssertEqual(grouped.map(\.start), [1, 3])
        XCTAssertEqual(grouped.map(\.end), [1.6, 3.5])
    }
}