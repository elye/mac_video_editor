import XCTest
@testable import CutRoomCore

final class TextClipTests: XCTestCase {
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
        XCTAssertEqual(decoded.version, 9)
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
