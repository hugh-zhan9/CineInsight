import AppKit
import Foundation

struct VideoEditStillImage: @unchecked Sendable {
    let image: NSImage
    let pixelWidth: Int
    let pixelHeight: Int
}

extension APIClient {
    private static let videoEditBasePath = "/api/ios/v1/video-edit"
    private static let standardEditTimeout: TimeInterval = 35
    private static let statusEditTimeout: TimeInterval = 8
    private static let cutSuggestionsTimeout: TimeInterval = 130
    private static let longEditTimeout: TimeInterval = 630

    // MARK: - Projects

    func openVideoEdit(videoID: Int) async throws -> VideoEditOpenResponse {
        struct Body: Encodable {
            let videoID: Int
            enum CodingKeys: String, CodingKey { case videoID = "video_id" }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/open",
            body: Body(videoID: videoID),
            timeout: Self.standardEditTimeout
        )
    }

    func openVideoEditProject(kind: String, videoIDs: [Int]) async throws -> VideoEditOpenProjectResponse {
        struct Body: Encodable {
            let kind: String
            let videoIDs: [Int]
            enum CodingKeys: String, CodingKey {
                case kind
                case videoIDs = "video_ids"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/open-project",
            body: Body(kind: kind, videoIDs: videoIDs),
            timeout: Self.standardEditTimeout
        )
    }

    func fetchVideoEditSources(projectID: Int) async throws -> [EditSourceInfo] {
        let resp: VideoEditSourcesResponse = try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/sources",
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
        return resp.sources
    }

    func analyzeVideoEditProject(projectID: Int, expectedRevision: UInt64) async throws -> EditProjectView {
        struct Body: Encodable {
            let expectedRevision: UInt64
            enum CodingKeys: String, CodingKey {
                case expectedRevision = "expected_revision"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/analyze",
            body: Body(expectedRevision: expectedRevision),
            timeout: Self.standardEditTimeout
        )
    }

    func linkVideoEditVersionGroup(projectID: Int) async throws -> VideoEditVersionGroupResponse {
        try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/version-group",
            timeout: Self.standardEditTimeout
        )
    }

    // MARK: - Merge Sort, Short Video Discovery & Batch Creation

    func sortVideoEditMergeSources(
        videoIDs: [Int],
        sortBy: String,
        descending: Bool = false
    ) async throws -> [EditMergeSource] {
        struct Body: Encodable {
            let videoIDs: [Int]
            let sortBy: String
            let descending: Bool
            enum CodingKeys: String, CodingKey {
                case videoIDs = "video_ids"
                case sortBy = "sort_by"
                case descending
            }
        }
        let resp: VideoEditMergeSortResponse = try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/merge/sort",
            body: Body(videoIDs: videoIDs, sortBy: sortBy, descending: descending),
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
        return resp.sources
    }

    func discoverMergeableShortVideos(
        maxDurationSeconds: Double,
        minCount: Int = 2
    ) async throws -> [MergeDirectory] {
        struct Body: Encodable {
            let maxDurationSeconds: Double
            let minCount: Int
            enum CodingKeys: String, CodingKey {
                case maxDurationSeconds = "max_duration_seconds"
                case minCount = "min_count"
            }
        }
        let resp: VideoEditMergeDiscoverResponse = try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/merge/discover",
            body: Body(maxDurationSeconds: maxDurationSeconds, minCount: minCount),
            timeout: Self.standardEditTimeout
        )
        return resp.directories
    }

    func previewMergeDirectory(
        dirID: String,
        maxDurationSeconds: Double,
        sortBy: String = VideoEditMergeSortBy.natural,
        groupMode: String = VideoEditMergeGroupMode.autoSpec
    ) async throws -> MergeDirectoryPreview {
        struct Body: Encodable {
            let dirID: String
            let maxDurationSeconds: Double
            let sortBy: String
            let groupMode: String
            enum CodingKeys: String, CodingKey {
                case dirID = "dir_id"
                case maxDurationSeconds = "max_duration_seconds"
                case sortBy = "sort_by"
                case groupMode = "group_mode"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/merge/preview",
            body: Body(
                dirID: dirID,
                maxDurationSeconds: maxDurationSeconds,
                sortBy: sortBy,
                groupMode: groupMode
            ),
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    func createBatchMergeProjects(groups: [BatchMergeGroupSpec]) async throws -> [EditProjectView] {
        struct Body: Encodable {
            let groups: [BatchMergeGroupSpec]
        }
        let resp: VideoEditMergeCreateResponse = try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/merge/create",
            body: Body(groups: groups),
            timeout: Self.standardEditTimeout
        )
        return resp.projects
    }

    func fetchVideoEditProjects(beforeID: Int? = nil, limit: Int? = nil) async throws -> VideoEditProjectsResponse {
        var query: [URLQueryItem] = []
        if let beforeID, beforeID > 0 {
            query.append(URLQueryItem(name: "before_id", value: String(beforeID)))
        }
        if let limit, limit > 0 {
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/projects",
            queryItems: query,
            timeout: Self.standardEditTimeout
        )
    }

    func fetchVideoEditProject(id: Int) async throws -> EditProjectView {
        try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/projects/\(id)",
            timeout: Self.standardEditTimeout
        )
    }

    func updateVideoEditRecipe(
        projectID: Int,
        expectedRevision: UInt64,
        recipe: EditRecipe,
        mode: String = "",
        title: String = ""
    ) async throws -> EditProjectView {
        struct Body: Encodable {
            let expectedRevision: UInt64
            let recipe: EditRecipe
            let mode: String
            let title: String

            enum CodingKeys: String, CodingKey {
                case expectedRevision = "expected_revision"
                case recipe, mode, title
            }
        }
        return try await performCustomJSON(
            method: "PUT",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/recipe",
            body: Body(
                expectedRevision: expectedRevision,
                recipe: recipe,
                mode: mode,
                title: title
            ),
            timeout: Self.standardEditTimeout
        )
    }

    func duplicateVideoEditProject(id: Int) async throws -> EditProjectView {
        try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(id)/duplicate",
            timeout: Self.standardEditTimeout
        )
    }

    func deleteVideoEditProject(id: Int) async throws {
        let _: VideoEditOKResponse = try await performCustomJSON(
            method: "DELETE",
            path: "\(Self.videoEditBasePath)/projects/\(id)",
            timeout: Self.standardEditTimeout
        )
    }

    func detectVideoEditCrop(projectID: Int, expectedRevision: UInt64) async throws -> EditProjectView {
        struct Body: Encodable {
            let expectedRevision: UInt64
            enum CodingKeys: String, CodingKey {
                case expectedRevision = "expected_revision"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/detect-crop",
            body: Body(expectedRevision: expectedRevision),
            timeout: Self.standardEditTimeout
        )
    }

    func navigateVideoEditFrame(
        projectID: Int,
        videoID: Int,
        sourceVersion: String,
        atMS: Int64,
        direction: Int
    ) async throws -> EditFramePosition {
        struct Body: Encodable {
            let videoID: Int
            let sourceVersion: String
            let atMS: Int64
            let direction: Int

            enum CodingKeys: String, CodingKey {
                case videoID = "video_id"
                case sourceVersion = "source_version"
                case atMS = "at_ms"
                case direction
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/frame-position",
            body: Body(
                videoID: videoID,
                sourceVersion: sourceVersion,
                atMS: atMS,
                direction: direction
            ),
            timeout: Self.standardEditTimeout
        )
    }

    func preflightVideoEdit(projectID: Int) async throws -> EditPreflight {
        try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/preflight",
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    /// Never auto-retries on timeout. If a timeout occurs, callers must re-read project state via `reconcileVideoEditAfterTimeout(projectID:)`.
    func queueVideoEdit(
        projectID: Int,
        expectedRevision: UInt64,
        acknowledgedWarnings: [String]
    ) async throws -> EditQueueResult {
        struct Body: Encodable {
            let expectedRevision: UInt64
            let acknowledgedWarnings: [String]

            enum CodingKeys: String, CodingKey {
                case expectedRevision = "expected_revision"
                case acknowledgedWarnings = "acknowledged_warnings"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/queue",
            body: Body(
                expectedRevision: expectedRevision,
                acknowledgedWarnings: acknowledgedWarnings
            ),
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    func cancelVideoEdit(projectID: Int) async throws {
        let _: VideoEditOKResponse = try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/cancel",
            timeout: Self.standardEditTimeout
        )
    }

    /// Never auto-retries on timeout. Callers must re-read project state if a timeout happens.
    func requeueVideoEdit(
        projectID: Int,
        expectedRevision: UInt64,
        acknowledgedWarnings: [String]
    ) async throws -> EditQueueResult {
        struct Body: Encodable {
            let expectedRevision: UInt64
            let acknowledgedWarnings: [String]

            enum CodingKeys: String, CodingKey {
                case expectedRevision = "expected_revision"
                case acknowledgedWarnings = "acknowledged_warnings"
            }
        }
        return try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/projects/\(projectID)/requeue",
            body: Body(
                expectedRevision: expectedRevision,
                acknowledgedWarnings: acknowledgedWarnings
            ),
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    func recoverVideoEditItem(itemID: Int) async throws -> EditProjectView {
        try await performCustomJSON(
            method: "POST",
            path: "\(Self.videoEditBasePath)/items/\(itemID)/recover",
            timeout: Self.longEditTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    func fetchVideoEditStatus(timeout: TimeInterval? = nil) async throws -> VideoEditStatus {
        try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/status",
            timeout: timeout ?? Self.statusEditTimeout
        )
    }

    // MARK: - Filmstrip, Cut Suggestions & Original-Resolution Still Frame

    func fetchVideoEditFilmstrip(
        videoID: Int,
        startMS: Int64,
        endMS: Int64,
        count: Int,
        width: Int
    ) async throws -> VideoEditFilmstripResponse {
        let clampedCount = max(1, min(40, count))
        let clampedWidth = max(64, min(320, width))
        return try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/videos/\(videoID)/filmstrip",
            queryItems: [
                URLQueryItem(name: "start_ms", value: String(max(0, startMS))),
                URLQueryItem(name: "end_ms", value: String(max(0, endMS))),
                URLQueryItem(name: "count", value: String(clampedCount)),
                URLQueryItem(name: "w", value: String(clampedWidth)),
            ],
            timeout: Self.standardEditTimeout
        )
    }

    func fetchVideoEditCutSuggestions(videoID: Int) async throws -> VideoEditCutSuggestionsResponse {
        try await performCustomJSON(
            method: "GET",
            path: "\(Self.videoEditBasePath)/videos/\(videoID)/cut-suggestions",
            timeout: Self.cutSuggestionsTimeout,
            useLongSession: true,
            disconnectOnTimeout: false
        )
    }

    /// Fetches a square-pixel, orientation-normalized still JPEG from `/api/ios/v1/video-edit/videos/{id}/still`.
    /// Omit `width` to get full original `display_width x display_height` for paused stage & pixel loupe.
    func fetchVideoEditStill(
        videoID: Int,
        atMS: Int64,
        width: Int? = nil
    ) async throws -> VideoEditStillImage {
        var items = [URLQueryItem(name: "ms", value: String(max(0, atMS)))]
        if let width {
            items.append(URLQueryItem(name: "w", value: String(max(64, width))))
        }
        let (data, http) = try await performCustomData(
            method: "GET",
            path: "\(Self.videoEditBasePath)/videos/\(videoID)/still",
            queryItems: items,
            accept: "image/jpeg",
            timeout: Self.standardEditTimeout,
            useLongSession: false,
            disconnectOnTimeout: false
        )
        guard let image = NSImage(data: data) else {
            throw APIError.networkError("无法解码静帧图像")
        }
        let headerW = Int(http.value(forHTTPHeaderField: "X-Frame-Width") ?? "") ?? 0
        let headerH = Int(http.value(forHTTPHeaderField: "X-Frame-Height") ?? "") ?? 0
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let pxW = headerW > 0 ? headerW : (cg?.width ?? Int(image.size.width))
        let pxH = headerH > 0 ? headerH : (cg?.height ?? Int(image.size.height))
        return VideoEditStillImage(image: image, pixelWidth: pxW, pixelHeight: pxH)
    }

    /// Re-reads the server project snapshot after a write timeout instead of retrying the write.
    func reconcileVideoEditAfterTimeout(projectID: Int) async -> EditProjectView? {
        try? await fetchVideoEditProject(id: projectID)
    }
}
