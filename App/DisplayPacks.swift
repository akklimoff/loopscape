import Foundation

/// Which displays keep a pack of their own. The rest follow the common pack and its rotation.
struct DisplayPacks: Equatable {
    private(set) var assigned: [String: String]

    init(_ assigned: [String: String] = [:]) { self.assigned = assigned }

    /// A pack whose file is gone leaves its display on the common one, and comes back with the file.
    func ownPack(on display: String, among available: Set<String>) -> String? {
        assigned[display].flatMap { available.contains($0) ? $0 : nil }
    }

    mutating func assign(_ slug: String?, to display: String) { assigned[display] = slug }

    func coverAll(_ displays: [String], among available: Set<String>) -> Bool {
        !displays.isEmpty && displays.allSatisfy { ownPack(on: $0, among: available) != nil }
    }
}
