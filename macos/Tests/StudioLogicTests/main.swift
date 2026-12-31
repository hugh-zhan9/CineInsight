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

    // Max zoom down to minSpanMS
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

// MARK: - 6. Real-Frame Local Stepping (Rule B.5) & Millisecond-Only Formatting (Rule B.9)

do {
    let catalog = StudioExactFrameCatalog(
        windowStartMS: 1_000,
        windowEndMS: 1_500,
        frameTimesMS: [1_000, 1_042, 1_083, 1_125, 1_167, 1_208],
        isExhaustive: true
    )

    expectEqual(catalog.stepFrame(from: 1_042, steps: 1), 1_083, "local +1 step uses exact next real frame")
    expectEqual(catalog.stepFrame(from: 1_042, steps: 3), 1_167, "accumulated +3 steps advance 3 real frames")
    expectEqual(catalog.stepFrame(from: 1_125, steps: -2), 1_042, "accumulated -2 steps retreat 2 real frames")
    expectEqual(catalog.stepFrame(from: 1_042, steps: -2), nil, "step past start of catalog returns nil for server fallback")
    expectEqual(catalog.stepFrame(from: 1_167, steps: 3), nil, "step past end of catalog returns nil for server fallback")

    // Non-exhaustive (subsampled) catalog must NEVER step locally
    let subsampled = StudioExactFrameCatalog(
        windowStartMS: 1_000,
        windowEndMS: 2_000,
        frameTimesMS: [1_000, 1_250, 1_500],
        isExhaustive: false
    )
    expectEqual(subsampled.stepFrame(from: 1_250, steps: 1), nil, "subsampled catalog declines local stepping")

    // Millisecond formatting (Rule B.9: frame numbers removed, always MM:SS.mmm / H:MM:SS.mmm)
    expectEqual(StudioTimeFormatting.formatMilliseconds(ms: 93_500), "01:33.500", "millisecond format")
    expectEqual(StudioTimeFormatting.formatMilliseconds(ms: 3_661_250), "1:01:01.250", "hour-long millisecond format")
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

// MARK: - 8. Publish Policy Preference Preserved Across Temporary Cuts (Rule A.3)

do {
    var model = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)
    expectEqual(model.preferredCropPublishPolicy, "replace_full", "new draft defaults to replace_full")

    model.nudgeCropEdge(handle: .top, dxSteps: 0, dySteps: 60)
    expectEqual(model.effectivePublishPolicy, "replace_full", "crop-only uses replace_full")
    expectEqual(model.recipePublishPolicyToPersist, "replace_full", "persisted policy stays replace_full")

    model.addRemoveRange(startMS: 0, endMS: 5_000)
    expectEqual(model.effectivePublishPolicy, "save_copy", "with time cut, effective policy must be save_copy")
    expectEqual(model.recipePublishPolicyToPersist, "replace_full", "temporary cut must NOT overwrite saved replace_full preference")

    expect(model.undo(), "undo cut succeeds")
    expectEqual(model.effectivePublishPolicy, "replace_full", "undoing cut restores default replace_full")

    model.preferredCropPublishPolicy = "save_copy"
    expectEqual(model.effectivePublishPolicy, "save_copy", "explicit user save_copy choice respected")
    expectEqual(model.recipePublishPolicyToPersist, "save_copy", "explicit user save_copy persisted")
}

// MARK: - 9. Source File Changed Adaptation (Rule A.4)

do {
    var model = StudioTimelineModel(durationMS: 100_000, displayWidth: 1920, displayHeight: 1080)
    model.cropRect = StudioCropRect(x: 100, y: 100, width: 1700, height: 800)
    model.addRemoveRange(startMS: 10_000, endMS: 20_000)
    model.addRemoveRange(startMS: 80_000, endMS: 95_000)

    let shrunk = model.adaptedToNewSource(displayWidth: 1280, displayHeight: 720, durationMS: 85_000)
    expectEqual(shrunk.cropRect, StudioCropRect(x: 0, y: 0, width: 1280, height: 720), "out-of-bounds crop resets to full frame")
    expectEqual(shrunk.removeRanges, [
        StudioTimeRange(startMS: 10_000, endMS: 20_000),
        StudioTimeRange(startMS: 80_000, endMS: 85_000),
    ], "cuts clamped to new shorter duration")

    let enlarged = model.adaptedToNewSource(displayWidth: 3840, displayHeight: 2160, durationMS: 15_000)
    expectEqual(enlarged.cropRect, StudioCropRect(x: 100, y: 100, width: 1700, height: 800), "in-bounds crop preserved")
    expectEqual(enlarged.removeRanges, [
        StudioTimeRange(startMS: 10_000, endMS: 15_000),
    ], "out-of-range cuts trimmed/dropped")
}

// MARK: - 10. PUT Timeout Reconciliation (Rule A.2)

do {
    let baseRecipe = EditRecipe(
        v: 1,
        crop: EditCropRecipe(publishPolicy: "replace_full", items: [
            EditCropItem(videoID: 12, rect: EditCropRect(x: 0, y: 100, width: 1920, height: 880), sourceVersion: "1:1", confirmed: true, removeRanges: [])
        ]),
        tracks: EditTrackChoices()
    )
    let serverEquivalentRecipe = EditRecipe(
        v: 1,
        crop: EditCropRecipe(publishPolicy: "replace_full", items: [
            EditCropItem(videoID: 12, rect: EditCropRect(x: 0, y: 100, width: 1920, height: 880), sourceVersion: "1:1", confirmed: true, removeRanges: nil)
        ]),
        tracks: EditTrackChoices()
    )
    let serverOtherRecipe = EditRecipe(
        v: 1,
        crop: EditCropRecipe(publishPolicy: "replace_full", items: [
            EditCropItem(videoID: 12, rect: EditCropRect(x: 0, y: 200, width: 1920, height: 680), sourceVersion: "1:1", confirmed: true)
        ]),
        tracks: EditTrackChoices()
    )

    func makeView(rev: UInt64, recipe: EditRecipe, mode: String = "precise", title: String = "demo") throws -> EditProjectView {
        let recipeJSON = String(data: try JSONEncoder().encode(recipe), encoding: .utf8)!
        let raw = """
        {"id":1,"kind":"crop","title":"\(title)","status":"draft","revision":\(rev),"mode":"\(mode)","recipe":\(recipeJSON),"acknowledged_warnings":[],"error_code":"","error_message":"","progress":0,"items":[],"created_at":"","updated_at":""}
        """
        return try JSONDecoder().decode(EditProjectView.self, from: Data(raw.utf8))
    }

    let appliedView = try makeView(rev: 6, recipe: serverEquivalentRecipe)
    expectEqual(
        reconcileRecipeTimeout(sentRecipe: baseRecipe, sentMode: "precise", sentTitle: "demo", expectedRevision: 5, serverProject: appliedView),
        .alreadyApplied,
        "matching server recipe after timeout counts as success"
    )

    let unchangedView = try makeView(rev: 5, recipe: serverOtherRecipe)
    expectEqual(
        reconcileRecipeTimeout(sentRecipe: baseRecipe, sentMode: "precise", sentTitle: "demo", expectedRevision: 5, serverProject: unchangedView),
        .canRetryOnce,
        "unchanged revision after timeout permits single retry"
    )

    let conflictView = try makeView(rev: 6, recipe: serverOtherRecipe)
    expectEqual(
        reconcileRecipeTimeout(sentRecipe: baseRecipe, sentMode: "precise", sentTitle: "demo", expectedRevision: 5, serverProject: conflictView),
        .conflict,
        "advanced revision with different recipe must be treated as conflict"
    )
}

// MARK: - 11. Pixel-Exact Loupe Sampling Geometry (Rule B.6: 4 edges, 0 and max bounds)

do {
    let W = 1920
    let H = 1080
    let full = StudioCropRect(x: 0, y: 0, width: W, height: H)

    let leftZero = StudioTimelineModel.loupeSamplePlan(cropRect: full, handle: .left, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(leftZero.sourceRect, StudioPixelRect(x: 0, y: 531, width: 12, height: 19), "left=0 crops [0..12) source pixels")
    expectEqual(leftZero.destRect, StudioPixelRect(x: 12, y: 0, width: 12, height: 19), "left=0 places image on right half, leaving [0..12) out-of-bounds")
    expectEqual(leftZero.guideXPixel, 12.0, "left=0 guide line sits right on x=0 boundary")
    expectEqual(leftZero.guideYPixel, nil, "left edge has no horizontal guide line")

    let rightMax = StudioTimelineModel.loupeSamplePlan(cropRect: full, handle: .right, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(rightMax.sourceRect, StudioPixelRect(x: 1908, y: 531, width: 12, height: 19), "right=1920 crops [1908..1920)")
    expectEqual(rightMax.destRect, StudioPixelRect(x: 0, y: 0, width: 12, height: 19), "right=1920 leaves [12..24) out-of-bounds")
    expectEqual(rightMax.guideXPixel, 12.0, "right=1920 guide line sits right on x=1920 boundary")

    let topZero = StudioTimelineModel.loupeSamplePlan(cropRect: full, handle: .top, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(topZero.sourceRect, StudioPixelRect(x: 948, y: 0, width: 24, height: 10), "top=0 crops [0..10) rows")
    expectEqual(topZero.destRect, StudioPixelRect(x: 0, y: 9, width: 24, height: 10), "top=0 leaves [0..9) out-of-bounds")
    expectEqual(topZero.guideYPixel, 9.0, "top=0 guide line sits right on y=0 boundary")
    expectEqual(topZero.guideXPixel, nil, "top edge has no vertical guide line")

    let bottomMax = StudioTimelineModel.loupeSamplePlan(cropRect: full, handle: .bottom, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(bottomMax.sourceRect, StudioPixelRect(x: 948, y: 1071, width: 24, height: 9), "bottom=1080 crops [1071..1080) rows")
    expectEqual(bottomMax.destRect, StudioPixelRect(x: 0, y: 0, width: 24, height: 9), "bottom=1080 leaves [9..19) out-of-bounds")
    expectEqual(bottomMax.guideYPixel, 9.0, "bottom=1080 guide line sits right on y=1080 boundary")

    let letterbox = StudioCropRect(x: 0, y: 130, width: 1920, height: 820)
    let topBar = StudioTimelineModel.loupeSamplePlan(cropRect: letterbox, handle: .top, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(topBar.sourceRect, StudioPixelRect(x: 948, y: 121, width: 24, height: 19), "interior y=130 crops exact 24x19 source pixels")
    expectEqual(topBar.destRect, StudioPixelRect(x: 0, y: 0, width: 24, height: 19), "interior crop fills entire loupe")
    expectEqual(topBar.guideYPixel, 9.0, "interior y=130 guide line points to exact row 130 (121 + 9)")

    let tlZero = StudioTimelineModel.loupeSamplePlan(cropRect: full, handle: .topLeft, imageWidth: W, imageHeight: H, sampleWidth: 24, sampleHeight: 19)
    expectEqual(tlZero.sourceRect, StudioPixelRect(x: 0, y: 0, width: 12, height: 10), "topLeft=(0,0) crops top-left quadrant")
    expectEqual(tlZero.destRect, StudioPixelRect(x: 12, y: 9, width: 12, height: 10), "topLeft=(0,0) shifts image to bottom-right quadrant")
    expectEqual(tlZero.guideXPixel, 12.0, "topLeft=(0,0) vertical guide exact")
    expectEqual(tlZero.guideYPixel, 9.0, "topLeft=(0,0) horizontal guide exact")
}

// MARK: - 12. High-FPS Finest Zoom (~14 Frames), Dynamic Tile Count, Filmstrip Placement & Edge Auto-Pan (Rules B.8, B.10, B.11)

do {
    let span24 = StudioTimelineModel.minZoomSpanMS(fps: 24.0, durationMS: 60_000)
    let span60 = StudioTimelineModel.minZoomSpanMS(fps: 60.0, durationMS: 60_000)
    let span120 = StudioTimelineModel.minZoomSpanMS(fps: 120.0, durationMS: 60_000)
    expect(span24 >= 580 && span24 <= 590, "24fps finest span is ~14 frames (~583ms)")
    expect(span60 >= 230 && span60 <= 236, "60fps finest span is ~14 frames (~233ms)")
    expect(span120 >= 115 && span120 <= 120, "120fps finest span is ~14 frames (~117ms, not capped at 200ms)")

    expectEqual(StudioTimelineModel.filmstripTileCount(visibleSpanMS: span60, fps: 60.0, trackWidthPt: 900), 14, "14-frame window requests 14 tiles (1 tile per frame)")
    expectEqual(StudioTimelineModel.filmstripTileCount(visibleSpanMS: 500, fps: 60.0, trackWidthPt: 900), 30, "30-frame window requests 30 tiles")
    let fullCount = StudioTimelineModel.filmstripTileCount(visibleSpanMS: 7_200_000, fps: 24.0, trackWidthPt: 3000)
    expect(fullCount >= 6 && fullCount <= 40, "wide track full-movie count stays within 1..40")

    var vp = StudioTimelineViewport(durationMS: 60_000, minSpanMS: span24)
    vp.visibleStartMS = 0
    vp.visibleEndMS = 40_000
    let box = StudioTimelineModel.filmstripCoverageBox(stripStartMS: 10_000, stripEndMS: 20_000, viewport: vp, trackWidth: 800)
    expect(box != nil && abs(box!.x - 200.0) < 0.01 && abs(box!.width - 200.0) < 0.01, "old filmstrip stays positioned on its own time span instead of stretching")

    vp.visibleStartMS = 1_000
    vp.visibleEndMS = 2_000
    let placements = StudioTimelineModel.exactFilmstripTilePlacements(
        frameTimesMS: [1_000, 1_100, 1_400],
        stripEndMS: 2_000,
        viewport: vp,
        trackWidth: 1000
    )
    expectEqual(placements.count, 3, "3 VFR tiles placed")
    expect(abs(placements[0].x - 0) < 0.01 && abs(placements[0].width - 100) < 0.01, "VFR tile 0 spans [1000, 1100) -> 100pt")
    expect(abs(placements[1].x - 100) < 0.01 && abs(placements[1].width - 300) < 0.01, "VFR tile 1 spans [1100, 1400) -> 300pt")
    expect(abs(placements[2].x - 400) < 0.01 && abs(placements[2].width - 600) < 0.01, "VFR tile 2 spans [1400, 2000) -> 600pt")

    expectEqual(StudioTimelineModel.edgeAutoPanDeltaMS(pointerX: 400, trackWidth: 800, visibleSpanMS: 10_000), 0, "interior pointer does not auto-pan")
    expect(StudioTimelineModel.edgeAutoPanDeltaMS(pointerX: -20, trackWidth: 800, visibleSpanMS: 10_000) < 0, "pointer past left edge pans left")
    expect(StudioTimelineModel.edgeAutoPanDeltaMS(pointerX: 820, trackWidth: 800, visibleSpanMS: 10_000) > 0, "pointer past right edge pans right")
}

// MARK: - 13. Serial Save Coordinator State Machine (Rule 3: Edit During PUT, Double Edit, Edit After Failure)

do {
    // Scenario A: Edit during in-flight PUT, then immediately attempt close
    var sm = StudioSaveCoordinatorState()
    expect(sm.canCloseWithoutPrompt, "fresh state can close cleanly")
    let v1 = sm.markEdited()
    expectEqual(v1, 1, "first edit version is 1")
    expect(sm.hasUnsavedEdits && !sm.canCloseWithoutPrompt, "dirty state cannot close without saving")

    let sent1 = sm.beginSave()
    expectEqual(sent1, 1, "beginSave claims version 1")
    expect(sm.isSaving, "save is in flight")
    expectEqual(sm.beginSave(), nil, "concurrent PUT must be rejected while in flight")

    // User edits again while PUT v1 is still in flight (before 350ms debounce fires)
    let v2 = sm.markEdited()
    expectEqual(v2, 2, "edit during PUT bumps version to 2")

    // PUT v1 completes -> must STILL recognize v2 as unsaved!
    let needsMore = sm.completeSaveSuccess(sentVersion: 1)
    expect(needsMore, "completion of v1 while editVersion is 2 must request another save")
    expect(sm.hasUnsavedEdits, "v2 must remain unsaved after v1 completes")
    expect(!sm.canCloseWithoutPrompt, "immediate close must NOT skip saving v2")

    let sent2 = sm.beginSave()
    expectEqual(sent2, 2, "second save claims version 2")
    let after2 = sm.completeSaveSuccess(sentVersion: 2)
    expect(!after2, "no more saves needed after v2 succeeds")
    expect(!sm.hasUnsavedEdits && sm.canCloseWithoutPrompt, "clean after v2 completes")

    // Scenario B: Two edits while PUT is in flight -> coalesced into single follow-up PUT
    sm.markEdited() // v3
    let sent3 = sm.beginSave()
    expectEqual(sent3, 3, "beginSave claims v3")
    sm.markEdited() // v4
    sm.markEdited() // v5
    expectEqual(sm.beginSave(), nil, "no concurrent PUT during two mid-flight edits")
    expect(sm.completeSaveSuccess(sentVersion: 3), "after v3 completes, v5 still needs saving")
    let sent5 = sm.beginSave()
    expectEqual(sent5, 5, "two mid-flight edits coalesce into v5")
    expect(!sm.completeSaveSuccess(sentVersion: 5), "clean after v5 completes")
    expect(sm.canCloseWithoutPrompt, "can close cleanly after coalesced save")

    // Scenario C: Save fails (conflict), then user edits again
    sm.markEdited() // v6
    let sent6 = sm.beginSave()
    expectEqual(sent6, 6, "beginSave claims v6")
    sm.completeSaveFailure(sentVersion: 6, message: "conflict", isConflict: true)
    expect(sm.hasUnsavedEdits, "failed save keeps hasUnsavedEdits true")
    expectEqual(sm.lastFailure?.isConflict, true, "conflict failure recorded")
    expect(!sm.canCloseWithoutPrompt, "failed save blocks silent close")

    let v7 = sm.markEdited() // edit after failure
    expectEqual(v7, 7, "edit after failure bumps version to 7")
    expectEqual(sm.lastFailure, nil, "new edit clears stale failure banner")
    expect(sm.hasUnsavedEdits, "still unsaved after editing post-failure")
    let sent7 = sm.beginSave()
    expectEqual(sent7, 7, "next save claims v7")
    expect(!sm.completeSaveSuccess(sentVersion: 7), "clean after v7 succeeds")
    expect(sm.canCloseWithoutPrompt, "cleanly closable after recovery")

    // Suspend / resume (used during detect-crop)
    sm.suspendAutoSave()
    sm.markEdited() // v8
    expect(!sm.needsSave, "auto-save suppressed while suspended")
    expect(sm.resumeAutoSave(), "resuming surfaces pending edit v8")
    expect(sm.needsSave, "needsSave is true after resume")
}

// MARK: - 14. Frame-Position 18s Window Cache, Prefetch & EOF Clamp (Rules 2, 6)

do {
    var cache = StudioFramePositionCache.empty
    expect(cache.isEmpty, "frame-position cache starts empty")

    // Decode new frame-position response format
    let jsonWithWindow = """
    {"at_ms":93500,"window_start_ms":84500,"window_end_ms":102500,"frame_times_ms":[93458,93500,93542,93583]}
    """
    let pos = try JSONDecoder().decode(EditFramePosition.self, from: Data(jsonWithWindow.utf8))
    expectEqual(pos.atMS, 93500, "at_ms decoded")
    expectEqual(pos.windowStartMS, 84500, "window_start_ms decoded")
    expectEqual(pos.windowEndMS, 102500, "window_end_ms decoded")
    expectEqual(pos.frameTimesMS?.count, 4, "frame_times_ms decoded")

    // Legacy response without window fields still decodes cleanly
    let legacyJSON = """
    {"at_ms":93500}
    """
    let legacyPos = try JSONDecoder().decode(EditFramePosition.self, from: Data(legacyJSON.utf8))
    expectEqual(legacyPos.atMS, 93500, "legacy at_ms decoded")
    expectEqual(legacyPos.frameTimesMS, nil, "legacy response leaves frameTimesMS nil")

    // Populate cache & step locally
    cache.update(windowStartMS: 84_500, windowEndMS: 102_500, frameTimesMS: [93_458, 93_500, 93_542, 93_583])
    expectEqual(cache.stepFrame(from: 93_500, steps: 1), 93_542, "step +1 inside 18s cache")
    expectEqual(cache.stepFrame(from: 93_500, steps: -1), 93_458, "step -1 inside 18s cache")
    expectEqual(cache.stepFrame(from: 93_500, steps: 2), 93_583, "step +2 inside 18s cache")

    // Prefetch triggers near window boundary when more video remains, not at video ends
    expect(!cache.needsPrefetch(atMS: 93_500, direction: 1, durationMS: 200_000), "center of window does not prefetch")
    expect(cache.needsPrefetch(atMS: 100_500, direction: 1, durationMS: 200_000), "within 2.5s of right window edge triggers prefetch")
    expect(!cache.needsPrefetch(atMS: 100_500, direction: 1, durationMS: 102_500), "no prefetch when window already reaches EOF")
    expect(cache.needsPrefetch(atMS: 86_000, direction: -1, durationMS: 200_000), "within 2.5s of left window edge triggers prefetch")

    // Overlapping window merges cleanly
    cache.update(windowStartMS: 100_000, windowEndMS: 118_000, frameTimesMS: [102_500, 102_542])
    expectEqual(cache.windowStartMS, 84_500, "merged window retains earlier start")
    expectEqual(cache.windowEndMS, 118_000, "merged window extends to new end")
    expectEqual(cache.stepFrame(from: 93_583, steps: 1), 102_500, "stepping crosses merged seam locally")

    // Clear resets cache completely (Rule 9)
    cache.clear()
    expect(cache.isEmpty, "clear empties frame-position cache")

    // EOF clamp for frame-position requests (Rule 6)
    expectEqual(StudioTimelineModel.clampedFramePositionRequestMS(60_000, durationMS: 60_000), 59_999, "EOF clamped to duration - 1ms")
    expectEqual(StudioTimelineModel.clampedFramePositionRequestMS(65_000, durationMS: 60_000), 59_999, "past-EOF clamped to duration - 1ms")
    expectEqual(StudioTimelineModel.clampedFramePositionRequestMS(12_345, durationMS: 60_000), 12_345, "interior ms unchanged")
    expectEqual(StudioTimelineModel.clampedFramePositionRequestMS(0, durationMS: 1), 0, "1ms video clamps safely to 0")
    expectEqual(StudioTimelineModel.clampedFramePositionRequestMS(-50, durationMS: 60_000), 0, "negative ms clamps to 0")
}

// MARK: - 15. Keyboard Shortcut Modifier Resolution (Item 1)

do {
    // Arrow keys with empty shortcut modifiers (after ignoring .numericPad / .function / .capsLock)
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 123, charactersIgnoringModifiers: "\u{F702}", modifiers: []), .arrowLeft, "unmodified left arrow resolves")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 124, charactersIgnoringModifiers: "\u{F703}", modifiers: []), .arrowRight, "unmodified right arrow resolves")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 126, charactersIgnoringModifiers: "\u{F700}", modifiers: []), .arrowUp, "unmodified up arrow resolves")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 125, charactersIgnoringModifiers: "\u{F701}", modifiers: []), .arrowDown, "unmodified down arrow resolves")

    // Real modifier combos on arrow keys must be ignored
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 124, charactersIgnoringModifiers: "\u{F703}", modifiers: [.option]), nil, "Option+Right ignored")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 123, charactersIgnoringModifiers: "\u{F702}", modifiers: [.command]), nil, "Command+Left ignored")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 124, charactersIgnoringModifiers: "\u{F703}", modifiers: [.shift]), nil, "Shift+Right ignored")

    // ⌘Z and ⇧⌘Z work with both lowercase 'z' and uppercase 'Z' (Caps Lock on)
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 6, charactersIgnoringModifiers: "z", modifiers: [.command]), .undo, "⌘z -> undo")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 6, charactersIgnoringModifiers: "Z", modifiers: [.command]), .undo, "⌘Z with CapsLock -> undo")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 6, charactersIgnoringModifiers: "Z", modifiers: [.command, .shift]), .redo, "⇧⌘Z -> redo")
    expectEqual(StudioKeyShortcutResolver.resolve(keyCode: 6, charactersIgnoringModifiers: "z", modifiers: [.command, .shift]), .redo, "⇧⌘z -> redo")
}

// MARK: - 16. Discrete Tap vs Auto-Repeat Frame Step Queue (Item 3)

do {
    // Case A: 3 rapid discrete taps (each followed by keyUp) must execute all 3 steps with zero loss
    var q = StudioFrameStepQueue()
    for _ in 0..<3 {
        q.enqueue(direction: 1, isRepeat: false)
        q.clearRepeatStepsOnKeyUp()
    }
    expectEqual(q.discreteSteps, 3, "3 discrete taps preserved across keyUps")
    expectEqual(q.repeatSteps, 0, "no repeat steps")
    var executed = 0
    while !q.isEmpty {
        executed += q.consume(maxSteps: 1)
    }
    expectEqual(executed, 3, "3 discrete taps execute exactly 3 frames")

    // Case B: Hold key (1 initial tap + 20 auto-repeats), execute 4 steps, then release -> stops immediately at 4
    q.clearAll()
    q.enqueue(direction: 1, isRepeat: false)
    for _ in 0..<20 {
        q.enqueue(direction: 1, isRepeat: true)
    }
    expectEqual(q.totalPendingSteps, 21, "1 tap + 20 repeats queued")
    var executedHold = 0
    for _ in 0..<4 {
        executedHold += q.consume(maxSteps: 1)
    }
    expectEqual(executedHold, 4, "4 steps executed while holding")
    expectEqual(q.discreteSteps, 0, "initial tap already consumed")
    expectEqual(q.repeatSteps, 17, "17 repeats remain before release")
    q.clearRepeatStepsOnKeyUp()
    expect(q.isEmpty, "all unexecuted repeats cleared on keyUp")
    expectEqual(q.totalPendingSteps, 0, "no more movement after release")

    // Case C: Mixed — 3 discrete taps then 20 repeats; 1 step executed before keyUp -> remaining 2 discrete taps still finish, 20 repeats dropped
    q.clearAll()
    q.enqueue(direction: 1, isRepeat: false)
    q.enqueue(direction: 1, isRepeat: false)
    q.enqueue(direction: 1, isRepeat: false)
    for _ in 0..<20 {
        q.enqueue(direction: 1, isRepeat: true)
    }
    var executedMixed = 0
    executedMixed += q.consume(maxSteps: 1)
    q.clearRepeatStepsOnKeyUp()
    expectEqual(q.repeatSteps, 0, "20 repeats cleared on keyUp")
    expectEqual(q.discreteSteps, 2, "2 unexecuted discrete taps preserved")
    while !q.isEmpty {
        executedMixed += q.consume(maxSteps: 1)
    }
    expectEqual(executedMixed, 3, "executed = 1 already run + 2 remaining discrete taps = 3, zero repeats run after keyUp")

    // Case D: Opposite-direction tap cancels stale repeat backlog
    q.clearAll()
    for _ in 0..<10 {
        q.enqueue(direction: 1, isRepeat: true)
    }
    q.enqueue(direction: -1, isRepeat: false)
    expectEqual(q.repeatSteps, 0, "reversing direction drops old repeats")
    expectEqual(q.discreteSteps, -1, "new discrete reverse tap queued")
}

// MARK: - 17. No-Op Boundary Nudges / Lazy Undo (Item 7)

do {
    var m = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)
    // Nudging left edge left when already at x=0 is a no-op and must not push an empty undo snapshot
    m.nudgeCropEdge(handle: .left, dxSteps: -1, dySteps: 0, recordUndo: true)
    expect(!m.canUndo, "no-op crop nudge at boundary does not push empty undo entry")

    // Real nudge pushes exactly one undo snapshot
    m.nudgeCropEdge(handle: .left, dxSteps: 1, dySteps: 0, recordUndo: true)
    expect(m.canUndo, "real crop nudge pushes undo entry")
    expectEqual(m.cropRect.x, 2, "left edge moved by 2px")

    // No-op cut edge move at boundary must not push empty undo snapshot
    var m2 = StudioTimelineModel(
        durationMS: 60_000,
        displayWidth: 1920,
        displayHeight: 1080,
        initialRemoveRanges: [StudioTimeRange(startMS: 0, endMS: 10_000)]
    )
    expect(!m2.canUndo, "clean cut model starts with canUndo=false")
    _ = m2.moveCutEdge(cutIndex: 0, isEnd: false, toMS: 0, recordUndo: true)
    expect(!m2.canUndo, "no-op cut edge move at 0ms does not push empty undo entry")
}

// MARK: - 18. Output Size Estimate Matches Backend editEstimatePlan (Item 8)

do {
    // Precise mode: matches Go editEstimatePlan = int64((videoBytes + audioBits/8*seconds)*1.05) + 1<<20
    // Video 6 Mbps, 1 stereo audio track (128 kbps), 60s kept -> no area reduction!
    let fullBytes = StudioTimelineModel.estimatedOutputBytes(
        sourceSize: 50_000_000,
        durationMS: 60_000,
        keptDurationMS: 60_000,
        videoBitRate: 6_000_000,
        audioChannels: [2],
        mode: "precise"
    )
    let expectedPrecise = Int64(((6_000_000.0 / 8.0 * 60.0) + (128_000.0 / 8.0 * 60.0)) * 1.05) + (1 << 20)
    expectEqual(fullBytes, expectedPrecise, "precise estimate matches Go editEstimatePlan formula exactly")

    // Half duration cuts size proportionally (minus fixed 1MB container overhead)
    let halfDurBytes = StudioTimelineModel.estimatedOutputBytes(
        sourceSize: 50_000_000,
        durationMS: 60_000,
        keptDurationMS: 30_000,
        videoBitRate: 6_000_000,
        audioChannels: [2],
        mode: "precise"
    )
    let expectedHalf = Int64(((6_000_000.0 / 8.0 * 30.0) + (128_000.0 / 8.0 * 30.0)) * 1.05) + (1 << 20)
    expectEqual(halfDurBytes, expectedHalf, "half duration matches Go editEstimatePlan exactly")

    // Bitrate clamping to [2 Mbps, 80 Mbps] when stream bitrate is missing or extreme
    let lowClamp = StudioTimelineModel.estimatedOutputBytes(
        sourceSize: 500_000,
        durationMS: 60_000,
        keptDurationMS: 60_000,
        videoBitRate: 0,
        audioChannels: [1],
        mode: "precise"
    )
    let expectedLowClamp = Int64(((2_000_000.0 / 8.0 * 60.0) + (96_000.0 / 8.0 * 60.0)) * 1.05) + (1 << 20)
    expectEqual(lowClamp, expectedLowClamp, "low bitrate clamped to 2 Mbps and mono audio clamped to 96 kbps")

    // Fast mode: sourceSize * kept / duration + 1MB
    let fastBytes = StudioTimelineModel.estimatedOutputBytes(
        sourceSize: 100_000_000,
        durationMS: 100_000,
        keptDurationMS: 80_000,
        videoBitRate: 6_000_000,
        audioChannels: [2],
        mode: "fast"
    )
    expectEqual(fastBytes, 80_000_000 + (1 << 20), "fast estimate matches Go editEstimatePlan")
}

// MARK: - 19. Drag Transaction Commit / Revert-to-Original Consistency (Round 4 Item 2)

do {
    // (a) 4K fine micro-drag (6px change, ~1.5pt on screen): must commit change and push 1 undo entry
    var m = StudioTimelineModel(durationMS: 60_000, displayWidth: 3840, displayHeight: 2160)
    let base = m.cropRect
    var tx = StudioDragTransaction(initialSnapshot: m.currentSnapshot)
    m.resizeCrop(from: base, handle: .left, deltaX: 6, deltaY: 0)
    tx.observeCurrent(m.currentSnapshot)
    expect(tx.didMutateDuringDrag, "4K 6px resize mutates model")
    let outcome = tx.finish(model: &m)
    expectEqual(outcome, .committedChange, "4K micro-drag commits even with tiny screen displacement")
    expectEqual(m.cropRect.x, 6, "cropRect left moved to 6px")
    expectEqual(m.undoStack.count, 1, "exactly 1 undo entry pushed")
    expect(m.undo(), "undo restores 4K micro-drag")
    expectEqual(m.cropRect, base, "cropRect restored to full 4K frame")

    // (b) Drag crop out and drag back to exact original value before release:
    //     model, undoStack, and edit state remain 100% unchanged
    var mBack = StudioTimelineModel(durationMS: 60_000, displayWidth: 3840, displayHeight: 2160)
    let baseBack = mBack.cropRect
    var txBack = StudioDragTransaction(initialSnapshot: mBack.currentSnapshot)
    mBack.resizeCrop(from: baseBack, handle: .left, deltaX: 120, deltaY: 0)
    txBack.observeCurrent(mBack.currentSnapshot)
    mBack.resizeCrop(from: baseBack, handle: .left, deltaX: 0, deltaY: 0)
    txBack.observeCurrent(mBack.currentSnapshot)
    expect(txBack.didMutateDuringDrag, "drag-out-and-back observed intermediate mutation")
    let backOutcome = txBack.finish(model: &mBack)
    expectEqual(backOutcome, .unchanged, "drag-out-and-back returns .unchanged")
    expectEqual(mBack.cropRect, baseBack, "cropRect remains at original")
    expect(!mBack.canUndo, "drag-out-and-back does not pollute undoStack")

    // (c) Pure click (zero mutation) -> .unchanged, no undo entry
    var mClick = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)
    let txClick = StudioDragTransaction(initialSnapshot: mClick.currentSnapshot)
    expectEqual(txClick.finish(model: &mClick), .unchanged, "pure click returns .unchanged")
    expect(!mClick.canUndo, "pure click does not push undo entry")

    // (d) Cut edge drag out and back on legacy-range draft restores exact metadata (hasModifiedTime / legacyKeepRange)
    let legacy = StudioTimeRange(startMS: 5_000, endMS: 55_000)
    var mCut = StudioTimelineModel(
        durationMS: 60_000,
        displayWidth: 1920,
        displayHeight: 1080,
        legacyKeepRange: legacy
    )
    expect(!mCut.hasModifiedTime && mCut.legacyKeepRange == legacy, "starts with untouched legacy keep range")
    var txCutBack = StudioDragTransaction(initialSnapshot: mCut.currentSnapshot)
    _ = mCut.moveCutEdge(cutIndex: 0, isEnd: true, toMS: 8_000, recordUndo: false)
    txCutBack.observeCurrent(mCut.currentSnapshot)
    _ = mCut.moveCutEdge(cutIndex: 0, isEnd: true, toMS: 5_000, recordUndo: false)
    txCutBack.observeCurrent(mCut.currentSnapshot)
    expectEqual(txCutBack.finish(model: &mCut), .unchanged, "cut drag-out-and-back returns .unchanged")
    expect(!mCut.canUndo, "cut drag-out-and-back does not push undo")
    expect(!mCut.hasModifiedTime && mCut.legacyKeepRange == legacy, "legacy metadata restored cleanly on revert")

    // (e) Cut edge dragged out and released close to start (50ms delta) still commits
    var txCutTiny = StudioDragTransaction(initialSnapshot: mCut.currentSnapshot)
    _ = mCut.moveCutEdge(cutIndex: 0, isEnd: true, toMS: 8_000, recordUndo: false)
    txCutTiny.observeCurrent(mCut.currentSnapshot)
    _ = mCut.moveCutEdge(cutIndex: 0, isEnd: true, toMS: 5_050, recordUndo: false)
    txCutTiny.observeCurrent(mCut.currentSnapshot)
    expectEqual(txCutTiny.finish(model: &mCut), .committedChange, "cut edge released 50ms from start commits")
    expectEqual(mCut.removeRanges[0].endMS, 5_050, "cut edge keeps 50ms fine adjustment")
    expectEqual(mCut.undoStack.count, 1, "1 undo entry pushed for fine cut adjustment")
}

// MARK: - 20. Phase 2 & 3 Models Round-Trip Unknown-Field Preservation

do {
    // (a) trim_intro new mode (targets + cuts + unknown fields at every level)
    let trimJSON = """
    {
      "v": 1,
      "future_root": "keep-root",
      "trim_intro": {
        "targets": ["intro", "outro"],
        "analysis_window_ms": 600000,
        "future_trim_meta": 99,
        "items": [
          {
            "video_id": 12,
            "remove_start_ms": 0,
            "remove_end_ms": 0,
            "origin": "manual",
            "confidence": 0,
            "detect_status": "",
            "confirmed": false,
            "future_item_flag": true,
            "cuts": [
              {"kind": "intro", "status": "detected", "start_ms": 62000, "end_ms": 152000, "match_rate": 0.94, "future_cut_tag": "op"},
              {"kind": "outro", "status": "skipped", "start_ms": 0, "end_ms": 0, "match_rate": 0}
            ]
          }
        ]
      },
      "tracks": {"audio": [], "subtitle": []}
    }
    """
    let decodedTrim = try JSONDecoder().decode(EditRecipe.self, from: Data(trimJSON.utf8))
    expectEqual(decodedTrim.trimIntro?.targets, [VideoEditCutKind.intro, VideoEditCutKind.outro], "trim_intro targets decoded")
    expect(decodedTrim.trimIntro?.isNewMode == true, "trim_intro new mode detected")
    expectEqual(decodedTrim.trimIntro?.items.first?.cuts?.count, 2, "trim_intro cuts decoded")
    expectEqual(decodedTrim.trimIntro?.items.first?.cuts?[0].status, VideoEditCutStatus.detected, "intro cut status decoded")
    expectEqual(decodedTrim.trimIntro?.items.first?.cuts?[1].status, VideoEditCutStatus.skipped, "outro cut status decoded")
    expect(VideoEditCutStatus.canExport(VideoEditCutStatus.detected), "detected can export")
    expect(VideoEditCutStatus.canExport(VideoEditCutStatus.manual), "manual can export")
    expect(VideoEditCutStatus.canExport(VideoEditCutStatus.skipped), "skipped can export")
    expect(!VideoEditCutStatus.canExport(VideoEditCutStatus.unrecognized), "empty cannot export")
    expect(!VideoEditCutStatus.canExport(VideoEditCutStatus.undetected), "undetected cannot export")
    expect(!VideoEditCutStatus.canExport(VideoEditCutStatus.ambiguous), "ambiguous cannot export")
    expect(!VideoEditCutStatus.canExport(VideoEditCutStatus.unreadable), "unreadable cannot export")

    let trimOut = try JSONEncoder().encode(decodedTrim)
    let trimObj = try JSONSerialization.jsonObject(with: trimOut) as? [String: Any]
    expectEqual(trimObj?["future_root"] as? String, "keep-root", "trim recipe keeps root unknown field")
    let trimSection = trimObj?["trim_intro"] as? [String: Any]
    expectEqual(trimSection?["future_trim_meta"] as? Int, 99, "trim_intro keeps unknown field")
    let trimItem = (trimSection?["items"] as? [[String: Any]])?.first
    expectEqual(trimItem?["future_item_flag"] as? Bool, true, "trim item keeps unknown field")
    let trimCut0 = (trimItem?["cuts"] as? [[String: Any]])?.first
    expectEqual(trimCut0?["future_cut_tag"] as? String, "op", "trim cut keeps unknown field")

    // (b) merge recipe unknown-field preservation
    let mergeJSON = """
    {
      "v": 1,
      "merge": {
        "sources": [
          {"video_id": 101, "chapter_title": "第 1 段", "future_src": "s1"},
          {"video_id": 102, "chapter_title": "第 2 段"}
        ],
        "spec_source_video_id": 101,
        "output_base_name": "旅行合集",
        "write_chapters": true,
        "inherit_tags": true,
        "inherit_collections": false,
        "future_merge_opt": "keep"
      },
      "tracks": {"audio": [], "subtitle": []}
    }
    """
    let decodedMerge = try JSONDecoder().decode(EditRecipe.self, from: Data(mergeJSON.utf8))
    expectEqual(decodedMerge.merge?.sources.count, 2, "merge sources decoded")
    expectEqual(decodedMerge.merge?.specSourceVideoID, 101, "merge spec source decoded")
    expectEqual(decodedMerge.merge?.writeChapters, true, "merge write_chapters decoded")
    expectEqual(decodedMerge.merge?.inheritCollections, false, "merge inherit_collections decoded")
    let mergeOut = try JSONEncoder().encode(decodedMerge)
    let mergeObj = try JSONSerialization.jsonObject(with: mergeOut) as? [String: Any]
    let mergeSection = mergeObj?["merge"] as? [String: Any]
    expectEqual(mergeSection?["future_merge_opt"] as? String, "keep", "merge keeps unknown field")
    let mergeSrc0 = (mergeSection?["sources"] as? [[String: Any]])?.first
    expectEqual(mergeSrc0?["future_src"] as? String, "s1", "merge source keeps unknown field")

    // (c) hd_replace recipe unknown-field preservation
    let hdJSON = """
    {
      "v": 1,
      "hd_replace": {
        "long_video_id": 201,
        "hd_video_id": 202,
        "future_hd_meta": "v2",
        "segments": [
          {
            "long_start_ms": 0,
            "long_end_ms": 30000,
            "hd_start_ms": 500,
            "hd_end_ms": 30500,
            "audio_source": "long",
            "origin": "detected",
            "match_rate": 0.98,
            "status": "matched",
            "confirmed": false,
            "future_seg_flag": 123
          }
        ]
      },
      "tracks": {"audio": [], "subtitle": []}
    }
    """
    let decodedHD = try JSONDecoder().decode(EditRecipe.self, from: Data(hdJSON.utf8))
    expectEqual(decodedHD.hdReplace?.longVideoID, 201, "hd long_video_id decoded")
    expectEqual(decodedHD.hdReplace?.hdVideoID, 202, "hd hd_video_id decoded")
    expectEqual(decodedHD.hdReplace?.segments.first?.status, VideoEditHDSegmentStatus.matched, "hd segment status decoded")
    let hdOut = try JSONEncoder().encode(decodedHD)
    let hdObj = try JSONSerialization.jsonObject(with: hdOut) as? [String: Any]
    let hdSection = hdObj?["hd_replace"] as? [String: Any]
    expectEqual(hdSection?["future_hd_meta"] as? String, "v2", "hd_replace keeps unknown field")
    let hdSeg0 = (hdSection?["segments"] as? [[String: Any]])?.first
    expectEqual(hdSeg0?["future_seg_flag"] as? Int, 123, "hd segment keeps unknown field")

    // (d) analysis.cuts, EditSourceInfo & BatchMergeGroupSpec chapter_titles JSON object encoding
    let analysisJSON = """
    {
      "kind": "trim_intro",
      "status": "completed",
      "error": "",
      "window_ms": 600000,
      "cuts": [
        {"video_id": 12, "kind": "intro", "status": "detected", "start_ms": 0, "end_ms": 90000, "match_rate": 0.95, "matched_with": 5, "source": "episodes", "applied": true, "duration_ms": 2700000}
      ]
    }
    """
    let analysis = try JSONDecoder().decode(EditAnalysisResult.self, from: Data(analysisJSON.utf8))
    expectEqual(analysis.cuts.count, 1, "analysis.cuts decoded")
    expectEqual(analysis.cuts[0].source, VideoEditCutSource.episodes, "analysis.cuts source decoded")
    expectEqual(analysis.cuts[0].durationMS, 2_700_000, "analysis.cuts duration_ms decoded")

    let spec = BatchMergeGroupSpec(
        title: "旅行",
        outputBaseName: "旅行",
        mode: VideoEditMode.precise,
        videoIDs: [12, 13],
        chapterTitles: [12: "第一段", 13: "第二段"],
        specSourceVideoID: 12,
        writeChapters: true,
        inheritTags: true,
        inheritCollections: true
    )
    let specData = try JSONEncoder().encode(spec)
    let specObj = try JSONSerialization.jsonObject(with: specData) as? [String: Any]
    let chapDict = specObj?["chapter_titles"] as? [String: String]
    expectEqual(chapDict?["12"], "第一段", "BatchMergeGroupSpec encodes chapter_titles as JSON object with stringified uint keys")
    expectEqual(chapDict?["13"], "第二段", "BatchMergeGroupSpec encodes second chapter title")
}

// MARK: - 21. Library Multi-Select Pure Logic (Click, ⌘, ⇧ Range Anchor, ⌘A, LoadMore, Clear, Limits)

do {
    let page1 = [10, 20, 30, 40, 50]
    var sel = LibrarySelectionState()

    // Normal click outside selection mode does NOT trigger selection
    expect(!sel.handleCardClick(videoID: 10, orderedIDs: page1, modifier: .none), "normal click outside selection mode opens detail")
    expect(!sel.isSelecting && sel.selectedIDs.isEmpty, "still not selecting")

    // ⌘ click enters selection mode and sets anchor
    expect(sel.handleCardClick(videoID: 20, orderedIDs: page1, modifier: .command), "⌘ click enters selection mode")
    expect(sel.isSelecting && sel.selectedIDs == [20] && sel.anchorID == 20, "⌘ click selects 20 and sets anchor=20")
    expect(!sel.canMerge && !sel.canTrimIntro, "1 video disables both merge and trim_intro")

    // ⇧ click selects inclusive range [20, 30, 40] and preserves anchor=20
    expect(sel.handleCardClick(videoID: 40, orderedIDs: page1, modifier: .shift), "⇧ click selects range")
    expectEqual(sel.selectedIDs, [20, 30, 40], "⇧ click selects 20..40")
    expectEqual(sel.anchorID, 20, "⇧ click preserves anchor")
    expect(sel.canMerge && sel.canTrimIntro, "3 videos enables both merge and trim_intro")

    // Plain click while in selection mode toggles item without opening detail
    expect(sel.handleCardClick(videoID: 30, orderedIDs: page1, modifier: .none), "plain click in selection mode toggles selection")
    expectEqual(sel.selectedIDs, [20, 40], "toggling 30 removes it")
    expectEqual(sel.anchorID, 30, "plain toggle updates anchor to 30")

    // Load more appends items -> selection preserved
    let page2 = page1 + [60, 70, 80]
    sel.preserveAcrossRefresh(loadedIDs: page2)
    expectEqual(sel.selectedIDs, [20, 40], "selection preserved after load more")

    // ⌘A selects all loaded
    sel.selectAll(orderedIDs: page2)
    expectEqual(sel.selectedIDs, Set(page2), "⌘A selects all 8 loaded videos")

    // Silent refresh preserves selection
    sel.preserveAcrossRefresh(loadedIDs: page1)
    expectEqual(sel.selectedIDs, Set(page2), "selection preserved across silent refresh")
    expectEqual(sel.orderedSelectedIDs(matching: page1), [10, 20, 30, 40, 50, 60, 70, 80], "orderedSelectedIDs keeps display order then remainder")

    // Filter / search / sort / tab change clears selection
    sel.exitSelectionMode()
    expect(!sel.isSelecting && sel.selectedIDs.isEmpty && sel.anchorID == nil, "exitSelectionMode clears everything")

    // Batch count limits: 200 vs 201 vs 500 vs 501
    let ids200 = Array(1...200)
    sel.selectAll(orderedIDs: ids200)
    expect(sel.canTrimIntro && sel.canMerge, "200 videos allows both trim_intro and merge")

    let ids201 = Array(1...201)
    sel.selectAll(orderedIDs: ids201)
    expect(!sel.canTrimIntro && sel.canMerge, "201 videos disables trim_intro while allowing merge")
    expect(sel.trimIntroDisabledReason?.contains("200") == true, "trim_intro disabled reason explains 200 limit")

    let ids500 = Array(1...500)
    sel.selectAll(orderedIDs: ids500)
    expect(!sel.canTrimIntro && sel.canMerge, "500 videos allows merge")

    let ids501 = Array(1...501)
    sel.selectAll(orderedIDs: ids501)
    expect(!sel.canTrimIntro && !sel.canMerge, "501 videos disables both")
    expect(sel.mergeDisabledReason?.contains("500") == true, "merge disabled reason explains 500 limit")
}

// MARK: - 22. Multi-Output Export Summary, Per-Episode Errors & Code-Grouped Warnings (Real Backend Formats)

do {
    var warningsJSON: [String] = []
    var outputsJSON: [String] = []
    var sourcesJSON: [String] = []
    for i in 1...200 {
        let epName = "雾港 E\(i).mkv"
        sourcesJSON.append("{\"video_id\":\(i),\"name\":\"\(epName)\",\"duration_ms\":2700000,\"display_width\":1920,\"display_height\":1080,\"source_version\":\"v\(i)\"}")
        outputsJSON.append("{\"publish_mode\":\"save_copy\",\"seq\":\(i),\"video_ids\":[\(i)],\"planned_name\":\"雾港 E\(i) (去片头).mkv\",\"duration_ms\":2520000,\"estimated_bytes\":100000000,\"free_bytes\":50000000000}")
        // Real backend warning formats from services/video_edit_preflight.go (unique 《片名》 per episode!)
        if i <= 120 {
            warningsJSON.append("{\"code\":\"dolby_vision\",\"key\":\"dolby_vision:\(i)\",\"message\":\"《\(epName)》的杜比视界元数据无法保留\",\"video_id\":\(i),\"seq\":\(i)}")
        } else {
            warningsJSON.append("{\"code\":\"sidecar_unsupported\",\"key\":\"sidecar_unsupported:\(i)\",\"message\":\"《\(epName)》的旁挂字幕 .ass 不随成品复制（只处理同名 .srt）\",\"video_id\":\(i),\"seq\":\(i)}")
        }
    }
    let preflightRaw = """
    {
      "project_id": 88,
      "revision": 3,
      "kind": "trim_intro",
      "mode": "precise",
      "sources": [\(sourcesJSON.joined(separator: ","))],
      "outputs": [\(outputsJSON.joined(separator: ","))],
      "conflicts": [],
      "warnings": [\(warningsJSON.joined(separator: ","))],
      "errors": [
        {"code": "unresolved_cut", "key": "unresolved_cut:4:intro", "message": "第 4 集片头未处理", "video_id": 4, "seq": 4},
        {"code": "unresolved_cut", "key": "unresolved_cut:4:outro", "message": "第 4 集片尾未处理", "video_id": 4, "seq": 4},
        {"code": "unresolved_cut", "key": "unresolved_cut:7:outro", "message": "第 7 集片尾未处理", "video_id": 7, "seq": 7}
      ],
      "ready": false
    }
    """
    let preflight = try JSONDecoder().decode(EditPreflight.self, from: Data(preflightRaw.utf8))
    let summary = StudioExportMultiSummary.summarize(preflight: preflight)
    expectEqual(summary.outputCount, 200, "multi-output count is 200")
    expectEqual(summary.totalSourceDurationMS, Int64(200) * 2_700_000, "total source duration summed")
    expectEqual(summary.totalOutputDurationMS, Int64(200) * 2_520_000, "total output duration summed")
    expectEqual(summary.durationDeltaMS, Int64(200) * (-180_000), "total duration delta computed")
    expectEqual(summary.totalEstimatedBytes, Int64(200) * 100_000_000, "total estimated bytes summed")
    expectEqual(summary.freeBytes, 50_000_000_000, "min free bytes tracked")

    // Multi-output display distinguishes checking vs empty outputs (Item 10)
    let checkingDisplay = StudioExportMultiSummary.display(preflight: nil, isChecking: true, fallbackItemCount: 8)
    expect(checkingDisplay.outputCountText.contains("检查中"), "nil/checking preflight shows checking state")
    let emptyOutputsRaw = """
    {"project_id":89,"revision":1,"kind":"trim_intro","mode":"precise","sources":[],"outputs":[],"conflicts":[],"warnings":[],"errors":[{"code":"nothing_to_export","key":"nothing_to_export","message":"全部集都设置为不剪","video_id":0,"seq":0}],"ready":false}
    """
    let emptyPreflight = try JSONDecoder().decode(EditPreflight.self, from: Data(emptyOutputsRaw.utf8))
    let emptyDisplay = StudioExportMultiSummary.display(preflight: emptyPreflight, isChecking: false, fallbackItemCount: 8)
    expectEqual(emptyDisplay.outputCountText, "没有可导出的内容", "finished preflight with 0 outputs shows '没有可导出的内容' instead of '计算中…'")
    expect(!emptyDisplay.durationText.contains("计算中") && !emptyDisplay.sizeText.contains("计算中"), "0 outputs never shows '计算中…'")

    let errorGroups = StudioExportIssueOrganizer.groupErrors(preflight.errors, sources: preflight.sources, isMultiOutput: true)
    expectEqual(errorGroups.count, 2, "errors grouped into 2 episodes (ep 4 and ep 7)")
    expectEqual(errorGroups[0].issues.count, 2, "ep 4 has 2 errors")
    expectEqual(errorGroups[1].issues.count, 1, "ep 7 has 1 error")

    let warningGroups = StudioExportIssueOrganizer.groupWarnings(preflight.warnings, sources: preflight.sources, isMultiOutput: true)
    expectEqual(warningGroups.count, 2, "200 real per-episode warnings collapsed into 2 code-grouped checkboxes")
    expectEqual(warningGroups[0].count, 120, "first code group (dolby_vision) holds 120 keys")
    expectEqual(warningGroups[1].count, 80, "second code group (sidecar_unsupported) holds 80 keys")
    expectEqual(warningGroups[0].headlineText, "杜比视界元数据无法保留（共 120 项）", "dolby_vision uses generic code headline + count")
    expectEqual(warningGroups[1].headlineText, "非 .srt 旁挂字幕不随成品复制（共 80 项）", "sidecar_unsupported uses generic code headline + count")
    expect(warningGroups[0].canExpandDetails && warningGroups[0].rawEntries.count == 120, "grouped warnings retain all 120 raw messages for expansion")

    // Single-output mode must keep every warning individually (never collapse)
    let singleGroups = StudioExportIssueOrganizer.groupWarnings(Array(preflight.warnings.prefix(3)), sources: preflight.sources, isMultiOutput: false)
    expectEqual(singleGroups.count, 3, "single-output keeps all warnings individually")

    var ackSet: Set<String> = []
    var hiSet: Set<String> = ["dolby_vision:1", "sidecar_unsupported:121"]
    warningGroups[0].toggle(in: &ackSet, highlightedKeys: &hiSet)
    warningGroups[1].toggle(in: &ackSet, highlightedKeys: &hiSet)
    let orderedKeys = StudioExportIssueOrganizer.orderedAcknowledgedKeys(from: preflight.warnings, acknowledgedSet: ackSet)
    expectEqual(orderedKeys.count, 200, "checking 2 merged warning groups yields all 200 individual acknowledged_warnings keys")
    expectEqual(orderedKeys.first, "dolby_vision:1", "first key preserved")
    expectEqual(orderedKeys.last, "sidecar_unsupported:200", "last key preserved")
    expect(hiSet.isEmpty, "highlighted keys cleared when groups checked")
}

// MARK: - 23. Source Cleanup Logic (Partial Filtering, Default Selection, Review Gate, Partial Trash Failure)

do {
    // Partial trim_intro: ep1 & ep2 completed, ep3 failed -> ONLY ep1 & ep2 listed!
    let partialProjectRaw = """
    {
      "id": 50,
      "kind": "trim_intro",
      "title": "雾港",
      "status": "partial",
      "revision": 2,
      "mode": "precise",
      "recipe": {"v": 1},
      "items": [
        {"id": 1, "seq": 1, "status": "completed", "source_video_ids": [301], "output_video_id": 901},
        {"id": 2, "seq": 2, "status": "completed", "source_video_ids": [302], "output_video_id": 902},
        {"id": 3, "seq": 3, "status": "failed", "source_video_ids": [303]}
      ]
    }
    """
    let partialProject = try JSONDecoder().decode(EditProjectView.self, from: Data(partialProjectRaw.utf8))
    let sources = [
        EditSourceInfo(videoID: 301, name: "E01.mkv", sizeBytes: 1_000_000, sourceVersion: "sv301"),
        EditSourceInfo(videoID: 302, name: "E02.mkv", sizeBytes: 2_000_000, sourceVersion: "sv302", errorCode: VideoEditErrorCode.sourceMissing),
        EditSourceInfo(videoID: 303, name: "E03.mkv", sizeBytes: 3_000_000, sourceVersion: "sv303"),
    ]
    var state = StudioSourceCleanupLogic.buildState(project: partialProject, sources: sources)
    expectEqual(state.items.map(\.videoID), [301, 302], "partial project lists ONLY completed episodes' sources (excludes failed 303)")
    expectEqual(state.items.map(\.outputVideoID), [901, 902], "each cleanup row records its corresponding completed output_video_id")
    expect(state.items[0].isSelected && state.items[0].isAvailable, "available trim_intro source default checked")
    expect(!state.items[1].isSelected && !state.items[1].isAvailable, "missing source unchecked and unavailable")
    expect(!state.canSubmit, "cannot submit before checking review confirmation gate")

    state.hasReviewedOutputs = true
    expect(state.canSubmit, "can submit once review gate is checked and available source selected")

    // Simulate failure on 301 -> stays in list with error
    state.applyTrashResult(videoID: 301, errorMessage: "原文件已变化")
    expectEqual(state.items.first?.videoID, 301, "failed item remains in list")
    expectEqual(state.items.first?.failureMessage, "原文件已变化", "failure reason attached")
    expectEqual(state.succeededCount, 0, "succeededCount unchanged on failure")

    // Retry succeeds -> removed from list
    state.applyTrashResult(videoID: 301, errorMessage: nil)
    expect(!state.items.contains(where: { $0.videoID == 301 }), "succeeded item removed from list")
    expectEqual(state.succeededCount, 1, "succeededCount incremented")

    // HD replace: default checks ONLY long version, NOT HD version
    let hdProjectRaw = """
    {
      "id": 51,
      "kind": "hd_replace",
      "title": "长夜",
      "status": "completed",
      "revision": 2,
      "mode": "precise",
      "recipe": {"v": 1, "hd_replace": {"long_video_id": 401, "hd_video_id": 402, "segments": []}},
      "items": [
        {"id": 10, "seq": 1, "status": "completed", "source_video_ids": [401, 402], "output_video_id": 910}
      ]
    }
    """
    let hdProject = try JSONDecoder().decode(EditProjectView.self, from: Data(hdProjectRaw.utf8))
    let hdSources = [
        EditSourceInfo(videoID: 401, name: "长夜_长版.mp4", sizeBytes: 5_000_000, sourceVersion: "sv401"),
        EditSourceInfo(videoID: 402, name: "长夜_高清版.mp4", sizeBytes: 8_000_000, sourceVersion: "sv402"),
    ]
    let hdState = StudioSourceCleanupLogic.buildState(project: hdProject, sources: hdSources)
    expectEqual(hdState.items.count, 2, "HD replace lists both long and HD sources")
    expect(hdState.items[0].videoID == 401 && hdState.items[0].isSelected && hdState.items[0].roleLabel == "长版", "HD replace defaults to checking ONLY long version")
    expect(hdState.items[1].videoID == 402 && !hdState.items[1].isSelected && hdState.items[1].roleLabel == "高清版", "HD replace leaves HD version unchecked by default")
    expectEqual(hdState.items.map(\.outputVideoID), [910, 910], "both HD replace sources link to output_video_id 910")
}

// MARK: - 24. Library Multi-Select Shortcut Window & Sheet Guard

do {
    expect(
        LibrarySelectionShortcutGuard.shouldHandle(
            canUseMultiSelect: true,
            hasActiveOverlayOrSheet: false,
            eventWindowIdentifier: "main",
            mainWindowIdentifier: "main",
            windowHasAttachedSheet: false,
            isTextInputFocused: false
        ),
        "handles shortcut on main window with no sheet/overlay/text focus"
    )
    expect(
        !LibrarySelectionShortcutGuard.shouldHandle(
            canUseMultiSelect: true,
            hasActiveOverlayOrSheet: false,
            eventWindowIdentifier: "settings",
            mainWindowIdentifier: "main",
            windowHasAttachedSheet: false,
            isTextInputFocused: false
        ),
        "ignores shortcut when event belongs to non-main window (e.g. Settings)"
    )
    expect(
        !LibrarySelectionShortcutGuard.shouldHandle(
            canUseMultiSelect: true,
            hasActiveOverlayOrSheet: false,
            eventWindowIdentifier: "main",
            mainWindowIdentifier: "main",
            windowHasAttachedSheet: true,
            isTextInputFocused: false
        ),
        "ignores shortcut when main window has an attached sheet"
    )
    expect(
        !LibrarySelectionShortcutGuard.shouldHandle(
            canUseMultiSelect: true,
            hasActiveOverlayOrSheet: false,
            eventWindowIdentifier: nil,
            mainWindowIdentifier: "main",
            windowHasAttachedSheet: false,
            isTextInputFocused: false
        ),
        "ignores shortcut when event window identifier is nil"
    )

    // Hub analyzing '打开' gate (Item 6)
    expect(VideoEditProjectStatus.canOpenWhileAnalyzing(kind: VideoEditKind.trimIntro, status: VideoEditProjectStatus.analyzing),
           "Hub allows opening analyzing trim_intro project")
    expect(VideoEditProjectStatus.canOpenWhileAnalyzing(kind: VideoEditKind.hdReplace, status: VideoEditProjectStatus.analyzing),
           "Hub allows opening analyzing hd_replace project")
    expect(!VideoEditProjectStatus.canOpenWhileAnalyzing(kind: VideoEditKind.crop, status: VideoEditProjectStatus.analyzing),
           "Hub does NOT add open button for single-video analyzing crop")
    expect(!VideoEditProjectStatus.canOpenWhileAnalyzing(kind: VideoEditKind.trimIntro, status: VideoEditProjectStatus.running),
           "Hub does NOT show open button for running export")
}

// MARK: - 25. Shared libmpv EDL Builder (Comma, Chinese, Emoji UTF-8 Bytes) & shortDateTime

do {
    let emojiPath = "/Users/影库/旅行🎬, 第01集;剪辑.mkv"
    let expectedBytes = emojiPath.utf8.count
    expect(expectedBytes > emojiPath.count, "Emoji + Chinese UTF-8 byte count exceeds Swift Character count")

    let edl = StudioMPVEDLBuilder.buildURL(segments: [
        StudioMPVEDLSegment(target: emojiPath, startMS: 1500, durationMS: 3102),
        StudioMPVEDLSegment(target: "/a,b;c", startMS: 0, durationMS: 90),
    ])
    expectEqual(
        edl,
        "edl://%\(expectedBytes)%\(emojiPath),1.5,3.102;%6%/a,b;c,0,0.09",
        "Shared StudioMPVEDLBuilder formats commas, Chinese, and 4-byte emoji using UTF-8 byte count"
    )
    expectEqual(StudioMPVEDLBuilder.buildURL(segments: []), nil, "empty segment list returns nil")
    expectEqual(
        StudioMPVEDLBuilder.buildURL(segments: [StudioMPVEDLSegment(target: "", startMS: 0, durationMS: 1000)]),
        nil,
        "empty target returns nil"
    )
    expectEqual(
        StudioMPVEDLBuilder.buildURL(segments: [StudioMPVEDLSegment(target: "/a.mp4", startMS: 0, durationMS: 0)]),
        nil,
        "zero duration returns nil"
    )

    // MediaFormatting.shortDateTime distinguishes same-day timestamps
    let t1 = MediaFormatting.shortDateTime("2026-12-31T14:05:10+08:00")
    let t2 = MediaFormatting.shortDateTime("2026-12-31T15:20:30+08:00")
    expect(!t1.isEmpty && !t2.isEmpty && t1 != t2,
           "shortDateTime preserves time-of-day so same-day updates are distinct (\(t1) vs \(t2))")
}

if failures > 0 {
    fputs("StudioLogicTests: \(failures) failed out of \(checks) assertions\n", stderr)
    exit(1)
}
print("StudioLogicTests: all \(checks) assertions passed.")
