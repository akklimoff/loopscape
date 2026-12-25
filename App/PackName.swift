import Foundation

/// A video's file name is its pack's identity, so names are read for people and kept unique.
enum PackName {
    /// "broken-window.1920x1080" → "Broken window"
    static func readable(_ slug: String) -> String {
        let bare = slug.replacingOccurrences(of: #"[ ._-]*\d{3,4}[xх]\d{3,4}$"#, with: "", options: .regularExpression)
        let words = bare.components(separatedBy: CharacterSet(charactersIn: "-_ ")).filter { !$0.isEmpty }
            .joined(separator: " ")
        guard let first = words.first else { return slug }
        return first.uppercased() + words.dropFirst()
    }

    /// Two files that differ only in extension would be one pack, so the slug has to be free.
    static func free(_ slug: String, taken: Set<String>) -> String {
        let taken = Set(taken.map { $0.lowercased() })
        guard taken.contains(slug.lowercased()) else { return slug }
        return (2...).lazy.map { "\(slug)-\($0)" }.first { !taken.contains($0.lowercased()) }!
    }
}
