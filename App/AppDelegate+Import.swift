import AppKit
import UniformTypeIdentifiers
import os

extension AppDelegate {
    // MARK: - adding videos

    func pickVideos() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie]
        picker.allowsMultipleSelection = true
        picker.message = Lang.t("Videos are copied into the wallpapers folder", "Видео скопируются в папку с обоями")
        picker.prompt = Lang.t("Add", "Добавить")
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK else { return }
        addVideos(picker.urls)
    }

    func addVideos(_ files: [URL]) {
        guard !files.isEmpty else { return }
        panel.model.notice = Lang.t("Copying…", "Копирую…")
        let library = VideoImport(library: wallpapersDirectory, staging: root, playableExtensions: Self.playableExtensions)
        Task.detached(priority: .userInitiated) { [weak self] in
            var added: [String] = []
            for file in files {
                do {
                    try await added.append(library.add(file))
                } catch {
                    os_log("library: cannot add %{public}@: %{public}@", file.lastPathComponent, String(describing: error))
                }
            }
            let slugs = added
            await MainActor.run { [weak self] in self?.addedVideos(slugs, of: files.count) }
        }
    }

    private func addedVideos(_ added: [String], of count: Int) {
        if added.count < count {
            NSSound.beep()
            let notice = added.isEmpty ? Lang.t("macOS can't play this file", "macOS не может проиграть этот файл")
                                       : Lang.t("Added \(added.count) of \(count)", "Добавлено \(added.count) из \(count)")
            panel.model.notice = notice
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.panel.model.notice == notice { self?.panel.model.notice = nil }
            }
        } else {
            panel.model.notice = nil
        }
        guard let first = added.first else { return }
        reloadLibrary()
        choosePack(first)
    }
}
