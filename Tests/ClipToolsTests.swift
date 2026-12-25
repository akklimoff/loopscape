import Foundation

func clipToolsTests() {
    test("a checksum is read for the exact archive name from a multi-line listing") {
        let listing = """
        0f192b7ec147ab6288885d6351d9ab67367640029b4377576ef46dd79cf7b202  yt-dlp_macos
        07e54b0865303c864006925913bce2604f8ee8cc6f18699bac9c309f9328a6d8  yt-dlp_macos.zip
        1111111111111111111111111111111111111111111111111111111111111111  yt-dlp_macos.zip.sig
        """
        expectEqual(ClipTools.checksum(of: "yt-dlp_macos.zip", in: listing),
                    "07e54b0865303c864006925913bce2604f8ee8cc6f18699bac9c309f9328a6d8")
        expectEqual(ClipTools.checksum(of: "yt-dlp_linux", in: listing), nil)
    }

    test("a single-line checksum file in upper case or with a binary marker is read too") {
        let deno = "5CD46D6268F6F78F5D88BDC7159D20BD44CDAA4B3303474839F87EC6FE7AE25C *deno-aarch64-apple-darwin.zip\n"
        expectEqual(ClipTools.checksum(of: "deno-aarch64-apple-darwin.zip", in: deno),
                    "5cd46d6268f6f78f5d88bdc7159d20bd44cdaa4b3303474839f87ec6fe7ae25c")
    }

    test("a line that is not a sha-256 is not taken for one") {
        expectEqual(ClipTools.checksum(of: "a.zip", in: "<html>Not Found</html> a.zip"), nil)
        expectEqual(ClipTools.checksum(of: "a.zip", in: "abc123  a.zip"), nil)
    }

    test("an update check is due at first, then daily, and sooner after a failed search") {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        expect(ClipTools.isUpdateDue(lastChecked: nil, now: now))
        expect(!ClipTools.isUpdateDue(lastChecked: now - 23 * 3600, now: now))
        expect(ClipTools.isUpdateDue(lastChecked: now - 24 * 3600, now: now))
        expect(ClipTools.isUpdateDue(lastChecked: now - 3 * 3600, now: now, afterFailure: true))
        expect(!ClipTools.isUpdateDue(lastChecked: now - 2 * 3600, now: now, afterFailure: true))
    }

    test("both tools come from their projects' latest releases, deno first") {
        expectEqual(ClipTools.all.map(\.name), ["deno", "yt-dlp"])
        for tool in ClipTools.all {
            expect(tool.archive.absoluteString.hasPrefix("https://github.com/"), tool.archive.absoluteString)
            expect(tool.archive.absoluteString.contains("/releases/latest/download/"), tool.archive.absoluteString)
            expect(tool.archive.lastPathComponent == tool.archiveName, tool.archiveName)
        }
    }
}
