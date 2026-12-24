import Foundation

func ytDlpTests() {
    test("parseSearch reads yt-dlp's flat playlist JSON") {
        let json = #"""
        {"_type": "playlist", "entries": [
          {"id": "AtKMvNUEPMM", "title": "МакSим - Лучшая ночь (официальный клип)", "channel": "Maksim",
           "duration": 236, "channel_is_verified": true, "view_count": 17913073},
          {"id": "q4E2GwlhV3g", "title": "Макsим - Лучшая ночь", "channel": null,
           "duration": null, "channel_is_verified": null}
        ]}
        """#
        let candidates = try YtDlp.parseSearch(Data(json.utf8))
        expectEqual(candidates, [
            Candidate(id: "AtKMvNUEPMM", title: "МакSим - Лучшая ночь (официальный клип)",
                      channel: "Maksim", duration: 236, isVerified: true),
            Candidate(id: "q4E2GwlhV3g", title: "Макsим - Лучшая ночь",
                      channel: nil, duration: nil, isVerified: false),
        ])
    }

    test("parseSearch reports garbage as a tool failure") {
        do {
            _ = try YtDlp.parseSearch(Data("ERROR: nope".utf8))
            expect(false, "expected a throw")
        } catch ClipError.toolFailed {
        }
    }

    test("expiry is read from HLS manifest paths and from query strings") {
        let manifest = URL(string: "https://manifest.googlevideo.com/api/manifest/hls_playlist/expire/1790000000/ei/abc/playlist/index.m3u8")!
        let direct = URL(string: "https://rr2---sn.googlevideo.com/videoplayback?expire=1790000123&ei=abc")!
        let plain = URL(string: "https://example.com/video.m3u8")!
        expectEqual(YtDlp.expiry(of: manifest), Date(timeIntervalSince1970: 1_790_000_000))
        expectEqual(YtDlp.expiry(of: direct), Date(timeIntervalSince1970: 1_790_000_123))
        expectEqual(YtDlp.expiry(of: plain), nil)
    }

    test("parseStream takes the deadline the URL carries") {
        let line = "https://rr2---sn.googlevideo.com/videoplayback?expire=1790000123&ei=abc\n"
        let stream = try YtDlp.parseStream(Data(line.utf8), now: Date(timeIntervalSince1970: 1_780_000_000))
        expectEqual(stream.url, URL(string: "https://rr2---sn.googlevideo.com/videoplayback?expire=1790000123&ei=abc")!)
        expectEqual(stream.expires, Date(timeIntervalSince1970: 1_790_000_123))
    }

    test("parseStream falls back to an hour from now when the URL carries none") {
        let clock = Date(timeIntervalSince1970: 1_780_000_000)
        let stream = try YtDlp.parseStream(Data("  https://example.com/video.m3u8  ".utf8), now: clock)
        expectEqual(stream.url, URL(string: "https://example.com/video.m3u8")!)
        expectEqual(stream.expires, clock + 3600)
    }

    test("parseStream reports a non-https line and empty output as tool failures") {
        for output in ["ERROR: Requested format is not available", ""] {
            do {
                _ = try YtDlp.parseStream(Data(output.utf8), now: Date(timeIntervalSince1970: 0))
                expect(false, "expected a throw for \(output)")
            } catch ClipError.toolFailed {
            }
        }
    }

    test("locate returns the first directory holding an executable yt-dlp") {
        let empty = try temporaryDirectory()
        let holder = try temporaryDirectory()
        let tool = holder.appendingPathComponent("yt-dlp")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        expectEqual(YtDlp.locate(in: [empty.path, holder.path]), nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        expectEqual(YtDlp.locate(in: [empty.path, holder.path])?.path, tool.path)
    }

    test("the child PATH leads with yt-dlp's own directory and the Homebrew prefixes") {
        let tool = URL(fileURLWithPath: "/somewhere/bin/yt-dlp")
        let finder = YtDlp.environment(for: tool, inherited: ["PATH": "/usr/bin:/bin", "HOME": "/Users/x"])
        expectEqual(finder["PATH"], "/somewhere/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
        expectEqual(finder["HOME"], "/Users/x")

        let bare = YtDlp.environment(for: tool, inherited: [:])
        expectEqual(bare["PATH"], "/somewhere/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    test("init throws toolMissing when yt-dlp is nowhere") {
        do {
            _ = try YtDlp(directories: [try temporaryDirectory().path])
            expect(false, "expected a throw")
        } catch ClipError.toolMissing {
        }
    }

    test("only a removed or private video is unplayable; a missing format is a tool failure") {
        expectEqual(YtDlp.failure(from: "ERROR: [youtube] x: Video unavailable"), .unplayable)
        expectEqual(YtDlp.failure(from: "ERROR: [youtube] x: Private video. Sign in"), .unplayable)
        expectEqual(YtDlp.failure(from: "ERROR: [youtube] x: Requested format is not available"), .noFormat)
    }

    test("without a VP9 decoder only H.264 is asked for") {
        let size = "[height>=480][height<=1440][protocol^=m3u8]"
        expectEqual(YtDlp.format(allowingVP9: false), "bv[vcodec^=avc1]" + size)
        expectEqual(YtDlp.format(allowingVP9: true), "bv[vcodec~='^(vp09|avc1)']" + size)
    }

    test("a stream's size is read as the lines of a 16:9 frame") {
        func lines(_ size: String) throws -> Int {
            try YtDlp.parseSizedStream(Data("\(size)\nhttps://example.com/v.m3u8\n".utf8), now: Date()).lines
        }
        expectEqual(try lines("854 480"), 480)
        expectEqual(try lines("1920 800"), 1080)
        expectEqual(try lines("1440 1080"), 1080)
        expectEqual(try lines("NA NA"), 1080)
    }

    test("terminateRunning stops a yt-dlp run in flight") {
        let holder = try temporaryDirectory()
        let tool = holder.appendingPathComponent("yt-dlp")
        let started = holder.appendingPathComponent("started")
        try Data("#!/bin/sh\ntouch '\(started.path)'\nexec sleep 10\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let ytDlp = try YtDlp(directories: [holder.path])

        let began = Date()
        var thrown: Error?
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) {
            do { _ = try ytDlp.search("anything") } catch { thrown = error }
        }
        while !FileManager.default.fileExists(atPath: started.path), Date().timeIntervalSince(began) < 3 {
            Thread.sleep(forTimeInterval: 0.02)
        }
        YtDlp.terminateRunning()
        expect(done.wait(timeout: .now() + 3) == .success, "run still going after terminateRunning")
        expect(thrown != nil, "a terminated run must throw")
        expect(Date().timeIntervalSince(began) < 6, "run was not cut short")
    }

    test("terminateRunning also stops what yt-dlp started, such as deno") {
        let holder = try temporaryDirectory()
        let tool = holder.appendingPathComponent("yt-dlp")
        let childFile = holder.appendingPathComponent("child")
        try Data("#!/bin/sh\nsleep 30 &\necho $! > '\(childFile.path)'\nwait\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let ytDlp = try YtDlp(directories: [holder.path])

        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { _ = try? ytDlp.search("anything") }
        let began = Date()
        var child: pid_t = 0
        while child == 0, Date().timeIntervalSince(began) < 3 {
            child = pid_t((try? String(contentsOf: childFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
            Thread.sleep(forTimeInterval: 0.02)
        }
        expect(child > 0, "the fake yt-dlp never started its child")
        YtDlp.terminateRunning()
        _ = done.wait(timeout: .now() + 3)
        Thread.sleep(forTimeInterval: 0.2)
        expect(kill(child, 0) != 0, "the child outlived terminateRunning")
        if kill(child, 0) == 0 { kill(child, SIGKILL) }
    }

    test("YouTube asking to wait is told apart from a video that is gone") {
        for complaint in [
            "ERROR: [youtube] x: Sign in to confirm you\u{2019}re not a bot. Use --cookies-from-browser",
            "ERROR: [youtube] x: Sign in to confirm you're not a bot. Use --cookies-from-browser",
            "ERROR: [youtube] x: Video unavailable. This content isn't available, try again later. "
                + "The current session has been rate-limited by YouTube for up to an hour.",
            "ERROR: unable to download API page: HTTP Error 429: Too Many Requests",
        ] {
            expectEqual(YtDlp.failure(from: complaint), .refused)
        }
        expectEqual(YtDlp.failure(from: "ERROR: [youtube] x: Sign in to confirm your age. Use --cookies"), .unplayable)
    }

    test("the log gets the reason of a failure, not the advice after it") {
        let complaint = "WARNING: old version\nERROR: [youtube] x: Something new broke" + String(repeating: " see the wiki", count: 60)
        guard case .toolFailed(let reason) = YtDlp.failure(from: complaint) else { return expect(false, "not a tool failure") }
        expect(reason.hasPrefix("ERROR: [youtube] x: Something new broke") && reason.count <= 300, reason)
        expectEqual(YtDlp.failure(from: "Traceback"), .toolFailed("Traceback"))
    }
}
