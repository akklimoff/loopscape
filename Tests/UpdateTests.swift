import Foundation

func updateTests() {
    let digest = String(repeating: "ab", count: 32)

    func reply(tag: String, asset: String, digest: String?, url: String = "https://github.com/a.dmg") -> Data {
        let hash = digest.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"tag_name": "\(tag)", "name": "x", "assets": [
          {"name": "notes.txt", "digest": null, "browser_download_url": "https://github.com/notes.txt"},
          {"name": "\(asset)", "digest": \(hash), "browser_download_url": "\(url)"}]}
        """.utf8)
    }

    test("a release is read from GitHub's reply") {
        let release = AppRelease(latest: reply(tag: "v2.2", asset: "Loopscape-2.2.dmg", digest: "sha256:" + digest.uppercased()))
        expectEqual(release?.version, "2.2")
        expectEqual(release?.sha256, digest)
        expectEqual(release?.image, URL(string: "https://github.com/a.dmg"))
    }

    test("a release that cannot be installed safely is no update") {
        expectEqual(AppRelease(latest: reply(tag: "v2.2", asset: "Loopscape-2.2.dmg", digest: nil)), nil)
        expectEqual(AppRelease(latest: reply(tag: "v2.2", asset: "Loopscape-2.1.dmg", digest: "sha256:" + digest)), nil)
        expectEqual(AppRelease(latest: reply(tag: "nightly", asset: "Loopscape-nightly.dmg", digest: "sha256:" + digest)), nil)
        expectEqual(AppRelease(latest: Data(#"{"message": "API rate limit exceeded"}"#.utf8)), nil)
    }

    test("versions are compared by number, not by letter") {
        func isNewer(_ new: String, than old: String) -> Bool? {
            AppRelease(latest: reply(tag: "v" + new, asset: "Loopscape-\(new).dmg", digest: "sha256:" + digest))?.isNewer(than: old)
        }
        expectEqual(isNewer("2.10", than: "2.9"), true)
        expectEqual(isNewer("2.1.1", than: "2.1"), true)
        expectEqual(isNewer("3.0", than: "2.9.9"), true)
        for old in ["2.1", "2.1.0", "2.2", "dev", ""] { expectEqual(isNewer("2.1", than: old), false) }
    }

    func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        expect(process.terminationStatus == 0, "\(tool) failed")
    }

    func makeApp(in folder: URL, version: String, id: String = "test.app", isBroken: Bool = false) throws -> URL {
        let app = folder.appendingPathComponent("Test.app")
        let binary = app.appendingPathComponent("Contents/MacOS/Test")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let info = app.appendingPathComponent("Contents/Info.plist")
        func write(_ version: String) throws {
            let values = ["CFBundleIdentifier": id, "CFBundleExecutable": "Test", "CFBundlePackageType": "APPL",
                          "CFBundleShortVersionString": version, "LSMinimumSystemVersion": "13.0"]
            try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: info)
        }
        try write(isBroken ? "0" : version)
        try run("/usr/bin/codesign", "--force", "-s", "-", app.path)
        if isBroken { try write(version) }
        return app
    }

    func release(_ version: String, id: String = "test.app", isBroken: Bool = false, digest: String? = nil) throws -> AppRelease {
        let folder = try temporaryDirectory()
        let content = folder.appendingPathComponent("content")
        _ = try makeApp(in: content, version: version, id: id, isBroken: isBroken)
        let image = folder.appendingPathComponent("image.dmg")
        try run("/usr/bin/hdiutil", "create", "-srcfolder", content.path, "-format", "UDZO", image.path)
        let hash = try digest ?? Download.sha256(of: image)
        return AppRelease(latest: reply(tag: "v" + version, asset: "Loopscape-\(version).dmg", digest: "sha256:" + hash,
                                        url: image.absoluteString))!
    }

    func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    test("an update takes the app's place whole and leaves nothing beside it") {
        let folder = try temporaryDirectory()
        let app = try makeApp(in: folder, version: "1.0")
        try Data().write(to: app.appendingPathComponent("Contents/left-from-1.0"))
        try AppUpdater(app: app).replace(with: release("1.1"))
        expectEqual(version(of: app), "1.1")
        try run("/usr/bin/codesign", "--verify", "--strict", app.path)
        expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/left-from-1.0").path))
        expectEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Test.app"])
    }

    test("a wrong digest, another app or a broken signature leaves the old app alone") {
        let app = try makeApp(in: try temporaryDirectory(), version: "1.0")
        for bad in [try release("1.1", digest: digest), try release("1.1", id: "other.app"), try release("1.1", isBroken: true)] {
            do {
                try AppUpdater(app: app).replace(with: bad)
                expect(false, "installed")
            } catch { expect(error is Download.Failure, "\(error)") }
            expectEqual(version(of: app), "1.0")
        }
        try run("/usr/bin/codesign", "--verify", "--strict", app.path)
    }
}
