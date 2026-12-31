import AppKit
import SwiftUI

private struct WarningSheet: View {
    let api: APIClient
    let measured: (CGFloat) -> Void
    @State private var project = 81

    var body: some View {
        StudioCommonExportSheet(
            title: "导出", primaryButtonTitle: "导出", api: api, projectID: project,
            groupWarningsByCode: true, serverRevision: { 1 }, currentTracks: { EditTrackChoices() },
            commitBeforePreflight: { _ in .success(()) }, flushWithoutCommit: {},
            recheckTrigger: project, onEnqueued: {}, onDismiss: {},
            summaryContent: { _ in EmptyView() },
            extraOptions: { _, _ in
                HStack {
                    StudioChipButton(title: "精确导出") { project = 81 }
                    StudioChipButton(title: "快速") { project = 82 }
                    StudioChipButton(title: "分组") { project = 83 }
                }
            }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
    }
}

@MainActor
func warningHeights() {
    let server = HDStubServer()
    guard server.start() else { expect(false, "Start warning stub"); return }
    defer { server.stop() }
    let profile = ServerProfile(id: "studio-warning-test", name: "Stub", host: "127.0.0.1",
        port: Int(server.port), useTLS: false, fingerprint: "", isLocal: true)
    var height: CGFloat = 0
    let hosting = FirstMouseHostingView(rootView: WarningSheet(api: APIClient(profile: profile)) { height = $0 }
        .frame(width: 1060, height: 700))
    let win = makeStrictStudioWindow()
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    defer { win.contentView = nil; win.close() }

    func scroll(in root: NSView) -> NSScrollView? {
        if let view = root as? NSScrollView { return view }
        for child in root.subviews {
            if let view = scroll(in: child) { return view }
        }
        return nil
    }
    func click(_ rect: NSRect) {
        sendClick(in: win, atWindowPoint: NSPoint(x: rect.midX, y: rect.midY))
    }
    func settle(_ count: Int) {
        let deadline = Date().addingTimeInterval(3)
        while findButtonFrames(in: hosting).inScroll.count != count && Date() < deadline { pumpRunLoop() }
        pumpRunLoop(0.1)
        expect(findButtonFrames(in: hosting).inScroll.count == count, "Expected \(count) warning controls")
    }
    settle(1)
    let short = height
    var modes: [NSRect] {
        findButtonFrames(in: hosting).outsideScroll.filter { $0.height == 26 }.sorted { $0.midX < $1.midX }
    }
    guard modes.count == 3 else { expect(false, "Find mode controls"); return }
    click(modes[1])
    settle(20)
    let tall = height
    expect(short > 0 && tall - short > 100, "One warning should be much shorter than twenty (\(short) vs \(tall))")
    guard let list = scroll(in: hosting) else { expect(false, "Missing warning scroll view"); return }
    let listHeight = list.bounds.height
    expect(list.bounds.height > 0 && list.bounds.height <= 240 && (list.documentView?.bounds.height ?? 0) > list.bounds.height,
           "Twenty warnings scroll within 240 points (\(list.bounds.height))")
    click(modes[0])
    settle(1)
    expect(abs(short - height) < 2, "Switching back shrinks the sheet")
    click(modes[2])
    settle(2)
    let collapsed = height
    func toggleDetails() {
        guard let details = findButtonFrames(in: hosting).inScroll.min(by: { $0.midY < $1.midY }) else {
            expect(false, "Missing expand/collapse button")
            return
        }
        click(details)
    }
    toggleDetails()
    pumpRunLoop(0.1)
    let expanded = height
    expect(expanded > collapsed + 40, "Expanding warning details grows the sheet (\(collapsed) vs \(expanded))")
    toggleDetails()
    pumpRunLoop(0.1)
    expect(abs(collapsed - height) < 2, "Collapsing details shrinks the sheet")
    print("Warning heights: one \(short), twenty \(tall), list \(listHeight), details \(collapsed) -> \(expanded)")
}
