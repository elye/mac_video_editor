import XCTest
@testable import CutRoomCore

final class ProjectTests: XCTestCase {
    func fixture() -> Project {
        var project = Project()
        let media = MediaItem(name: "Test", path: "/tmp/test.mov", duration: 10, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 10)]
        return project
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

    func testInvalidValuesAreRejected() {
        var project = fixture()
        project.clips[0].speed = 0
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.clips[0].sourceOut = 11
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.version = 2
        XCTAssertThrowsError(try project.validate())
        project = fixture()
        project.media.append(project.media[0])
        XCTAssertThrowsError(try project.validate())
    }
}