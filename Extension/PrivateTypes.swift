// Adapted from Phosphene (MIT), see LICENSE-Phosphene.txt
import Foundation
import IOSurface

func find(_ label: String, in value: Any?, depth: Int = 0) -> Any? {
    guard let value, depth < 7 else { return nil }
    for child in Mirror(reflecting: value).children {
        if child.label == label { return child.value }
        if let found = find(label, in: child.value, depth: depth + 1) { return found }
    }
    return nil
}

func uuid(in value: Any?, depth: Int = 0) -> UUID? {
    guard let value, depth < 8 else { return nil }
    if let uuid = value as? UUID { return uuid }
    for child in Mirror(reflecting: value).children {
        if let found = uuid(in: child.value, depth: depth + 1) { return found }
    }
    return nil
}

/// Neither class has a usable initializer, so the payload is written into the instance at the
/// offset the runtime reports; a layout that no longer fits yields nil instead of a wild write.
private func boxed<T>(_ className: String, ivar name: String, payload: T) -> AnyObject? {
    guard let cls = objc_getClass(className) as? AnyClass,
          let object = class_createInstance(cls, 0) as AnyObject? else { return nil }
    let offset = class_getInstanceVariable(cls, name).map(ivar_getOffset) ?? 8
    guard offset >= 8, offset + MemoryLayout<T>.size <= class_getInstanceSize(cls) else {
        log.error("\(className, privacy: .public) layout changed")
        return nil
    }
    Unmanaged.passUnretained(object).toOpaque().advanced(by: offset).storeBytes(of: payload, as: T.self)
    return object
}

func remoteContextXPC(_ context: UInt32) -> AnyObject? {
    boxed("WallpaperRemoteContextXPC", ivar: "box", payload: context)
}

func snapshotXPC(_ surface: IOSurface) -> AnyObject? {
    let retained = Unmanaged.passRetained(surface)
    guard let object = boxed("WallpaperSnapshotXPC", ivar: "rawValue", payload: UInt(bitPattern: retained.toOpaque()))
    else { retained.release(); return nil }
    return object
}

func settingsViewModels(thumbnail: URL?) -> AnyObject? {
    let provider = ChoiceProviderID(rawValue: Bundle.main.bundleIdentifier!)
    let choiceID = ChoiceID(id: "loopscape", descriptor: ChoiceIDDescriptor(
        provider: provider, identifier: "loopscape", files: [], configuration: Data("loopscape".utf8)))
    let image = Thumbnail.image(url: thumbnail ?? URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic"))
    let item = SettingsItem(
        id: choiceID, localizedName: "Loopscape", thumbnail: image,
        choice: ChoiceDescriptor(id: choiceID, provider: provider, identifier: "loopscape", name: "Loopscape",
                                 localizedDescription: "Shows what Loopscape is playing", thumbnail: image,
                                 isDownloaded: true, options: []),
        contentBadge: .video, showInTopLevel: true, sortOrder: 0, disposability: .none, contextMenu: nil)
    let group = SettingsGroup(id: GroupID(id: "loopscape"), items: [item], localizedName: "Loopscape",
                              disposability: .none, sortOrder: -100,
                              sortID: GroupSortID(id: "com.apple.wallpaper.aerials"), allChoiceID: nil,
                              shouldHideItemLabels: false, contextMenu: nil, thumbnail: nil)
    let model = SettingsViewModel(groups: [group], refreshPolicy: .default, isModificationDisabled: false)
    let shim = ShimViewModelsXPC(value: SettingsViewModels(desktop: model, screenSaver: model))
    guard let data = try? NSKeyedArchiver.archivedData(withRootObject: shim, requiringSecureCoding: false),
          let real = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass,
          let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
    unarchiver.requiresSecureCoding = false
    unarchiver.decodingFailurePolicy = .setErrorAndReturn
    unarchiver.setClass(real, forClassName: "ShimViewModelsXPC")
    let result = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
    if let error = unarchiver.error { log.error("settings: \(error, privacy: .public)") }
    return result as AnyObject?
}

func extensionLog(_ message: String) { log.notice("\(message, privacy: .public)") }
