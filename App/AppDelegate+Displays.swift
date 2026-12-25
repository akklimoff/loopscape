import AppKit

extension AppDelegate {
    // MARK: - packs per display

    private var librarySlugs: Set<String> { Set(packs.map(\.slug)) }

    var everyDisplayHasOwnPack: Bool {
        displayPacks.coverAll(wallpapers.map(\.displayKey), among: librarySlugs)
    }

    func ownPack(on display: String) -> String? {
        displayPacks.ownPack(on: display, among: librarySlugs)
    }

    func isInLibrary(_ pack: PackPlayer?) -> Bool {
        guard let pack else { return true }
        return videoFiles.values.contains(pack.url)
    }

    func displaysItem() -> NSMenuItem? {
        let screens = NSScreen.screens
        guard screens.count > 1 else { return nil }
        let displays = NSMenu()
        displays.autoenablesItems = false
        for screen in screens {
            let own = ownPack(on: screen.displayKey)
            let choices = NSMenu()
            choices.autoenablesItems = false
            choices.addItem(displayChoice(Lang.t("Same as the rest", "Как на остальных"), slug: nil,
                                          on: screen.displayKey, isChosen: own == nil))
            choices.addItem(.separator())
            for pack in packs {
                choices.addItem(displayChoice(pack.title, slug: pack.slug, on: screen.displayKey,
                                              isChosen: own == pack.slug))
            }
            let item = NSMenuItem(title: screen.localizedName, action: nil, keyEquivalent: "")
            item.submenu = choices
            displays.addItem(item)
        }
        let item = NSMenuItem(title: Lang.t("Displays", "Мониторы"), action: nil, keyEquivalent: "")
        item.submenu = displays
        return item
    }

    private func displayChoice(_ title: String, slug: String?, on display: String, isChosen: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chooseDisplayPack(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = [display, slug].compactMap { $0 }
        item.state = isChosen ? .on : .off
        return item
    }

    @objc func chooseDisplayPack(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String], let display = choice.first else { return }
        displayPacks.assign(choice.count > 1 ? choice[1] : nil, to: display)
        saveDisplayPacks()
        refreshMenu()
        guard !isTrackOnScreen else { return }
        let generation = streamGeneration
        curtain.whenCovered { [weak self] in
            guard let self, self.streamGeneration == generation, !self.isTrackOnScreen,
                  let slug = self.currentSlug else { return }
            self.startPlayback(slug)
            self.syncDesktopPicture(slug)
            self.settleCurtain()
        }
    }

    /// With a pack of its own on every display the common one is nowhere to be seen, so
    /// choosing it means all of them.
    func releaseConnectedDisplays() {
        wallpapers.forEach { displayPacks.assign(nil, to: $0.displayKey) }
        saveDisplayPacks()
    }

    private func saveDisplayPacks() { defaults.set(displayPacks.assigned, forKey: Key.displays) }
}
