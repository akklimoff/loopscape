import Foundation

/// Edits the system's record of which wallpaper every space and display shows. The format is
/// Apple's and undocumented; only the `Content` dictionaries, recognised by their `Choices`,
/// are ever replaced.
enum WallpaperStore {
    static let provider = "com.aklimoff.loopscape.wallpaper"

    private static let roles: Set = ["Desktop", "Idle", "Linked"]

    /// Every choice in the store with what it is for: the desktop, the screen saver, or both.
    private static func choices(in node: Any, role: String = "") -> [(role: String, content: Any)] {
        if isContent(node) { return [(role, node)] }
        if let dictionary = node as? [String: Any] {
            return dictionary.keys.sorted().flatMap {
                choices(in: dictionary[$0]!, role: roles.contains($0) ? $0 : role)
            }
        }
        return (node as? [Any] ?? []).flatMap { choices(in: $0, role: role) }
    }

    private static func desktops(in store: Any) -> [Any] {
        choices(in: store).filter { $0.role != "Idle" }.map(\.content)
    }

    static func isSelected(in store: Any) -> Bool { desktops(in: store).contains(where: isOurs) }

    static func isSelectedEverywhere(in store: Any) -> Bool { desktops(in: store).allSatisfy(isOurs) }

    static func selecting(in store: Any) -> Any {
        if isContent(store) { return ourContent }
        return mapChildren(of: store) { _, child in selecting(in: child) }
    }

    /// A space created since the backup has no counterpart in it and gets the wallpaper the
    /// backup held for all spaces.
    static func restoring(_ store: Any, from backup: Any) -> Any {
        let sections = backup as? [String: Any]
        let foreign = [sections?["AllSpacesAndDisplays"], sections?["SystemDefault"], backup]
            .compactMap { $0 }.flatMap { choices(in: $0) }.filter { !isOurs($0.content) }
        return restoring(store, from: backup, role: "") { role in
            for wanted in [role, "Linked", "Desktop"] {
                if let found = foreign.first(where: { $0.role == wanted }) { return found.content }
            }
            return foreign.first?.content
        }
    }

    private static func restoring(_ store: Any, from backup: Any?, role: String,
                                  fallback: (String) -> Any?) -> Any {
        if isOurs(store) {
            if let backup, isContent(backup), !isOurs(backup) { return backup }
            return fallback(role) ?? store
        }
        return mapChildren(of: store) { key, child in
            switch key {
            case .name(let name):
                return restoring(child, from: (backup as? [String: Any])?[name],
                                 role: roles.contains(name) ? name : role, fallback: fallback)
            case .index(let index):
                let array = backup as? [Any]
                return restoring(child, from: array.flatMap { $0.indices.contains(index) ? $0[index] : nil },
                                 role: role, fallback: fallback)
            }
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
    var isSelectedEverywhere: Bool { (try? read(store)).map(WallpaperStore.isSelectedEverywhere) ?? false }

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
