import Foundation

/// A tag, person, or collection merged across multiple Macs by normalized name (D2).
public struct MergedEntity: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let members: [String: Int]
    public let videoCount: Int
    public let imageCount: Int
    public let watchedCount: Int
    public let color: String
    public let subtitle: String
    public let representativeMacID: String
    public let representativeID: Int
    public let representativeThumbPath: String

    public init(
        id: String,
        name: String,
        members: [String: Int],
        videoCount: Int = 0,
        imageCount: Int = 0,
        watchedCount: Int = 0,
        color: String = "#C5A059",
        subtitle: String = "",
        representativeMacID: String = "",
        representativeID: Int = 0,
        representativeThumbPath: String = ""
    ) {
        self.id = id
        self.name = name
        self.members = members
        self.videoCount = videoCount
        self.imageCount = imageCount
        self.watchedCount = watchedCount
        self.color = color
        self.subtitle = subtitle
        self.representativeMacID = representativeMacID
        self.representativeID = representativeID
        self.representativeThumbPath = representativeThumbPath
    }

    public var totalCount: Int {
        videoCount + imageCount
    }

    public var progressRatio: Double {
        guard videoCount > 0 else { return 0 }
        return min(1, max(0, Double(watchedCount) / Double(videoCount)))
    }
}

/// Translated per-Mac entity filter IDs for a query.
public struct TranslatedMacFilter: Equatable, Sendable {
    public let tagIDs: [Int]?
    public let personID: Int?
    public let collectionID: Int?

    public init(tagIDs: [Int]? = nil, personID: Int? = nil, collectionID: Int? = nil) {
        self.tagIDs = tagIDs
        self.personID = personID
        self.collectionID = collectionID
    }
}

/// Pure name-based merging and per-Mac ID translation for tags, people, and collections (D2).
public enum MergedTaxonomy {
    public static func normalizeName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func mergeTags(_ perMac: [(macID: String, items: [MediaTag])]) -> [MergedEntity] {
        struct Acc {
            let key: String
            var name: String
            var members: [String: Int]
            var videoCount: Int
            var imageCount: Int
            var color: String
            var repMacID: String
            var repID: Int
            var repCount: Int
        }

        var order: [String] = []
        var table: [String: Acc] = [:]

        for (macID, items) in perMac {
            for tag in items {
                let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = trimmed.lowercased()
                guard !key.isEmpty else { continue }
                let count = tag.videoCount + tag.imageCount

                if var existing = table[key] {
                    if existing.members[macID] == nil {
                        existing.members[macID] = tag.id
                        existing.videoCount += tag.videoCount
                        existing.imageCount += tag.imageCount
                        if existing.color.isEmpty && !tag.color.isEmpty {
                            existing.color = tag.color
                        }
                        if count > existing.repCount {
                            existing.repCount = count
                            existing.repMacID = macID
                            existing.repID = tag.id
                        }
                        table[key] = existing
                    }
                } else {
                    order.append(key)
                    table[key] = Acc(
                        key: key,
                        name: trimmed,
                        members: [macID: tag.id],
                        videoCount: tag.videoCount,
                        imageCount: tag.imageCount,
                        color: tag.color.isEmpty ? "#C5A059" : tag.color,
                        repMacID: macID,
                        repID: tag.id,
                        repCount: count
                    )
                }
            }
        }

        return order.compactMap { key in
            guard let acc = table[key] else { return nil }
            return MergedEntity(
                id: acc.key,
                name: acc.name,
                members: acc.members,
                videoCount: acc.videoCount,
                imageCount: acc.imageCount,
                color: acc.color,
                representativeMacID: acc.repMacID,
                representativeID: acc.repID
            )
        }
    }

    public static func mergePeople(
        _ perMac: [(macID: String, items: [PersonItem])],
        sort: String = "count"
    ) -> [MergedEntity] {
        struct Acc {
            let key: String
            var name: String
            var members: [String: Int]
            var videoCount: Int
            var imageCount: Int
            var subtitle: String
            var repMacID: String
            var repID: Int
            var repCount: Int
            var repThumbPath: String
        }

        var order: [String] = []
        var table: [String: Acc] = [:]

        for (macID, items) in perMac {
            for person in items {
                let trimmed = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = trimmed.lowercased()
                guard !key.isEmpty else { continue }
                let count = person.videoCount + person.imageCount
                let thumb = person.avatarPath.isEmpty
                    ? "/api/ios/v1/thumb/person/\(person.id)"
                    : person.avatarPath

                if var existing = table[key] {
                    if existing.members[macID] == nil {
                        existing.members[macID] = person.id
                        existing.videoCount += person.videoCount
                        existing.imageCount += person.imageCount
                        if count > existing.repCount {
                            existing.repCount = count
                            existing.repMacID = macID
                            existing.repID = person.id
                            existing.repThumbPath = thumb
                            if !person.alias.isEmpty {
                                existing.subtitle = person.alias
                            }
                        } else if existing.subtitle.isEmpty && !person.alias.isEmpty {
                            existing.subtitle = person.alias
                        }
                        table[key] = existing
                    }
                } else {
                    order.append(key)
                    table[key] = Acc(
                        key: key,
                        name: trimmed,
                        members: [macID: person.id],
                        videoCount: person.videoCount,
                        imageCount: person.imageCount,
                        subtitle: person.alias,
                        repMacID: macID,
                        repID: person.id,
                        repCount: count,
                        repThumbPath: thumb
                    )
                }
            }
        }

        let merged = order.compactMap { key -> MergedEntity? in
            guard let acc = table[key] else { return nil }
            return MergedEntity(
                id: acc.key,
                name: acc.name,
                members: acc.members,
                videoCount: acc.videoCount,
                imageCount: acc.imageCount,
                subtitle: acc.subtitle,
                representativeMacID: acc.repMacID,
                representativeID: acc.repID,
                representativeThumbPath: acc.repThumbPath
            )
        }

        if sort == "name" {
            return merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return merged.sorted { lhs, rhs in
            if lhs.totalCount != rhs.totalCount {
                return lhs.totalCount > rhs.totalCount
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public static func mergeCollections(
        _ perMac: [(macID: String, items: [CollectionItem])]
    ) -> [MergedEntity] {
        struct Acc {
            let key: String
            var name: String
            var members: [String: Int]
            var videoCount: Int
            var watchedCount: Int
            var subtitle: String
            var repMacID: String
            var repID: Int
            var repCount: Int
            var repThumbPath: String
        }

        var order: [String] = []
        var table: [String: Acc] = [:]

        for (macID, items) in perMac {
            for col in items {
                let trimmed = col.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = trimmed.lowercased()
                guard !key.isEmpty else { continue }
                let thumb = col.coverThumbPath.isEmpty
                    ? "/api/ios/v1/thumb/collection/\(col.id)"
                    : col.coverThumbPath

                if var existing = table[key] {
                    if existing.members[macID] == nil {
                        existing.members[macID] = col.id
                        existing.videoCount += col.videoCount
                        existing.watchedCount += col.watchedCount
                        if col.videoCount > existing.repCount {
                            existing.repCount = col.videoCount
                            existing.repMacID = macID
                            existing.repID = col.id
                            existing.repThumbPath = thumb
                            if !col.description.isEmpty {
                                existing.subtitle = col.description
                            }
                        } else if existing.subtitle.isEmpty && !col.description.isEmpty {
                            existing.subtitle = col.description
                        }
                        table[key] = existing
                    }
                } else {
                    order.append(key)
                    table[key] = Acc(
                        key: key,
                        name: trimmed,
                        members: [macID: col.id],
                        videoCount: col.videoCount,
                        watchedCount: col.watchedCount,
                        subtitle: col.description,
                        repMacID: macID,
                        repID: col.id,
                        repCount: col.videoCount,
                        repThumbPath: thumb
                    )
                }
            }
        }

        return order.compactMap { key in
            guard let acc = table[key] else { return nil }
            return MergedEntity(
                id: acc.key,
                name: acc.name,
                members: acc.members,
                videoCount: acc.videoCount,
                watchedCount: acc.watchedCount,
                subtitle: acc.subtitle,
                representativeMacID: acc.repMacID,
                representativeID: acc.repID,
                representativeThumbPath: acc.repThumbPath
            )
        }
    }

    /// Translates selected merged entities into a Mac's local IDs.
    /// Returns `nil` if the Mac is missing ANY selected tag, person, or collection (D2).
    public static func translateFilter(
        for macID: String,
        selectedTags: [MergedEntity] = [],
        selectedPerson: MergedEntity? = nil,
        selectedCollection: MergedEntity? = nil
    ) -> TranslatedMacFilter? {
        var resolvedTagIDs: [Int] = []
        resolvedTagIDs.reserveCapacity(selectedTags.count)
        for tag in selectedTags {
            guard let localID = tag.members[macID] else {
                return nil
            }
            resolvedTagIDs.append(localID)
        }

        var resolvedPersonID: Int? = nil
        if let selectedPerson {
            guard let localID = selectedPerson.members[macID] else {
                return nil
            }
            resolvedPersonID = localID
        }

        var resolvedCollectionID: Int? = nil
        if let selectedCollection {
            guard let localID = selectedCollection.members[macID] else {
                return nil
            }
            resolvedCollectionID = localID
        }

        return TranslatedMacFilter(
            tagIDs: resolvedTagIDs.isEmpty ? nil : resolvedTagIDs.sorted(),
            personID: resolvedPersonID,
            collectionID: resolvedCollectionID
        )
    }

    /// Reverse-maps a Mac's local entity ID to its corresponding `MergedEntity` (for Saved Views & deep filters).
    public static func entity(
        forMacID macID: String,
        entityID: Int,
        in entities: [MergedEntity]
    ) -> MergedEntity? {
        entities.first { $0.members[macID] == entityID }
    }

    /// Creates a synthetic single-Mac entity when a saved view references an ID missing from loaded taxonomy.
    public static func unresolvedEntity(macID: String, entityID: Int, kind: String) -> MergedEntity {
        MergedEntity(
            id: "__unresolved_\(kind)_\(macID)_\(entityID)",
            name: "#\(entityID)",
            members: [macID: entityID],
            representativeMacID: macID,
            representativeID: entityID
        )
    }
}
