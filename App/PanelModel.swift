import AVFoundation
import Combine
import Foundation

struct PanelState: Equatable {
    struct Pack: Equatable, Identifiable {
        let id: String
        let title: String
        let video: URL
    }

    struct Display: Equatable, Identifiable {
        let id: String
        let name: String
    }

    enum Login: Equatable { case off, on, needsApproval }
    enum System: Equatable { case unsupported, needsPack, on, foreign, failed }

    var shown = PanelStatus.Shown.pack
    var title = ""
    var status = PanelStatus("")
    var isPaused = false
    var packs: [Pack] = []
    var current: String?
    var displays: [Display] = []
    /// The display the panel acts on; nil means all of them.
    var target: String?
    var hasOwnPack = false
    /// Where the clip on screen can be watched in a browser.
    var video: URL?
    var canSearchAgain = false
    var mustWaitToSearch = false
    /// What clips need is not on this Mac yet, which the status line is about.
    var awaitsTools = false
    var minutes = 0
    var hasClips = false
    var findsSimilar = false
    var hasScenes = false
    var canDrawScenes = false
    var curtain = CurtainStyle.silk
    var login = Login.off
    var system = System.unsupported
    var update = AppUpdater.State.none
    var updatesItself = true
    var version = ""

    var isEmpty: Bool { packs.isEmpty && shown == .pack }
}

enum PanelAction {
    case previous, next, togglePause, returnToPack
    case status(PanelStatus.Action)
    case choose(slug: String)
    case target(display: String?)
    case followOthers
    case rotate(minutes: Int)
    case transition(CurtainStyle)
    case toggleClips, toggleSimilar, toggleScenes, toggleLogin
    case showSystemWallpaper, restorePreviousWallpaper
    case installUpdate, openReleasePage, toggleUpdates
    case searchAgain, openVideo, revealPack, openFolder
    case pickVideos
    case add([URL])
    case quit
}

/// What the preview at the top plays: the very player or scene that is on the desktop.
enum PanelSource: Equatable {
    case nothing
    case player(AVPlayer)
    case scene(MusicScene)

    static func == (a: PanelSource, b: PanelSource) -> Bool {
        switch (a, b) {
        case (.nothing, .nothing): return true
        case (.player(let a), .player(let b)): return a === b
        case (.scene(let a), .scene(let b)): return a === b
        default: return false
        }
    }
}

final class PanelModel: ObservableObject {
    enum Page: String { case now, library, settings }

    @Published private(set) var state = PanelState()
    @Published private(set) var source = PanelSource.nothing
    @Published private(set) var art: PanelArt?
    @Published private(set) var tint = PanelTint.neutral
    @Published private(set) var page = Page.now
    /// The desktop's curtain once more, over the preview; there only while the panel is open.
    @Published var curtain: CurtainLayer?
    @Published var isOpen = false
    /// Takes the status line's place for something that is happening or has just failed.
    @Published var notice: String?

    let pictures = PanelPictures()
    var perform: (PanelAction) -> Void = { _ in }
    var onPageChange: (() -> Void)?
    private var picture: URL?

    func show(_ page: Page) {
        guard page != self.page else { return }
        self.page = page
        onPageChange?()
    }

    /// Kept up to date while the panel is closed too, so it opens in the right colours.
    func update(_ state: PanelState, source: PanelSource, picture: URL?) {
        if state != self.state { self.state = state }
        if case .scene(let scene) = source { setTint(PanelTint(scene.palette)) }
        let source = isOpen ? source : .nothing
        if source != self.source { self.source = source }
        guard picture != self.picture else { return }
        self.picture = picture
        guard let picture else { return }
        pictures.load(picture, width: 700) { [weak self] art in
            guard let self, self.picture == picture, let art else { return }
            self.art = art
            self.setTint(art.tint)
        }
    }

    private func setTint(_ tint: PanelTint) {
        if tint != self.tint { self.tint = tint }
    }
}
