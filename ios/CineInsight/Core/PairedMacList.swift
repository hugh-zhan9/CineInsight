import Foundation

public enum ViewMode: String, CaseIterable, Equatable, Sendable {
    case single
    case merged
}

/// Pure in-memory state machine for the ordered paired-Mac list, active selection, main Mac, and activation set.
public struct PairedMacList: Equatable, Sendable {
    public private(set) var items: [PairingConfig]
    public private(set) var currentMacID: String?
    public private(set) var mainMacID: String?

    public init(
        items: [PairingConfig] = [],
        currentMacID: String? = nil,
        mainMacID: String? = nil
    ) {
        var seen = Set<String>()
        var deduped: [PairingConfig] = []
        for item in items where seen.insert(item.macID).inserted {
            deduped.append(item)
        }
        self.items = deduped
        let validIDs = deduped.map(\.macID)
        if let currentMacID, validIDs.contains(currentMacID) {
            self.currentMacID = currentMacID
        } else {
            self.currentMacID = validIDs.first
        }
        self.mainMacID = Self.resolveMainMacID(
            candidate: mainMacID,
            currentMacID: self.currentMacID,
            validMacIDs: validIDs
        )
    }

    public static func resolveMainMacID(
        candidate: String?,
        currentMacID: String?,
        validMacIDs: [String]
    ) -> String? {
        if let candidate, validMacIDs.contains(candidate) {
            return candidate
        }
        if let currentMacID, validMacIDs.contains(currentMacID) {
            return currentMacID
        }
        return validMacIDs.first
    }

    public static func pickFallbackOnlineMacID(
        excluding: String,
        orderedMacIDs: [String],
        probeResults: [String: (reachable: Bool, pinRequired: Bool)]
    ) -> String? {
        var firstLocked: String?
        for macID in orderedMacIDs where macID != excluding {
            guard let result = probeResults[macID], result.reachable else { continue }
            if !result.pinRequired { return macID }
            if firstLocked == nil { firstLocked = macID }
        }
        return firstLocked
    }

    public static func activeSessionMacIDs(
        mode: ViewMode,
        currentMacID: String?,
        allMacIDs: [String]
    ) -> Set<String> {
        switch mode {
        case .single:
            guard let currentMacID, allMacIDs.contains(currentMacID) else {
                return []
            }
            return [currentMacID]
        case .merged:
            return Set(allMacIDs)
        }
    }

    public var current: PairingConfig? {
        guard let currentMacID else { return nil }
        return items.first { $0.macID == currentMacID }
    }

    public var main: PairingConfig? {
        guard let mainMacID else { return nil }
        return items.first { $0.macID == mainMacID }
    }

    public func config(for macID: String) -> PairingConfig? {
        items.first { $0.macID == macID }
    }

    @discardableResult
    public mutating func upsertAndSelect(_ config: PairingConfig) -> (replacedExisting: Bool, previous: PairingConfig?) {
        let result: (Bool, PairingConfig?)
        if let idx = items.firstIndex(where: { $0.macID == config.macID }) {
            let prev = items[idx]
            items[idx] = config
            currentMacID = config.macID
            result = (true, prev)
        } else {
            items.append(config)
            currentMacID = config.macID
            result = (false, nil)
        }
        mainMacID = Self.resolveMainMacID(
            candidate: mainMacID,
            currentMacID: currentMacID,
            validMacIDs: items.map(\.macID)
        )
        return result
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
    public mutating func setMainMac(_ macID: String) -> Bool {
        guard mainMacID != macID, items.contains(where: { $0.macID == macID }) else {
            return false
        }
        mainMacID = macID
        return true
    }

    @discardableResult
    public mutating func remove(_ macID: String) -> (removed: PairingConfig?, currentChanged: Bool) {
        guard let idx = items.firstIndex(where: { $0.macID == macID }) else {
            return (nil, false)
        }
        let removed = items.remove(at: idx)
        let currentChanged: Bool
        if currentMacID == macID {
            currentMacID = items.first?.macID
            currentChanged = true
        } else {
            currentChanged = false
        }
        mainMacID = Self.resolveMainMacID(
            candidate: mainMacID,
            currentMacID: currentMacID,
            validMacIDs: items.map(\.macID)
        )
        return (removed, currentChanged)
    }
}
