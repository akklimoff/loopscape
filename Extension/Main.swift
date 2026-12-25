import ExtensionFoundation
import Foundation
import os

let log = Logger(subsystem: "com.aklimoff.loopscape", category: "extension")

@main
final class LoopscapeWallpaper: NSObject, AppExtension {
    override required init() {
        super.init()
        let path = "/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit"
        let loaded = dlopen(path, RTLD_LAZY) != nil
        log.notice("init pid=\(getpid()) WallpaperExtensionKit=\(loaded)")
        Surfaces.shared.observeRenderer()
    }

    var configuration: some AppExtensionConfiguration { WallpaperConfiguration() }
}

struct WallpaperConfiguration: AppExtensionConfiguration {
    private static let classNames = [
        "WallpaperIDXPC", "WallpaperCreationRequestXPC", "WallpaperUpdateRequestXPC",
        "WallpaperRemoteContextXPC", "WallpaperSnapshotXPC", "WallpaperContentTypeSetXPC",
        "WallpaperChoiceIDXPC", "WallpaperChoiceIDsXPC", "WallpaperExtensionChoiceRequestXPC",
        "WallpaperChoiceRequestAdditionResultXPC", "WallpaperDebugRequestXPC",
        "WallpaperDebugResponseXPC", "WallpaperMigrationVersionXPC",
        "WallpaperSettingsViewModelsXPC", "AuditTokenXPC",
    ]

    func accept(connection: NSXPCConnection) -> Bool {
        let classes = NSMutableSet(array: [NSString.self, NSNumber.self, NSData.self, NSArray.self,
                                           NSDictionary.self, NSURL.self, NSError.self])
        for name in Self.classNames {
            if let cls = objc_getClass(name) {
                classes.add(cls)
            } else {
                log.error("missing class \(name, privacy: .public)")
            }
        }
        let allowed = classes as! Set<AnyHashable>
        let exported = NSXPCInterface(with: WallpaperExtensionXPCProtocol.self)
        typealias H = Handler
        let slots: [(Selector, Int, Bool)] = [
            (#selector(H.acquire(withId:request:reply:)), 0, false),
            (#selector(H.acquire(withId:request:reply:)), 1, false),
            (#selector(H.acquire(withId:request:reply:)), 0, true),
            (#selector(H.update(withId:request:reply:)), 0, false),
            (#selector(H.update(withId:request:reply:)), 1, false),
            (#selector(H.invalidate(withId:reply:)), 0, false),
            (#selector(H.snapshot(withId:reply:)), 0, false),
            (#selector(H.snapshot(withId:reply:)), 0, true),
            (#selector(H.provideSettingsViewModels(withContentTypes:reply:)), 0, false),
            (#selector(H.provideSettingsViewModels(withContentTypes:reply:)), 0, true),
            (#selector(H.addChoiceRequest(withChoiceRequest:onBehalfOfProcess:reply:)), 0, false),
            (#selector(H.addChoiceRequest(withChoiceRequest:onBehalfOfProcess:reply:)), 1, false),
            (#selector(H.addChoiceRequest(withChoiceRequest:onBehalfOfProcess:reply:)), 0, true),
            (#selector(H.removeChoiceRequest(withChoiceRequest:reply:)), 0, false),
            (#selector(H.selectedChoicesDidChange(for:reply:)), 0, false),
            (#selector(H.invokeContextMenuAction(withMenuItemID:groupItemID:reply:)), 0, false),
            (#selector(H.invokeContextMenuAction(withMenuItemID:groupItemID:reply:)), 1, false),
            (#selector(H.isChoiceDownloaded(with:reply:)), 0, false),
            (#selector(H.download(withChoiceID:reply:)), 0, false),
            (#selector(H.pauseDownload(for:reply:)), 0, false),
            (#selector(H.cancelDownload(for:reply:)), 0, false),
            (#selector(H.resumeDownload(for:reply:)), 0, false),
            (#selector(H.removeDownload(for:reply:)), 0, false),
            (#selector(H.migrateSelectedChoice(for:reply:)), 0, false),
            (#selector(H.migrateSelectedChoice(for:reply:)), 0, true),
            (#selector(H.migrate(from:to:reply:)), 0, false),
            (#selector(H.migrate(from:to:reply:)), 1, false),
            (#selector(H.skipShuffledContent(withId:reply:)), 0, false),
            (#selector(H.canSkipShuffledContent(withId:reply:)), 0, false),
            (#selector(H.handleDebugRequest(for:reply:)), 0, false),
            (#selector(H.handleDebugRequest(for:reply:)), 0, true),
            (#selector(H.handleNotification(withNamed:reply:)), 0, false),
        ]
        for (selector, index, ofReply) in slots {
            exported.setClasses(allowed, for: selector, argumentIndex: index, ofReply: ofReply)
        }
        connection.exportedInterface = exported
        connection.remoteObjectInterface = NSXPCInterface(with: WallpaperExtensionProxyXPCProtocol.self)
        connection.exportedObject = Handler()
        let pid = connection.processIdentifier
        connection.invalidationHandler = { log.notice("connection from \(pid) invalidated") }
        connection.resume()
        log.notice("connection from \(pid) accepted")
        return true
    }
}
