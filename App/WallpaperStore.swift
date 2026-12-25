import Foundation

/// Edits the system's record of which wallpaper every space and display shows. The format is
/// Apple's and undocumented; only the `Content` dictionaries, recognised by their `Choices`,
/// are ever replaced.
enum WallpaperStore {
    static let provider = "com.aklimoff.loopscape.wallpaper"

    static func isSelected(in store: Any) -> Bool {
        if isOurs(store) { return true }
        if let dictionary = store as? [String: Any] { return dictionary.values.contains(where: isSelected) }
        if let array = store as? [Any] { return array.contains(where: isSelected) }
        return false
    }

    static func selecting(in store: Any) -> Any {
        if isContent(store) { return ourContent }
        return mapChildren(of: store) { _, child in selecting(in: child) }
    }

    /// A space created since the backup has no counterpart in it and gets the wallpaper the
    /// backup held for all spaces.
    static func restoring(_ store: Any, from backup: Any) -> Any {
        let sections = backup as? [String: Any]
        let fallback = sections?["AllSpacesAndDisplays"].flatMap(foreignContent)
            ?? sections?["SystemDefault"].flatMap(foreignContent)
            ?? foreignContent(in: backup)
        return restoring(store, from: backup, fallback: fallback)
    }

    private static func restoring(_ store: Any, from backup: Any?, fallback: Any?) -> Any {
        if isOurs(store) {
            if let backup, isContent(backup), !isOurs(backup) { return backup }
            return fallback ?? store
        }
        return mapChildren(of: store) { key, child in
            let counterpart: Any?
            switch key {
            case .name(let name): counterpart = (backup as? [String: Any])?[name]
            case .index(let index):
                let array = backup as? [Any]
                counterpart = array.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            }
            return restoring(child, from: counterpart, fallback: fallback)
        }
    }

    private enum Position {
        case name(String)
        case index(Int)
    }

    private static func mapChildren(of node: Any, _ transform: (Position, Any) -> Any) -> Any {
        if let dictionary = node as? [String: Any] {
            return Dictionary(uniqueKeysWithValues: dictionary.map { ($0, transform(.name($0), $1)) })
        }
        if let array = node as? [Any] {
            return array.enumerated().map { transform(.index($0.offset), $0.element) }
        }
        return node
    }

    private static func isContent(_ node: Any) -> Bool { (node as? [String: Any])?["Choices"] is [Any] }

    private static func isOurs(_ node: Any) -> Bool {
        let choices = (node as? [String: Any])?["Choices"] as? [[String: Any]]
        return choices?.contains { $0["Provider"] as? String == provider } ?? false
    }

    private static func foreignContent(in node: Any) -> Any? {
        if isContent(node) { return isOurs(node) ? nil : node }
        if let dictionary = node as? [String: Any] {
            for key in dictionary.keys.sorted() {
                if let found = foreignContent(in: dictionary[key]!) { return found }
            }
        }
        if let array = node as? [Any] {
            for child in array {
                if let found = foreignContent(in: child) { return found }
            }
        }
        return nil
    }

    private static var ourContent: [String: Any] {
        let noOptions = try? PropertyListSerialization.data(fromPropertyList: ["values": [String: Any]()],
                                                            format: .binary, options: 0)
        return ["Choices": [["Provider": provider, "Files": [Any](), "Configuration": Data("loopscape".utf8)]],
                "EncodedOptionValues": noOptions ?? Data(),
                "Shuffle": "$null"]
    }
}

struct WallpaperStoreFile {
    static let system = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    var store = Self.system
    let backup: URL

    var isSelected: Bool { (try? read(store)).map(WallpaperStore.isSelected) ?? false }

    /// Selecting again after some spaces went to another wallpaper must keep both those new
    /// choices and what the rest showed before Loopscape, so the old backup is folded in.
    func select() throws {
        let current = try read(store)
        let previous = (try? read(backup)).map { WallpaperStore.restoring(current, from: $0) } ?? current
        try write(previous, to: backup)
        try write(WallpaperStore.selecting(in: current), to: store)
    }

    func restore() throws {
        try write(WallpaperStore.restoring(read(store), from: read(backup)), to: store)
    }

    private func read(_ file: URL) throws -> Any {
        try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
    }

    private func write(_ plist: Any, to file: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            .write(to: file, options: .atomic)
    }
}
