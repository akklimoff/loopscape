import AppKit
import AVFoundation
import ServiceManagement

extension AppDelegate {
    // MARK: - panel

    func setUpPanel() {
        panel.model.perform = { [weak self] in self?.perform($0) }
        panel.onRefresh = { [weak self] in self?.refreshPanel() }
        panel.onOpen = { [weak self] screen in
            self?.panelTarget = nil
            self?.hangPanelCurtain(on: screen)
            self?.reloadLibrary()
        }
        panel.onClose = { [weak self] in
            self?.panel.model.curtain?.isActive = false
            self?.panel.model.curtain = nil
            self?.attachCurtains()
        }
    }

    /// Drawn in the display's proportions and cropped like the video under it, so the folds
    /// cross the preview the way they cross the desktop.
    private func hangPanelCurtain(on screen: NSScreen?) {
        guard let screen, CurtainView.isAvailable else { return }
        let height = PanelView.pictureSize.height
        let width = max(PanelView.pictureSize.width, height * screen.frame.width / max(1, screen.frame.height))
        panel.model.curtain = CurtainLayer(frame: CGRect(x: 0, y: 0, width: width, height: height),
                                           scale: screen.backingScaleFactor, displayID: screen.displayID)
        attachCurtains()
    }

    func refreshPanel() {
        panel.model.update(panelState(), source: panelSource, picture: panelPicture)
    }

    /// While a clip or a scene is on every display there is no single one to choose for.
    var selectedDisplay: String? {
        guard !isTrackOnScreen, wallpapers.count > 1 else { return nil }
        return panelTarget.flatMap { key in wallpapers.contains { $0.displayKey == key } ? key : nil }
    }

    /// With a pack of its own on every display the common one is on none of them.
    var shownPack: String? {
        let display = selectedDisplay ?? (everyDisplayHasOwnPack ? wallpapers.first?.displayKey : nil)
        return display.flatMap(ownPack(on:)) ?? currentSlug
    }

    private var panelSource: PanelSource {
        if let scene { return .scene(scene) }
        if let streamPlayback { return .player(streamPlayback.player) }
        guard let shownPack else { return .nothing }
        let url = url(for: shownPack)
        return wallpapers.lazy.compactMap(\.pack).first { $0.url == url }.map { .player($0.player) } ?? .nothing
    }

    private var panelPicture: URL? {
        if scene != nil { return nil }
        guard let stream else { return shownPack.map(url(for:)) }
        let still = stillsDirectory.appendingPathComponent("\(stream.stillID).jpg")
        return FileManager.default.fileExists(atPath: still.path) ? still : nil
    }

    private func panelState() -> PanelState {
        let track = nowPlaying.track
        let display = selectedDisplay
        let hasOwnPack = display.flatMap(ownPack(on:)) != nil
        var state = PanelState()
        state.shown = stream != nil ? .clip : scene != nil ? .scene : .pack
        state.isPaused = isPaused
        state.packs = packs.map { PanelState.Pack(id: $0.slug, title: $0.title, video: url(for: $0.slug)) }
        state.current = shownPack
        switch state.shown {
        case .pack: state.title = packs.first { $0.slug == shownPack }?.title ?? "Loopscape"
        case .clip: state.title = track?.name ?? Lang.t("Video", "Видео")
        case .scene: state.title = track?.name ?? Lang.t("Music scene", "Сцена под музыку")
        }
        state.displays = displayNames()
        state.target = display
        state.hasOwnPack = hasOwnPack
        state.video = clipPage
        state.canSearchAgain = clipMode.canSearchAgain
        state.mustWaitToSearch = clipMode.mustWaitToSearch
        state.awaitsTools = toolsState != .ready
        state.minutes = defaults.integer(forKey: Key.minutes)
        state.hasClips = clipMode.isEnabled
        state.findsSimilar = defaults.bool(forKey: Key.similarClips)
        state.hasScenes = clipMode.hasScenes
        state.canDrawScenes = Self.canDrawScenes
        state.curtain = curtain.style
        state.login = panel.isOpen ? loginState : panel.model.state.login
        state.system = systemState
        state.update = updater.state
        state.updatesItself = updatesItself
        state.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

        var facts = PanelStatus.Facts()
        facts.shown = state.shown
        facts.song = track?.name ?? ""
        facts.artist = track?.artist ?? ""
        facts.player = track?.player?.name
        facts.isResolving = clipMode.isResolving
        facts.searchFailed = clipMode.hasFailed && track?.isPlaying == true
        facts.refusedUntil = clipMode.refusedUntil
        facts.mustWaitToSearch = clipMode.mustWaitToSearch
        facts.isPaused = isPaused
        facts.dismissed = clipMode.dismissed
        facts.display = display == nil ? .all : hasOwnPack ? .own : .following
        facts.tools = toolsState
        facts.hasChoice = packs.count > 1
        facts.minutes = state.minutes
        facts.nextChange = everyDisplayHasOwnPack ? nil : timer?.fireDate
        state.status = PanelStatus(facts)
        return state
    }

    private var toolsState: PanelStatus.Tools {
        guard clipMode.isEnabled, !hasClipTools else { return .ready }
        if case .installing(let percent) = clipTools.state { return .installing(percent: percent) }
        return .failed
    }

    private var loginState: PanelState.Login {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    private var systemState: PanelState.System {
        guard SystemWallpaper.isSupported else { return .unsupported }
        switch systemMode.state {
        case .off: return packs.isEmpty ? .needsPack : .failed
        case .foreign: return .foreign
        case .fallback: return .failed
        case .enabling, .waiting, .attached: return .on
        }
    }

    /// Two displays of one model share a name.
    private func displayNames() -> [PanelState.Display] {
        let screens = NSScreen.screens
        return screens.enumerated().map { index, screen in
            let isBuiltIn = CGDisplayIsBuiltin(screen.displayID) != 0
            let name = isBuiltIn ? Lang.t("Built-in", "Встроенный") : screen.localizedName
            let isShared = !isBuiltIn && screens.filter { $0.localizedName == screen.localizedName }.count > 1
            return PanelState.Display(id: screen.displayKey, name: isShared ? "\(name) \(index + 1)" : name)
        }
    }

    private var clipPage: URL? {
        guard let stream, !LaunchOptions.isDebugStill(stream.stillID) else { return nil }
        var page = URLComponents(string: "https://www.youtube.com/watch")
        page?.queryItems = [URLQueryItem(name: "v", value: stream.stillID)]
        if let position = streamPosition { page?.queryItems?.append(URLQueryItem(name: "t", value: "\(Int(position))s")) }
        return page?.url
    }

    // MARK: - actions

    func perform(_ action: PanelAction) {
        switch action {
        case .previous: stepPack(by: -1)
        case .next: stepPack(by: 1)
        case .togglePause, .status(.resume): togglePause()
        case .returnToPack: returnToPack()
        case .status(.bringBack): apply(clipMode.bringBack())
        case .status(.followOthers), .followOthers:
            if let selectedDisplay { assignPack(nil, to: selectedDisplay) }
        case .status(.installTools): clipTools.install()
        case .status(.retrySearch), .searchAgain: searchClipByHand()
        case .choose(let slug): choosePack(slug)
        case .target(let display): panelTarget = display
        case .rotate(let minutes): setInterval(minutes)
        case .transition(let style):
            defaults.set(style.rawValue, forKey: Key.curtain)
            curtain.style = style
        case .toggleClips: toggleClips()
        case .toggleSimilar: toggleSimilarClips()
        case .toggleScenes: toggleScenes()
        case .showSystemWallpaper: if !selectSystemWallpaper() { NSSound.beep() }
        case .restorePreviousWallpaper: restorePreviousWallpaper()
        case .toggleLogin: toggleLoginItem()
        case .installUpdate: installUpdate()
        case .openReleasePage: openReleasePage()
        case .toggleUpdates: toggleUpdates()
        case .openVideo: leavePanel { [clipPage] in clipPage.map { _ = NSWorkspace.shared.open($0) } }
        case .revealPack:
            guard let shownPack else { return }
            let file = url(for: shownPack)
            leavePanel { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        case .openFolder: leavePanel { [wallpapersDirectory] in NSWorkspace.shared.open(wallpapersDirectory) }
        case .pickVideos: leavePanel { [weak self] in self?.pickVideos() }
        case .add(let files): addVideos(files)
        case .quit: quit()
        }
        refreshPanel()
    }

    private func leavePanel(_ then: () -> Void) {
        panel.close()
        then()
    }

    private func searchClipByHand() {
        let wasFruitless = clipMode.canSearchAgain
        let effects = clipMode.searchByHand()
        guard !effects.isEmpty, let trackID = clipMode.trackID, let resolver else { return }
        if wasFruitless { clipQueue.async { resolver.forget(trackID) } }
        apply(effects)
    }
}
