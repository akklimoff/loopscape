import AppKit
import ImageIO
import UniformTypeIdentifiers
import os

extension AppDelegate {
    // MARK: - music scene

    /// The scene moves to the player's own output, which can be heard from macOS 14.2 on.
    static var canDrawScenes: Bool {
        guard #available(macOS 14.2, *) else { return false }
        return SceneRenderer.shared != nil
    }

    /// From one scene to the next only the colours change; anything else leaves behind the curtain.
    func showScene(for trackID: String) {
        guard scene == nil else { return startScene(trackID) }
        curtain.whenCovered { [weak self] in
            guard let self, self.clipMode.isSceneShown, self.clipMode.trackID == trackID else { return }
            self.startScene(trackID)
            self.settleCurtain()
        }
    }

    func startScene(_ trackID: String) {
        os_log("scene: %{public}@", trackID)
        streamGeneration += 1
        if let scene {
            scene.change(to: trackID)
            colourScene(trackID)
            if listenedPlayer != clipMode.player { hearForScene() }
            return
        }
        stream = nil
        stopAligning()
        timer?.invalidate()
        timer = nil
        packWait += 1
        awaitingFirstFrame = false
        if wallpapers.isEmpty { rebuildScreens() }
        let scene = MusicScene(trackID: trackID)
        scene.hear = { [weak self] in
            guard #available(macOS 14.2, *) else { return nil }
            return (self?.listener as? PlayerAudio)?.latest(SceneMeter.window)
        }
        self.scene = scene
        show(scene)
        colourScene(trackID)
        hearForScene()
    }

    /// A player can be known to Core Audio only a moment after it starts playing.
    func hearForScene() {
        listenToPlayer { [weak self] listening in
            guard !listening, let player = self?.listenedPlayer else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard let self, self.scene != nil, self.listenedPlayer == player else { return }
                self.hearForScene()
            }
        }
    }

    func show(_ scene: MusicScene) {
        wallpapers.forEach { $0.show(scene) }
        if isPaused || displaysAsleep { wallpapers.forEach { $0.pause() } }
    }

    /// The player is asked for the cover and Spotify's has to be fetched, either of which can take a
    /// while or fail; the scene runs in colours of its own until then.
    func colourScene(_ trackID: String) {
        let player = clipMode.player
        sceneQueue.async { [weak self] in
            let cover = player.flatMap(PlayerPosition.cover).flatMap(Self.image)
            let palette = cover.flatMap(ScenePalette.init(image:)) ?? ScenePalette(seed: trackID)
            DispatchQueue.main.async {
                guard let self, let scene = self.scene, scene.trackID == trackID else { return }
                scene.recolour(palette)
                if let still = self.sceneStill(palette) { self.syncDesktopPicture(still: still) }
            }
        }
    }

    private static func image(of cover: PlayerPosition.Cover) -> CGImage? {
        switch cover {
        case .address(let url): return fetch(url).flatMap(decode)
        case .image(let data): return decode(data)
        }
    }

    private static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private static func fetch(_ url: URL) -> Data? {
        guard url.scheme == "https" else { return nil }
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 5)
        let loaded = DispatchSemaphore(value: 0)
        var fetched: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            fetched = data
            loaded.signal()
        }.resume()
        loaded.wait()
        return fetched
    }

    private func sceneStill(_ palette: ScenePalette) -> URL? {
        let file = stillsDirectory.appendingPathComponent("scene-\(palette.key).jpg")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let image = SceneRenderer.shared?.image(MusicScene.stillUniforms(palette), width: 1920, height: 1080),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { return nil }
        try? FileManager.default.createDirectory(at: stillsDirectory, withIntermediateDirectories: true)
        return (try? jpeg.write(to: file, options: .atomic)) != nil ? file : nil
    }

    func scenesItem() -> NSMenuItem {
        let item = NSMenuItem(title: Lang.t("Music scene when there is no clip", "Сцена под музыку, если нет клипа"),
                              action: #selector(toggleScenes), keyEquivalent: "")
        item.target = self
        item.indentationLevel = 1
        item.state = clipMode.hasScenes ? .on : .off
        return item
    }

    @objc func toggleScenes() {
        let enabled = !clipMode.hasScenes
        defaults.set(enabled, forKey: Key.scenes)
        apply(clipMode.setScenes(enabled))
        refreshMenu()
    }
}
