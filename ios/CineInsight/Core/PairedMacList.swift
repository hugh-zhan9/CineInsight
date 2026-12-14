import Foundation

/// Pure in-memory state machine for the ordered paired-Mac list and active selection.
public struct PairedMacList: Equatable, Sendable {
    public private(set) var items: [PairingConfig]
    public private(set) var currentMacID: String?

    public init(items: [PairingConfig] = [], currentMacID: String? = nil) {
        var seen = Set<String>()
        var deduped: [PairingConfig] = []
        for item in items where seen.insert(item.macID).inserted {
            deduped.append(item)
        }
        self.items = deduped
        if let currentMacID, deduped.contains(where: { $0.macID == currentMacID }) {
            self.currentMacID = currentMacID
        } else {
            self.currentMacID = deduped.first?.macID
        }
    }

    public var current: PairingConfig? {
        guard let currentMacID else { return nil }
        return items.first { $0.macID == currentMacID }
    }

    public func config(for macID: String) -> PairingConfig? {
        items.first { $0.macID == macID }
    }

    @discardableResult
    public mutating func upsertAndSelect(_ config: PairingConfig) -> (replacedExisting: Bool, previous: PairingConfig?) {
        if let idx = items.firstIndex(where: { $0.macID == config.macID }) {
            let prev = items[idx]
            items[idx] = config
            currentMacID = config.macID
            return (true, prev)
        }
        items.append(config)
        currentMacID = config.macID
        return (false, nil)
    }

    @discardableResult
    public mutating func update(_ config: PairingConfig) -> Bool {
        guard let idx = items.firstIndex(where: { $0.macID == config.macID }) else {
            return false
        }
        items[idx] = config
        return true
    }

    @discardableResult
    public mutating func select(_ macID: String) -> Bool {
        guard currentMacID != macID, items.contains(where: { $0.macID == macID }) else {
            return false
        }
        currentMacID = macID
        return true
    }

    @discardableResult
    public mutating func remove(_ macID: String) -> (removed: PairingConfig?, currentChanged: Bool) {
        guard let idx = items.firstIndex(where: { $0.macID == macID }) else {
            return (nil, false)
        }
        let removed = items.remove(at: idx)
        if currentMacID == macID {
            currentMacID = items.first?.macID
            return (removed, true)
        }
        return (removed, false)
    }
}
