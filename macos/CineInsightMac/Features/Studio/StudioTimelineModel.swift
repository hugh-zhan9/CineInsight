import Foundation

// MARK: - Time Range [startMS, endMS)

struct StudioTimeRange: Codable, Equatable, Hashable, Sendable {
    var startMS: Int64
    var endMS: Int64

    var durationMS: Int64 { max(0, endMS - startMS) }
    var isValid: Bool { startMS >= 0 && endMS > startMS }
}

// MARK: - Crop Rect & Aspect Ratio

struct StudioCropRect: Codable, Equatable, Hashable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var right: Int { x + width }
    var bottom: Int { y + height }

    static func fullFrame(width: Int, height: Int) -> StudioCropRect {
        let evenW = max(2, width & ~1)
        let evenH = max(2, height & ~1)
        return StudioCropRect(x: 0, y: 0, width: evenW, height: evenH)
    }

    func isFullFrame(displayWidth: Int, displayHeight: Int) -> Bool {
        let evenW = max(2, displayWidth & ~1)
        let evenH = max(2, displayHeight & ~1)
        return x == 0 && y == 0 && width == evenW && height == evenH
    }

    func fitsWithin(displayWidth: Int, displayHeight: Int) -> Bool {
        let evenW = max(2, displayWidth & ~1)
        let evenH = max(2, displayHeight & ~1)
        return x >= 0 && y >= 0 && width >= 2 && height >= 2 &&
            x % 2 == 0 && y % 2 == 0 && width % 2 == 0 && height % 2 == 0 &&
            right <= evenW && bottom <= evenH
    }
}

enum StudioCropAspectRatio: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case free = "自由"
    case ratio16x9 = "16:9"
    case ratio9x16 = "9:16"
    case ratio1x1 = "1:1"

    var id: String { rawValue }
    var title: String { rawValue }

    var numericRatio: Double? {
        switch self {
        case .free: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio9x16: return 9.0 / 16.0
        case .ratio1x1: return 1.0
        }
    }
}

enum StudioCropHandle: String, CaseIterable, Equatable, Hashable, Sendable {
    case left = "l"
    case right = "r"
    case top = "t"
    case bottom = "b"
    case topLeft = "lt"
    case topRight = "rt"
    case bottomLeft = "lb"
    case bottomRight = "rb"

    var affectsLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var affectsRight: Bool { self == .right || self == .topRight || self == .bottomRight }
    var affectsTop: Bool { self == .top || self == .topLeft || self == .topRight }
    var affectsBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
    var isCorner: Bool { (affectsLeft || affectsRight) && (affectsTop || affectsBottom) }
}

// MARK: - Stage Coordinate Fitting

struct StudioDisplayBox: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

// MARK: - Pixel-Exact Loupe Sampling Geometry

struct StudioPixelRect: Equatable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
}

/// Pure integer-pixel sampling plan for the magnified crop-edge loupe.
/// Every coordinate is in integer source pixels (no `.integral` rounding drift).
/// Out-of-bounds areas remain outside `destRect` so the UI renders a distinct pattern.
struct StudioLoupeSamplePlan: Equatable, Sendable {
    let sampleWidth: Int
    let sampleHeight: Int
    /// Exact integer rectangle to crop from the source image (`width == 0 || height == 0` when completely out of bounds).
    let sourceRect: StudioPixelRect
    /// Exact integer placement inside the `sampleWidth x sampleHeight` loupe pixel grid.
    let destRect: StudioPixelRect
    /// Exact vertical boundary guide line position in loupe pixel coordinates (nil if handle has no horizontal edge).
    let guideXPixel: Double?
    /// Exact horizontal boundary guide line position in loupe pixel coordinates (nil if handle has no vertical edge).
    let guideYPixel: Double?
}

// MARK: - Filmstrip Placement Geometry

struct StudioFilmstripTilePlacement: Equatable, Sendable {
    let tileIndex: Int
    let x: Double
    let width: Double
}

// MARK: - Real Frame Catalog (For Local Frame Stepping & Snapping Only)

struct StudioExactFrameCatalog: Equatable, Sendable {
    var windowStartMS: Int64
    var windowEndMS: Int64
    /// Sorted unique real frame timestamps in milliseconds within [windowStartMS, windowEndMS].
    var frameTimesMS: [Int64]
    /// True only when every real frame in the window is present (exact == true and not subsampled).
    var isExhaustive: Bool

    static let empty = StudioExactFrameCatalog(
        windowStartMS: 0,
        windowEndMS: 0,
        frameTimesMS: [],
        isExhaustive: false
    )

    /// Steps locally across contiguous real frame timestamps without hitting the backend.
    /// Returns nil when the catalog is not exhaustive or the requested step leaves the catalog range.
    func stepFrame(from currentMS: Int64, steps: Int, toleranceMS: Int64 = 2) -> Int64? {
        guard isExhaustive, !frameTimesMS.isEmpty else { return nil }
        guard currentMS >= windowStartMS && currentMS <= windowEndMS else { return nil }

        // Find the first frame >= currentMS - toleranceMS
        var idx = frameTimesMS.count
        for (i, ts) in frameTimesMS.enumerated() {
            if ts >= currentMS - toleranceMS {
                idx = i
                break
            }
        }

        if steps == 0 {
            if idx < frameTimesMS.count {
                return frameTimesMS[idx]
            }
            return frameTimesMS.last
        }

        if steps > 0 {
            let baseIndex: Int
            if idx < frameTimesMS.count && abs(frameTimesMS[idx] - currentMS) <= toleranceMS {
                baseIndex = idx
            } else if idx < frameTimesMS.count {
                // currentMS sits strictly before frameTimesMS[idx]: stepping +1 lands on frameTimesMS[idx]
                baseIndex = idx - 1
            } else {
                return nil
            }
            let target = baseIndex + steps
            guard target >= 0 && target < frameTimesMS.count else { return nil }
            return frameTimesMS[target]
        } else {
            // steps < 0
            let baseIndex: Int
            if idx < frameTimesMS.count && abs(frameTimesMS[idx] - currentMS) <= toleranceMS {
                baseIndex = idx
            } else if idx < frameTimesMS.count {
                // currentMS sits strictly after frameTimesMS[idx - 1]: stepping -1 lands on frameTimesMS[idx - 1]
                baseIndex = idx
            } else {
                // currentMS is after the last frame in window; cannot safely know if another frame exists between last and currentMS
                guard let last = frameTimesMS.last, currentMS - last <= toleranceMS else { return nil }
                baseIndex = frameTimesMS.count - 1
            }
            let target = baseIndex + steps
            guard target >= 0 && target < frameTimesMS.count else { return nil }
            return frameTimesMS[target]
        }
    }

    func nearestFrameMS(to targetMS: Int64, maxDistanceMS: Int64 = 40) -> Int64? {
        guard !frameTimesMS.isEmpty else { return nil }
        var best: Int64?
        var bestDist = maxDistanceMS + 1
        for ts in frameTimesMS {
            let d = abs(ts - targetMS)
            if d < bestDist {
                bestDist = d
                best = ts
            }
        }
        return best
    }
}

// MARK: - Frame-Position Window Cache (Independent of Filmstrip, 18s Exact Windows)

struct StudioFramePositionCache: Equatable, Sendable {
    private(set) var windowStartMS: Int64 = 0
    private(set) var windowEndMS: Int64 = 0
    private(set) var frameTimesMS: [Int64] = []

    static let empty = StudioFramePositionCache()

    var isEmpty: Bool { frameTimesMS.isEmpty }

    mutating func clear() {
        windowStartMS = 0
        windowEndMS = 0
        frameTimesMS = []
    }

    /// Updates cache with an exhaustive `[windowStartMS, windowEndMS]` window from `frame-position`.
    /// Merges seamlessly when overlapping/touching the previous window (capped to avoid unbounded growth).
    mutating func update(windowStartMS newStart: Int64, windowEndMS newEnd: Int64, frameTimesMS newFrames: [Int64]) {
        guard newEnd >= newStart, !newFrames.isEmpty else { return }
        let sortedNew = Self.sortedUnique(newFrames)

        if !frameTimesMS.isEmpty && newStart <= windowEndMS + 1 && newEnd >= windowStartMS - 1 {
            let mergedStart = min(windowStartMS, newStart)
            let mergedEnd = max(windowEndMS, newEnd)
            let mergedFrames = Self.sortedUnique(frameTimesMS + sortedNew)
            if mergedFrames.count <= 3000 {
                windowStartMS = mergedStart
                windowEndMS = mergedEnd
                frameTimesMS = mergedFrames
                return
            }
        }

        windowStartMS = newStart
        windowEndMS = newEnd
        frameTimesMS = sortedNew
    }

    func stepFrame(from currentMS: Int64, steps: Int, toleranceMS: Int64 = 2) -> Int64? {
        guard !frameTimesMS.isEmpty else { return nil }
        let catalog = StudioExactFrameCatalog(
            windowStartMS: windowStartMS,
            windowEndMS: windowEndMS,
            frameTimesMS: frameTimesMS,
            isExhaustive: true
        )
        return catalog.stepFrame(from: currentMS, steps: steps, toleranceMS: toleranceMS)
    }

    /// True when stepping in `direction` approaches the edge of the cached window and more video remains.
    func needsPrefetch(atMS ms: Int64, direction: Int, durationMS: Int64, marginMS: Int64 = 2_500) -> Bool {
        guard !frameTimesMS.isEmpty, durationMS > 0 else { return false }
        if direction > 0 {
            return windowEndMS < durationMS && (windowEndMS - ms) <= marginMS
        } else if direction < 0 {
            return windowStartMS > 0 && (ms - windowStartMS) <= marginMS
        }
        return false
    }

    private static func sortedUnique(_ values: [Int64]) -> [Int64] {
        let sorted = values.sorted()
        var unique: [Int64] = []
        unique.reserveCapacity(sorted.count)
        for v in sorted where unique.last != v {
            unique.append(v)
        }
        return unique
    }
}

// MARK: - Keyboard Shortcut Resolver (Item 1: Ignore .numericPad, .function, .capsLock)

struct StudioKeyModifiers: OptionSet, Equatable, Sendable {
    let rawValue: UInt

    static let command = StudioKeyModifiers(rawValue: 1 << 0)
    static let option  = StudioKeyModifiers(rawValue: 1 << 1)
    static let control = StudioKeyModifiers(rawValue: 1 << 2)
    static let shift   = StudioKeyModifiers(rawValue: 1 << 3)
}

enum StudioShortcutAction: Equatable, Sendable {
    case undo
    case redo
    case escape
    case togglePlay
    case arrowLeft
    case arrowRight
    case arrowUp
    case arrowDown
}

enum StudioKeyShortcutResolver {
    static func resolve(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifiers: StudioKeyModifiers
    ) -> StudioShortcutAction? {
        let lower = charactersIgnoringModifiers?.lowercased()
        if modifiers == .command && lower == "z" {
            return .undo
        }
        if modifiers == [.command, .shift] && lower == "z" {
            return .redo
        }
        guard modifiers.isEmpty else { return nil }
        switch keyCode {
        case 53: return .escape
        case 49: return .togglePlay
        case 123: return .arrowLeft
        case 124: return .arrowRight
        case 126: return .arrowUp
        case 125: return .arrowDown
        default: return nil
        }
    }
}

// MARK: - Frame Step Queue (Item 3: Clear Only Auto-Repeat Steps on KeyUp, Never Drop Discrete Taps)

struct StudioFrameStepQueue: Equatable, Sendable {
    private(set) var discreteSteps: Int = 0
    private(set) var repeatSteps: Int = 0

    var totalPendingSteps: Int { discreteSteps + repeatSteps }
    var isEmpty: Bool { discreteSteps == 0 && repeatSteps == 0 }

    mutating func enqueue(direction: Int, isRepeat: Bool) {
        guard direction != 0 else { return }
        let step = direction > 0 ? 1 : -1
        if isRepeat {
            if repeatSteps != 0 && (repeatSteps > 0) != (step > 0) {
                repeatSteps = 0
            }
            repeatSteps += step
        } else {
            if repeatSteps != 0 && (repeatSteps > 0) != (step > 0) {
                repeatSteps = 0
            }
            discreteSteps += step
        }
    }

    /// On keyUp, discard only unexecuted auto-repeat steps; discrete taps always finish.
    mutating func clearRepeatStepsOnKeyUp() {
        repeatSteps = 0
    }

    mutating func clearAll() {
        discreteSteps = 0
        repeatSteps = 0
    }

    /// Consumes up to `maxSteps` toward `totalPendingSteps`, draining discrete steps before repeat steps.
    @discardableResult
    mutating func consume(maxSteps: Int) -> Int {
        guard maxSteps > 0 else { return 0 }
        // Reconcile opposite-sign pending counts first so totalPendingSteps and buckets stay aligned
        if discreteSteps != 0 && repeatSteps != 0 && (discreteSteps > 0) != (repeatSteps > 0) {
            let net = discreteSteps + repeatSteps
            if abs(discreteSteps) >= abs(repeatSteps) {
                discreteSteps = net
                repeatSteps = 0
            } else {
                discreteSteps = 0
                repeatSteps = net
            }
        }
        guard totalPendingSteps != 0 else { return 0 }
        let dir = totalPendingSteps > 0 ? 1 : -1
        var remaining = min(maxSteps, abs(totalPendingSteps))
        var consumed = 0

        if discreteSteps != 0 && (discreteSteps > 0) == (dir > 0) {
            let take = min(remaining, abs(discreteSteps))
            discreteSteps -= dir * take
            remaining -= take
            consumed += dir * take
        }
        if remaining > 0 && repeatSteps != 0 && (repeatSteps > 0) == (dir > 0) {
            let take = min(remaining, abs(repeatSteps))
            repeatSteps -= dir * take
            remaining -= take
            consumed += dir * take
        }
        return consumed
    }
}

// MARK: - Edit-Version Serial Save State Machine (Pure, Network-Independent)

struct StudioSaveFailure: Equatable, Sendable {
    let message: String
    let isConflict: Bool
}

/// Coordinates single-channel serial PUT saves using a monotonic `editVersion`.
/// Guarantees edits made while a PUT is in flight are never cleared when that PUT finishes.
struct StudioSaveCoordinatorState: Equatable, Sendable {
    private(set) var editVersion: UInt64 = 0
    private(set) var savedVersion: UInt64 = 0
    private(set) var inFlightVersion: UInt64? = nil
    private(set) var isSuspended: Bool = false
    private(set) var lastFailure: StudioSaveFailure? = nil

    var hasUnsavedEdits: Bool { editVersion > savedVersion }
    var isSaving: Bool { inFlightVersion != nil }
    var needsSave: Bool { hasUnsavedEdits && inFlightVersion == nil && !isSuspended }
    var canCloseWithoutPrompt: Bool { !hasUnsavedEdits && inFlightVersion == nil && lastFailure == nil }

    mutating func resetClean() {
        editVersion = 0
        savedVersion = 0
        inFlightVersion = nil
        isSuspended = false
        lastFailure = nil
    }

    @discardableResult
    mutating func markEdited() -> UInt64 {
        editVersion += 1
        lastFailure = nil
        return editVersion
    }

    mutating func suspendAutoSave() {
        isSuspended = true
    }

    /// Resumes auto-save and returns true if unsaved edits now need to be flushed.
    @discardableResult
    mutating func resumeAutoSave() -> Bool {
        isSuspended = false
        return needsSave
    }

    /// Claims the single in-flight save slot and snapshots the current `editVersion`.
    /// Returns nil if another save is already in flight or nothing needs saving.
    mutating func beginSave(forceEvenIfClean: Bool = false) -> UInt64? {
        guard inFlightVersion == nil else { return nil }
        guard forceEvenIfClean || hasUnsavedEdits else { return nil }
        lastFailure = nil
        let version = editVersion
        inFlightVersion = version
        return version
    }

    /// Marks the in-flight save of `sentVersion` as succeeded.
    /// Returns `true` if newer edits arrived during the PUT (`editVersion > savedVersion`) and another save is needed.
    @discardableResult
    mutating func completeSaveSuccess(sentVersion: UInt64) -> Bool {
        guard inFlightVersion == sentVersion else { return hasUnsavedEdits }
        savedVersion = max(savedVersion, sentVersion)
        inFlightVersion = nil
        return hasUnsavedEdits
    }

    /// Marks the in-flight save as failed. Does NOT advance `savedVersion` so edits remain dirty.
    mutating func completeSaveFailure(sentVersion: UInt64, message: String, isConflict: Bool) {
        guard inFlightVersion == sentVersion else { return }
        inFlightVersion = nil
        lastFailure = StudioSaveFailure(message: message, isConflict: isConflict)
    }

    /// Releases the in-flight slot if cancelled without mutating `savedVersion`.
    mutating func completeSaveCancelled(sentVersion: UInt64) {
        guard inFlightVersion == sentVersion else { return }
        inFlightVersion = nil
    }
}

// MARK: - Time Formatting (Always Clock or Milliseconds; Never Fabricated Frame Numbers)

enum StudioTimeFormatting {
    static func formatClock(ms: Int64) -> String {
        let clamped = max(0, ms)
        let totalSec = clamped / 1000
        let hours = totalSec / 3600
        let minutes = (totalSec % 3600) / 60
        let seconds = totalSec % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func formatMilliseconds(ms: Int64) -> String {
        let clamped = max(0, ms)
        let millis = clamped % 1000
        return String(format: "%@.%03d", formatClock(ms: clamped), Int(millis))
    }
}

// MARK: - Media Spec Formatting (Unlocalized Pixel Dimensions & Human-Readable Frame Rate)

enum StudioSpecFormatting {
    /// Formats pixel dimensions without locale thousands separators (e.g. "1280 × 720", never "1,280 × 720").
    static func resolution(width: Int, height: Int) -> String {
        "\(String(width)) × \(String(height))"
    }

    /// Formats a raw ffprobe frame-rate string such as "25/1", "30000/1001", or "29.97" into
    /// a readable Chinese label like "25 帧/秒" or "29.97 帧/秒". Returns nil for empty or invalid values.
    static func frameRate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let value: Double
        if let slash = trimmed.firstIndex(of: "/") {
            let numStr = trimmed[..<slash].trimmingCharacters(in: .whitespaces)
            let denStr = trimmed[trimmed.index(after: slash)...].trimmingCharacters(in: .whitespaces)
            guard let num = Double(numStr), let den = Double(denStr), den > 0, num > 0 else {
                return nil
            }
            value = num / den
        } else {
            guard let parsed = Double(trimmed), parsed > 0 else { return nil }
            value = parsed
        }
        guard value.isFinite && value > 0 else { return nil }

        let rounded = value.rounded()
        if abs(value - rounded) < 0.005 {
            return "\(String(Int(rounded))) 帧/秒"
        }
        var formatted = String(format: "%.2f", value)
        while formatted.contains(".") && (formatted.last == "0" || formatted.last == ".") {
            let ch = formatted.removeLast()
            if ch == "." { break }
        }
        return "\(formatted) 帧/秒"
    }

    /// Combines resolution and optional formatted frame rate (e.g. "1280 × 720 · 25 帧/秒").
    static func resolutionAndFrameRate(width: Int, height: Int, frameRate rawFPS: String) -> String {
        let res = resolution(width: width, height: height)
        if let fps = frameRate(rawFPS) {
            return "\(res) · \(fps)"
        }
        return res
    }
}

// MARK: - Shared libmpv EDL URI Builder

struct StudioMPVEDLSegment: Equatable, Hashable, Sendable {
    let target: String
    let startMS: Int64
    let durationMS: Int64
}

enum StudioMPVEDLBuilder {
    /// Formats milliseconds as locale-independent seconds (e.g. 0 -> "0", 1500 -> "1.5", 3102 -> "3.102").
    static func formatSeconds(milliseconds ms: Int64) -> String {
        let clamped = max(0, ms)
        let whole = clamped / 1000
        let rem = clamped % 1000
        if rem == 0 {
            return String(whole)
        }
        var frac = String(format: "%03lld", rem)
        while frac.last == "0" {
            frac.removeLast()
        }
        return "\(whole).\(frac)"
    }

    /// Builds a libmpv `edl://` URI using exact UTF-8 byte lengths so targets containing
    /// commas, semicolons, spaces, CJK characters, or emoji are parsed unambiguously.
    static func buildURL(segments: [StudioMPVEDLSegment]) -> String? {
        guard !segments.isEmpty else { return nil }
        var parts: [String] = []
        parts.reserveCapacity(segments.count)
        for seg in segments {
            guard !seg.target.isEmpty, seg.durationMS > 0 else { return nil }
            let byteCount = seg.target.utf8.count
            let startStr = formatSeconds(milliseconds: seg.startMS)
            let durStr = formatSeconds(milliseconds: seg.durationMS)
            parts.append("%\(byteCount)%\(seg.target),\(startStr),\(durStr)")
        }
        return "edl://" + parts.joined(separator: ";")
    }
}

// MARK: - Timeline Viewport (Zoom & Pan)

struct StudioTimelineViewport: Equatable, Sendable {
    var durationMS: Int64
    var visibleStartMS: Int64
    var visibleEndMS: Int64
    var minSpanMS: Int64

    init(durationMS: Int64, minSpanMS: Int64 = 500) {
        let dur = max(1, durationMS)
        self.durationMS = dur
        self.minSpanMS = max(1, min(dur, minSpanMS))
        self.visibleStartMS = 0
        self.visibleEndMS = dur
    }

    var visibleSpanMS: Int64 { max(1, visibleEndMS - visibleStartMS) }
    var isZoomedIn: Bool { visibleSpanMS < durationMS }

    /// Normalized zoom level in [0, 1]: 0 = full duration, 1 = max zoom (minSpanMS).
    var zoomLevel: Double {
        guard durationMS > minSpanMS else { return 0 }
        let ratio = Double(visibleSpanMS) / Double(durationMS)
        let minRatio = Double(minSpanMS) / Double(durationMS)
        let level = log(max(minRatio, min(1.0, ratio))) / log(minRatio)
        return max(0, min(1, level))
    }

    func spanMS(forZoomLevel level: Double) -> Int64 {
        let clamped = max(0, min(1, level))
        guard durationMS > minSpanMS else { return durationMS }
        let span = Double(durationMS) * pow(Double(minSpanMS) / Double(durationMS), clamped)
        return max(minSpanMS, min(durationMS, Int64(span.rounded())))
    }

    mutating func zoom(aroundAnchorMS anchorMS: Int64, newSpanMS: Int64, anchorFraction: Double = 0.5) {
        let clampedSpan = max(minSpanMS, min(durationMS, newSpanMS))
        let frac = max(0, min(1, anchorFraction))
        let rawStart = Double(anchorMS) - Double(clampedSpan) * frac
        let clampedStart = max(0, min(durationMS - clampedSpan, Int64(rawStart.rounded())))
        visibleStartMS = clampedStart
        visibleEndMS = clampedStart + clampedSpan
    }

    mutating func setZoomLevel(_ level: Double, anchorMS: Int64, anchorFraction: Double = 0.5) {
        zoom(aroundAnchorMS: anchorMS, newSpanMS: spanMS(forZoomLevel: level), anchorFraction: anchorFraction)
    }

    mutating func pan(byDeltaMS deltaMS: Int64) {
        let span = visibleSpanMS
        let nextStart = max(0, min(durationMS - span, visibleStartMS + deltaMS))
        visibleStartMS = nextStart
        visibleEndMS = nextStart + span
    }

    mutating func pan(toCenterMS centerMS: Int64) {
        let span = visibleSpanMS
        let nextStart = max(0, min(durationMS - span, centerMS - span / 2))
        visibleStartMS = nextStart
        visibleEndMS = nextStart + span
    }

    mutating func zoomToFitAll() {
        visibleStartMS = 0
        visibleEndMS = durationMS
    }

    mutating func zoomToTime(_ centerMS: Int64, spanMS: Int64) {
        zoom(aroundAnchorMS: centerMS, newSpanMS: spanMS, anchorFraction: 0.5)
    }

    func normalizedX(forMS ms: Int64) -> Double {
        Double(ms - visibleStartMS) / Double(visibleSpanMS)
    }

    func timeMS(forNormalizedX x: Double) -> Int64 {
        let clamped = max(0, min(1, x))
        let ms = Double(visibleStartMS) + clamped * Double(visibleSpanMS)
        return max(0, min(durationMS, Int64(ms.rounded())))
    }
}

// MARK: - Drag Gesture Commit Transaction (Pure, Consistent Across Model / Undo / Save)

enum StudioDragCommitOutcome: Equatable, Sendable {
    /// Final model state differs from pre-drag snapshot: initial snapshot pushed to undo stack; caller marks edited & saves.
    case committedChange
    /// Final model state equals pre-drag snapshot (no move OR dragged out and returned to original): undo & save untouched.
    case unchanged
}

struct StudioDragTransaction: Equatable, Sendable {
    let initialSnapshot: StudioEditSnapshot
    private(set) var didMutateDuringDrag: Bool = false

    init(initialSnapshot: StudioEditSnapshot) {
        self.initialSnapshot = initialSnapshot
    }

    mutating func observeCurrent(_ current: StudioEditSnapshot) {
        if current.cropRect != initialSnapshot.cropRect ||
            current.aspectRatio != initialSnapshot.aspectRatio ||
            current.removeRanges != initialSnapshot.removeRanges {
            didMutateDuringDrag = true
        }
    }

    /// Commits or cancels the drag transaction based strictly on whether final model state changed.
    func finish(model: inout StudioTimelineModel) -> StudioDragCommitOutcome {
        let current = model.currentSnapshot
        if current.cropRect == initialSnapshot.cropRect &&
            current.aspectRatio == initialSnapshot.aspectRatio &&
            current.removeRanges == initialSnapshot.removeRanges {
            // Restore exact metadata (hasModifiedTime / legacyKeepRange) if dragged out and back to original
            model.restoreSnapshotWithoutUndo(initialSnapshot)
            return .unchanged
        }
        model.pushUndoSnapshot(initialSnapshot)
        return .committedChange
    }
}

// MARK: - Undo Snapshot & Timeline Model

struct StudioEditSnapshot: Equatable, Sendable {
    var cropRect: StudioCropRect
    var aspectRatio: StudioCropAspectRatio
    var removeRanges: [StudioTimeRange]
    var hasModifiedTime: Bool
    var legacyKeepRange: StudioTimeRange?
}

struct StudioTimelineModel: Equatable, Sendable {
    let durationMS: Int64
    let displayWidth: Int
    let displayHeight: Int
    let frameRate: Double

    var cropRect: StudioCropRect
    var aspectRatio: StudioCropAspectRatio
    var removeRanges: [StudioTimeRange]
    /// Preserves legacy `range` untouched until user modifies time.
    var legacyKeepRange: StudioTimeRange?
    var hasModifiedTime: Bool
    /// User's chosen publish policy for crop-only exports (`replace_full` default for new drafts).
    /// Adding/removing cuts never overwrites this preference.
    var preferredCropPublishPolicy: String
    var viewport: StudioTimelineViewport

    private(set) var undoStack: [StudioEditSnapshot] = []
    private(set) var redoStack: [StudioEditSnapshot] = []
    private let maxHistory: Int = 100

    init(
        durationMS: Int64,
        displayWidth: Int,
        displayHeight: Int,
        frameRate: Double = 24.0,
        initialCropRect: StudioCropRect? = nil,
        initialRemoveRanges: [StudioTimeRange]? = nil,
        legacyKeepRange: StudioTimeRange? = nil,
        preferredCropPublishPolicy: String = "replace_full",
        minZoomSpanMS: Int64? = nil
    ) {
        let safeDur = max(1, durationMS)
        let evenW = max(2, displayWidth & ~1)
        let evenH = max(2, displayHeight & ~1)
        let safeFPS = Self.clampFrameRate(frameRate)
        self.durationMS = safeDur
        self.displayWidth = evenW
        self.displayHeight = evenH
        self.frameRate = safeFPS

        let fallbackCrop = StudioCropRect.fullFrame(width: evenW, height: evenH)
        if let rect = initialCropRect {
            self.cropRect = Self.clampAndSnapRect(rect, displayWidth: evenW, displayHeight: evenH, minSize: 2)
        } else {
            self.cropRect = fallbackCrop
        }
        self.aspectRatio = .free

        if let legacy = legacyKeepRange, legacy.isValid {
            self.legacyKeepRange = legacy
            self.removeRanges = Self.removeRangesFromLegacyKeepRange(
                startMS: legacy.startMS,
                endMS: legacy.endMS,
                durationMS: safeDur
            )
            self.hasModifiedTime = false
        } else {
            self.legacyKeepRange = nil
            self.removeRanges = Self.normalizeRemoveRanges(initialRemoveRanges ?? [], durationMS: safeDur)
            self.hasModifiedTime = !(self.removeRanges.isEmpty)
        }

        self.preferredCropPublishPolicy = (preferredCropPublishPolicy == "save_copy") ? "save_copy" : "replace_full"
        let resolvedMinSpan = minZoomSpanMS ?? Self.minZoomSpanMS(fps: safeFPS, durationMS: safeDur)
        self.viewport = StudioTimelineViewport(durationMS: safeDur, minSpanMS: resolvedMinSpan)
    }

    var isFullFrame: Bool {
        cropRect.isFullFrame(displayWidth: displayWidth, displayHeight: displayHeight)
    }

    var hasTimeCuts: Bool {
        !removeRanges.isEmpty
    }

    /// True if there is any actual crop or time cut to export.
    var hasExportableEdits: Bool {
        !isFullFrame || hasTimeCuts
    }

    var canReplaceOriginal: Bool {
        !isFullFrame && !hasTimeCuts
    }

    /// Effective policy shown/executed in Export UI.
    var effectivePublishPolicy: String {
        canReplaceOriginal ? preferredCropPublishPolicy : "save_copy"
    }

    /// Policy persisted in draft recipe (retains user's crop preference even while temporary cuts exist).
    var recipePublishPolicyToPersist: String {
        preferredCropPublishPolicy
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var keptRanges: [StudioTimeRange] {
        Self.keptRanges(durationMS: durationMS, removeRanges: removeRanges)
    }

    var keptDurationMS: Int64 {
        keptRanges.reduce(0) { $0 + $1.durationMS }
    }

    var isAllRemoved: Bool {
        keptDurationMS <= 0
    }

    var currentSnapshot: StudioEditSnapshot {
        StudioEditSnapshot(
            cropRect: cropRect,
            aspectRatio: aspectRatio,
            removeRanges: removeRanges,
            hasModifiedTime: hasModifiedTime,
            legacyKeepRange: legacyKeepRange
        )
    }

    // MARK: - Adapt When Source File Changes

    /// Adapts current edits to a changed source file's dimensions and duration.
    /// Resets crop to full frame only if the existing crop no longer fits; clamps remove ranges to new duration.
    func adaptedToNewSource(
        displayWidth newW: Int,
        displayHeight newH: Int,
        durationMS newDur: Int64,
        frameRate newFPS: Double? = nil
    ) -> StudioTimelineModel {
        let evenW = max(2, newW & ~1)
        let evenH = max(2, newH & ~1)
        let safeDur = max(1, newDur)
        let fps = newFPS ?? frameRate

        let adaptedRect: StudioCropRect
        if cropRect.fitsWithin(displayWidth: evenW, displayHeight: evenH) {
            adaptedRect = cropRect
        } else {
            adaptedRect = StudioCropRect.fullFrame(width: evenW, height: evenH)
        }

        let adaptedCuts = Self.normalizeRemoveRanges(removeRanges, durationMS: safeDur)
        var next = StudioTimelineModel(
            durationMS: safeDur,
            displayWidth: evenW,
            displayHeight: evenH,
            frameRate: fps,
            initialCropRect: adaptedRect,
            initialRemoveRanges: adaptedCuts,
            legacyKeepRange: nil,
            preferredCropPublishPolicy: preferredCropPublishPolicy
        )
        next.hasModifiedTime = hasModifiedTime || !adaptedCuts.isEmpty
        return next
    }

    // MARK: - Undo / Redo

    mutating func pushUndoSnapshot() {
        pushUndoSnapshot(currentSnapshot)
    }

    mutating func pushUndoSnapshot(_ snapshot: StudioEditSnapshot) {
        if undoStack.last == snapshot { return }
        undoStack.append(snapshot)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(currentSnapshot)
        applySnapshot(previous)
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(currentSnapshot)
        applySnapshot(next)
        return true
    }

    mutating func restoreSnapshotWithoutUndo(_ snap: StudioEditSnapshot) {
        applySnapshot(snap)
    }

    private mutating func applySnapshot(_ snap: StudioEditSnapshot) {
        cropRect = snap.cropRect
        aspectRatio = snap.aspectRatio
        removeRanges = snap.removeRanges
        hasModifiedTime = snap.hasModifiedTime
        legacyKeepRange = snap.legacyKeepRange
    }

    // MARK: - Remove Ranges Operations

    static func normalizeRemoveRanges(_ ranges: [StudioTimeRange], durationMS: Int64) -> [StudioTimeRange] {
        guard durationMS > 0 else { return [] }
        let valid = ranges.compactMap { range -> StudioTimeRange? in
            let s = max(0, min(durationMS, range.startMS))
            let e = max(0, min(durationMS, range.endMS))
            guard e > s else { return nil }
            return StudioTimeRange(startMS: s, endMS: e)
        }.sorted { lhs, rhs in
            if lhs.startMS != rhs.startMS { return lhs.startMS < rhs.startMS }
            return lhs.endMS < rhs.endMS
        }

        var merged: [StudioTimeRange] = []
        for r in valid {
            if let last = merged.last, r.startMS <= last.endMS {
                merged[merged.count - 1].endMS = max(last.endMS, r.endMS)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    static func removeRangesFromLegacyKeepRange(
        startMS: Int64,
        endMS: Int64,
        durationMS: Int64
    ) -> [StudioTimeRange] {
        guard durationMS > 0 else { return [] }
        let s = max(0, min(durationMS, startMS))
        let e = max(0, min(durationMS, endMS))
        guard e > s else { return [] }
        var result: [StudioTimeRange] = []
        if s > 0 {
            result.append(StudioTimeRange(startMS: 0, endMS: s))
        }
        if e < durationMS {
            result.append(StudioTimeRange(startMS: e, endMS: durationMS))
        }
        return result
    }

    static func keptRanges(durationMS: Int64, removeRanges: [StudioTimeRange]) -> [StudioTimeRange] {
        guard durationMS > 0 else { return [] }
        let normalized = normalizeRemoveRanges(removeRanges, durationMS: durationMS)
        var kept: [StudioTimeRange] = []
        var cursor: Int64 = 0
        for cut in normalized {
            if cut.startMS > cursor {
                kept.append(StudioTimeRange(startMS: cursor, endMS: cut.startMS))
            }
            cursor = max(cursor, cut.endMS)
        }
        if cursor < durationMS {
            kept.append(StudioTimeRange(startMS: cursor, endMS: durationMS))
        }
        return kept
    }

    /// If `currentMS` lies inside any removed segment `[startMS, endMS)`, returns `endMS` to skip to.
    func playbackSkipTarget(currentMS: Int64) -> Int64? {
        for cut in removeRanges {
            if currentMS >= cut.startMS && currentMS < cut.endMS {
                return cut.endMS
            }
        }
        return nil
    }

    mutating func addRemoveRange(startMS: Int64, endMS: Int64, recordUndo: Bool = true) {
        let s = max(0, min(durationMS, min(startMS, endMS)))
        let e = max(0, min(durationMS, max(startMS, endMS)))
        guard e > s else { return }
        if recordUndo { pushUndoSnapshot() }
        var next = removeRanges
        next.append(StudioTimeRange(startMS: s, endMS: e))
        removeRanges = Self.normalizeRemoveRanges(next, durationMS: durationMS)
        hasModifiedTime = true
        legacyKeepRange = nil
    }

    mutating func restoreRemoveRange(at index: Int, recordUndo: Bool = true) {
        guard removeRanges.indices.contains(index) else { return }
        if recordUndo { pushUndoSnapshot() }
        removeRanges.remove(at: index)
        hasModifiedTime = true
        legacyKeepRange = nil
    }

    mutating func keepOnly(startMS: Int64, endMS: Int64, recordUndo: Bool = true) {
        let s = max(0, min(durationMS, min(startMS, endMS)))
        let e = max(0, min(durationMS, max(startMS, endMS)))
        guard e > s else { return }
        if recordUndo { pushUndoSnapshot() }
        removeRanges = Self.removeRangesFromLegacyKeepRange(startMS: s, endMS: e, durationMS: durationMS)
        hasModifiedTime = true
        legacyKeepRange = nil
    }

    /// Moves a single cut edge while clamping against the opposite edge and neighboring cuts.
    @discardableResult
    mutating func moveCutEdge(
        cutIndex: Int,
        isEnd: Bool,
        toMS: Int64,
        minCutDurationMS: Int64 = 1,
        recordUndo: Bool = false
    ) -> Int64? {
        guard removeRanges.indices.contains(cutIndex) else { return nil }
        let minSpan = max(1, minCutDurationMS)
        let prevEnd = cutIndex > 0 ? removeRanges[cutIndex - 1].endMS : 0
        let nextStart = cutIndex + 1 < removeRanges.count ? removeRanges[cutIndex + 1].startMS : durationMS

        var cut = removeRanges[cutIndex]
        if isEnd {
            let lower = min(nextStart, cut.startMS + minSpan)
            let clamped = max(lower, min(nextStart, toMS))
            cut.endMS = clamped
        } else {
            let upper = max(prevEnd, cut.endMS - minSpan)
            let clamped = max(prevEnd, min(upper, toMS))
            cut.startMS = clamped
        }
        if cut != removeRanges[cutIndex] {
            if recordUndo { pushUndoSnapshot() }
            removeRanges[cutIndex] = cut
            hasModifiedTime = true
            legacyKeepRange = nil
        }
        return isEnd ? cut.endMS : cut.startMS
    }

    /// Finalizes edge edits by merging any cuts that became touching/overlapping.
    mutating func normalizeCutsAfterEdit() {
        removeRanges = Self.normalizeRemoveRanges(removeRanges, durationMS: durationMS)
    }

    /// Matches backend `editEstimatePlan` (`services/video_edit_plan.go`):
    /// duration × bitrate (clamped to 2–80 Mbps) + AAC audio bitrate, with NO crop area scaling.
    static func estimatedOutputBytes(
        sourceSize: Int64,
        durationMS: Int64,
        keptDurationMS: Int64,
        videoBitRate: Int64,
        audioChannels: [Int],
        mode: String
    ) -> Int64 {
        guard durationMS > 0, keptDurationMS > 0 else { return 0 }
        let oneMB: Int64 = 1 << 20
        if mode == "fast" {
            guard sourceSize > 0 else { return 0 }
            let bytes = Double(sourceSize) * Double(keptDurationMS) / Double(durationMS)
            return Int64(bytes) + oneMB
        }
        var effectiveVideoBitRate = videoBitRate
        if effectiveVideoBitRate <= 0 && sourceSize > 0 {
            effectiveVideoBitRate = sourceSize * 8 * 1000 / durationMS
        }
        guard effectiveVideoBitRate > 0 else { return 0 }
        let minBitRate: Int64 = 2_000_000
        let maxBitRate: Int64 = 80_000_000
        let clampedVideoBitRate = min(max(effectiveVideoBitRate, minBitRate), maxBitRate)

        let audioBits: Double = audioChannels.reduce(0.0) { acc, channels in
            let rate = max(96_000, min(512_000, 64_000 * channels))
            return acc + Double(rate)
        }
        let seconds = Double(keptDurationMS) / 1000.0
        let videoBytes = Double(clampedVideoBitRate) / 8.0 * seconds
        return Int64((videoBytes + audioBits / 8.0 * seconds) * 1.05) + oneMB
    }

    // MARK: - Zoom Span, Filmstrip Tile Count, Placement & Edge Auto-Pan

    static func clampFrameRate(_ fps: Double) -> Double {
        guard fps.isFinite, fps > 0 else { return 24.0 }
        return max(1.0, min(240.0, fps))
    }

    /// Finest zoom window: ~14 frames based on source frame rate (supports high-FPS 1-tile-per-frame).
    static func minZoomSpanMS(fps: Double, durationMS: Int64, targetFrames: Int = 14) -> Int64 {
        let dur = max(1, durationMS)
        let safeFPS = clampFrameRate(fps)
        let frames = max(1, targetFrames)
        let span = Int64((Double(frames) / safeFPS * 1000.0).rounded())
        return max(1, min(dur, span))
    }

    /// Clamps `at_ms` sent to `POST /frame-position` to `[0, max(0, durationMS - 1)]`
    /// so requesting from EOF (`currentMS == durationMS`) does not return `frame_invalid`.
    static func clampedFramePositionRequestMS(_ ms: Int64, durationMS: Int64) -> Int64 {
        let upper = max(0, durationMS - 1)
        return max(0, min(upper, ms))
    }

    /// Computes filmstrip request tile count (1..40) from window frame count and track width.
    static func filmstripTileCount(
        visibleSpanMS: Int64,
        fps: Double,
        trackWidthPt: Double,
        tileHeightPt: Double = 66,
        displayAspectRatio: Double = 16.0 / 9.0
    ) -> Int {
        let safeFPS = clampFrameRate(fps)
        let framesInWindow = max(1, Int((Double(max(1, visibleSpanMS)) / 1000.0 * safeFPS).rounded()))
        if framesInWindow <= 40 {
            return max(1, min(40, framesInWindow))
        }
        let clampedAspect = max(0.5, min(2.4, displayAspectRatio))
        let nominalTileW = max(44.0, tileHeightPt * clampedAspect * 0.75)
        let slots = Int(ceil(max(1.0, trackWidthPt) / nominalTileW))
        return max(6, min(40, slots))
    }

    /// Places a filmstrip covering `[stripStartMS, stripEndMS]` inside `viewport` without stretching it across uncovered regions.
    static func filmstripCoverageBox(
        stripStartMS: Int64,
        stripEndMS: Int64,
        viewport: StudioTimelineViewport,
        trackWidth: Double
    ) -> (x: Double, width: Double)? {
        guard stripEndMS > stripStartMS, trackWidth > 0 else { return nil }
        guard stripEndMS > viewport.visibleStartMS && stripStartMS < viewport.visibleEndMS else { return nil }
        let x1 = viewport.normalizedX(forMS: stripStartMS) * trackWidth
        let x2 = viewport.normalizedX(forMS: stripEndMS) * trackWidth
        let w = x2 - x1
        guard w > 0.5 else { return nil }
        return (x: x1, width: w)
    }

    /// Places each frame of an `exact == true` filmstrip at its real timestamp `[atMS, nextMS)` (aligned for VFR too).
    static func exactFilmstripTilePlacements(
        frameTimesMS: [Int64],
        stripEndMS: Int64,
        viewport: StudioTimelineViewport,
        trackWidth: Double
    ) -> [StudioFilmstripTilePlacement] {
        guard !frameTimesMS.isEmpty, trackWidth > 0 else { return [] }
        var placements: [StudioFilmstripTilePlacement] = []
        placements.reserveCapacity(frameTimesMS.count)
        for i in 0..<frameTimesMS.count {
            let startMS = frameTimesMS[i]
            let endMS: Int64
            if i + 1 < frameTimesMS.count {
                endMS = max(startMS + 1, frameTimesMS[i + 1])
            } else {
                let fallbackStep: Int64 = i > 0 ? max(1, frameTimesMS[i] - frameTimesMS[i - 1]) : 42
                endMS = max(startMS + 1, max(stripEndMS, startMS + fallbackStep))
            }
            if endMS <= viewport.visibleStartMS || startMS >= viewport.visibleEndMS {
                continue
            }
            let x1 = viewport.normalizedX(forMS: startMS) * trackWidth
            let x2 = viewport.normalizedX(forMS: endMS) * trackWidth
            let w = max(1.0, x2 - x1)
            placements.append(StudioFilmstripTilePlacement(tileIndex: i, x: x1, width: w))
        }
        return placements
    }

    /// Computes viewport auto-pan delta (ms) when dragging near or beyond the left/right edges of the track.
    static func edgeAutoPanDeltaMS(
        pointerX: Double,
        trackWidth: Double,
        visibleSpanMS: Int64,
        edgeZonePt: Double = 36,
        dtSeconds: Double = 0.033
    ) -> Int64 {
        guard trackWidth > 0, visibleSpanMS > 0, edgeZonePt > 0, dtSeconds > 0 else { return 0 }
        let intensity: Double
        let direction: Double
        if pointerX < edgeZonePt {
            direction = -1.0
            intensity = min(3.0, max(0.0, (edgeZonePt - pointerX) / edgeZonePt))
        } else if pointerX > trackWidth - edgeZonePt {
            direction = 1.0
            intensity = min(3.0, max(0.0, (pointerX - (trackWidth - edgeZonePt)) / edgeZonePt))
        } else {
            return 0
        }
        // Up to ~0.75 * visibleSpan per second at intensity 1.0, faster when dragged outside the track
        let screensPerSecond = 0.75 * intensity
        let delta = direction * Double(visibleSpanMS) * screensPerSecond * dtSeconds
        let rounded = Int64(delta.rounded())
        if rounded == 0 && intensity > 0.05 {
            return direction < 0 ? -1 : 1
        }
        return rounded
    }

    // MARK: - Crop Operations (Even Pixels, Bounds, Fixed Aspect Ratio)

    static func snapEven(_ value: Int) -> Int {
        if value >= 0 {
            return ((value + 1) / 2) * 2
        } else {
            return ((value - 1) / 2) * 2
        }
    }

    static func clampAndSnapRect(
        _ rect: StudioCropRect,
        displayWidth: Int,
        displayHeight: Int,
        minSize: Int = 2
    ) -> StudioCropRect {
        let maxW = max(2, displayWidth & ~1)
        let maxH = max(2, displayHeight & ~1)
        let minDim = max(2, snapEven(minSize))

        var w = max(min(minDim, maxW), min(maxW, snapEven(rect.width)))
        var h = max(min(minDim, maxH), min(maxH, snapEven(rect.height)))
        w = min(w, maxW) & ~1
        h = min(h, maxH) & ~1
        let x = max(0, min(maxW - w, snapEven(rect.x))) & ~1
        let y = max(0, min(maxH - h, snapEven(rect.y))) & ~1
        return StudioCropRect(x: x, y: y, width: w, height: h)
    }

    mutating func resetCropToFullFrame(recordUndo: Bool = true) {
        if recordUndo { pushUndoSnapshot() }
        aspectRatio = .free
        cropRect = StudioCropRect.fullFrame(width: displayWidth, height: displayHeight)
    }

    mutating func applyAspectRatio(_ ratio: StudioCropAspectRatio, recordUndo: Bool = true) {
        if recordUndo { pushUndoSnapshot() }
        aspectRatio = ratio
        guard let target = ratio.numericRatio else { return }

        let maxW = displayWidth & ~1
        let maxH = displayHeight & ~1
        cropRect = Self.fitCenteredAspectRect(ratio: target, maxWidth: maxW, maxHeight: maxH)
    }

    static func fitCenteredAspectRect(ratio: Double, maxWidth: Int, maxHeight: Int) -> StudioCropRect {
        let maxW = max(2, maxWidth & ~1)
        let maxH = max(2, maxHeight & ~1)
        var w = Double(maxW)
        var h = w / ratio
        if h > Double(maxH) {
            h = Double(maxH)
            w = h * ratio
        }
        let evenW = max(2, min(maxW, Int(w.rounded(.down)) & ~1))
        let evenH = max(2, min(maxH, Int(h.rounded(.down)) & ~1))
        let x = ((maxW - evenW) / 2) & ~1
        let y = ((maxH - evenH) / 2) & ~1
        return StudioCropRect(x: x, y: y, width: evenW, height: evenH)
    }

    mutating func moveCrop(from base: StudioCropRect, deltaX: Int, deltaY: Int) {
        let maxW = displayWidth & ~1
        let maxH = displayHeight & ~1
        let nx = max(0, min(maxW - base.width, Self.snapEven(base.x + deltaX))) & ~1
        let ny = max(0, min(maxH - base.height, Self.snapEven(base.y + deltaY))) & ~1
        cropRect = StudioCropRect(x: nx, y: ny, width: base.width, height: base.height)
    }

    mutating func resizeCrop(
        from base: StudioCropRect,
        handle: StudioCropHandle,
        deltaX: Int,
        deltaY: Int,
        minSize: Int = 16
    ) {
        let maxW = displayWidth & ~1
        let maxH = displayHeight & ~1
        let minDim = max(2, min(min(maxW, maxH), Self.snapEven(minSize)))

        if let targetRatio = aspectRatio.numericRatio {
            cropRect = Self.resizeWithAspectRatio(
                base: base,
                handle: handle,
                deltaX: deltaX,
                deltaY: deltaY,
                ratio: targetRatio,
                maxW: maxW,
                maxH: maxH,
                minDim: minDim
            )
            return
        }

        var left = base.x
        var right = base.right
        var top = base.y
        var bottom = base.bottom

        if handle.affectsLeft {
            left = max(0, min(right - minDim, Self.snapEven(base.x + deltaX))) & ~1
        }
        if handle.affectsRight {
            right = min(maxW, max(left + minDim, Self.snapEven(base.right + deltaX))) & ~1
        }
        if handle.affectsTop {
            top = max(0, min(bottom - minDim, Self.snapEven(base.y + deltaY))) & ~1
        }
        if handle.affectsBottom {
            bottom = min(maxH, max(top + minDim, Self.snapEven(base.bottom + deltaY))) & ~1
        }

        cropRect = StudioCropRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func resizeWithAspectRatio(
        base: StudioCropRect,
        handle: StudioCropHandle,
        deltaX: Int,
        deltaY: Int,
        ratio: Double,
        maxW: Int,
        maxH: Int,
        minDim: Int
    ) -> StudioCropRect {
        let anchorX: Int
        let anchorY: Int
        let availW: Int
        let availH: Int

        switch handle {
        case .topLeft:
            anchorX = base.right; anchorY = base.bottom
            availW = anchorX; availH = anchorY
        case .topRight:
            anchorX = base.x; anchorY = base.bottom
            availW = maxW - anchorX; availH = anchorY
        case .bottomLeft:
            anchorX = base.right; anchorY = base.y
            availW = anchorX; availH = maxH - anchorY
        case .bottomRight:
            anchorX = base.x; anchorY = base.y
            availW = maxW - anchorX; availH = maxH - anchorY
        case .left:
            anchorX = base.right; anchorY = base.y + base.height / 2
            availW = anchorX; availH = min(anchorY, maxH - anchorY) * 2
        case .right:
            anchorX = base.x; anchorY = base.y + base.height / 2
            availW = maxW - anchorX; availH = min(anchorY, maxH - anchorY) * 2
        case .top:
            anchorX = base.x + base.width / 2; anchorY = base.bottom
            availW = min(anchorX, maxW - anchorX) * 2; availH = anchorY
        case .bottom:
            anchorX = base.x + base.width / 2; anchorY = base.y
            availW = min(anchorX, maxW - anchorX) * 2; availH = maxH - anchorY
        }

        let desiredW: Double
        if handle == .top || handle == .bottom {
            let dh = handle == .top ? -deltaY : deltaY
            let targetH = Double(max(minDim, base.height + dh))
            desiredW = targetH * ratio
        } else if handle == .left || handle == .right {
            let dw = handle == .left ? -deltaX : deltaX
            desiredW = Double(max(minDim, base.width + dw))
        } else {
            let dw = handle.affectsLeft ? -deltaX : deltaX
            let dh = handle.affectsTop ? -deltaY : deltaY
            let candWFromX = Double(max(minDim, base.width + dw))
            let candWFromY = Double(max(minDim, base.height + dh)) * ratio
            desiredW = abs(Double(deltaX)) >= abs(Double(deltaY)) * ratio ? candWFromX : candWFromY
        }

        let maxAllowedW = min(Double(availW), Double(availH) * ratio)
        let minAllowedW = max(Double(minDim), Double(minDim) * ratio)
        let clampedW = max(min(minAllowedW, maxAllowedW), min(maxAllowedW, desiredW))
        let evenW = max(2, min(availW, Int(clampedW.rounded(.down)) & ~1))
        let evenH = max(2, min(availH, Int((Double(evenW) / ratio).rounded(.down)) & ~1))

        let x: Int
        let y: Int
        if handle.affectsLeft {
            x = max(0, anchorX - evenW) & ~1
        } else if handle.affectsRight {
            x = anchorX & ~1
        } else {
            x = max(0, min(maxW - evenW, (anchorX - evenW / 2))) & ~1
        }

        if handle.affectsTop {
            y = max(0, anchorY - evenH) & ~1
        } else if handle.affectsBottom {
            y = anchorY & ~1
        } else {
            y = max(0, min(maxH - evenH, (anchorY - evenH / 2))) & ~1
        }

        return StudioCropRect(x: x, y: y, width: evenW, height: evenH)
    }

    /// Nudges a selected crop edge/corner by `dxSteps * 2` / `dySteps * 2` pixels.
    mutating func nudgeCropEdge(
        handle: StudioCropHandle,
        dxSteps: Int,
        dySteps: Int,
        minSize: Int = 2,
        recordUndo: Bool = true
    ) {
        let base = cropRect
        let maxW = displayWidth & ~1
        let maxH = displayHeight & ~1
        let minDim = max(2, min(min(maxW, maxH), Self.snapEven(minSize)))

        var left = base.x
        var right = base.right
        var top = base.y
        var bottom = base.bottom

        if handle.affectsLeft && dxSteps != 0 {
            left = max(0, min(right - minDim, left + dxSteps * 2)) & ~1
        }
        if handle.affectsRight && dxSteps != 0 {
            right = min(maxW, max(left + minDim, right + dxSteps * 2)) & ~1
        }
        if handle.affectsTop && dySteps != 0 {
            top = max(0, min(bottom - minDim, top + dySteps * 2)) & ~1
        }
        if handle.affectsBottom && dySteps != 0 {
            bottom = min(maxH, max(top + minDim, bottom + dySteps * 2)) & ~1
        }

        let updated = StudioCropRect(x: left, y: top, width: right - left, height: bottom - top)
        if updated != base {
            if recordUndo { pushUndoSnapshot() }
            aspectRatio = .free
            cropRect = updated
        }
    }

    /// Computes exact aspect-fit video rectangle inside a stage container (accounts for letterboxing/pillarboxing).
    static func fittedVideoFrame(
        containerWidth: Double,
        containerHeight: Double,
        displayWidth: Int,
        displayHeight: Int
    ) -> StudioDisplayBox {
        guard containerWidth > 0, containerHeight > 0, displayWidth > 0, displayHeight > 0 else {
            return StudioDisplayBox(x: 0, y: 0, width: max(0, containerWidth), height: max(0, containerHeight))
        }
        let videoAspect = Double(displayWidth) / Double(displayHeight)
        let containerAspect = containerWidth / containerHeight
        if containerAspect > videoAspect {
            let h = containerHeight
            let w = h * videoAspect
            return StudioDisplayBox(x: (containerWidth - w) / 2.0, y: 0, width: w, height: h)
        } else {
            let w = containerWidth
            let h = w / videoAspect
            return StudioDisplayBox(x: 0, y: (containerHeight - h) / 2.0, width: w, height: h)
        }
    }

    /// Pure integer-pixel sampling plan for the magnified loupe.
    /// Focus stays centered in the `sampleWidth x sampleHeight` source-pixel window so the guide line
    /// ALWAYS aligns with the true boundary (including at 0 and max image bounds), while out-of-bounds
    /// pixels remain outside `destRect` for distinct background rendering.
    static func loupeSamplePlan(
        cropRect: StudioCropRect,
        handle: StudioCropHandle,
        imageWidth: Int,
        imageHeight: Int,
        sampleWidth: Int = 24,
        sampleHeight: Int = 19
    ) -> StudioLoupeSamplePlan {
        let sw = max(2, sampleWidth)
        let sh = max(2, sampleHeight)
        let imgW = max(0, imageWidth)
        let imgH = max(0, imageHeight)

        let focusX: Int
        if handle.affectsLeft {
            focusX = cropRect.x
        } else if handle.affectsRight {
            focusX = cropRect.right
        } else {
            focusX = cropRect.x + cropRect.width / 2
        }

        let focusY: Int
        if handle.affectsTop {
            focusY = cropRect.y
        } else if handle.affectsBottom {
            focusY = cropRect.bottom
        } else {
            focusY = cropRect.y + cropRect.height / 2
        }

        let winLeft = focusX - sw / 2
        let winTop = focusY - sh / 2
        let winRight = winLeft + sw
        let winBottom = winTop + sh

        let srcX0 = max(0, winLeft)
        let srcY0 = max(0, winTop)
        let srcX1 = min(imgW, winRight)
        let srcY1 = min(imgH, winBottom)

        let srcW = max(0, srcX1 - srcX0)
        let srcH = max(0, srcY1 - srcY0)

        let destX = srcW > 0 ? (srcX0 - winLeft) : 0
        let destY = srcH > 0 ? (srcY0 - winTop) : 0

        let guideX: Double? = (handle.affectsLeft || handle.affectsRight) ? Double(focusX - winLeft) : nil
        let guideY: Double? = (handle.affectsTop || handle.affectsBottom) ? Double(focusY - winTop) : nil

        return StudioLoupeSamplePlan(
            sampleWidth: sw,
            sampleHeight: sh,
            sourceRect: StudioPixelRect(x: srcX0, y: srcY0, width: srcW, height: srcH),
            destRect: StudioPixelRect(x: destX, y: destY, width: srcW, height: srcH),
            guideXPixel: guideX,
            guideYPixel: guideY
        )
    }
}
