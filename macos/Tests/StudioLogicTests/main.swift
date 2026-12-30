import Foundation

private var failures = 0
private var checks = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if actual != expected {
        failures += 1
        fputs("FAIL [\(file):\(line)] \(message): expected \(expected), got \(actual)\n", stderr)
    }
}

// MARK: - 1. Remove Ranges: Add, Merge, Restore, Move Edge, Keep Only, Playback Skip

do {
    var model = StudioTimelineModel(durationMS: 100_000, displayWidth: 1920, displayHeight: 1080)
    expect(!model.hasExportableEdits, "fresh model has no exportable edits")
    expect(model.isFullFrame, "fresh model is full frame")
    expectEqual(model.keptDurationMS, 100_000, "initial kept duration equals full duration")

    // Add overlapping & touching ranges -> merged & sorted
    model.addRemoveRange(startMS: 20_000, endMS: 30_000)
    model.addRemoveRange(startMS: 0, endMS: 10_000)
    model.addRemoveRange(startMS: 25_000, endMS: 40_000)
    model.addRemoveRange(startMS: 40_000, endMS: 45_000) // touching -> merges
    expectEqual(model.removeRanges, [
        StudioTimeRange(startMS: 0, endMS: 10_000),
        StudioTimeRange(startMS: 20_000, endMS: 45_000),
    ], "overlapping and touching remove ranges merge cleanly")
    expectEqual(model.keptDurationMS, 65_000, "kept duration subtracts removed ranges")
    expect(model.hasExportableEdits, "cuts enable export")
    expect(!model.canReplaceOriginal, "cannot replace original when time is cut")

    // Playback skip target uses [start, end) semantics
    expectEqual(model.playbackSkipTarget(currentMS: 0), 10_000, "skip at exact cut start")
    expectEqual(model.playbackSkipTarget(currentMS: 9_999), 10_000, "skip inside cut")
    expectEqual(model.playbackSkipTarget(currentMS: 10_000), nil, "do not skip at exact cut end (half-open)")
    expectEqual(model.playbackSkipTarget(currentMS: 20_000), 45_000, "skip second cut")

    // Move edge clamped against neighbor and opposite edge
    let movedEnd = model.moveCutEdge(cutIndex: 0, isEnd: true, toMS: 25_000)
    expectEqual(movedEnd, 20_000, "edge drag clamps against next cut start")
    let movedStart = model.moveCutEdge(cutIndex: 0, isEnd: false, toMS: 25_000)
    expectEqual(movedStart, 19_999, "start edge cannot cross end edge")
    model.normalizeCutsAfterEdit()
    expectEqual(model.removeRanges, [
        StudioTimeRange(startMS: 19_999, endMS: 45_000),
    ], "normalize merges touching cuts after edge drag")

    // Restore cut
    model.restoreRemoveRange(at: 0)
    expectEqual(model.removeRanges, [], "restore removes interval")
    expectEqual(model.keptDurationMS, 100_000, "kept duration restored")

    // Keep only
    model.keepOnly(startMS: 15_000, endMS: 85_000)
    expectEqual(model.removeRanges, [
        StudioTimeRange(startMS: 0, endMS: 15_000),
        StudioTimeRange(startMS: 85_000, endMS: 100_000),
    ], "keepOnly creates leading and trailing remove ranges")
    expectEqual(model.keptDurationMS, 70_000, "keepOnly kept duration")
}

// MARK: - 2. Legacy Keep Range Conversion & Untouched Preservation

do {
    let legacy = StudioTimeRange(startMS: 5_000, endMS: 90_000)
    var model = StudioTimelineModel(
        durationMS: 100_000,
        displayWidth: 1920,
        displayHeight: 1080,
        legacyKeepRange: legacy
    )
    expectEqual(model.removeRanges, [
        StudioTimeRange(startMS: 0, endMS: 5_000),
        StudioTimeRange(startMS: 90_000, endMS: 100_000),
    ], "legacy range converts to complement remove ranges")
    expect(!model.hasModifiedTime, "legacy range starts with hasModifiedTime == false")
    expectEqual(model.legacyKeepRange, legacy, "legacy range preserved until time is edited")

    // Editing crop does NOT clear legacyKeepRange
    model.nudgeCropEdge(handle: .top, dxSteps: 0, dySteps: 10)
    expect(!model.hasModifiedTime, "crop edit keeps hasModifiedTime == false")
    expectEqual(model.legacyKeepRange, legacy, "crop edit keeps legacy range intact")

    // Editing time clears legacyKeepRange and switches to remove_ranges
    model.restoreRemoveRange(at: 0)
    expect(model.hasModifiedTime, "time edit marks hasModifiedTime == true")
    expectEqual(model.legacyKeepRange, nil, "time edit clears legacy range")
    expectEqual(model.removeRanges, [StudioTimeRange(startMS: 90_000, endMS: 100_000)], "remaining remove range after restore")
}

// MARK: - 3. Undo & Redo

do {
    var model = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)
    expect(!model.canUndo && !model.canRedo, "empty history initially")

    model.addRemoveRange(startMS: 0, endMS: 5_000)
    model.nudgeCropEdge(handle: .top, dxSteps: 0, dySteps: 50)
    expect(model.canUndo, "can undo after edits")
    expectEqual(model.cropRect.y, 100, "50 steps of 2px = 100px")

    expect(model.undo(), "first undo succeeds")
    expectEqual(model.cropRect.y, 0, "crop reverted by undo")
    expectEqual(model.removeRanges.count, 1, "cut still present after first undo")
    expect(model.canRedo, "can redo after undo")

    expect(model.undo(), "second undo succeeds")
    expectEqual(model.removeRanges.count, 0, "cut reverted by second undo")
    expect(!model.canUndo, "undo stack empty")

    expect(model.redo(), "redo reapplies cut")
    expectEqual(model.removeRanges.count, 1, "cut restored by redo")

    // New mutation clears redo stack
    model.addRemoveRange(startMS: 50_000, endMS: 60_000)
    expect(!model.canRedo, "new mutation clears redo stack")
}

// MARK: - 4. Timeline Zoom & Pan

do {
    var vp = StudioTimelineViewport(durationMS: 7_122_000, minSpanMS: 500)
    expect(!vp.isZoomedIn, "starts at full duration")
    expectEqual(vp.visibleStartMS, 0, "starts at 0")
    expectEqual(vp.visibleEndMS, 7_122_000, "ends at duration")

    // Zoom in around 600_000ms at 25% anchor
    vp.zoom(aroundAnchorMS: 600_000, newSpanMS: 10_000, anchorFraction: 0.25)
    expect(vp.isZoomedIn, "zoomed in")
    expectEqual(vp.visibleSpanMS, 10_000, "span matches requested")
    expectEqual(vp.visibleStartMS, 597_500, "anchor stays at 25% of viewport")

    // Pan left past 0 clamps to 0
    vp.pan(byDeltaMS: -1_000_000)
    expectEqual(vp.visibleStartMS, 0, "pan clamps start at 0")
    expectEqual(vp.visibleEndMS, 10_000, "pan preserves span")

    // Pan right past duration clamps to duration
    vp.pan(byDeltaMS: 9_000_000)
    expectEqual(vp.visibleEndMS, 7_122_000, "pan clamps end at duration")
    expectEqual(vp.visibleStartMS, 7_112_000, "pan preserves span at end")

    // Max zoom down to 1-frame-per-tile window
    vp.setZoomLevel(1.0, anchorMS: 1_000_000)
    expectEqual(vp.visibleSpanMS, 500, "zoom level 1.0 hits minSpanMS")

    // Zoom fit all
    vp.zoomToFitAll()
    expect(!vp.isZoomedIn, "zoomToFitAll restores full duration")
}

// MARK: - 5. Crop Drag, Fixed Ratio, 2px Nudge, Bounds & Even Constraints

do {
    var model = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)

    // Apply 1:1 fixed ratio
    model.applyAspectRatio(.ratio1x1)
    expectEqual(model.cropRect, StudioCropRect(x: 420, y: 0, width: 1080, height: 1080), "1:1 centered even rect")
    expect(model.canReplaceOriginal, "crop-only allows replace original")

    // Drag move with odd deltas snaps to even and clamps inside bounds
    let base = model.cropRect
    model.moveCrop(from: base, deltaX: 501, deltaY: 20)
    expectEqual(model.cropRect.x, 840, "move clamps right edge inside 1920 and stays even")
    expectEqual(model.cropRect.y, 0, "move clamps y when height == displayHeight")
    expectEqual(model.cropRect.width, 1080, "move preserves width")
    expectEqual(model.cropRect.height, 1080, "move preserves height")

    // Fixed ratio corner resize stays proportional, even, and in bounds
    model.resizeCrop(from: model.cropRect, handle: .bottomRight, deltaX: -201, deltaY: -100)
    expect(model.cropRect.x % 2 == 0 && model.cropRect.y % 2 == 0, "even origin after ratio resize")
    expect(model.cropRect.width % 2 == 0 && model.cropRect.height % 2 == 0, "even size after ratio resize")
    expectEqual(model.cropRect.width, model.cropRect.height, "1:1 ratio preserved on corner drag")
    expect(model.cropRect.right <= 1920 && model.cropRect.bottom <= 1080, "in bounds after ratio resize")

    // Free drag with odd pixels enforces even coordinates
    model.aspectRatio = .free
    let freeBase = StudioCropRect(x: 100, y: 100, width: 800, height: 600)
    model.resizeCrop(from: freeBase, handle: .topLeft, deltaX: 13, deltaY: -15)
    expect(model.cropRect.x % 2 == 0 && model.cropRect.y % 2 == 0, "even origin after free drag")
    expect(model.cropRect.width % 2 == 0 && model.cropRect.height % 2 == 0, "even size after free drag")
    expectEqual(model.cropRect.right, 900, "topLeft drag anchors right edge")
    expectEqual(model.cropRect.bottom, 700, "topLeft drag anchors bottom edge")

    // 2px nudge
    let beforeNudge = model.cropRect
    model.nudgeCropEdge(handle: .right, dxSteps: 1, dySteps: 0)
    expectEqual(model.cropRect.width, beforeNudge.width + 2, "right nudge +1 step increases width by 2px")
    model.nudgeCropEdge(handle: .left, dxSteps: -1, dySteps: 0)
    expectEqual(model.cropRect.x, beforeNudge.x - 2, "left nudge -1 step decreases x by 2px")

    // Fitted video frame with letterboxing (wide container, 4:3 video)
    let box = StudioTimelineModel.fittedVideoFrame(containerWidth: 1000, containerHeight: 500, displayWidth: 1200, displayHeight: 900)
    expect(abs(box.height - 500) < 0.001, "pillarboxed height fills container")
    expect(abs(box.width - (500.0 * 4.0 / 3.0)) < 0.001, "pillarboxed width preserves 4:3 aspect")
    expect(abs(box.x - (1000.0 - box.width) / 2.0) < 0.001, "pillarboxed x is centered")
}

// MARK: - 6. Real Frame Index Formatting vs Millisecond Fallback (No Fabricated FPS)

do {
    // Variable frame rate timestamps in second 93 (01:33)
    let catalog = StudioExactFrameCatalog(
        windowStartMS: 92_500,
        windowEndMS: 94_500,
        frameTimesMS: [92_960, 93_010, 93_060, 93_120, 93_500, 94_020],
        isExhaustive: true
    )

    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 93_010, catalog: catalog),
        "01:33 00帧",
        "first real frame in second 93 is 00帧"
    )
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 93_120, catalog: catalog),
        "01:33 02帧",
        "third real frame in second 93 is 02帧 (VFR real index, not avg fps)"
    )
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 93_500, catalog: catalog),
        "01:33 03帧",
        "fourth real frame in second 93 is 03帧"
    )

    // Timestamp not matching a real frame -> falls back to milliseconds
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 93_333, catalog: catalog),
        "01:33.333",
        "non-matching timestamp falls back to ms"
    )

    // Window starts mid-second (92_500 > 92_000) -> second 92 is incomplete -> must fall back to ms
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 92_960, catalog: catalog),
        "01:32.960",
        "incomplete second falls back to ms without guessing"
    )

    // Subsampled (non-exhaustive) catalog -> must fall back to ms
    let subsampled = StudioExactFrameCatalog(
        windowStartMS: 92_000,
        windowEndMS: 95_000,
        frameTimesMS: [93_000, 93_500],
        isExhaustive: false
    )
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 93_500, catalog: subsampled),
        "01:33.500",
        "subsampled catalog falls back to ms"
    )

    // Hour-long formatting
    expectEqual(
        StudioTimeFormatting.formatFrameOrMilliseconds(ms: 3_661_250, catalog: nil),
        "1:01:01.250",
        "hour-long ms fallback formatting"
    )
}

// MARK: - 7. EditRecipe Unknown-Field Round-Trip Preservation & Range Mutual Exclusion

do {
    let rawJSON = """
    {
      "v": 1,
      "future_top_flag": true,
      "crop": {
        "publish_policy": "replace_full",
        "custom_crop_meta": "keep-me",
        "items": [
          {
            "video_id": 12,
            "rect": {"x": 0, "y": 130, "width": 1920, "height": 820},
            "source_version": "1024:9999",
            "confirmed": true,
            "range": {"start_ms": 1000, "end_ms": 9000},
            "future_item_note": 42
          }
        ]
      },
      "tracks": {
        "audio": [{"scope_video_id": 12, "output": 0, "video_id": 12, "choice": "stream", "stream_index": 1, "extra_track": "yes"}],
        "subtitle": [],
        "extra_tracks_obj": 7
      }
    }
    """
    let decoded = try JSONDecoder().decode(EditRecipe.self, from: Data(rawJSON.utf8))
    expectEqual(decoded.v, 1, "recipe version decoded")
    expectEqual(decoded.tracks.audio.count, 1, "tracks.audio preserved")
    expectEqual(decoded.crop?.items.first?.range, EditTimeRange(startMS: 1000, endMS: 9000), "legacy range decoded")

    // Re-encode without modifying time -> preserves unknown fields, tracks, and legacy range
    let reencodedData = try JSONEncoder().encode(decoded)
    let obj = try JSONSerialization.jsonObject(with: reencodedData) as? [String: Any]
    expectEqual(obj?["future_top_flag"] as? Bool, true, "unknown top-level field preserved")
    let cropObj = obj?["crop"] as? [String: Any]
    expectEqual(cropObj?["custom_crop_meta"] as? String, "keep-me", "unknown crop field preserved")
    let itemObj = (cropObj?["items"] as? [[String: Any]])?.first
    expectEqual(itemObj?["future_item_note"] as? Int, 42, "unknown crop item field preserved")
    expect(itemObj?["range"] != nil, "legacy range preserved when untouched")
    expect(itemObj?["remove_ranges"] == nil, "remove_ranges omitted while legacy range is present")

    let tracksObj = obj?["tracks"] as? [String: Any]
    expectEqual(tracksObj?["extra_tracks_obj"] as? Int, 7, "unknown tracks field preserved")
    let audioObj = (tracksObj?["audio"] as? [[String: Any]])?.first
    expectEqual(audioObj?["extra_track"] as? String, "yes", "unknown track choice field preserved")

    // Switch to remove_ranges -> range cleared, remove_ranges encoded, unknown fields still intact
    var modified = decoded
    modified.crop?.items[0].range = nil
    modified.crop?.items[0].removeRanges = [EditTimeRange(startMS: 0, endMS: 5000)]
    let modData = try JSONEncoder().encode(modified)
    let modObj = try JSONSerialization.jsonObject(with: modData) as? [String: Any]
    let modItem = ((modObj?["crop"] as? [String: Any])?["items"] as? [[String: Any]])?.first
    expect(modItem?["range"] == nil, "legacy range removed after switching to remove_ranges")
    expectEqual((modItem?["remove_ranges"] as? [[String: Any]])?.count, 1, "remove_ranges encoded")
    expectEqual(modItem?["future_item_note"] as? Int, 42, "unknown item field still preserved after time edit")
}

if failures > 0 {
    fputs("StudioLogicTests: \(failures) failed out of \(checks) assertions\n", stderr)
    exit(1)
}
print("StudioLogicTests: all \(checks) assertions passed.")
