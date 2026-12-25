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

    /// nil lets the display follow the common pack again.
    func assignPack(_ slug: String?, to display: String) {
        displayPacks.assign(slug, to: display)
        saveDisplayPacks()
        if slug != nil, isPaused {
            defaults.set(false, forKey: Key.paused)
            restartTimer()
        }
        refreshPanel()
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
