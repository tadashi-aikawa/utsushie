import AppKit
import Testing
import UtsushieCore
@testable import Utsushie

@MainActor
private func uiBitmap(width: Int = 160, height: Int = 100, draw: () -> Void) throws -> CGImage {
    let context = try AnnotationRenderer.bitmap(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return try #require(context.makeImage())
}
private func uiPixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
    let data = try #require(image.dataProvider?.data) as Data
    let offset = (image.height - 1 - y) * image.bytesPerRow + x * 4
    return data[offset..<(offset + 4)].map(Int.init)
}

@MainActor @Test func selectionKeepsAllPixelsInsideClearAndUsesIndigoWithPaperOutside() throws {
    let rect = CGRect(x: 30, y: 20, width: 90, height: 50)
    let image = try uiBitmap { UIDrawing.selection(rect, video: false) }
    for y in 20..<70 { for x in 30..<120 {
        #expect(try uiPixel(image, x: x, y: y)[3] == 0)
    }}
    #expect(try uiPixel(image, x: 26, y: 25) == [66, 112, 192, 255])
    #expect(try uiPixel(image, x: 23, y: 30) == [243, 235, 218, 255])
    let video = try uiBitmap { UIDrawing.selection(rect, video: true) }
    #expect(try uiPixel(video, x: 26, y: 25) == [229, 53, 42, 255])
    #expect(try uiPixel(video, x: 23, y: 30) == [255, 255, 255, 255])
}

@MainActor @Test func overlayCurtainOnlyDimsOutsideSelectionIncludingAcrossScreenEdge() throws {
    let selected = CGRect(x: -20, y: 20, width: 100, height: 50)
    let image = try uiBitmap {
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: 160, height: 100).fill()
        UIDrawing.curtain(CGRect(x: 0, y: 0, width: 160, height: 100), selection: selected)
    }
    #expect(try uiPixel(image, x: 20, y: 40) == [255, 255, 255, 255])
    let outside = try uiPixel(image, x: 120, y: 40)
    #expect(abs(outside[0] - 148) <= 1 && outside[0] == outside[1] && outside[1] == outside[2])
}

@MainActor @Test func recordingCurtainCarriesTheSelectionLookAndDrawsNothingBeforeReveal() throws {
    let view = RecordingCurtainView(frame: CGRect(x: 0, y: 0, width: 200, height: 140))
    view.screenFrame = CGRect(x: 100, y: 50, width: 200, height: 140)
    view.visibleFrame = CGRect(x: 0, y: 0, width: 200, height: 116)
    view.selection = CGRect(x: 140, y: 80, width: 100, height: 50)
    view.showsBadge = true
    view.setBadge("0:12")
    let hidden = try uiBitmap(width: 200, height: 140) { view.draw(view.bounds) }
    for (x, y) in [(10, 10), (36, 35), (52, 101), (90, 55)] { #expect(try uiPixel(hidden, x: x, y: y)[3] == 0) }
    view.revealed = true
    let image = try uiBitmap(width: 200, height: 140) { view.draw(view.bounds) }
    // 範囲選択と同じ42%の暗幕・外側の赤い鉤。範囲の中は透明のまま。
    #expect(abs(try uiPixel(image, x: 10, y: 10)[3] - 107) <= 1)
    for y in 30..<80 { for x in 40..<140 { #expect(try uiPixel(image, x: x, y: y)[3] == 0) } }
    #expect(try uiPixel(image, x: 36, y: 35) == [229, 53, 42, 255])
    // 寸法のバッジと同じ範囲の上10ptに、赤い●の経過時間。
    #expect(try uiPixel(image, x: 52, y: 101) == [229, 53, 42, 255])
    view.showsBadge = false
    let other = try uiBitmap(width: 200, height: 140) { view.draw(view.bounds) }
    #expect(try uiPixel(other, x: 52, y: 101) != [229, 53, 42, 255])
}

@MainActor @Test func recordingCurtainKeepsExcludedPanelsAndCoversDisplaysAddedWhileRecording() throws {
    let border = RecordingBorder()
    defer { border.close() }
    let main = RecordingBorder.Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 300, height: 200),
                                      visibleFrame: CGRect(x: 0, y: 0, width: 300, height: 176))
    let added = RecordingBorder.Screen(id: 2, frame: CGRect(x: 300, y: 0, width: 200, height: 150),
                                       visibleFrame: CGRect(x: 300, y: 0, width: 200, height: 150))
    border.sync(screens: [main])
    border.reveal()
    border.move(to: CGRect(x: 20, y: 20, width: 100, height: 60))
    border.setElapsed("0:03")
    let recorded = try #require(border.panels.first)
    // 録画のフィルターは開始時のウィンドウ番号で除外するので、残る画面のパネルは作り直さない。
    border.sync(screens: [main, added])
    #expect(border.panels.count == 2 && border.panels[0] === recorded)
    let view = try #require(border.panels[1].contentView as? RecordingCurtainView)
    #expect(view.revealed && view.screenFrame == added.frame && view.selection == CGRect(x: 20, y: 20, width: 100, height: 60))
    // ウィンドウが増えた画面へ移ったら、バッジもそちらへ移す。
    border.move(to: CGRect(x: 320, y: 20, width: 100, height: 60))
    #expect(view.badgeText == "0:03")
    #expect((recorded.contentView as? RecordingCurtainView)?.badgeText == nil)
    border.sync(screens: [added])
    #expect(border.panels.count == 1 && border.panels[0].contentView === view)
}

@MainActor @Test func recordingCurtainFollowsTheRecordedDisplayWhenDisplaysAreRearranged() throws {
    let border = RecordingBorder()
    defer { border.close() }
    let main = RecordingBorder.Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 300, height: 200),
                                      visibleFrame: CGRect(x: 0, y: 0, width: 300, height: 176))
    let external = RecordingBorder.Screen(id: 2, frame: CGRect(x: 300, y: 0, width: 200, height: 150),
                                          visibleFrame: CGRect(x: 300, y: 0, width: 200, height: 150))
    border.sync(screens: [main, external])
    border.move(to: CGRect(x: 320, y: 20, width: 100, height: 60))
    // 外部画面を主画面の左へ移しても、録画はディスプレイ内の座標で範囲を固定している。
    let left = RecordingBorder.Screen(id: 2, frame: CGRect(x: -200, y: 0, width: 200, height: 150),
                                      visibleFrame: CGRect(x: -200, y: 0, width: 200, height: 150))
    border.sync(screens: [main, left])
    for panel in border.panels {
        #expect((panel.contentView as? RecordingCurtainView)?.selection == CGRect(x: -180, y: 20, width: 100, height: 60))
    }
    // 解像度を変えて高さが変わっても、録画と同じく画面の左上からの位置を保つ。上端から70pt下。
    let taller = RecordingBorder.Screen(id: 2, frame: CGRect(x: -200, y: 0, width: 240, height: 180),
                                        visibleFrame: CGRect(x: -200, y: 0, width: 240, height: 180))
    border.sync(screens: [main, taller])
    for panel in border.panels {
        #expect((panel.contentView as? RecordingCurtainView)?.selection == CGRect(x: -180, y: 50, width: 100, height: 60))
    }
}

@MainActor @Test func recordingBadgeMovingToAnAddedDisplayRedrawsTheOldOne() throws {
    let border = RecordingBorder()
    defer { border.close() }
    let main = RecordingBorder.Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 300, height: 200),
                                      visibleFrame: CGRect(x: 0, y: 0, width: 300, height: 176))
    let added = RecordingBorder.Screen(id: 2, frame: CGRect(x: 300, y: 0, width: 300, height: 200),
                                       visibleFrame: CGRect(x: 300, y: 0, width: 300, height: 200))
    border.sync(screens: [main])
    border.reveal()
    border.move(to: CGRect(x: 250, y: 20, width: 200, height: 60))
    border.setElapsed("0:03")
    let old = try #require(border.panels.first?.contentView as? RecordingCurtainView)
    #expect(old.badgeText == "0:03")
    old.display()
    // はみ出した側に画面が増え、バッジがそちらへ移る。止まった古いバッジを残さない。
    border.sync(screens: [main, added])
    #expect(old.badgeText == nil && !old.showsBadge && old.needsDisplay)
    #expect((border.panels[1].contentView as? RecordingCurtainView)?.badgeText == "0:03")
}

@MainActor @Test func recordingCurtainDrawsFullDisplayCornersInside() throws {
    let view = RecordingCurtainView(frame: CGRect(x: 0, y: 0, width: 200, height: 140))
    view.screenFrame = CGRect(x: 100, y: 50, width: 200, height: 140)
    view.visibleFrame = CGRect(x: 0, y: 0, width: 200, height: 116)
    view.selection = view.screenFrame
    view.revealed = true
    let image = try uiBitmap(width: 200, height: 140) { view.draw(view.bounds) }
    // くり抜きが画面いっぱいなので暗幕は無く、鉤は内側4ptに出る。
    #expect(try uiPixel(image, x: 100, y: 70)[3] == 0)
    #expect(try uiPixel(image, x: 4, y: 10) == [229, 53, 42, 255])
}

@MainActor @Test func cardButtonsUsePresentationFramesAndEnableVideoEditing() throws {
    let artifact = SharedArtifact(url: URL(fileURLWithPath: "/tmp/test.mp4"), kind: .mp4, width: 330, height: 210, byteCount: 88_064, duration: 12)
    let card = ThumbnailCard(artifact: artifact, image: nil, copied: true, seconds: 5, finalizing: false)
    defer { card.panel.close() }
    let view = try #require(card.panel.contentView as? ThumbnailView)
    let buttons = view.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    #expect(buttons.count == 5)
    for (index, action) in CardAction.allCases.enumerated() {
        #expect(buttons[index].frame == CardPresentation.button(action))
        #expect(buttons[index].acceptsFirstMouse(for: nil))
    }
    #expect(buttons[0].isEnabled)
    // 動画はピン留めできない。
    #expect(!buttons[1].isEnabled && buttons[1].toolTip == "画像をピン留め P")
    #expect(buttons[2...4].allSatisfy { $0.isEnabled })
    // 任意のプレビュー出力先は検証用。実際のカードを表示せずに描画する。
    if let directory = ProcessInfo.processInfo.environment["UTSUSHIE_UI_PREVIEW_DIR"] {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("card.png"))
        card.trash()
        let confirming = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: confirming)
        try confirming.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("card-trash.png"))
        card.disarmTrash(.escape)
        let overlay = OverlayView(frame: CGRect(x: 0, y: 0, width: 1000, height: 350))
        let controller = OverlayController()
        overlay.controller = controller
        let mouse = NSEvent.mouseLocation
        overlay.screenFrame = CGRect(x: mouse.x - 500, y: mouse.y - 175, width: 1000, height: 350)
        let overlayBitmap = try #require(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
        overlay.cacheDisplay(in: overlay.bounds, to: overlayBitmap)
        try overlayBitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("overlay.png"))
        var videoState = CaptureState()
        _ = videoState.key(48, hasLast: false)
        let videoController = OverlayController(state: videoState)
        overlay.controller = videoController
        let videoBitmap = try #require(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
        overlay.cacheDisplay(in: overlay.bounds, to: videoBitmap)
        try videoBitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("overlay-video.png"))
        overlay.controller = controller
        controller.showError(CaptureError.unavailable("Chrome撮影にはアクセシビリティの許可が必要です。Escで閉じ、システム設定で許可してください。"))
        let errorBitmap = try #require(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
        overlay.cacheDisplay(in: overlay.bounds, to: errorBitmap)
        try errorBitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("overlay-error.png"))
    }
}

@MainActor @Test func overlayKeepsTheRequestedVideoAreaUntilTheRecordingCurtainTakesOver() throws {
    let overlay = OverlayController()
    defer { overlay.close() }
    let last = CGRect(x: 40, y: 40, width: 120, height: 80)
    overlay.show(last: last)
    func key(_ code: UInt16) throws {
        NSApp.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code)))
    }
    try key(48)
    #expect(overlay.state.output == .video)
    var requests: [CGRect] = []
    overlay.onCapture = { request, _, _ in requests.append(request.rect) }
    overlay.repeatCapture()
    // 録画の準備の間も、依頼した範囲だけをくり抜き、カーソル下のウィンドウの強調や前回枠へ戻さない。
    #expect(requests == [last])
    #expect(overlay.requested == last && overlay.selection == last && overlay.highlighted == nil && overlay.displayedLast == nil)
    overlay.mouseMoved()
    #expect(overlay.selection == last && overlay.highlighted == nil)
    // 準備中は、表示だけが変わって録画の対象と食い違う操作を受けない。
    try key(48); try key(36)
    overlay.repeatCapture()
    #expect(overlay.state.output == .video && requests == [last] && overlay.requested == last)
    // 開始に失敗したら、選び直せるよう普段の表示へ戻す。
    overlay.showError(CaptureError.unavailable("失敗"))
    #expect(overlay.requested == nil && overlay.displayedLast == last)
    // Escの取り消しは準備中も受ける。
    var cancelled = false
    overlay.onCancel = { cancelled = true }
    overlay.repeatCapture()
    try key(53)
    #expect(cancelled && !overlay.isVisible && overlay.requested == nil)
}
