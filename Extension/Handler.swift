import Foundation

final class Handler: NSObject, WallpaperExtensionXPCProtocol {
    func acquire(withId id: Any?, request: Any?, reply: @escaping (Any?, Error?) -> Void) {
        let surface = uuid(in: id)?.uuidString ?? UUID().uuidString
        let size = find("size", in: request) as? CGSize ?? CGSize(width: 1920, height: 1080)
        let scale = find("scaleFactor", in: request) as? CGFloat ?? 2
        let display = find("directDisplayID", in: request) as? UInt32 ?? 0
        let preview = find("isPreview", in: request) as? Bool ?? false
        Surfaces.shared.acquire(surface, display: display, size: size, scale: scale, preview: preview) { context in
            guard let context, let boxed = remoteContextXPC(context) else {
                return reply(nil, NSError(domain: "LoopscapeWallpaper", code: 1))
            }
            reply(boxed, nil)
        }
    }

    func update(withId id: Any?, request: Any?, reply: @escaping (Error?) -> Void) {
        reply(nil)
    }

    func invalidate(withId id: Any?, reply: @escaping (Error?) -> Void) {
        if let surface = uuid(in: id)?.uuidString { Surfaces.shared.invalidate(surface) }
        reply(nil)
    }

    func snapshot(withId id: Any?, reply: @escaping (Any?, Error?) -> Void) {
        Surfaces.shared.snapshot(uuid(in: id)?.uuidString) { still in reply(still.flatMap(snapshotXPC), nil) }
    }

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping (Any?, Error?) -> Void) {
        Surfaces.shared.thumbnail { url in reply(settingsViewModels(thumbnail: url), nil) }
    }

    func isChoiceDownloaded(with choiceID: Any?, reply: @escaping (NSNumber?, Error?) -> Void) { reply(true, nil) }
    func canSkipShuffledContent(withId id: Any?, reply: @escaping (Bool, Error?) -> Void) { reply(false, nil) }
    func addChoiceRequest(withChoiceRequest request: Any?, onBehalfOfProcess process: Any?,
                          reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func removeChoiceRequest(withChoiceRequest request: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func selectedChoicesDidChange(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func invokeContextMenuAction(withMenuItemID menuItemID: Any?, groupItemID: Any?,
                                 reply: @escaping (Error?) -> Void) { reply(nil) }
    func download(withChoiceID choiceID: Any?, reply: @escaping (Error?) -> Void) -> Any? { reply(nil); return nil }
    func pauseDownload(for choiceID: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func cancelDownload(for choiceID: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func resumeDownload(for choiceID: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func removeDownload(for choiceID: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func migrateSelectedChoice(for id: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func migrate(from: Any?, to: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func skipShuffledContent(withId id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func handleDebugRequest(for request: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func handleNotification(withNamed name: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
}
