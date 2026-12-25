import Foundation

/// The line under the title: what is on screen and why, with the one thing worth doing about it.
struct PanelStatus: Equatable {
    enum Action: Equatable {
        case resume, bringBack, followOthers, installTools, retrySearch

        var title: String {
            switch self {
            case .resume: return Lang.t("Resume", "Продолжить")
            case .bringBack: return Lang.t("Bring back", "Вернуть")
            case .followOthers: return Lang.t("Reset", "Сбросить")
            case .installTools, .retrySearch: return Lang.t("Retry", "Повторить")
            }
        }
    }

    enum Shown: Equatable { case pack, clip, scene }
    enum Display: Equatable { case all, following, own }
    enum Tools: Equatable { case ready, installing(percent: Int), failed }

    struct Facts {
        var shown = Shown.pack
        var song = ""
        var artist = ""
        var player: String?
        var isResolving = false
        var searchFailed = false
        var refusedUntil: Date?
        var mustWaitToSearch = false
        var isPaused = false
        /// What the user sent away to see the pack; `.pack` when it was only being searched for.
        var dismissed: Shown?
        var display = Display.all
        var tools = Tools.ready
        var hasChoice = true
        var minutes = 0
        var nextChange: Date?
    }

    var text: String
    var action: Action?

    init(_ text: String, _ action: Action? = nil) {
        self.text = text
        self.action = action
    }

    init(_ facts: Facts, now: Date = Date()) {
        if facts.isPaused {
            self.init(Lang.t("Paused", "Пауза"), .resume)
        } else if facts.shown != .pack {
            let what: String
            if facts.isResolving {
                what = Lang.t("looking for a clip…", "ищу клип…")
            } else {
                what = facts.shown == .clip ? Lang.t("clip", "клип") : Lang.t("scene", "сцена")
            }
            self.init([facts.artist, what, facts.player ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        } else if facts.isResolving {
            self.init(Lang.t("Looking for a clip: \(facts.song)", "Ищу клип: \(facts.song)"))
        } else if let dismissed = facts.dismissed, dismissed != .pack {
            self.init(dismissed == .clip ? Lang.t("Clip put away", "Клип убран")
                                         : Lang.t("Scene put away", "Сцена убрана"), .bringBack)
        } else if facts.display == .own {
            self.init(Lang.t("A pack of its own", "Свой пак"), .followOthers)
        } else if facts.display == .following {
            self.init(Lang.t("Same as the rest", "Как на остальных"))
        } else if case .installing(let percent) = facts.tools {
            self.init(percent >= 100 ? Lang.t("Preparing clips…", "Готовлю клипы…")
                                     : Lang.t("Downloading for clips… \(percent)%", "Загрузка для клипов… \(percent)%"))
        } else if facts.tools == .failed {
            self.init(Lang.t("Clip tools didn't download", "Клипы не загрузились"), .installTools)
        } else if facts.searchFailed, let until = facts.refusedUntil {
            let left = Self.minutes(until: until, from: now)
            self.init(Lang.t("YouTube asks to wait \(left) min", "YouTube просит подождать \(left) мин"))
        } else if facts.searchFailed, facts.mustWaitToSearch {
            self.init(Lang.t("Clip search failed, wait a minute", "Поиск не удался, подожди минуту"))
        } else if facts.searchFailed {
            self.init(Lang.t("Clip search failed", "Поиск клипа не удался"), .retrySearch)
        } else if !facts.hasChoice {
            self.init(Lang.t("The only wallpaper", "Единственный пак"))
        } else if facts.minutes > 0, let next = facts.nextChange {
            let left = Self.minutes(until: next, from: now)
            self.init(Lang.t("Changes in \(left) min", "Смена через \(left) мин"))
        } else {
            self.init(Lang.t("Set by hand", "Выбран вручную"))
        }
    }

    private static func minutes(until date: Date, from now: Date) -> Int {
        max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    }
}
