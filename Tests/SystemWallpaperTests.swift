import Foundation

private func content(_ provider: String) -> [String: Any] {
    ["Choices": [["Provider": provider, "Files": [Any](), "Configuration": Data(provider.utf8)]],
     "Shuffle": "$null", "EncodedOptionValues": Data()]
}

private func section(desktop: String, idle: String) -> [String: Any] {
    ["Type": "individual", "Desktop": ["Content": content(desktop), "LastSet": Date(timeIntervalSince1970: 1)],
     "Idle": ["Content": content(idle)]]
}

private func provider(_ store: Any, _ path: String...) -> String? {
    var node: Any? = store
    for key in path { node = (node as? [String: Any])?[key] }
    let choices = ((node as? [String: Any])?["Content"] as? [String: Any])?["Choices"] as? [[String: Any]]
    return choices?.first?["Provider"] as? String
}

func wallpaperStoreTests() {
    let ours = WallpaperStore.provider
    let before: [String: Any] = [
        "AllSpacesAndDisplays": section(desktop: "image", idle: "saver"),
        "Spaces": ["A": ["Default": section(desktop: "aerial", idle: "saver")]],
        "Displays": [String: Any](),
    ]

    test("selecting points every desktop and screen saver choice at the extension") {
        let after = WallpaperStore.selecting(in: before)
        expect(!WallpaperStore.isSelected(in: before))
        expect(WallpaperStore.isSelected(in: after))
        expectEqual(provider(after, "AllSpacesAndDisplays", "Desktop"), ours)
        expectEqual(provider(after, "Spaces", "A", "Default", "Idle"), ours)
    }

    test("selecting leaves everything around the choices alone") {
        let after = WallpaperStore.selecting(in: before) as? [String: Any]
        let all = after?["AllSpacesAndDisplays"] as? [String: Any]
        expectEqual(all?["Type"] as? String, "individual")
        expectEqual((all?["Desktop"] as? [String: Any])?["LastSet"] as? Date, Date(timeIntervalSince1970: 1))
    }

    test("restoring undoes selecting") {
        let after = WallpaperStore.restoring(WallpaperStore.selecting(in: before), from: before)
        expectEqual(after as? NSDictionary, before as NSDictionary)
    }

    test("restoring keeps a wallpaper chosen in the meantime") {
        var store = WallpaperStore.selecting(in: before) as! [String: Any]
        store["AllSpacesAndDisplays"] = section(desktop: "color", idle: ours)
        let after = WallpaperStore.restoring(store, from: before)
        expectEqual(provider(after, "AllSpacesAndDisplays", "Desktop"), "color")
        expectEqual(provider(after, "AllSpacesAndDisplays", "Idle"), "saver")
    }

    test("a space made since the backup gets the wallpaper of all spaces") {
        var store = WallpaperStore.selecting(in: before) as! [String: Any]
        store["Spaces"] = ["B": ["Default": section(desktop: ours, idle: ours)]]
        let after = WallpaperStore.restoring(store, from: before)
        expectEqual(provider(after, "Spaces", "B", "Default", "Desktop"), "image")
        expectEqual(provider(after, "Spaces", "B", "Default", "Idle"), "saver")
        expect(!WallpaperStore.isSelected(in: after))
    }

    test("the screen saver of all spaces does not become a new space's desktop") {
        let backup: [String: Any] = [
            "AllSpacesAndDisplays": ["Type": "idle", "Idle": ["Content": content("saver")]],
            "Spaces": ["A": ["Default": section(desktop: "aerial", idle: "saver")]],
        ]
        let after = WallpaperStore.restoring(["Spaces": ["B": ["Default": section(desktop: ours, idle: ours)]]], from: backup)
        expectEqual(provider(after, "Spaces", "B", "Default", "Desktop"), "aerial")
        expectEqual(provider(after, "Spaces", "B", "Default", "Idle"), "saver")
    }

    test("only a desktop counts as selected, and one foreign space ends everywhere") {
        let saver = section(desktop: "color", idle: ours)
        expect(!WallpaperStore.isSelected(in: saver))
        let mixed = ["A": section(desktop: ours, idle: ours), "B": saver]
        expect(WallpaperStore.isSelected(in: mixed) && !WallpaperStore.isSelectedEverywhere(in: mixed))
        expect(WallpaperStore.isSelectedEverywhere(in: WallpaperStore.selecting(in: before)))
    }

    test("selecting twice still restores the original choice") {
        let directory = try temporaryDirectory()
        let file = WallpaperStoreFile(store: directory.appendingPathComponent("Index.plist"),
                                      backup: directory.appendingPathComponent("backup.plist"))
        try PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0).write(to: file.store)
        try file.select()
        try file.select()
        expect(file.isSelected)
        try file.restore()
        let after = try PropertyListSerialization.propertyList(from: Data(contentsOf: file.store), format: nil)
        expectEqual(after as? NSDictionary, before as NSDictionary)
    }

    test("a missing store cannot be selected and leaves no backup") {
        let directory = try temporaryDirectory()
        let file = WallpaperStoreFile(store: directory.appendingPathComponent("none.plist"),
                                      backup: directory.appendingPathComponent("backup.plist"))
        expect((try? file.select()) == nil)
        expect(!FileManager.default.fileExists(atPath: file.backup.path))
    }
}

func systemModeTests() {
    typealias Mode = SystemMode

    func attached() -> Mode {
        var mode = Mode()
        _ = mode.launched()
        _ = mode.surfacesChanged(onScreen: true)
        return mode
    }

    test("off draws windows and ignores the extension") {
        var mode = Mode()
        expect(mode.showsWindows && !mode.isOn)
        expectEqual(mode.surfacesChanged(onScreen: true), [])
        expectEqual(mode.state, .off)
    }

    test("switching on keeps the windows until the extension is on screen") {
        var mode = Mode()
        _ = mode.selected()
        expect(mode.showsWindows)
        _ = mode.surfacesChanged(onScreen: true)
        expect(!mode.showsWindows)
    }

    test("switching on without the extension showing up falls back to windows") {
        var mode = Mode()
        _ = mode.selected()
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false), [])
        expectEqual(mode.state, .fallback)
        expect(mode.showsWindows)
    }

    test("a missing extension gets one agent restart, then windows") {
        var mode = Mode()
        expectEqual(mode.launched(), [.check(after: Mode.grace)])
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false),
                    [.restartAgent, .check(after: Mode.graceAfterRestart)])
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false), [])
        expectEqual(mode.state, .fallback)
    }

    test("the extension showing up late ends the fallback") {
        var mode = Mode()
        _ = mode.selected()
        _ = mode.checked(isSelected: true, displaysAsleep: false)
        _ = mode.surfacesChanged(onScreen: true)
        expectEqual(mode.state, .attached)
    }

    test("another wallpaper chosen in Settings is left alone") {
        var mode = attached()
        expectEqual(mode.surfacesChanged(onScreen: false), [])
        expectEqual(mode.state, .foreign)
        expect(!mode.showsWindows)
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false), [])
        expectEqual(mode.extensionExited(), [])
    }

    test("putting the previous wallpaper back leaves the screen to it until Loopscape is chosen again") {
        var mode = attached()
        mode.steppedAside()
        expect(mode.isOn && !mode.showsWindows)
        expectEqual(mode.extensionExited(), [])
        expectEqual(mode.surfacesChanged(onScreen: false), [])
        expectEqual(mode.state, .foreign)
        _ = mode.surfacesChanged(onScreen: true)
        expectEqual(mode.state, .attached)
    }

    test("at launch an unselected or idle extension means another wallpaper") {
        var unselected = Mode()
        _ = unselected.launched()
        expectEqual(unselected.checked(isSelected: false, displaysAsleep: false), [])
        expectEqual(unselected.state, .foreign)
        var idle = Mode()
        _ = idle.launched()
        idle.extensionIdle(isEverywhere: false)
        expectEqual(idle.state, .foreign)
    }

    test("an idle extension with Loopscape chosen everywhere is a fault, not a choice") {
        var mode = Mode()
        _ = mode.launched()
        mode.extensionIdle(isEverywhere: true)
        expectEqual(mode.state, .waiting)
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false),
                    [.restartAgent, .check(after: Mode.graceAfterRestart)])
    }

    test("an exit is repaired, and losing the surfaces with it is not the user's choice") {
        var mode = attached()
        expectEqual(mode.extensionExited(), [.check(after: Mode.grace)])
        expectEqual(mode.surfacesChanged(onScreen: false), [])
        expectEqual(mode.state, .waiting)
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false).first, .restartAgent)
    }

    test("an extension that keeps dying is not restarted forever") {
        var mode = attached()
        _ = mode.extensionExited()
        _ = mode.checked(isSelected: true, displaysAsleep: false)
        _ = mode.surfacesChanged(onScreen: true)
        _ = mode.extensionExited()
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false), [])
        expectEqual(mode.state, .fallback)
    }

    test("a minute on screen earns another restart") {
        var mode = attached()
        _ = mode.extensionExited()
        _ = mode.checked(isSelected: true, displaysAsleep: false)
        _ = mode.surfacesChanged(onScreen: true)
        _ = mode.checked(isSelected: true, displaysAsleep: false)
        _ = mode.extensionExited()
        expectEqual(mode.checked(isSelected: true, displaysAsleep: false).first, .restartAgent)
    }

    test("a missing extension does not cover a wallpaper chosen for another space") {
        var mode = Mode()
        _ = mode.launched()
        expectEqual(mode.checked(isSelected: true, isEverywhere: false, displaysAsleep: false).first, .restartAgent)
        _ = mode.checked(isSelected: true, isEverywhere: false, displaysAsleep: false)
        expectEqual(mode.state, .foreign)
        expect(!mode.showsWindows)
    }

    test("a check slept through while switching on is asked for again") {
        var mode = Mode()
        _ = mode.selected()
        expectEqual(mode.checked(isSelected: true, displaysAsleep: true), [])
        expectEqual(mode.woke(), [.check(after: Mode.grace)])
    }

    test("nothing is concluded while the displays sleep") {
        var mode = attached()
        _ = mode.extensionExited()
        expectEqual(mode.checked(isSelected: true, displaysAsleep: true), [])
        expectEqual(mode.state, .waiting)
        expectEqual(mode.woke(), [.check(after: Mode.grace)])
    }
}
