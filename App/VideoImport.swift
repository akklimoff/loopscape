import AVFoundation

/// Puts a video chosen by the user into the wallpapers folder.
struct VideoImport {
    struct NotAVideo: Error {}

    let library: URL
    /// On the library's volume, so that the last step is a rename.
    let staging: URL
    let playableExtensions: Set<String>

    private static let copyPrefix = "incoming-"

    /// Copied beside the library and moved in whole: the folder is watched, and a file still
    /// being written would be opened half-done. Returns the slug of the new pack.
    func add(_ file: URL) async throws -> String {
        let fm = FileManager.default
        let source = file.resolvingSymlinksInPath()
        guard fm.isReadableFile(atPath: source.path) else { throw CocoaError(.fileReadNoPermission) }
        // A video track alone is not enough: AV1 has one on Macs that cannot decode it.
        let video = AVURLAsset(url: source)
        guard playableExtensions.contains(source.pathExtension.lowercased()),
              try await video.load(.isPlayable),
              try await !video.loadTracks(withMediaType: .video).isEmpty else { throw NotAVideo() }
        for known in [file, source] where isInLibrary(known) { return known.deletingPathExtension().lastPathComponent }

        let copy = staging.appendingPathComponent("\(Self.copyPrefix)\(UUID().uuidString).\(source.pathExtension)")
        defer { discard(copy) }
        try fm.copyItem(at: source, to: copy)
        // A file locked in Finder stays locked in the copy, which could then not be moved.
        try fm.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        // A poster left from a deleted pack counts as taken too, or the new video would get it.
        let taken = Set(try fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)
            .map { $0.deletingPathExtension().lastPathComponent })
        let name = PackName.free(file.deletingPathExtension().lastPathComponent, taken: taken)
        try fm.moveItem(at: copy, to: library.appendingPathComponent("\(name).\(source.pathExtension)"))
        return name
    }

    /// Copies cut short by a quit or a crash.
    func removeLeftovers() {
        let files = (try? FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []
        files.filter { $0.lastPathComponent.hasPrefix(Self.copyPrefix) }.forEach(discard)
    }

    private func isInLibrary(_ file: URL) -> Bool {
        file.deletingLastPathComponent().resolvingSymlinksInPath() == library.resolvingSymlinksInPath()
    }

    private func discard(_ copy: URL) {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        try? FileManager.default.removeItem(at: copy)
    }
}
