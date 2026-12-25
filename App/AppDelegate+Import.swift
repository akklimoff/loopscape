import AppKit
import AVFoundation
import UniformTypeIdentifiers
import os

extension AppDelegate {
    // MARK: - adding videos

    var videoImport: VideoImport {
        VideoImport(library: wallpapersDirectory, staging: root, playableExtensions: Self.playableExtensions)
    }

    func pickVideos() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie]
        picker.allowsMultipleSelection = true
        picker.message = Lang.t("Videos are copied into the wallpapers folder", "Видео скопируются в папку с обоями")
        picker.prompt = Lang.t("Add", "Добавить")
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK else { return }
        // The panel had to make way for the picker, and it is where the copying is reported.
        let target = panelTarget
        if let button = statusItem?.button { panel.open(under: button) }
        panelTarget = target
        addVideos(picker.urls)
    }

    func addVideos(_ files: [URL]) {
        guard !files.isEmpty else { return }
        if panel.model.page == .settings { panel.model.show(.now) }
        panel.model.notice = Lang.t("Copying…", "Копирую…")
        let library = videoImport
        Task.detached(priority: .userInitiated) { [weak self] in
            var added: [String] = []
            var failure: Error?
            for file in files {
                do {
                    try await added.append(library.add(file))
                } catch {
                    failure = error
                    os_log("library: cannot add %{public}@: %{public}@", file.lastPathComponent, String(describing: error))
                }
            }
            let slugs = added
            let notice = failure.map { slugs.isEmpty ? Self.reason($0)
                : Lang.t("Added \(slugs.count) of \(files.count)", "Добавлено \(slugs.count) из \(files.count)") }
            await MainActor.run { [weak self] in self?.addedVideos(slugs, notice: notice) }
        }
    }

    private static func reason(_ error: Error) -> String {
        if error is VideoImport.NotAVideo || (error as NSError).domain == AVFoundationErrorDomain {
            return Lang.t("macOS can't play this file", "macOS не может проиграть этот файл")
        }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            return Lang.t("Not enough disk space", "Не хватает места на диске")
        }
        return Lang.t("The file could not be copied", "Файл не удалось скопировать")
    }

    private func addedVideos(_ added: [String], notice: String?) {
        panel.model.notice = notice
        if let notice {
            NSSound.beep()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.panel.model.notice == notice { self?.panel.model.notice = nil }
            }
        }
        guard let first = added.first else { return }
        reloadLibrary()
        choosePack(first)
    }
}
