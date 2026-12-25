import AVFoundation

/// Puts a video chosen by the user into the wallpapers folder.
struct VideoImport {
    struct NotAVideo: Error {}

    let library: URL
    /// On the library's volume, so that the last step is a rename.
    let staging: URL
    let playableExtensions: Set<String>

    /// Copied beside the library and moved in whole: the folder is watched, and a file still
    /// being written would be opened half-done. Returns the slug of the new pack.
    func add(_ file: URL) async throws -> String {
        guard playableExtensions.contains(file.pathExtension.lowercased()),
              try await !AVURLAsset(url: file).loadTracks(withMediaType: .video).isEmpty else { throw NotAVideo() }
        let slug = file.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        if file.deletingLastPathComponent().resolvingSymlinksInPath() == library.resolvingSymlinksInPath() { return slug }
        let copy = staging.appendingPathComponent("incoming-\(UUID().uuidString).\(file.pathExtension)")
        defer { try? fm.removeItem(at: copy) }
        try fm.copyItem(at: file, to: copy)
        // A poster left from a deleted pack counts as taken too, or the new video would get it.
        let taken = Set(try fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)
            .map { $0.deletingPathExtension().lastPathComponent })
        let name = PackName.free(slug, taken: taken)
        try fm.moveItem(at: copy, to: library.appendingPathComponent("\(name).\(file.pathExtension)"))
        return name
    }
}
