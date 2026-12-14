import Foundation

/// Identifies a media entity (video, image, person, collection) within a specific paired Mac.
public struct MediaKey: Hashable, Sendable {
    public let macID: String
    public let id: Int

    public init(macID: String, id: Int) {
        self.macID = macID
        self.id = id
    }
}
