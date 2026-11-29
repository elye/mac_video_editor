import Foundation

public enum ProjectStorage {
    public static func load(from directory: URL) throws -> Project {
        let data = try Data(contentsOf: directory.appendingPathComponent("project.json"))
        var project = try JSONDecoder().decode(Project.self, from: data)
        project.simplifyFraming()
        try project.validate()
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        for index in project.media.indices {
            let path = project.media[index].path
            guard !path.hasPrefix("/") else { throw ProjectError.invalid("Project media paths must be relative.") }
            let url = directory.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(root), FileManager.default.fileExists(atPath: url.path) else {
                throw ProjectError.invalid("Missing or invalid media: \(project.media[index].name). Restore the file inside the project package.")
            }
            project.media[index].path = url.path
        }
        return project
    }

    public static func save(_ project: Project, to directory: URL) throws {
        try project.validate()
        let manager = FileManager.default
        let staging = directory.deletingLastPathComponent().appendingPathComponent(".cutroom-\(UUID().uuidString)")
        try manager.createDirectory(at: staging.appendingPathComponent("Media"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        var stored = project
        for index in stored.media.indices {
            let source = URL(fileURLWithPath: project.media[index].path)
            let relative = "Media/\(stored.media[index].id.uuidString).\(source.pathExtension)"
            try manager.copyItem(at: source, to: staging.appendingPathComponent(relative))
            stored.media[index].path = relative
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(stored).write(to: staging.appendingPathComponent("project.json"), options: .atomic)
        if manager.fileExists(atPath: directory.path) {
            _ = try manager.replaceItemAt(directory, withItemAt: staging)
        } else {
            try manager.moveItem(at: staging, to: directory)
        }
    }
}