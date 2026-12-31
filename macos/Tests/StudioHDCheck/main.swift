import AppKit
import SwiftUI

@MainActor
private func logic() {
    let session = StudioHDEditorSession()
    expect(!session.canExport, "An empty timeline cannot export")
    let matched = EditHDSegment(longStartMS: 0, longEndMS: 1000, hdStartMS: 0, hdEndMS: 1000)
    let conflict = EditHDSegment(longStartMS: 2000, longEndMS: 3000, hdStartMS: 83, hdEndMS: 1083,
                                audioSource: "hd", status: "conflict")
    session.draft.recipe.hdReplace = EditHDRecipe(longVideoID: 10, hdVideoID: 20, segments: [matched, conflict])
    session.select(1)
    expect(session.offsetMS == 500 && session.pending == 1 && !session.canExport, "Review blocks export, starts in middle")
    session.openExport()
    expect(!session.showingExport && !session.segments[1].confirmed, "No batch acceptance of conflicts")
    expect(session.audio == nil, "Mixed audio has no active chip")
    session.useAudio("long")
    expect(session.segments.map(\.audioSource) == ["long", "long"], "Global long audio")
    session.useAudio("hd")
    expect(session.segments.map(\.audioSource) == ["hd", "hd"], "Global HD audio")
    session.undo()
    expect(session.audio == "long", "Undo global audio")
    session.redo()
    expect(session.audio == "hd", "Redo global audio")

    let frames = StudioExactFrameCatalog(windowStartMS: 0, windowEndMS: 1200, frameTimesMS: [0, 31, 83, 126, 198], isExhaustive: true)
    expect(matched.shifted(by: -1, in: frames, durationMS: 1200) == nil, "No frame before 0")
    expect(conflict.shifted(by: 1, in: frames, durationMS: 1125) == nil, "End overflow disables Later")
    var between = conflict
    between.hdStartMS = 75
    between.hdEndMS = 1075
    expect(between.shifted(by: 1, in: frames, durationMS: 1200)?.hdStartMS == 126,
           "Between timestamps, step from the first displayed frame at or after the in-point")
    let earlier = conflict.shifted(by: -1, in: frames, durationMS: 1200)
    expect(earlier?.hdStartMS == 31 && earlier?.hdEndMS == 1031, "Earlier uses real VFR timestamps and preserves length")
    let later = conflict.shifted(by: 1, in: frames, durationMS: 1126)
    expect(later?.hdStartMS == 126 && later?.hdEndMS == 1126, "Exactly touching EOF is allowed")
    session.remove()
    expect(session.pending == 0 && session.canExport && session.segments.count == 1, "Skip keeps the original picture")
    session.remove()
    expect(!session.canExport, "Cannot export all-skipped timeline")
    session.undo()
    session.undo()
    session.confirm()
    expect(session.canExport && session.segments.map(\.confirmed) == [false, true], "Individual confirmation only")
    session.openExport()
    session.cancelExport()
    expect(session.segments.map(\.confirmed) == [false, true], "Cancel leaves matched untouched")
    session.openExport()
    session.confirmMatches()
    expect(session.segments.map(\.confirmed) == [true, true], "Accept confirms matched")
    session.cancelExport()
    expect(session.segments.map(\.confirmed) == [false, true], "Cancel after warnings only reverts batch acceptance")

    let long = EditSourceInfo(videoID: 10, durationMS: 10_000)
    let hd = EditSourceInfo(videoID: 20, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1")
    let initial = StudioHDEditorView.exportRows(output: nil, long: long, hd: hd, segmentCount: 2)
    expect(initial.map(\.label) == ["替换内容", "输出画面", "文件影响"], "Omit unknown name and size before preflight")
    expect(initial.map(\.value) == ["替换 2 段 · 共 00:10", "1920 × 1080 · 25 帧/秒", "另存为新视频，原片不动"],
           "Summary uses full long duration, HD picture and copy-only policy")
    let output = try! JSONDecoder().decode(EditPreflightOutput.self, from: Data("""
    {"planned_name":"长夜 (高清).mp4","duration_ms":10000,"width":1280,"height":720,"frame_rate":"30/1",
     "estimated_bytes":1048576,"free_bytes":4194304}
    """.utf8))
    let checked = StudioHDEditorView.exportRows(output: output, long: long, hd: hd, segmentCount: 2)
    expect(checked.map(\.label) == ["成品名称", "替换内容", "输出画面", "大小约", "文件影响"], "HD replacement summary row order")
    expect(checked.first?.value == "长夜 (高清).mp4" && checked.first { $0.label == "输出画面" }?.value == "1280 × 720 · 30 帧/秒",
           "Preflight supplies final name and output specification")
    expect(checked.first { $0.label == "大小约" }?.value.contains("磁盘可用") == true, "Include known disk space")

    expect(StudioHDCalibration.correction(longMS: 100, hdMS: 141) == .advanceLong, "Long lags 41 ms")
    expect(StudioHDCalibration.correction(longMS: 141, hdMS: 100) == .advanceHD, "HD lags 41 ms")
    expect(StudioHDCalibration.correction(longMS: 100, hdMS: 140) == .none, "At threshold")
    expect(StudioHDCalibration.correction(longMS: 100, hdMS: 73) == .none, "Within threshold")
    expect(StudioHDCalibration.correction(longMS: 151, hdMS: 100, previous: .advanceLong) == .none,
           "An overshoot must not send the opposite player seeking immediately")
    let edl = StudioMPVEDLBuilder.buildURL(segments: [
        StudioMPVEDLSegment(target: "长夜, 1;.mp4", startMS: 1500, durationMS: 3102),
        StudioMPVEDLSegment(target: "/a", startMS: 0, durationMS: 90),
    ])
    expect(edl == "edl://%14%长夜, 1;.mp4,1.5,3.102;%2%/a,0,0.09", "Shared EDL uses UTF-8 byte counts and exact ms")
}

@MainActor
private func waitUntil(_ message: String, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(4)
    while !condition() && Date() < deadline { pumpRunLoop(0.03) }
    expect(condition(), message)
}

@MainActor
private func stillFlow() {
    let server = HDStubServer()
    guard server.start() else { expect(false, "Start loopback stub"); return }
    defer { server.stop() }
    let app = AppState()
    let profile = ServerProfile(id: "studio-hd-test", name: "Stub", host: "127.0.0.1", port: Int(server.port),
                                useTLS: false, fingerprint: "", isLocal: true)
    app.activeProfile = profile
    app.api = APIClient(profile: profile)
    let request = StudioEditorRequest(kind: .hdReplace, videoIDs: [10, 20], title: "长夜")
    server.complete()
    var closed = false
    let hosting = FirstMouseHostingView(rootView: StudioHDEditorView(request: request) { closed = true }
        .environment(app).frame(width: 1060, height: 700))
    let win = makeStrictStudioWindow()
    win.appearance = NSAppearance(named: .aqua)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    defer { win.contentView = nil; win.close() }
    var buttons: [NSRect] {
        let frames = findButtonFrames(in: hosting)
        return frames.inScroll + frames.outsideScroll
    }
    func click(_ rect: NSRect?, _ label: String) {
        guard let rect else { expect(false, "No hit target for \(label)"); return }
        sendClick(in: win, atWindowPoint: NSPoint(x: rect.midX, y: rect.midY))
    }
    waitUntil("Initial pair rendered") { stillColors(in: hosting) == ["G", "B"] }
    let clips = buttons.filter { $0.height == 40 && $0.midY < 80 }.sorted { $0.minX < $1.minX }
    let steps = buttons.filter { $0.midX > 800 && $0.height == 30 }.sorted {
        $0.midY == $1.midY ? $0.midX < $1.midX : $0.midY > $1.midY
    }
    guard steps.count >= 2 else { expect(false, "Frame buttons available"); return }
    let earlier = steps[0], later = steps[1]

    let slow = server.holdNextHDStill()
    click(later, "晚一帧")
    waitUntil("HD frame 4040 requested") { server.snapshot.positions[20] == 4040 }
    expect(stillColors(in: hosting) == ["G", "B"], "Keep both old frames while waiting for HD")
    expect(!hasVisibleStillSpinner(in: hosting), "No spinner flash on a quick adjustment")
    pumpRunLoop(0.35)
    expect(stillColors(in: hosting) == ["G", "B"], "Slow HD frame must not black out either half")
    expect(hasVisibleStillSpinner(in: hosting), "Light mode shows a bright spinner during a slow adjustment")
    slow.signal()
    waitUntil("Replace the pair once HD arrives") { stillColors(in: hosting) == ["G", "GB"] }
    expect(!hasVisibleStillSpinner(in: hosting), "Spinner disappears with the new pair")

    let stale = server.holdNextHDStill()
    click(earlier, "早一帧")
    waitUntil("First rapid click reached the server") { server.snapshot.positions[20] == 4000 }
    let latest = server.holdNextHDStill()
    click(earlier, "再早一帧")
    waitUntil("Second rapid click reached the server") { server.snapshot.positions[20] == 3960 }
    expect(stillColors(in: hosting) == ["G", "GB"], "Rapid clicks keep the last complete pair")
    latest.signal()
    waitUntil("Render most recent frame") { stillColors(in: hosting) == ["G", "RB"] }
    stale.signal()
    pumpRunLoop(0.15)
    expect(stillColors(in: hosting) == ["G", "RB"], "A late response cannot replace the latest pair")

    let failure = server.holdNextHDStill(fail: true)
    click(later, "晚一帧")
    waitUntil("Failing request reached the server") { server.snapshot.positions[20] == 4000 }
    expect(stillColors(in: hosting) == ["G", "RB"], "Retain previous pair until failure is known")
    failure.signal()
    var retry: NSRect? { buttons.first { $0.midX < 750 && $0.midY > 250 && $0.midY < 550 && $0.height == 30 } }
    waitUntil("Frame failure offers retry") { retry != nil }
    expect(stillColors(in: hosting) == ["", ""], "Failure clears both frames")
    click(retry, "重试")
    waitUntil("Retry loads the current pair") { stillColors(in: hosting) == ["G", "B"] }

    let end = server.holdNextHDStill()
    let transport = buttons.filter { $0.height == 32 && $0.midY < 160 && $0.midX < 160 }
    click(transport.max { $0.midX < $1.midX }, "段尾")
    waitUntil("Seeking requests both end frames") {
        server.snapshot.positions[10] == 7960 && server.snapshot.positions[20] == 5960
    }
    expect(stillColors(in: hosting) == ["G", "B"], "A new long frame cannot be paired with the old HD frame")
    end.signal()
    waitUntil("Seeking replaces both halves together") { stillColors(in: hosting) == ["B", "G"] }

    let switching = server.holdNextHDStill()
    click(clips.first, "第一段")
    waitUntil("First frame at or after midpoint 1500 ms") { server.snapshot.positions[10] == 1520 && server.snapshot.positions[20] == 1520 }
    expect(stillColors(in: hosting) == ["", ""], "Switching clears the old pair and hides the new long frame until HD arrives")
    expect(hasVisibleStillSpinner(in: hosting), "A blank canvas shows a visible spinner immediately")
    switching.signal()
    waitUntil("Both new segment frames become visible together") { stillColors(in: hosting) == ["RG", "RG"] }
    let audioButtons = buttons.filter { $0.height == 26 && $0.midX > 800 }
    let audioY = audioButtons.map(\.midY).min()
    click(audioButtons.filter { $0.midY == audioY }.max { $0.midX < $1.midX }, "用高清版")
    let draft = app.activeStudioSession as? StudioDraftSession
    defer { if !closed { draft?.shutdownImmediately() } }
    server.failOneSave()
    sendKey(in: win, code: 53, characters: "\u{1b}")
    waitUntil("Escape waits for a failed save just like Back") { draft?.pendingCloseFailure != nil && !closed }
    sendKey(in: win, code: 53, characters: "\u{1b}")
    waitUntil("Escape retries the pending close and returns") { closed }
    expect(server.snapshot.segments.allSatisfy { $0["audio_source"] as? String == "hd" },
           "Escape preserves the last audio change before leaving")
    expect(server.snapshot.errors.isEmpty, "No unexpected frame requests")
}

@MainActor
private func windowFlow(_ appearance: NSAppearance.Name) {
    let server = HDStubServer()
    guard server.start() else { expect(false, "Start loopback stub"); return }
    defer { server.stop() }
    let app = AppState()
    let profile = ServerProfile(id: "studio-hd-test", name: "Stub", host: "127.0.0.1", port: Int(server.port),
                                useTLS: false, fingerprint: "", isLocal: true)
    app.activeProfile = profile
    app.api = APIClient(profile: profile)
    let request = StudioEditorRequest(kind: .hdReplace, videoIDs: [10, 20], title: "长夜")
    var closed = false
    let hosting = FirstMouseHostingView(rootView: StudioHDEditorView(request: request) { closed = true }
        .environment(app).frame(width: 1060, height: 700))
    func open() -> NSWindow {
        let window = makeStrictStudioWindow()
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        hosting.frame = window.contentView!.bounds
        window.orderBack(nil)
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.1)
        return window
    }
    var win = open()
    func detach() {
        win.contentView = nil
        win.close()
        pumpRunLoop(0.05)
    }
    defer { detach() }
    var draft: StudioDraftSession? { app.activeStudioSession as? StudioDraftSession }
    var buttons: [NSRect] {
        let frames = findButtonFrames(in: hosting)
        return frames.inScroll + frames.outsideScroll
    }
    func click(_ rect: NSRect?, _ label: String) {
        guard let rect else { expect(false, "No hit target for \(label)"); return }
        let pt = NSPoint(x: rect.midX, y: rect.midY)
        sendClick(in: win, atWindowPoint: pt)
    }
    waitUntil("Opening starts analysis") { server.snapshot.polls > 0 }
    detach()
    win = open()
    waitUntil("Reopen resumes monitoring") { server.snapshot.polls >= 2 }
    expect(server.snapshot.cancels == 0 && server.snapshot.starts == 1, "Closing never cancels or restarts analysis")
    if appearance == .aqua {
        click(buttons.first { $0.midY == win.frame.height - 27 && $0.midX < 140 }, "返回")
        expect(closed && server.snapshot.cancels == 0 && server.snapshot.analyzing, "Back leaves alignment running")
        detach()
        closed = false
        win = open()
        waitUntil("Resume after Back") { draft?.project?.status == "analyzing" && server.snapshot.polls >= 3 }
        click(buttons.first { $0.height == 30 && $0.midX < 800 }, "取消对齐")
        waitUntil("Explicit Cancel stops analysis") { server.snapshot.cancels == 1 && draft?.project?.analysis?.status == "cancelled" }
        detach()
        win = open()
        waitUntil("Reopen a cancelled draft") { draft?.sources.count == 2 }
        expect(server.snapshot.starts == 1, "An already analysed empty project does not auto-start")
        var emptyButtons: [NSRect] { buttons.filter { $0.height == 30 && $0.midX < 800 }.sorted { $0.midX < $1.midX } }
        click(emptyButtons.first, "重新对齐")
        waitUntil("Restart after cancellation") { server.snapshot.starts == 2 }
        server.complete(empty: true)
        waitUntil("No matches offers two actions") { draft?.project?.analysis?.status == "completed" && emptyButtons.count == 2 }
        click(emptyButtons.last, "换一部高清版")
        expect(app.pickedLong?.id == 10 && app.pickedLong?.height == 720, "Reuses picker with original long movie")
        click(emptyButtons.first, "重新对齐")
        waitUntil("Restart after zero matches") { server.snapshot.starts == 3 }
    }
    server.complete()
    waitUntil("Analysis completed and both paused stills loaded") { server.snapshot.stills >= 2 }
    pumpRunLoop(0.2)

    expect(server.snapshot.positions[10] == 6000 && server.snapshot.positions[20] == 4000,
           "First unresolved interval selected before any click")
    var hasTallFocusRing: Bool { buttons.contains { $0.height > win.frame.height / 2 } }
    expect(!hasTallFocusRing, "No system focus ring spanning the picture")
    expect(focusedHandleX(in: hosting) != nil, "Opening highlights the circular grip")
    let export = buttons.first { $0.midY == win.frame.height - 27 && $0.maxX > 1000 }
    var sheet: [NSRect] { buttons.filter { $0.midX > 500 && $0.midX < 780 && $0.midY > 170 && $0.midY < 420 && $0.height <= 32 } }
    click(export, "disabled export")
    expect(sheet.isEmpty && server.snapshot.exportCalls.isEmpty, "No early export with a conflict")
    let clips = buttons.filter { $0.height == 40 && $0.midY < 80 }.sorted { $0.minX < $1.minX }
    expect(clips.count == 2, "Both HD intervals are selectable")
    click(clips.first, "第一段")
    waitUntil("First frame at or after midpoint 1500 ms") { server.snapshot.positions[10] == 1520 && server.snapshot.positions[20] == 1520 }
    click(clips.last, "第二段")
    waitUntil("Second clip previews different source timestamps") {
        server.snapshot.positions[10] == 6000 && server.snapshot.positions[20] == 4000
    }
    let transport = buttons.filter { $0.height == 32 && $0.midY < 160 && $0.midX < 160 }.sorted { $0.minX < $1.minX }
    click(transport.last, "段尾")
    waitUntil("End uses last real frame before exclusive bound") {
        server.snapshot.positions[10] == 7960 && server.snapshot.positions[20] == 5960
    }
    click(transport.first, "段首")
    waitUntil("Beginning uses each source in-point") { server.snapshot.positions[10] == 4000 && server.snapshot.positions[20] == 2000 }
    let inspector = buttons.filter { $0.midX > 800 && $0.height == 30 }.sorted {
        $0.midY == $1.midY ? $0.midX < $1.midX : $0.midY > $1.midY
    }
    guard inspector.count == 5 else { expect(false, "Expected adjustment, decision and alignment buttons"); return }
    click(inspector[1], "晚一帧")
    expect(draft?.recipe.hdReplace?.segments.last?.hdStartMS == 2040, "Later moves HD to real next frame")
    for character in ["Z", "z"] {
        sendKey(in: win, code: 6, characters: "z", modifiers: .command)
        expect(draft?.recipe.hdReplace?.segments.last?.hdStartMS == 2000, "Command-Z undoes one frame adjustment")
        sendKey(in: win, code: 6, characters: character, modifiers: [.command, .shift])
        expect(draft?.recipe.hdReplace?.segments.last?.hdStartMS == 2040, "Shift-Command-Z redoes one frame adjustment (\(character))")
    }
    click(buttons.first { $0.midY == win.frame.height - 27 && $0.midX > 850 && $0.midX < 910 }, "撤销")
    expect(draft?.recipe.hdReplace?.segments.last?.hdStartMS == 2000, "Top-bar undo restores original alignment")
    click(inspector[2], "对上了")
    expect(draft?.recipe.hdReplace?.segments.map(\.confirmed) == [false, true], "First pending segment was preselected")
    let starts = server.snapshot.starts
    click(inspector[4], "重新对齐")
    waitUntil("Realign started") { server.snapshot.starts == starts + 1 }
    expect(server.snapshot.analyzedInputs.last?.last?["confirmed"] as? Bool == true, "Realign sees flushed manual confirmation")
    server.complete()
    waitUntil("New result retained manual decision") {
        draft?.project?.status == "draft" && draft?.recipe.hdReplace?.segments.map(\.confirmed) == [false, true]
    }
    pumpRunLoop(0.2)
    let audio = buttons.filter { $0.midX > 800 && $0.height == 26 }.min { $0.midY < $1.midY }
    click(buttons.filter { $0.height == 26 && $0.midY == audio?.midY }.max { $0.midX < $1.midX }, "用高清版")
    detach()
    win = open()
    waitUntil("Immediate close and reopen keeps audio edits") {
        draft?.recipe.hdReplace?.segments.map(\.audioSource) == ["hd", "hd"] && draft?.sources.count == 2
    }
    pumpRunLoop(0.15)
    if appearance == .aqua {
        let longAudio = buttons.filter { $0.height == 26 && $0.midY == audio?.midY }.min { $0.midX < $1.midX }
        let original = draft?.recipe
        let saves = server.snapshot.puts
        let panel = NSPoint(x: 980, y: 90)
        let light = sampleBrightness(in: hosting, at: panel)
        click(export, "导出…")
        expect(sheet.count == 2, "Export sheet visible before clicking its backdrop")
        let shaded = sampleBrightness(in: hosting, at: panel)
        expect(light > 0.9 && shaded < 0.5, "Light inspector is dark under the backdrop (before \(light), after \(shaded))")
        if let export {
            let button = sampleBrightness(in: hosting, at: NSPoint(x: export.minX + 10, y: export.midY))
            expect(button < 0.12, "Enabled export button stays dark without disabled-state fading (\(button))")
        }
        sendKey(in: win, code: 49, characters: " ")
        click(longAudio, "遮罩下的用长版")
        expect(sheet.isEmpty, "Click over a covered button dismisses the sheet")
        expect(original?.hdReplace?.segments.first?.audioSource == "hd" && draft?.recipe == original,
               "Backdrop click must not reach the audio selector")
        expect(server.snapshot.puts == saves && server.snapshot.exportCalls.isEmpty,
               "Backdrop dismisses without confirming, checking or queueing")
    }
    click(export, "导出…")
    expect(sheet.count == 2, "Export is open before Escape")
    sendKey(in: win, code: 53, characters: "\u{1b}")
    expect(sheet.isEmpty && !closed && draft?.isTerminated == false, "One Escape closes only the export sheet")
    expect(server.snapshot.exportCalls.isEmpty && draft?.recipe.hdReplace?.segments.first?.confirmed == false,
           "Escape does not accept automatic matches")

    let beforeExport = focusedHandleX(in: hosting)
    click(export, "导出…")
    expect(sheet.count == 2, "Top bar opens the common sheet")
    expect(!hasTallFocusRing && focusedHandleX(in: hosting) == nil, "No divider focus effect over export")
    sendKey(in: win, code: 124, characters: "\u{f703}", modifiers: [.numericPad, .function])
    let puts = server.snapshot.puts
    click(sheet.min { $0.midX < $1.midX }, "取消")
    expect(sheet.isEmpty && server.snapshot.puts == puts && server.snapshot.exportCalls.isEmpty && draft?.recipe.hdReplace?.segments.first?.confirmed == false, "Cancel never writes or checks")
    guard let beforeExport, let restored = focusedHandleX(in: hosting) else {
        expect(false, "Dismissing export restores the grip focus")
        return
    }
    expect(abs(restored - beforeExport) < 1, "The divider did not receive the arrow while export was open")
    sendKey(in: win, code: 123, characters: "\u{f702}", modifiers: [.numericPad, .function])
    expect(focusedHandleX(in: hosting).map { $0 < restored - 1 } == true, "Left arrow moves the focused grip")
    sendKey(in: win, code: 124, characters: "\u{f703}", modifiers: [.numericPad, .function])
    expect(focusedHandleX(in: hosting).map { abs($0 - restored) < 1 } == true, "Right arrow moves the grip back")
    click(export, "导出…")
    let gate = server.holdQueue()
    click(sheet.max { $0.midX < $1.midX }, "导出")
    waitUntil("Queue request in flight") { server.snapshot.exportCalls.last == "queue" }
    sendKey(in: win, code: 53, characters: "\u{1b}")
    expect(!sheet.isEmpty && !closed, "Escape cannot dismiss a submitting export")
    gate.signal()
    waitUntil("Queue success closes editor") { closed }
    expect(server.snapshot.exportCalls == ["confirmed", "preflight", "queue"], "Confirm, preflight, then queue: \(server.snapshot.exportCalls)")
    expect(server.snapshot.errors.isEmpty, "No unexpected requests: \(server.snapshot.errors)")
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.prohibited)
    signal(SIGPIPE, SIG_IGN)
    logic()
    windowFlow(.darkAqua)
    windowFlow(.aqua)
    stillFlow()
    warningHeights()

    if failures > 0 {
        fputs("StudioHDCheck: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioHDCheck: all \(checks) assertions passed.")
}
