import Foundation

/// A temporary selection in click order. Filtering, pinning and incoming copies
/// reorder the visible list independently of the clips the user has chosen.
public struct ClipSelection {
    public private(set) var ids: [UUID] = []
    public init() {}

    public mutating func toggle(_ id: UUID) {
        if let position = ids.firstIndex(of: id) {
            ids.remove(at: position)
        } else {
            ids.append(id)
        }
    }

    public mutating func replace(_ original: UUID, with edited: UUID) {
        guard ids.contains(original), original != edited else { return }
        ids.removeAll { $0 == edited }
        if let index = ids.firstIndex(of: original) { ids[index] = edited }
    }

    public mutating func retainExisting(in history: [ClipItem]) {
        guard !ids.isEmpty else { return }
        let existing = Set(history.map(\.id))
        ids.removeAll { !existing.contains($0) }
    }

    public func items(in history: [ClipItem]) -> [ClipItem] {
        let items = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { items[$0] }
    }
}
