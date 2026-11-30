import AppKit
import ImageIO
import Testing
import UtsushieCore
@testable import Utsushie

private func annotationFixture(width: Int = 160, height: Int = 100, patterned: Bool = false) throws -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    if patterned {
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            bytes[i] = UInt8((x * 11) % 256); bytes[i + 1] = UInt8((y * 13) % 256); bytes[i + 2] = UInt8((x + y) % 256)
        }}
    }
    let data = Data(bytes)
    let provider = try #require(CGDataProvider(data: data as CFData))
    return try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
}
private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
    let bytes = try #require(image.dataProvider?.data) as Data
    let i = y * image.bytesPerRow + x * 4
    return bytes[i..<(i + 4)].map(Int.init)
}
@MainActor @Test func annotationCompositionPreservesOriginalOrientation() throws {
    let original = try annotationFixture(patterned: true)
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument())
    for (x, y) in [(0, 0), (40, 10), (10, 80), (159, 99)] {
        #expect(try pixel(image, x: x, y: y) == pixel(original, x: x, y: y))
    }
}
@MainActor @Test func annotationRectangleIsRedAtTopAndHasWhiteEdges() throws {
    let rectangle = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 15), end: CGPoint(x: 120, y: 45))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [rectangle]))
    let red = try pixel(image, x: 70, y: 15)
    #expect(abs(red[0] - 229) <= 1 && abs(red[1] - 53) <= 1 && abs(red[2] - 42) <= 1)
    #expect(try pixel(image, x: 70, y: 12) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 70, y: 80) == [255, 255, 255, 255])
}
@MainActor @Test func annotationSpotlightHolesFormUnionAndDoNotDimAnnotations() throws {
    let spots = [Annotation(tool: .spotlight, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 90, y: 60)),
                 Annotation(tool: .spotlight, start: CGPoint(x: 60, y: 20), end: CGPoint(x: 140, y: 70))]
    let rectangle = Annotation(tool: .rectangle, start: CGPoint(x: 30, y: 80), end: CGPoint(x: 120, y: 95))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: spots + [rectangle]))
    #expect(try pixel(image, x: 40, y: 30) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 75, y: 30) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 120, y: 30) == [255, 255, 255, 255])
    let outside = try pixel(image, x: 5, y: 5)
    #expect(abs(outside[0] - 127) <= 1 && outside[0] == outside[1] && outside[1] == outside[2])
    #expect(try pixel(image, x: 70, y: 80)[0...2] == [229, 53, 42])
}
@MainActor @Test func annotationMosaicUsesBlockAverageAndLeavesOutsideUntouched() throws {
    let original = try annotationFixture(patterned: true)
    let mosaic = Annotation(tool: .mosaic, start: CGPoint(x: 16, y: 8), end: CGPoint(x: 41, y: 33))
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [mosaic]))
    var sum = [Int](repeating: 0, count: 4)
    // 粒は1xで15px。
    for y in 8..<23 { for x in 16..<31 {
        let p = try pixel(original, x: x, y: y)
        for i in 0..<4 { sum[i] += p[i] }
    }}
    let average = sum.map { ($0 + 112) / 225 }
    #expect(try pixel(image, x: 16, y: 8) == average)
    #expect(try pixel(image, x: 30, y: 22) == average)
    #expect(try pixel(image, x: 2, y: 2) == pixel(original, x: 2, y: 2))
    #expect(try pixel(image, x: 16, y: 80) == pixel(original, x: 16, y: 80))
}
@MainActor @Test func annotationArrowPointsToEndpoint() throws {
    let arrow = Annotation(tool: .arrow, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 130, y: 20))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [arrow]))
    #expect(try pixel(image, x: 60, y: 20)[0...2] == [229, 53, 42])
    #expect(try pixel(image, x: 124, y: 20)[0...2] == [229, 53, 42])
    #expect(try pixel(image, x: 60, y: 80) == [255, 255, 255, 255])
}
@MainActor @Test func annotationTextAndNumberRemainAboveSpotlight() throws {
    let style = AnnotationStyle()
    let size = AnnotationRenderer.textSize("手順\n次へ", style: style)
    #expect(size.height > AnnotationRenderer.textSize("手順", style: style).height)
    let label = Annotation(tool: .text, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 20 + size.width, y: 10 + size.height), text: "手順\n次へ")
    let number = Annotation(tool: .number, start: CGPoint(x: 130, y: 30))
    let spot = Annotation(tool: .spotlight, start: CGPoint(x: 110, y: 70), end: CGPoint(x: 150, y: 95))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [number, label, spot]))
    #expect(try pixel(image, x: 24, y: 25)[0...2] == [210, 49, 37])
    #expect(try pixel(image, x: 123, y: 30)[0...2] == [210, 49, 37])
    var whitePixels = 0
    for y in 18..<Int(label.end.y - style.verticalPadding) { for x in 31..<Int(label.end.x - style.horizontalPadding) {
        if try pixel(image, x: x, y: y)[0...2] == [255, 255, 255] { whitePixels += 1 }
    }}
    #expect(whitePixels > 10)
}
@MainActor @Test func annotationSaveReplacesSameNameAndProducesOnlyWebPClipboardTypes() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("capture.webp")
    let original = try annotationFixture()
    let originalData = try WebPEncoder.encode(original, quality: 80, lossless: true)
    try originalData.write(to: url)
    let artifact = SharedArtifact(url: url, kind: .webP, width: 160, height: 100, byteCount: originalData.count)
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 140, y: 80))]))
    let data = try WebPEncoder.encode(image, quality: 80, lossless: true)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let updated = try AnnotationSave.commit(data: data, artifact: artifact, mode: .both) { artifact, data, mode in
        ClipboardWriter.copy(artifact, data: data, mode: mode, to: pasteboard, preservingOnFailure: true)
    }
    #expect(updated.url == url && updated.byteCount == data.count)
    #expect(try Data(contentsOf: url) == data && data != originalData)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["capture.webp"])
    // pasteboard.typesにはOSの変換サービスによる派生形式も現れる。アプリが書いたitemを検査する。
    let item = try #require(pasteboard.pasteboardItems?.first)
    #expect(Set(item.types) == [.fileURL, .init("org.webmproject.webp")])
    #expect(pasteboard.data(forType: .init("org.webmproject.webp")) == data)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetCount(source) == 1)
}
@MainActor @Test func annotationSaveRestoresFileWhenCopyFails() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("capture.webp")
    try Data([1, 2, 3]).write(to: url)
    let artifact = SharedArtifact(url: url, kind: .webP, width: 160, height: 100, byteCount: 3)
    #expect(throws: AnnotationSaveError.self) {
        try AnnotationSave.commit(data: Data([4, 5]), artifact: artifact, mode: .both) { _, _, _ in false }
    }
    #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["capture.webp"])
}
@MainActor @Test func annotationSaveWithClipboardNoneReplacesFileWithoutCopy() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("capture.webp")
    try Data([1, 2, 3]).write(to: url)
    let artifact = SharedArtifact(url: url, kind: .webP, width: 160, height: 100, byteCount: 3)
    var copied = false
    let updated = try AnnotationSave.commit(data: Data([4, 5]), artifact: artifact, mode: .none) { _, _, _ in copied = true; return false }
    #expect(!copied && updated.byteCount == 2)
    #expect(try Data(contentsOf: url) == Data([4, 5]))
}
@MainActor @Test func annotationSaveFailureDoesNotAttemptCopy() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("missing.webp")
    let artifact = SharedArtifact(url: url, kind: .webP, width: 160, height: 100, byteCount: 0)
    var copied = false
    #expect(throws: (any Error).self) {
        try AnnotationSave.commit(data: Data([1]), artifact: artifact, mode: .both) { _, _, _ in copied = true; return true }
    }
    #expect(!copied && !FileManager.default.fileExists(atPath: url.path))
}
@MainActor @Test func annotationTextDoesNotCommitMarkedInputOrShiftNewline() {
    let input = AnnotationTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
    input.isRichText = false
    var commits = 0
    input.onCommit = { commits += 1 }
    input.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(input.hasMarkedText())
    input.insertNewline(nil)
    #expect(commits == 0)
    input.unmarkText()
    input.insertNewlineIgnoringFieldEditor(nil)
    #expect(commits == 0 && input.string.contains("\n"))
    input.insertNewline(nil)
    #expect(commits == 1)
}
@MainActor @Test func annotationToolSwitchUsesPhysicalKeysDespiteDifferentCharacters() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .number)
    let mappings: [(UInt16, AnnotationTool)] = [(9, .selection), (15, .rectangle), (1, .spotlight), (17, .text), (45, .number), (0, .arrow), (37, .line), (35, .highlighter), (46, .mosaic)]
    for (keyCode, tool) in mappings {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0,
            windowNumber: 0, context: nil, characters: "す", charactersIgnoringModifiers: "す", isARepeat: false, keyCode: keyCode))
        canvas.keyDown(with: event)
        #expect(canvas.tool == tool)
    }
}
@MainActor @Test func annotationTextSelectAllUsesPhysicalKeyWithoutSwitchingTools() throws {
    let input = AnnotationTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
    input.string = "文字を選択"
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: 0, context: nil, characters: "あ", charactersIgnoringModifiers: "あ", isARepeat: false, keyCode: 0))
    #expect(input.performKeyEquivalent(with: event))
    #expect(input.selectedRange() == NSRange(location: 0, length: input.string.utf16.count))
}
@MainActor @Test func annotationNumberHasFullOuterWhiteEdgeForCircleAndCapsule() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let numbers = (1...12).map { number in
        Annotation(tool: .number, start: CGPoint(x: number == 1 ? 100 : 300, y: number == 1 || number == 12 ? 100 : 400))
    }
    let document = AnnotationDocument(annotations: numbers)
    let style = AnnotationStyle()
    let image = try AnnotationRenderer.compose(original, document: document)
    for number in [numbers[0], numbers[11]] {
        let rect = document.bounds(of: number, style: style)
        let outer = try pixel(image, x: Int(floor(rect.maxX + style.edge - 1)), y: 100)
        #expect(outer[0...2] == [255, 255, 255])
        let inside = try pixel(image, x: Int(floor(rect.maxX - 2)), y: 100)
        #expect(inside[0...2] == [210, 49, 37])
    }
}
@MainActor
private func annotationMouseEvent(_ canvas: AnnotationCanvas, type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = [], clickCount: Int = 1) throws -> NSEvent {
    let viewPoint = CGPoint(x: canvas.imageRect.minX + point.x * canvas.displayScale, y: canvas.imageRect.minY + point.y * canvas.displayScale)
    return try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(viewPoint, to: nil), modifierFlags: flags, timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1))
}
@MainActor @Test func annotationEscapeCommitsTextThenClearsSelectionThenFinishes() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    input.string = "入力"
    input.cancelOperation(nil)
    #expect(!canvas.isEditingText && canvas.tool == .text)
    #expect(canvas.document.annotations.first?.text == "入力")
    #expect(!canvas.selection.isEmpty)
    var finishes = 0
    canvas.onFinish = { finishes += 1 }
    canvas.escape()
    #expect(canvas.tool == .text && canvas.selection.isEmpty && finishes == 0)
    let document = canvas.document
    canvas.escape()
    #expect(canvas.document == document && canvas.tool == .text && finishes == 1)
}
@MainActor @Test func annotationEscapeDuringDragCancelsPreviewWithoutAddingAnnotationsOrClosing() throws {
    for tool in [AnnotationTool.rectangle, .line, .highlighter, .selection] {
        let number = Annotation(tool: .number, start: CGPoint(x: 120, y: 80))
        let initial = AnnotationDocument(annotations: [number])
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: initial, tool: .selection)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        var finishes = 0
        canvas.onFinish = { finishes += 1 }
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: number.start))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: number.start))
        canvas.tool = tool
        let start = CGPoint(x: 20, y: 20), end = CGPoint(x: 140, y: 90)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
        #expect(canvas.isInteracting)
        if tool != .selection { #expect(canvas.document.annotations.count == 2) }
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 53))
        #expect(!canvas.isInteracting && finishes == 0)
        #expect(canvas.document == initial && !canvas.history.canUndo)
        #expect(canvas.selection == [number.id])
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
        #expect(canvas.document == initial && finishes == 0)
    }
}

@MainActor @Test func annotationCreationHidesSelectionUntilMouseUp() throws {
    for tool in [AnnotationTool.rectangle, .spotlight, .highlighter, .number, .text] {
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: tool)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        let start = CGPoint(x: 20, y: 20), end = CGPoint(x: 100, y: 60)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
        #expect(canvas.displayedSelection.isEmpty)
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
        let annotation = try #require(canvas.document.annotations.first)
        #expect(canvas.selection == [annotation.id])
        #expect(canvas.displayedSelection.isEmpty)
        #expect(!canvas.history.canUndo)
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
        if tool == .text {
            let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
            input.string = "文字"
            canvas.commitText()
        }
        #expect(canvas.selection == [annotation.id])
        #expect(canvas.displayedSelection == [annotation.id])
        #expect(canvas.history.canUndo)
    }
}

@MainActor @Test func annotationSelectionDoesNotCreateAndSelectedEdgeResizesWhileHoldingSameTool() throws {
    let area = Annotation(tool: .spotlight, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [area]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 15, y: 15)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 15, y: 15)))
    #expect(canvas.document.annotations == [area])
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 60, y: 40)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 60, y: 40)))
    #expect(canvas.selection == [area.id])
    canvas.tool = .spotlight
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 20)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 100, y: 10)))
    #expect(canvas.displayedSelection == [area.id])
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 10)))
    #expect(canvas.document.annotations.count == 1)
    #expect(canvas.document.annotations.first?.rect == CGRect(x: 20, y: 10, width: 120, height: 70))
    // 別の種類のツールでは、選択中のスポットの縁でも変形せずに新しく描く。
    canvas.tool = .rectangle
    #expect(canvas.selection == [area.id])
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 10)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 120, y: 40)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 120, y: 40)))
    #expect(canvas.document.annotations.count == 2)
    #expect(canvas.document.annotations.first?.rect == CGRect(x: 20, y: 10, width: 120, height: 70))
    #expect(canvas.document.annotations.last?.tool == .rectangle)
}

@MainActor @Test func annotationShiftDragFromAnotherKindEdgeCreatesAndShiftClickToggles() throws {
    let area = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [area]), tool: .arrow)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    // ⇧のクリックは選択の切り替え。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 140, y: 20), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 140, y: 20), flags: .shift))
    #expect(canvas.selection == [area.id])
    #expect(canvas.document.annotations == [area])
    // ⇧のドラッグは矢印ツールのまま、枠の角から矢印を引く。枠は変形しない。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 140, y: 20), flags: .shift))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 200, y: 20), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 200, y: 20), flags: .shift))
    #expect(canvas.document.annotations.count == 2)
    #expect(canvas.document.annotations.first?.rect == area.rect)
    #expect(canvas.document.annotations.last?.tool == .arrow)
}

@MainActor @Test func annotationOptionDragMovesLabelAndLeaderLikeSelectionTool() throws {
    let number = Annotation(tool: .number, start: CGPoint(x: 120, y: 50), leaderTarget: CGPoint(x: 20, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [number]), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    // ⌥で押したら、途中で⌥を離してもラベルだけを動かし続ける。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: number.start, flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 130, y: 70)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 130, y: 70)))
    #expect(canvas.document.annotations.count == 1)
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 130, y: 70))
    #expect(canvas.document.annotations.first?.leaderTarget == number.leaderTarget)
    #expect(canvas.tool == .number)
    // 引き出し線の途中からの⌥ドラッグは、ラベルと指す点をまとめて動かす。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 75, y: 60), flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 75, y: 40), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 75, y: 40), flags: .option))
    #expect(canvas.document.annotations.count == 1)
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 130, y: 50))
    #expect(canvas.document.annotations.first?.leaderTarget == CGPoint(x: 20, y: 30))
    canvas.undoAnnotation()
    // 修飾なしのドラッグは、同じラベルの中から新しい番号の引き出し線を引く。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 130, y: 70)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 140, y: 30)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 140, y: 30)))
    #expect(canvas.document.annotations.count == 2)
    #expect(canvas.document.annotations.last?.leaderTarget == CGPoint(x: 130, y: 70))
}

@MainActor @Test func annotationOptionDoubleClickReeditsTextLikeSelectionTool() throws {
    let label = Annotation(tool: .text, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 80, y: 60), text: "既存", leaderTarget: CGPoint(x: 140, y: 80))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [label]), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let point = CGPoint(x: 50, y: 40)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: point, flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: point, flags: .option))
    #expect(canvas.selection == [label.id])
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: point, flags: .option, clickCount: 2))
    #expect(canvas.isEditingText)
    #expect(canvas.tool == .number)
}

@MainActor @Test func annotationOptionDragMovesSelectionAndMarqueesLikeSelectionTool() throws {
    let hidden = Annotation(tool: .number, start: CGPoint(x: 60, y: 50), leaderTarget: CGPoint(x: 60, y: 50))
    let other = Annotation(tool: .number, start: CGPoint(x: 120, y: 50))
    let area = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 100), end: CGPoint(x: 100, y: 160))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [hidden, other, area]), tool: .arrow)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    // 何も無い所からの⌥ドラッグは矩形選択。矢印は描かない。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 40, y: 20), flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 140, y: 70), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 140, y: 70), flags: .option))
    #expect(canvas.selection == [hidden.id, other.id])
    #expect(canvas.document.annotations.count == 3)
    // 複数選択の⌥ドラッグは、選択ツールと同じく全件を指す点ごと動かす。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: hidden.start, flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 80, y: 50), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 50), flags: .option))
    #expect(canvas.document.annotations[0].start == CGPoint(x: 80, y: 50))
    #expect(canvas.document.annotations[0].leaderTarget == CGPoint(x: 80, y: 50))
    #expect(canvas.document.annotations[1].start == CGPoint(x: 140, y: 50))
    // 何も無い所の⌥クリックで選択を外す。別の種類の枠の角も、⌥ならそのまま直す。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 300, y: 300), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 300, y: 300), flags: .option))
    #expect(canvas.selection.isEmpty)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 100, y: 160), flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 120, y: 180), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 120, y: 180), flags: .option))
    #expect(canvas.document.annotations[2].rect == CGRect(x: 20, y: 100, width: 100, height: 80))
    #expect(canvas.tool == .arrow)
}

@MainActor @Test func annotationShiftOptionTogglesAndConstrainsLikeSelectionTool() throws {
    let first = Annotation(tool: .number, start: CGPoint(x: 40, y: 40))
    let second = Annotation(tool: .number, start: CGPoint(x: 100, y: 40))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [first, second]), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    for annotation in [first, second] {
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: annotation.start, flags: [.shift, .option]))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: annotation.start, flags: [.shift, .option]))
    }
    #expect(canvas.selection == [first.id, second.id])
    #expect(canvas.document.annotations.count == 2)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: second.start, flags: [.shift, .option]))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: second.start, flags: [.shift, .option]))
    #expect(canvas.selection == [first.id])
    // ⇧⌥ドラッグは水平・垂直に拘束して動かす。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: first.start, flags: [.shift, .option]))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 70, y: 45), flags: [.shift, .option]))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 70, y: 45), flags: [.shift, .option]))
    #expect(canvas.document.annotations[0].start == CGPoint(x: 70, y: 40))
    #expect(canvas.document.annotations[1] == second)
}

@MainActor @Test func annotationCropToolOptionDragSelectsAndPlainDragCrops() throws {
    let number = Annotation(tool: .number, start: CGPoint(x: 40, y: 40))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [number]), tool: .crop)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 10, y: 10), flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 70, y: 70), flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 70, y: 70), flags: .option))
    #expect(canvas.selection == [number.id])
    #expect(canvas.document.crop == nil)
    #expect(canvas.tool == .crop)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 10, y: 10)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 120, y: 80)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 120, y: 80)))
    #expect(canvas.document.crop != nil)
}

@MainActor @Test func annotationEscapeWithOptionHeldCancelsDrag() throws {
    let number = Annotation(tool: .number, start: CGPoint(x: 40, y: 40))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [number]), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: number.start, flags: .option))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 80, y: 60), flags: .option))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 53, flags: .option))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 60), flags: .option))
    #expect(canvas.document.annotations == [number])
}

@MainActor @Test func annotationShiftDragReshapesSameKindUnderAnotherKind() throws {
    // 枠の上辺に番号が重なっていても、枠ツールの⇧ドラッグは番号を動かさず枠を直す。
    let area = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80))
    let number = Annotation(tool: .number, start: CGPoint(x: 80, y: 20))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [area, number]), tool: .rectangle)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 20), flags: .shift))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 80, y: 10), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 10), flags: .shift))
    #expect(canvas.document.annotations.first?.rect == CGRect(x: 20, y: 10, width: 120, height: 70))
    #expect(canvas.document.annotations.last?.start == number.start)
}

@MainActor @Test func annotationShiftClickTogglesInMarginWhereToolCannotCreate() throws {
    // モザイクは余白に作れないが、余白にある矢印の端の⇧クリックは選択の切り替えとして効く。
    let arrow = Annotation(tool: .arrow, start: CGPoint(x: 100, y: 50), end: CGPoint(x: 200, y: 50))
    let area = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 60, y: 60))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [arrow, area]), tool: .mosaic)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 40), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 40), flags: .shift))
    #expect(canvas.selection == [area.id])
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: arrow.end, flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: arrow.end, flags: .shift))
    #expect(canvas.selection == [area.id, arrow.id])
    #expect(canvas.document.annotations == [arrow, area])
}

@MainActor @Test func annotationLeaderDragMovesTargetOnlyFromLineOrMultipleSelection() throws {
    let first = Annotation(tool: .number, start: CGPoint(x: 100, y: 30), leaderTarget: CGPoint(x: 20, y: 30))
    let second = Annotation(tool: .number, start: CGPoint(x: 100, y: 70), leaderTarget: CGPoint(x: 20, y: 70))
    func drag(_ canvas: AnnotationCanvas, from start: CGPoint, by delta: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        let end = CGPoint(x: start.x + delta.x, y: start.y + delta.y)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start, flags: flags))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end, flags: flags))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end, flags: flags))
    }
    let delta = CGPoint(x: 10, y: 5)
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [first, second]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    // ラベル: 指す点は残る。
    try drag(canvas, from: first.start, by: delta)
    #expect(canvas.document.annotations[0].start == CGPoint(x: 110, y: 35) && canvas.document.annotations[0].leaderTarget == first.leaderTarget)
    // 線の途中: ラベルと指す点がまとめて動き、選択はその1件。
    try drag(canvas, from: CGPoint(x: 50, y: 70), by: delta)
    #expect(canvas.selection == [second.id])
    #expect(canvas.document.annotations[1].start == CGPoint(x: 110, y: 75) && canvas.document.annotations[1].leaderTarget == CGPoint(x: 30, y: 75))
    // 複数選択: ラベルをつかんでも全件の指す点が動く。1回の取り消しで戻る。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 110, y: 35), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 110, y: 35), flags: .shift))
    #expect(canvas.selection == [first.id, second.id])
    let before = canvas.document
    try drag(canvas, from: CGPoint(x: 110, y: 35), by: delta)
    #expect(canvas.document.annotations.map(\.leaderTarget) == [CGPoint(x: 30, y: 35), CGPoint(x: 40, y: 80)])
    #expect(canvas.document.annotations.map(\.start) == [CGPoint(x: 120, y: 40), CGPoint(x: 120, y: 80)])
    canvas.undoAnnotation()
    #expect(canvas.document == before)
}

@MainActor
private func annotationKeyEvent(keyCode: UInt16, characters: String = "q", flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeating, keyCode: keyCode))
}

@MainActor @Test func annotationSelectionKeyReturnsToEachEditorsLastCreationTool() throws {
    let numberCanvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .number)
    let arrowCanvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .arrow)
    let v = try annotationKeyEvent(keyCode: 9, characters: "v")
    let vRepeat = try annotationKeyEvent(keyCode: 9, characters: "v", repeating: true)
    arrowCanvas.keyDown(with: v)
    #expect(arrowCanvas.tool == .selection)
    // 押したままほかの画面へ移っても、繰り返しでは持ち替えず、戻り先も変えない。
    numberCanvas.keyDown(with: vRepeat)
    arrowCanvas.keyDown(with: vRepeat)
    #expect(numberCanvas.tool == .number && arrowCanvas.tool == .selection)
    // 繰り返しは共有の初期値も変えない。選択で開いた画面は、最後に開いた矢印へ戻る。
    let selectionCanvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .selection)
    selectionCanvas.keyDown(with: v)
    #expect(selectionCanvas.tool == .arrow)
    // 同時に開いたほかの画面の持ち替えでは、戻り先を変えない。
    numberCanvas.keyDown(with: v)
    numberCanvas.keyDown(with: v)
    #expect(numberCanvas.tool == .number)
    arrowCanvas.keyDown(with: v)
    #expect(arrowCanvas.tool == .arrow)
    // ボタンと同じ持ち替えでも戻り先を覚える。
    arrowCanvas.selectTool(.line)
    arrowCanvas.selectTool(.selection)
    arrowCanvas.keyDown(with: v)
    #expect(arrowCanvas.tool == .line)
}

@MainActor @Test func annotationSizeKeysRememberEachToolDefaultAndRespectTextInput() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(width: 960, height: 600), document: AnnotationDocument(), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 1100, height: 800)
    let previous = try #require(canvas.annotationSize)
    canvas.tool = .text
    let previousText = try #require(canvas.annotationSize)
    canvas.applySize(.normal)
    canvas.tool = .number
    defer {
        canvas.commitText(); canvas.escape()
        canvas.tool = .number; canvas.applySize(previous)
        canvas.tool = .text; canvas.applySize(previousText)
    }
    canvas.applySize(.normal)
    func sizeKey(_ keyCode: UInt16, keyboardType: Int64) throws -> NSEvent {
        let cg = try #require(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true))
        cg.setIntegerValueField(.keyboardEventKeyboardType, value: keyboardType)
        return try #require(NSEvent(cgEvent: cg))
    }
    #expect(canvas.handleSizeKey(try sizeKey(30, keyboardType: 40))) // ANSI ]
    #expect(canvas.annotationSize == .large)
    #expect(canvas.handleSizeKey(try sizeKey(30, keyboardType: 42))) // JIS [
    #expect(canvas.annotationSize == .normal)
    #expect(canvas.handleSizeKey(try sizeKey(42, keyboardType: 42))) // JIS ]
    #expect(canvas.annotationSize == .large)
    #expect(!canvas.history.canUndo)
    for flags: NSEvent.ModifierFlags in [.command, .shift, .option, .control] {
        let event = try sizeKey(30, keyboardType: 40)
        let cg = try #require(event.cgEvent)
        cg.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
        let modified = try #require(NSEvent(cgEvent: cg))
        #expect(!canvas.handleSizeKey(modified))
    }
    let reopened = AnnotationCanvas(image: canvas.original, document: AnnotationDocument(), tool: .number)
    #expect(reopened.annotationSize == .large)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 100, y: 100)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 100)))
    #expect(canvas.document.annotations[0].size == .large)
    canvas.applySize(.largest)
    #expect(canvas.document.annotations[0].size == .largest)
    canvas.undoAnnotation(); #expect(canvas.document.annotations[0].size == .large)
    canvas.tool = .text
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 300, y: 200)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 300, y: 200)))
    let input = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
    let font = try #require(input.font)
    #expect(abs(font.pointSize - AnnotationStyle(size: .normal).fontSize * canvas.displayScale) < 0.00001)
    #expect(!canvas.handleSizeKey(try sizeKey(30, keyboardType: 40)))
    input.string = "文字"
    canvas.commitText()
    let text = try #require(canvas.document.annotations.last)
    #expect(text.size == .normal)
    let measured = AnnotationRenderer.textSize(text.text, style: AnnotationStyle(size: .normal))
    #expect(text.rect.size == measured)
    canvas.applySize(.small)
    let changed = try #require(canvas.document.annotations.last)
    let expected = AnnotationRenderer.textSize(text.text, style: AnnotationStyle(size: .small))
    #expect(abs(changed.rect.width - expected.width) < 0.000001)
    #expect(abs(changed.rect.height - expected.height) < 0.000001)
}

@MainActor @Test func annotationSizeControlsFitMinimumToolbarAndClickChangesDefault() throws {
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    editor.toolbar.frame.size = CGSize(width: 1040, height: 75)
    for tool in [AnnotationTool.rectangle, .highlighter] {
        editor.canvas.tool = tool; editor.canvas.onChange?()
        let old = try #require(editor.canvas.annotationSize)
        defer { editor.canvas.applySize(old) }
        editor.toolbar.layout()
        #expect(!editor.toolbar.sizeControls.isHidden)
        #expect(editor.toolbar.sizeControls.frame.maxX < editor.toolbar.dimensions.frame.minX)
        let button = try #require(editor.toolbar.sizeControls.sizeButtons[.smallest])
        button.performClick(nil)
        #expect(editor.canvas.annotationSize == .smallest && button.state == .on)
    }
}

@MainActor @Test(arguments: [false, true])
func annotationSizeToolbarSwitchClearsSelectionAndImmediatelyShowsRememberedSize(clickToolbar: Bool) throws {
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    editor.window.contentView?.layoutSubtreeIfNeeded()
    let canvas = editor.canvas
    let defaults = AnnotationCanvas(image: canvas.original, document: AnnotationDocument(), tool: .text)
    let oldText = try #require(defaults.annotationSize)
    defaults.tool = .arrow
    let oldArrow = try #require(defaults.annotationSize)
    defer {
        defaults.tool = .text; defaults.applySize(oldText)
        defaults.tool = .arrow; defaults.applySize(oldArrow)
        editor.window.close()
    }
    defaults.applySize(.small)
    defaults.tool = .text; defaults.applySize(.largest)
    func switchTool(_ tool: AnnotationTool) throws {
        if clickToolbar {
            try #require(editor.toolbar.toolButtons[tool]).performClick(nil)
        } else {
            canvas.keyDown(with: try annotationKeyEvent(keyCode: tool.keyCode, characters: tool.key))
        }
    }
    func displayedSize() -> AnnotationSize? {
        editor.toolbar.sizeControls.sizeButtons.first { $0.value.state == .on }?.key
    }
    try switchTool(.text)
    #expect(canvas.selection.isEmpty && displayedSize() == .largest)
    try switchTool(.arrow)
    #expect(canvas.selection.isEmpty && displayedSize() == .small)
    try switchTool(.text)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 30, y: 30)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 30, y: 30)))
    let input = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
    input.string = "文字"; canvas.commitText()
    let text = try #require(canvas.document.annotations.first)
    #expect(canvas.selection == [text.id] && text.size == .largest)
    try switchTool(.text)
    #expect(canvas.selection == [text.id] && displayedSize() == .largest)
    let beforeSwitch = canvas.document
    try switchTool(.arrow)
    #expect(canvas.tool == .arrow && canvas.selection.isEmpty)
    #expect(canvas.document == beforeSwitch && displayedSize() == .small)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 130, y: 80)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 130, y: 80)))
    #expect(canvas.document.annotations.last?.size == .small && displayedSize() == .small)
}

@MainActor @Test func annotationSizeDefaultsStayIndependentForEveryDrawingTool() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .number)
    let tools = AnnotationTool.allCases.filter(\.usesSize)
    var previous: [AnnotationTool: AnnotationSize] = [:]
    for tool in tools {
        canvas.tool = tool
        previous[tool] = try #require(canvas.annotationSize)
        canvas.applySize(.normal)
    }
    defer {
        for tool in tools { canvas.tool = tool; canvas.applySize(previous[tool]!) }
    }
    for tool in tools {
        canvas.tool = tool; canvas.applySize(.largest)
        for other in tools {
            canvas.tool = other
            #expect(canvas.annotationSize == (other == tool ? .largest : .normal))
        }
        let reopened = AnnotationCanvas(image: canvas.original, document: AnnotationDocument(), tool: tool)
        #expect(reopened.annotationSize == .largest)
        canvas.tool = tool; canvas.applySize(.normal)
    }
}

@MainActor @Test func annotationTextSizeDoesNotChangeNewArrowAndSelectionRemembersOnlyItsTools() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(width: 960, height: 600), document: AnnotationDocument(), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 1100, height: 800)
    let previousText = try #require(canvas.annotationSize)
    canvas.tool = .arrow
    let previousArrow = try #require(canvas.annotationSize)
    canvas.applySize(.small)
    defer {
        canvas.commitText(); canvas.escape()
        canvas.tool = .text; canvas.applySize(previousText)
        canvas.tool = .arrow; canvas.applySize(previousArrow)
    }
    canvas.tool = .text; canvas.applySize(.largest)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 150, y: 150)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 150, y: 150)))
    let input = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
    input.string = "文字"; canvas.commitText()
    #expect(canvas.document.annotations[0].size == .largest)
    canvas.tool = .arrow
    // 文字が選択中でも、矢印ツールの既定を上書きしない。
    canvas.applySize(.large)
    #expect(canvas.document.annotations[0].size == .large)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 450, y: 350)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 650, y: 450)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 650, y: 450)))
    #expect(canvas.document.annotations[1].tool == .arrow && canvas.document.annotations[1].size == .small)
    canvas.tool = .selection
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: .zero))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 900, y: 550)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 900, y: 550)))
    #expect(canvas.selection.count == 2 && canvas.annotationSize == nil)
    canvas.applySize(.smallest)
    #expect(canvas.document.annotations.allSatisfy { $0.size == .smallest })
    canvas.undoAnnotation()
    #expect(canvas.document.annotations.map(\.size) == [.large, .small])
    canvas.escape()
    for tool in [AnnotationTool.text, .arrow] {
        canvas.tool = tool
        #expect(canvas.annotationSize == .smallest)
        let reopened = AnnotationCanvas(image: canvas.original, document: AnnotationDocument(), tool: tool)
        #expect(reopened.annotationSize == .smallest)
    }
}

@MainActor @Test func annotationShiftClickMarqueeGroupMoveDeleteAndClipboard() throws {
    let a = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 50, y: 50))
    let b = Annotation(tool: .number, start: CGPoint(x: 100, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [a, b]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    func click(_ p: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: p, flags: flags))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: p, flags: flags))
    }
    func drag(_ from: CGPoint, _ to: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: from, flags: flags))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: to, flags: flags))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: to, flags: flags))
    }
    try click(CGPoint(x: 35, y: 35))
    try click(b.start, flags: .shift)
    #expect(canvas.selection == [a.id, b.id])
    try click(b.start, flags: .shift)
    #expect(canvas.selection == [a.id])
    try drag(CGPoint(x: 150, y: 80), CGPoint(x: 100, y: 55), flags: .shift)
    #expect(canvas.selection == [a.id, b.id])
    let beforeMove = canvas.document
    try drag(CGPoint(x: 35, y: 35), CGPoint(x: 45, y: 37), flags: .shift)
    #expect(canvas.selection == [a.id, b.id])
    #expect(canvas.document.annotations[0].start == CGPoint(x: 30, y: 20))
    #expect(canvas.document.annotations[1].start == CGPoint(x: 110, y: 50))
    canvas.undoAnnotation(); #expect(canvas.document == beforeMove)
    try drag(CGPoint(x: 5, y: 5), CGPoint(x: 120, y: 80))
    #expect(canvas.selection == [a.id, b.id])
    #expect(canvas.handleClipboardKey(try annotationKeyEvent(keyCode: 8, flags: .command)))
    #expect(canvas.handleClipboardKey(try annotationKeyEvent(keyCode: 9, flags: .command)))
    #expect(canvas.document.annotations.count == 4 && canvas.selection.count == 2)
    #expect(canvas.document.annotations[2].start == CGPoint(x: 38, y: 38))
    #expect(canvas.document.number(for: canvas.document.annotations[3].id) == 2)
    canvas.undoAnnotation(); #expect(canvas.document == beforeMove)
    try drag(CGPoint(x: 5, y: 5), CGPoint(x: 120, y: 80))
    #expect(canvas.handleClipboardKey(try annotationKeyEvent(keyCode: 2, flags: .command)))
    #expect(canvas.document.annotations.count == 4)
    canvas.deleteBackward(nil)
    #expect(canvas.document == beforeMove)
    canvas.undoAnnotation(); #expect(canvas.document.annotations.count == 4)
    try click(CGPoint(x: 35, y: 35))
    #expect(canvas.selection.count == 1)
}

@MainActor @Test func annotationMarqueePreviewsIntersectionAndRestoresSelectionOnEscape() throws {
    let a = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 50, y: 50))
    let b = Annotation(tool: .number, start: CGPoint(x: 120, y: 70))
    let initial = AnnotationDocument(annotations: [a, b])
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: initial, tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: b.start))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: b.start))
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5), flags: .shift))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 30, y: 35)))
    #expect(canvas.displayedSelection == [a.id, b.id])
    #expect(canvas.selection == [b.id])
    #expect(canvas.document == initial && !canvas.history.canUndo)
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 10, y: 10)))
    #expect(canvas.displayedSelection == [b.id])
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 30, y: 35)))
    canvas.escape()
    #expect(canvas.displayedSelection == [b.id] && canvas.selection == [b.id])
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 30, y: 35)))
    #expect(canvas.selection == [b.id])
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 30, y: 35)))
    #expect(canvas.displayedSelection == [a.id] && canvas.selection.isEmpty)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 30, y: 35)))
    #expect(canvas.displayedSelection == [a.id] && canvas.selection == [a.id])
}

@MainActor @Test func annotationMarqueeDrawsSelectionBorderWithoutSingleItemHandles() throws {
    _ = NSApplication.shared
    let a = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 50, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [a]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
    func color(at point: CGPoint) throws -> NSColor {
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        let x = (canvas.imageRect.minX + point.x * canvas.displayScale) * CGFloat(bitmap.pixelsWide) / canvas.bounds.width
        let y = (canvas.imageRect.minY + point.y * canvas.displayScale) * CGFloat(bitmap.pixelsHigh) / canvas.bounds.height
        return try #require(bitmap.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB))
    }
    let style = AnnotationStyle()
    let ink = AnnotationGeometry.inkBounds(of: a, bounds: a.rect, style: style)
    let borderPoint = CGPoint(x: ink.maxX + 4 / canvas.displayScale, y: 35)
    let before = try color(at: borderPoint)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 30, y: 35)))
    let during = try color(at: borderPoint)
    #expect(before.redComponent > 0.99 && during.blueComponent > during.redComponent + 0.2)
    let handlePoint = CGPoint(x: a.end.x + 4 / canvas.displayScale, y: a.end.y)
    let handleDuring = try color(at: handlePoint)
    #expect(handleDuring.redComponent > 0.99 && handleDuring.greenComponent > 0.99)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 30, y: 35)))
    let handleAfter = try color(at: handlePoint)
    #expect(handleAfter.blueComponent > handleAfter.redComponent + 0.2)
}

@MainActor @Test func annotationHighlighterLocksStraightModeAtMouseDownAndRetainsClosedPaths() throws {
    for straight in [false, true] {
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .highlighter)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        let start = CGPoint(x: 20, y: 20)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start, flags: straight ? .shift : []))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 80, y: 20), flags: straight ? [] : .shift))
        let end = straight ? CGPoint(x: 180, y: 90) : start
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end, flags: straight ? [] : .shift))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
        let annotation = try #require(canvas.document.annotations.first)
        if straight { #expect(annotation.points == [start, CGPoint(x: 160, y: 20)]) }
        else { #expect(annotation.points.count > 2 && annotation.points.last == start) }
        canvas.undoAnnotation(); #expect(canvas.document.annotations.isEmpty)
    }
}

@MainActor @Test func annotationFreehandKeepsDraggedPointsIgnoringShiftAndComposesInkWithMargin() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .freehand)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20), flags: .shift))
    for p in [CGPoint(x: 60, y: 40), CGPoint(x: 100, y: 30)] {
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: p, flags: .shift))
    }
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 30)))
    let drawn = try #require(canvas.document.annotations.first)
    #expect(drawn.tool == .freehand)
    #expect(drawn.points.first == CGPoint(x: 20, y: 20) && drawn.points.contains(CGPoint(x: 60, y: 40)) && drawn.points.last == CGPoint(x: 100, y: 30))
    canvas.undoAnnotation(); #expect(canvas.document.annotations.isEmpty)

    let original = try annotationFixture()
    let pen = Annotation(tool: .freehand, start: CGPoint(x: 10, y: 50), end: CGPoint(x: 110, y: 50),
                         points: [CGPoint(x: 10, y: 50), CGPoint(x: 60, y: 50), CGPoint(x: 110, y: 50)])
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [pen]))
    #expect(try pixel(image, x: 60, y: 50) == [229, 53, 42, 255])
    #expect(try pixel(image, x: 60, y: 90) == pixel(original, x: 60, y: 90))
    let outside = Annotation(tool: .freehand, start: CGPoint(x: -30, y: 20), end: CGPoint(x: 40, y: 20),
                             points: [CGPoint(x: -30, y: 20), CGPoint(x: 40, y: 20)])
    #expect(try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [outside])).width > original.width + 30)
}

@MainActor @Test func annotationHighlighterSnapsVerticallyAndKeepsAnchorAcrossDrags() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .highlighter)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let start = CGPoint(x: 20, y: 20)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start, flags: .shift))
    for end in [CGPoint(x: -20, y: 10), CGPoint(x: 30, y: 180)] {
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    }
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 30, y: 180)))
    let annotation = try #require(canvas.document.annotations.first)
    #expect(annotation.points == [start, CGPoint(x: 20, y: 100)])
}

@MainActor @Test func annotationShiftConstraintsFollowCurrentDragFlags() throws {
    for tool in [AnnotationTool.line, .arrow, .rectangle, .spotlight, .mosaic] {
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: tool)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        let start = CGPoint(x: 20, y: 20), end = CGPoint(x: 80, y: 65)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end, flags: .shift))
        let constrained = try #require(canvas.document.annotations.first)
        #expect(abs(constrained.rect.width - constrained.rect.height) < 0.00001)
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
        #expect(canvas.document.annotations.first?.end == end)
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: end, flags: .shift))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 100, y: 75), flags: .shift))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 75), flags: .shift))
        let resized = try #require(canvas.document.annotations.first)
        #expect(abs(resized.rect.width - resized.rect.height) < 0.00001)
        canvas.undoAnnotation(); #expect(canvas.document.annotations.first?.end == end)
    }
}

@MainActor @Test func annotationHighlighterComposesAboveCurtainAndBelowRedLines() throws {
    let spot = Annotation(tool: .spotlight, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 40, y: 40))
    let pen = Annotation(tool: .highlighter, start: CGPoint(x: 5, y: 60), end: CGPoint(x: 150, y: 60))
    let line = Annotation(tool: .line, start: CGPoint(x: 80, y: 40), end: CGPoint(x: 80, y: 80))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [line, pen, spot]))
    let yellow = try pixel(image, x: 60, y: 60)
    // 黄90%の本線を暗幕の灰色128へ乗算する。
    #expect(abs(yellow[0] - 128) <= 2 && abs(yellow[1] - 122) <= 2 && abs(yellow[2] - 13) <= 2)
    #expect(try pixel(image, x: 60, y: 73) == pixel(image, x: 60, y: 90))
    #expect(try pixel(image, x: 80, y: 60) == [229, 53, 42, 255])
}

@MainActor @Test(arguments: HighlighterColor.allCases) func annotationHighlighterMultipliesWhiteAt90PercentAndPreservesBlack(color: HighlighterColor) throws {
    let source = try AnnotationRenderer.bitmap(width: 160, height: 100)
    source.setFillColor(NSColor.white.cgColor)
    source.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
    source.setFillColor(NSColor.black.cgColor)
    source.fill(CGRect(x: 70, y: 0, width: 20, height: 100))
    let original = try #require(source.makeImage())
    let pen = Annotation(tool: .highlighter, start: CGPoint(x: 5, y: 50), end: CGPoint(x: 150, y: 50), highlighterColor: color)
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [pen]))
    let expected: [Int]
    switch color {
    case .yellow: expected = [255, 243, 26]
    case .cyan: expected = [26, 232, 255]
    case .pink: expected = [255, 97, 220]
    case .green: expected = [108, 255, 108]
    }
    let colored = try pixel(image, x: 40, y: 50)
    for channel in 0..<3 { #expect(abs(colored[channel] - expected[channel]) <= 1) }
    #expect(colored[3] == 255)
    #expect(try pixel(image, x: 80, y: 50) == [0, 0, 0, 255])
    #expect(try pixel(image, x: 40, y: 63) == [255, 255, 255, 255])
    #expect(image.width == original.width && image.height == original.height)
}

@MainActor @Test(arguments: HighlighterColor.allCases) func annotationHighlighterScreenColorsBlackAt75PercentAndPreservesWhite(color: HighlighterColor) throws {
    let source = try AnnotationRenderer.bitmap(width: 160, height: 100)
    source.setFillColor(NSColor.black.cgColor)
    source.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
    source.setFillColor(NSColor.white.cgColor)
    source.fill(CGRect(x: 70, y: 0, width: 20, height: 100))
    let original = try #require(source.makeImage())
    let pen = Annotation(tool: .highlighter, start: CGPoint(x: 5, y: 50), end: CGPoint(x: 150, y: 50), highlighterColor: color, darkBackground: true)
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [pen]))
    let expected: [Int]
    switch color {
    case .yellow: expected = [191, 182, 0]
    case .cyan: expected = [0, 172, 191]
    case .pink: expected = [191, 59, 162]
    case .green: expected = [69, 191, 69]
    }
    let colored = try pixel(image, x: 40, y: 50)
    for channel in 0..<3 { #expect(abs(colored[channel] - expected[channel]) <= 1) }
    #expect(colored[3] == 255)
    #expect(try pixel(image, x: 80, y: 50) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 40, y: 63) == [0, 0, 0, 255])
    #expect(image.width == original.width && image.height == original.height)
}

@MainActor @Test func annotationHighlighterKeysRememberDefaultsAcrossCanvasesWithoutHistory() throws {
    let image = try annotationFixture()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .highlighter)
    let oldColor = try #require(defaults.highlighterColor), oldDark = try #require(defaults.highlighterDarkBackground)
    defer {
        defaults.applyHighlighterAction(.color(oldColor))
        if defaults.highlighterDarkBackground != oldDark { defaults.applyHighlighterAction(.toggleDarkBackground) }
    }
    let canvas = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 19))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2))
    #expect(canvas.highlighterColor == oldColor && canvas.highlighterDarkBackground == oldDark)
    canvas.tool = .highlighter
    for (code, color): (UInt16, HighlighterColor) in [(18, .yellow), (19, .cyan), (20, .pink), (21, .green)] {
        canvas.keyDown(with: try annotationKeyEvent(keyCode: code, characters: "す", flags: .function))
        #expect(canvas.highlighterColor == color)
    }
    for flags: NSEvent.ModifierFlags in [.shift, .command, .option, .control] {
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 18, flags: flags))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 2, flags: flags))
        #expect(canvas.highlighterColor == .green && canvas.highlighterDarkBackground == oldDark)
    }
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2, repeating: true))
    #expect(canvas.highlighterDarkBackground == !oldDark && !canvas.history.canUndo)
    let reopened = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .highlighter)
    reopened.frame = canvas.frame
    #expect(reopened.highlighterColor == .green && reopened.highlighterDarkBackground == !oldDark)
    reopened.mouseDown(with: try annotationMouseEvent(reopened, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    reopened.mouseDragged(with: try annotationMouseEvent(reopened, type: .leftMouseDragged, at: CGPoint(x: 100, y: 20)))
    reopened.keyDown(with: try annotationKeyEvent(keyCode: 18))
    reopened.keyDown(with: try annotationKeyEvent(keyCode: 2))
    reopened.mouseUp(with: try annotationMouseEvent(reopened, type: .leftMouseUp, at: CGPoint(x: 100, y: 20)))
    let pen = try #require(reopened.document.annotations.first)
    #expect(pen.highlighterColor == .green && pen.darkBackground == !oldDark)
    reopened.undoAnnotation(); #expect(reopened.document.annotations.isEmpty && !reopened.history.canUndo)
    canvas.tool = .text
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    #expect(canvas.isEditingText)
    canvas.tool = .highlighter
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 18))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2))
    #expect(canvas.highlighterColor == .green && canvas.highlighterDarkBackground == !oldDark)
}

@MainActor @Test func annotationHighlighterSelectedSettingsChangeTogetherWithOneUndo() throws {
    let image = try annotationFixture()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .highlighter)
    let oldColor = try #require(defaults.highlighterColor), oldDark = try #require(defaults.highlighterDarkBackground)
    defer {
        defaults.applyHighlighterAction(.color(oldColor))
        if defaults.highlighterDarkBackground != oldDark { defaults.applyHighlighterAction(.toggleDarkBackground) }
    }
    let a = Annotation(tool: .highlighter, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 60, y: 20), highlighterColor: .cyan)
    let b = Annotation(tool: .highlighter, start: CGPoint(x: 20, y: 40), end: CGPoint(x: 60, y: 40), highlighterColor: .pink, darkBackground: true)
    let c = Annotation(tool: .highlighter, start: CGPoint(x: 100, y: 80), end: CGPoint(x: 150, y: 80))
    let number = Annotation(tool: .number, start: CGPoint(x: 50, y: 60))
    let initial = AnnotationDocument(annotations: [a, b, c, number])
    let canvas = AnnotationCanvas(image: image, document: initial, tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    func select() throws {
        canvas.tool = .selection
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 75, y: 70)))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 75, y: 70)))
        canvas.tool = .highlighter
    }
    try select()
    #expect(canvas.selection == [a.id, b.id, number.id] && canvas.showsHighlighterControls)
    #expect(canvas.highlighterColor == nil && canvas.highlighterDarkBackground == nil)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 21))
    #expect(canvas.document == initial.settingHighlighter([a.id, b.id], color: .green))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try select()
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2))
    #expect(canvas.document == initial.settingHighlighter([a.id, b.id], darkBackground: true))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 2, repeating: true))
    #expect(canvas.highlighterDarkBackground == true)
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try select()
    canvas.applyHighlighterAction(.color(.cyan))
    let colored = canvas.document
    canvas.applyHighlighterAction(.toggleDarkBackground)
    canvas.applyHighlighterAction(.toggleDarkBackground)
    #expect(canvas.highlighterDarkBackground == false)
    #expect(canvas.document.annotations[2] == c && canvas.document.annotations[3] == number)
    canvas.undoAnnotation(); #expect(canvas.document == colored.settingHighlighter([a.id, b.id], darkBackground: true))
}

@MainActor @Test func annotationClipboardKeysStayInTextViewWhileEditing() throws {
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.canvas.tool = .text
    editor.canvas.mouseDown(with: try annotationMouseEvent(editor.canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    editor.canvas.mouseUp(with: try annotationMouseEvent(editor.canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    #expect(editor.canvas.isEditingText)
    for code: UInt16 in [8, 9, 2] {
        #expect(!editor.handleEquivalent(try annotationKeyEvent(keyCode: code, flags: .command)))
    }
}

@MainActor @Test func annotationEditorUsesStandardWindowAndPreservesTextInput() throws {
    _ = NSApplication.shared
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    // NSWindowのメイン化とAX subroleは表示中の状態で確かめる。
    editor.window.orderFront(nil)
    #expect(editor.window.styleMask == [.titled, .closable, .resizable])
    #expect(editor.window.canBecomeKey && editor.window.canBecomeMain)
    #expect(editor.window.accessibilitySubrole() == .standardWindow)
    #expect(editor.window.level == .normal && editor.window.acceptsMouseMovedEvents)
    #expect(editor.canvas.acceptsFirstMouse(for: nil))
    editor.canvas.tool = .text
    editor.canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    editor.canvas.mouseDown(with: try annotationMouseEvent(editor.canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    editor.canvas.mouseUp(with: try annotationMouseEvent(editor.canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    let input = try #require(editor.canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    #expect(input.acceptsFirstMouse(for: nil))
    #expect(editor.window.firstResponder === input)
    input.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    input.insertNewline(nil)
    #expect(editor.canvas.isEditingText)
    // IMEが確定した文字を入力クライアントへ渡す経路を再現する。
    input.insertText("変換", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.unmarkText()
    input.insertNewline(nil)
    #expect(!editor.canvas.isEditingText && editor.window.firstResponder === editor.canvas)
    #expect(editor.canvas.document.annotations.first?.text.contains("変換") == true)
}

@MainActor @Test func annotationTextInputWidensForMarkedTextWithoutWrapping() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(width: 960, height: 600), document: AnnotationDocument(), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 960, height: 600)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    let none = NSRange(location: NSNotFound, length: 0)
    input.insertText("ほげ", replacementRange: none)
    let committedWidth = input.frame.width
    func lineCount() throws -> Int {
        let layout = try #require(input.layoutManager), container = try #require(input.textContainer)
        layout.ensureLayout(for: container)
        var lines = 0
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, _, _ in lines += 1 }
        return lines
    }
    #expect(try lineCount() == 1)
    // IMEの変換中の文字は、確定前でも入力欄の幅へ含めて1行に収める。
    input.setMarkedText("へんかんちゅうのながいもじ", selectedRange: NSRange(location: 13, length: 0), replacementRange: none)
    #expect(input.hasMarkedText())
    #expect(input.frame.width > committedWidth)
    #expect(try lineCount() == 1)
    // 変換を取り消したら、確定済みの文字の幅へ戻す。
    input.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
    input.unmarkText()
    #expect(abs(input.frame.width - committedWidth) < 0.5)
    #expect(try lineCount() == 1)
}

@MainActor @Test func annotationFinishUsesUnmodifiedEnterAndEscapeAndIgnoresRepeat() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .rectangle)
    var finishes = 0
    canvas.onFinish = { finishes += 1 }
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 12, characters: "た", flags: .function))
    #expect(finishes == 0)
    for code: UInt16 in [36, 76, 53] {
        canvas.keyDown(with: try annotationKeyEvent(keyCode: code, flags: .function))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: code, repeating: true))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: code, flags: .shift))
    }
    #expect(finishes == 3 && canvas.tool == .rectangle)
    canvas.isEnabled = false
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 36))
    #expect(finishes == 3)
}

@MainActor @Test func annotationQIsTextDuringInputAndCommandQIsNotDiscard() throws {
    _ = NSApplication.shared
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.canvas.tool = .text
    editor.canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    editor.canvas.mouseDown(with: try annotationMouseEvent(editor.canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    editor.canvas.mouseUp(with: try annotationMouseEvent(editor.canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    let input = try #require(editor.canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    var finishes = 0
    editor.canvas.onFinish = { finishes += 1 }
    let event = try annotationKeyEvent(keyCode: 12)
    editor.canvas.keyDown(with: event)
    input.keyDown(with: event)
    #expect(finishes == 0 && editor.canvas.isEditingText && input.string == "q")
    #expect(!editor.handleEquivalent(try annotationKeyEvent(keyCode: 12, flags: .command)))
}

@MainActor @Test func annotationCloseKeysSaveChangesAndSkipUnchangedSave() async throws {
    _ = NSApplication.shared
    for (code, flags) in [(UInt16(36), NSEvent.ModifierFlags()), (53, []), (13, .command), (36, .command)] {
      for changed in [false, true] {
        let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
        defer { editor.window.close() }
        var closed = false
        var saves = 0
        editor.onClose = { closed = true }
        editor.onComplete = { _, document in saves += 1; #expect(document.annotations.count == 1) }
        if changed {
            editor.canvas.tool = .number
            editor.canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
            editor.canvas.mouseDown(with: try annotationMouseEvent(editor.canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
            editor.canvas.mouseUp(with: try annotationMouseEvent(editor.canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
            #expect(editor.window.performKeyEquivalent(with: try annotationKeyEvent(keyCode: 6, characters: "つ", flags: .command)))
            #expect(editor.canvas.document.annotations.isEmpty)
            #expect(editor.window.performKeyEquivalent(with: try annotationKeyEvent(keyCode: 6, characters: "つ", flags: [.command, .shift])))
            #expect(editor.canvas.document.annotations.count == 1)
        }
        let event = try annotationKeyEvent(keyCode: code, flags: flags)
        if flags == .command { #expect(editor.handleEquivalent(event)) }
        else { editor.canvas.keyDown(with: event) }
        if changed && code == 53 {
            #expect(!closed)
            editor.canvas.keyDown(with: event)
        }
        for _ in 0..<100 where !closed { try await Task.sleep(for: .milliseconds(5)) }
        #expect(closed && saves == (changed ? 1 : 0))
      }
    }
}

@MainActor @Test func annotationSpotFrameStaysOutsideUnionIncludingNestedAndTouchingHoles() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let first = Annotation(tool: .spotlight, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 300, y: 260))
    let overlap = Annotation(tool: .spotlight, start: CGPoint(x: 240, y: 160), end: CGPoint(x: 440, y: 320))
    let nested = Annotation(tool: .spotlight, start: CGPoint(x: 140, y: 140), end: CGPoint(x: 200, y: 200))
    let touching = Annotation(tool: .spotlight, start: CGPoint(x: 440, y: 200), end: CGPoint(x: 500, y: 280))
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [first, overlap, nested, touching]))
    for (x, y) in [(180, 96), (444, 300), (270, 324)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [229, 53, 42])
    }
    for (x, y) in [(180, 98), (180, 93)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [255, 255, 255])
    }
    for (x, y) in [(180, 100), (240, 200), (300, 200), (170, 140), (200, 170), (440, 240)] {
        #expect(try pixel(image, x: x, y: y) == pixel(original, x: x, y: y))
    }
}

@MainActor @Test func annotationMarginsHavePaperBoundaryAndOriginalOrientationWithoutCurtain() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let labels = [
        Annotation(tool: .text, start: CGPoint(x: 984, y: 100), end: CGPoint(x: 1219, y: 134)),
        Annotation(tool: .text, start: CGPoint(x: -100, y: -100), end: CGPoint(x: -20, y: -60)),
        Annotation(tool: .text, start: CGPoint(x: 300, y: 620), end: CGPoint(x: 380, y: 660))
    ]
    let spot = Annotation(tool: .spotlight, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 300, y: 260))
    let document = AnnotationDocument(annotations: labels + [spot])
    let layout = document.exportLayout(imageSize: CGSize(width: 960, height: 600))
    let image = try AnnotationRenderer.compose(original, document: document)
    #expect(image.width == 1371 && image.height == 812)
    for (x, y) in [(970, 20), (-10, 20), (20, -10), (20, 610)] {
        #expect(try pixel(image, x: x + layout.left, y: y + layout.top) == [243, 235, 218, 255])
    }
    for (x, y) in [(960, 20), (-1, 20), (20, -1), (20, 600)] {
        let seam = try pixel(image, x: x + layout.left, y: y + layout.top)
        #expect(abs(seam[0] - 209) <= 1 && abs(seam[1] - 202) <= 1 && abs(seam[2] - 187) <= 1)
    }
    #expect(try pixel(image, x: 150 + layout.left, y: 120 + layout.top) == pixel(original, x: 150, y: 120))
    let outside = try pixel(image, x: 30 + layout.left, y: 480 + layout.top)
    let base = try pixel(original, x: 30, y: 480)
    for channel in 0..<3 { #expect(abs(outside[channel] - base[channel] / 2) <= 1) }
}

@MainActor @Test func annotationMosaicKeepsPixelAveragesWhenExportOriginShifts() throws {
    let original = try annotationFixture(patterned: true)
    let mosaic = Annotation(tool: .mosaic, start: CGPoint(x: 16, y: 8), end: CGPoint(x: 41, y: 33))
    let label = Annotation(tool: .text, start: CGPoint(x: -90, y: -60), end: CGPoint(x: -20, y: -20))
    let plain = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [mosaic]))
    let doc = AnnotationDocument(annotations: [label, mosaic])
    let layout = doc.exportLayout(imageSize: CGSize(width: 160, height: 100))
    let expanded = try AnnotationRenderer.compose(original, document: doc)
    for (x, y) in [(16, 8), (23, 15), (2, 2), (16, 80), (159, 99)] {
        #expect(try pixel(expanded, x: x + layout.left, y: y + layout.top) == pixel(plain, x: x, y: y))
    }
}

@MainActor @Test func annotationSpotAtImageEdgeKeepsWholeFrameInsideEvenWithExistingMargin() throws {
    let original = try annotationFixture(width: 960, height: 600)
    let originalSpot = Annotation(tool: .spotlight, start: CGPoint(x: 800, y: 100), end: CGPoint(x: 960, y: 200))
    let spot = AnnotationGeometry.placed(originalSpot, bounds: originalSpot.rect, imageSize: CGSize(width: 960, height: 600))
    let spotOnly = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [spot]))
    #expect(spotOnly.width == 960 && spotOnly.height == 600)
    let label = Annotation(tool: .text, start: CGPoint(x: 1000, y: 300), end: CGPoint(x: 1100, y: 340))
    let expanded = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [spot, label]))
    #expect(try pixel(expanded, x: 956, y: 150)[0...2] == [229, 53, 42])
    #expect(try pixel(expanded, x: 963, y: 150) == [243, 235, 218, 255])
    #expect(try pixel(expanded, x: 968, y: 150) == [243, 235, 218, 255])
    #expect(try pixel(expanded, x: 959, y: 150) == [255, 255, 255, 255])
}

@MainActor @Test(arguments: [AnnotationTool.rectangle, .spotlight], AnnotationSize.allCases)
func annotationAreaCanvasCreationAndResizeKeepFixedCornerAndVisibleInk(tool: AnnotationTool, size: AnnotationSize) throws {
    let imageSize = CGSize(width: 400, height: 300)
    let canvas = AnnotationCanvas(image: try annotationFixture(width: 400, height: 300), document: AnnotationDocument(), tool: tool)
    let previous = try #require(canvas.annotationSize)
    defer { canvas.escape(); canvas.applySize(previous) }
    canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
    canvas.applySize(size)
    let start = tool == .spotlight ? CGPoint(x: -30, y: -20) : .zero
    let end = CGPoint(x: 410, y: 310)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    let created = try #require(canvas.document.annotations.first)
    let area = AnnotationGeometry.areaDrawingRect(tool: tool, imageSize: imageSize, size: size)
    #expect(abs(created.rect.minX - area.minX) < 0.000001 && abs(created.rect.minY - area.minY) < 0.000001)
    #expect(abs(created.rect.maxX - area.maxX) < 0.000001 && abs(created.rect.maxY - area.maxY) < 0.000001)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
    #expect(canvas.document.annotations.count == 1 && canvas.exportLayout.bounds.size == imageSize)
    let rendered = try AnnotationRenderer.compose(canvas.original, document: canvas.document)
    #expect(rendered.width == 400 && rendered.height == 300)
    // 画像端からの赤い帯が左右で同じ長さになり、外半分が欠けない。
    let inset = AnnotationStyle(size: size).areaInset(for: tool)
    let sampleCount = Int(ceil(inset * 2 + 2))
    var leftRed = 0, rightRed = 0
    for x in 0..<sampleCount {
        let left = try pixel(rendered, x: x, y: 150)
        let right = try pixel(rendered, x: 399 - x, y: 150)
        if left[0] > 180 && left[1] < 100 && left[2] < 100 { leftRed += 1 }
        if right[0] > 180 && right[1] < 100 && right[2] < 100 { rightRed += 1 }
    }
    #expect(leftRed > 0 && leftRed == rightRed)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: created.start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 100, y: 80)))
    let resized = try #require(canvas.document.annotations.first)
    #expect(abs(resized.rect.maxX - created.rect.maxX) < 0.000001)
    #expect(abs(resized.rect.maxY - created.rect.maxY) < 0.000001)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 80)))
    canvas.undoAnnotation()
    #expect(canvas.document.annotations.first == created)
}

@MainActor @Test func annotationMixedSizeSpotFramesKeepHolesClear() throws {
    let original = try annotationFixture(width: 400, height: 300, patterned: true)
    let first = Annotation(tool: .spotlight, start: CGPoint(x: 50, y: 50), end: CGPoint(x: 220, y: 200), size: .smallest)
    let second = Annotation(tool: .spotlight, start: CGPoint(x: 150, y: 100), end: CGPoint(x: 320, y: 250), size: .largest)
    let rendered = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [first, second]))
    for point in [CGPoint(x: 160, y: 150), CGPoint(x: 200, y: 100), CGPoint(x: 220, y: 160)] {
        #expect(try pixel(rendered, x: Int(point.x), y: Int(point.y)) == pixel(original, x: Int(point.x), y: Int(point.y)))
    }
}

@MainActor @Test func annotationLeaderHasDotThinLineOuterWhiteEdgeAndCorrectLayer() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let label = Annotation(tool: .text, start: CGPoint(x: 300, y: 100), end: CGPoint(x: 440, y: 140), leaderTarget: CGPoint(x: 100, y: 120))
    let arrow = Annotation(tool: .arrow, start: CGPoint(x: 200, y: 70), end: CGPoint(x: 200, y: 170))
    let otherLabel = Annotation(tool: .text, start: CGPoint(x: 240, y: 100), end: CGPoint(x: 280, y: 140))
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [label, arrow, otherLabel]))
    for (x, y) in [(100, 120), (100, 123), (160, 120), (200, 120)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [229, 53, 42])
    }
    #expect(try pixel(image, x: 100, y: 125)[0...2] == [255, 255, 255])
    #expect(try pixel(image, x: 160, y: 122)[0...2] == [255, 255, 255])
    #expect(try pixel(image, x: 160, y: 124) == pixel(original, x: 160, y: 124))
    #expect(try pixel(image, x: 250, y: 120)[0...2] == [210, 49, 37])
    #expect(try pixel(image, x: 310, y: 120)[0...2] == [210, 49, 37])
    let hidden = Annotation(tool: .text, start: label.start, end: label.end, leaderTarget: CGPoint(x: 320, y: 120))
    let hiddenImage = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [hidden]))
    #expect(try pixel(hiddenImage, x: 160, y: 120) == pixel(original, x: 160, y: 120))
}

@MainActor @Test func annotationTextWhiteEdgeIsOutsideRedFace() throws {
    let label = Annotation(tool: .text, start: CGPoint(x: 50, y: 40), end: CGPoint(x: 130, y: 80))
    let image = try AnnotationRenderer.compose(annotationFixture(patterned: true), document: AnnotationDocument(annotations: [label]))
    for (x, y) in [(80, 38), (48, 60), (131, 60), (80, 81)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [255, 255, 255])
    }
    #expect(try pixel(image, x: 80, y: 40)[0...2] == [210, 49, 37])
}

@MainActor @Test func annotationWhiteInkTextHasDarkLettersAndOuterEdge() throws {
    let label = Annotation(tool: .text, start: CGPoint(x: 50, y: 40), end: CGPoint(x: 130, y: 80), text: "H", inkColor: .white)
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [label]))
    for (x, y) in [(80, 38), (48, 60), (131, 60), (80, 81)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [28, 28, 30])
    }
    #expect(try pixel(image, x: 80, y: 40) == [255, 255, 255, 255])
    var inkPixels = 0
    for y in 46..<72 { for x in 61..<85 {
        if try pixel(image, x: x, y: y)[0...2] == [28, 28, 30] { inkPixels += 1 }
    }}
    #expect(inkPixels > 8)
}

@MainActor @Test(arguments: InkColor.allCases) func annotationInkPaletteColorsStrokesFacesAndLeaders(color: InkColor) throws {
    let stroke: [Int]
    switch color {
    case .red: stroke = [229, 53, 42]
    case .orange: stroke = [240, 138, 36]
    case .green: stroke = [31, 157, 85]
    case .indigo: stroke = [66, 112, 192]
    case .purple: stroke = [138, 79, 200]
    case .pink: stroke = [232, 72, 155]
    case .black: stroke = [28, 28, 30]
    case .white: stroke = [255, 255, 255]
    }
    let edge = color == .white ? [28, 28, 30] : [255, 255, 255]
    let face = color == .red ? [210, 49, 37] : stroke
    let cases: [(Annotation, CGPoint, CGPoint)] = [
        (Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80), inkColor: color), CGPoint(x: 80, y: 20), CGPoint(x: 80, y: 17)),
        (Annotation(tool: .spotlight, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80), inkColor: color), CGPoint(x: 80, y: 16), CGPoint(x: 80, y: 18)),
        (Annotation(tool: .arrow, start: CGPoint(x: 20, y: 50), end: CGPoint(x: 140, y: 50), inkColor: color), CGPoint(x: 60, y: 50), CGPoint(x: 60, y: 46)),
        (Annotation(tool: .line, start: CGPoint(x: 20, y: 50), end: CGPoint(x: 140, y: 50), inkColor: color), CGPoint(x: 60, y: 50), CGPoint(x: 60, y: 46)),
        (Annotation(tool: .text, start: CGPoint(x: 50, y: 40), end: CGPoint(x: 130, y: 80), leaderTarget: CGPoint(x: 20, y: 60), inkColor: color), CGPoint(x: 80, y: 40), CGPoint(x: 80, y: 38)),
        (Annotation(tool: .number, start: CGPoint(x: 100, y: 50), leaderTarget: CGPoint(x: 20, y: 50), inkColor: color), CGPoint(x: 90, y: 50), CGPoint(x: 85, y: 50))
    ]
    for (annotation, center, border) in cases {
        let image = try AnnotationRenderer.compose(annotationFixture(width: 320), document: AnnotationDocument(annotations: [annotation]))
        let expected = [.text, .number].contains(annotation.tool) ? face : stroke
        #expect(try pixel(image, x: Int(center.x), y: Int(center.y))[0...2] == expected[0...2])
        let outline = try pixel(image, x: Int(border.x), y: Int(border.y))
        for channel in 0..<3 { #expect(abs(outline[channel] - edge[channel]) <= 1) }
        if [.text, .number].contains(annotation.tool) {
            #expect(try pixel(image, x: 20, y: Int(annotation.leaderTarget!.y))[0...2] == stroke[0...2])
            #expect(try pixel(image, x: 35, y: Int(annotation.leaderTarget!.y))[0...2] == stroke[0...2])
        }
    }
}

@MainActor @Test func annotationColoredSpotFramesKeepOverlappingAndNestedHolesClear() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let first = Annotation(tool: .spotlight, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 300, y: 260), inkColor: .indigo)
    let overlap = Annotation(tool: .spotlight, start: CGPoint(x: 240, y: 160), end: CGPoint(x: 440, y: 320), inkColor: .white)
    let nested = Annotation(tool: .spotlight, start: CGPoint(x: 140, y: 140), end: CGPoint(x: 200, y: 200), inkColor: .green)
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [first, overlap, nested]))
    #expect(try pixel(image, x: 180, y: 96)[0...2] == [66, 112, 192])
    #expect(try pixel(image, x: 270, y: 324)[0...2] == [255, 255, 255])
    for y in [321, 326] { #expect(try pixel(image, x: 270, y: y)[0...2] == [28, 28, 30]) }
    for (x, y) in [(180, 100), (240, 200), (300, 200), (170, 140), (200, 170)] {
        #expect(try pixel(image, x: x, y: y) == pixel(original, x: x, y: y))
    }
}

@MainActor @Test func annotationInkKeysRememberDefaultsAndPreserveColorAcrossCreationAndTextInput() throws {
    let image = try annotationFixture()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .rectangle)
    let oldColor = try #require(defaults.inkColor)
    defer { defaults.applyInkColor(oldColor) }
    for (code, color): (UInt16, InkColor) in [(18, .red), (19, .orange), (20, .green), (21, .indigo), (23, .purple), (22, .pink), (26, .black), (28, .white)] {
        defaults.keyDown(with: try annotationKeyEvent(keyCode: code, characters: "す", flags: .function))
        #expect(defaults.inkColor == color && !defaults.history.canUndo)
    }
    for flags: NSEvent.ModifierFlags in [.shift, .command, .option, .control] {
        defaults.keyDown(with: try annotationKeyEvent(keyCode: 18, flags: flags))
        #expect(defaults.inkColor == .white)
    }
    defaults.keyDown(with: try annotationKeyEvent(keyCode: 18, repeating: true))
    #expect(defaults.inkColor == .white)
    for tool in [AnnotationTool.selection, .mosaic] {
        defaults.tool = tool
        defaults.keyDown(with: try annotationKeyEvent(keyCode: 18))
        #expect(defaults.inkColor == .white)
    }
    defaults.tool = .rectangle
    for tool in [AnnotationTool.rectangle, .spotlight, .arrow, .line, .text, .number] {
        let canvas = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: tool)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        #expect(canvas.inkColor == .white)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 100, y: 60)))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 18))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
        #expect(canvas.document.annotations.first?.inkColor == .white && canvas.displayedSelection.isEmpty)
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 60)))
        if tool == .text {
            let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
            #expect(input.backgroundColor == UITheme.ink(.white) && input.textColor == UITheme.ink)
            input.string = "12345678"
            canvas.keyDown(with: try annotationKeyEvent(keyCode: 18))
            canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
            canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
            canvas.applyInkColor(.red)
            #expect(input.string == "12345678" && canvas.document.annotations.first?.inkColor == .white)
            canvas.commitText()
        }
        #expect(canvas.document.annotations.first?.inkColor == .white)
        canvas.undoAnnotation(); #expect(canvas.document.annotations.isEmpty && !canvas.history.canUndo)
    }
}

@MainActor @Test(arguments: [AnnotationTool.rectangle, .highlighter])
func annotationColorCycleKeysRememberDefaultsAndRejectOtherModifiers(tool: AnnotationTool) throws {
    let image = try annotationFixture()
    let canvas = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: tool)
    let oldInk = try #require(canvas.inkColor), oldPen = try #require(canvas.highlighterColor)
    defer {
        canvas.tool = .rectangle; canvas.applyInkColor(oldInk)
        canvas.tool = .highlighter; canvas.applyHighlighterAction(.color(oldPen))
    }
    func colorIsFirst() -> Bool { tool == .rectangle ? canvas.inkColor == .red : canvas.highlighterColor == .yellow }
    func colorIsLast() -> Bool { tool == .rectangle ? canvas.inkColor == .white : canvas.highlighterColor == .green }
    canvas.keyDown(with: try annotationKeyEvent(keyCode: tool == .rectangle ? 28 : 21))
    #expect(colorIsLast())
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, characters: "す", flags: .function))
    #expect(colorIsFirst())
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
    #expect(colorIsLast())
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, repeating: true))
    for flags: NSEvent.ModifierFlags in [.command, .option, .control, [.command, .shift], [.option, .shift], [.control, .shift]] {
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: flags))
        #expect(colorIsLast())
    }
    #expect(!canvas.history.canUndo)
    let reopened = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: tool)
    #expect(tool == .rectangle ? reopened.inkColor == .white : reopened.highlighterColor == .green)
    canvas.isEnabled = false
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
    canvas.isEnabled = true
    for hiddenTool in [AnnotationTool.selection, .mosaic] {
        canvas.tool = hiddenTool
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
        canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
        #expect(colorIsLast())
    }
    canvas.tool = .text
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    canvas.tool = tool
    #expect(canvas.isEditingText)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
    #expect(colorIsLast())
    canvas.commitText()
}

@MainActor @Test func annotationColorCycleUnifiesMixedSelectionInOneUndoAndKeepsCommandCopy() throws {
    let image = try annotationFixture()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .rectangle)
    let oldInk = try #require(defaults.inkColor), oldPen = try #require(defaults.highlighterColor)
    defer {
        defaults.applyInkColor(oldInk)
        defaults.tool = .highlighter; defaults.applyHighlighterAction(.color(oldPen))
    }
    let penA = Annotation(tool: .highlighter, start: CGPoint(x: 20, y: 60), end: CGPoint(x: 60, y: 60), highlighterColor: .green, darkBackground: true)
    let inkA = Annotation(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 40, y: 40), inkColor: .white)
    let inkB = Annotation(tool: .line, start: CGPoint(x: 50, y: 30), end: CGPoint(x: 70, y: 30), inkColor: .purple)
    let penB = Annotation(tool: .highlighter, start: CGPoint(x: 20, y: 80), end: CGPoint(x: 60, y: 80), highlighterColor: .pink)
    let unselected = Annotation(tool: .line, start: CGPoint(x: 130, y: 80), end: CGPoint(x: 150, y: 80), inkColor: .indigo)
    let initial = AnnotationDocument(annotations: [penA, inkA, inkB, penB, unselected])
    let canvas = AnnotationCanvas(image: image, document: initial, tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    func select() throws {
        canvas.tool = .selection
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 90, y: 95)))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 90, y: 95)))
        #expect(canvas.selection == [penA.id, inkA.id, inkB.id, penB.id])
    }
    try select()
    #expect(canvas.showsInkControls && canvas.inkColor == nil)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .command))
    #expect(canvas.document == initial && !canvas.history.canUndo)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 9, flags: .command))
    #expect(canvas.document.annotations.count == initial.annotations.count + 4)
    #expect(Array(canvas.document.annotations.suffix(4)).map(\.inkColor) == [penA, inkA, inkB, penB].map(\.inkColor))
    canvas.undoAnnotation()
    try select()
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
    #expect(canvas.document == initial.settingInk([inkA.id, inkB.id], color: .red))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try select()
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
    #expect(canvas.document == initial.settingInk([inkA.id, inkB.id], color: .black))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try select(); canvas.tool = .highlighter
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8))
    #expect(canvas.document == initial.settingHighlighter([penA.id, penB.id], color: .yellow))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try select(); canvas.tool = .highlighter
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 8, flags: .shift))
    #expect(canvas.document == initial.settingHighlighter([penA.id, penB.id], color: .pink))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
}

@MainActor @Test func annotationExpandedSaveUpdatesDimensionsAndWebPThenShrinksFromOriginal() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let original = try annotationFixture()
    let url = dir.appendingPathComponent("capture.webp")
    try WebPEncoder.encode(original, quality: 80, lossless: true).write(to: url)
    let artifact = SharedArtifact(url: url, kind: .webP, width: 160, height: 100, byteCount: 0)
    let label = Annotation(tool: .text, start: CGPoint(x: 180, y: 20), end: CGPoint(x: 260, y: 60))
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [label]))
    let data = try WebPEncoder.encode(image, quality: 80, lossless: true)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let updated = try AnnotationSave.commit(data: data, artifact: artifact, mode: .both, imageSize: CGSize(width: image.width, height: image.height)) { item, data, mode in
        #expect(item.width == image.width && item.height == image.height)
        return ClipboardWriter.copy(item, data: data, mode: mode, to: board)
    }
    #expect(updated.width == 286 && updated.height == 100 && updated.url == artifact.url)
    let copied = try #require(board.data(forType: .init("org.webmproject.webp")))
    let source = try #require(CGImageSourceCreateWithData(copied as CFData, nil))
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(decoded.width == 286 && decoded.height == 100)
    let shrink = try AnnotationRenderer.compose(original, document: AnnotationDocument())
    let shrinkData = try WebPEncoder.encode(shrink, quality: 80, lossless: true)
    let restored = try AnnotationSave.commit(data: shrinkData, artifact: updated, mode: .both, imageSize: CGSize(width: shrink.width, height: shrink.height)) { _, _, _ in true }
    #expect(restored.width == 160 && restored.height == 100)
}

@MainActor @Test func annotationTextDragCreatesLeaderAndClickThresholdDoesNot() throws {
    for distance in [4.0, 5.0, 200.0] {
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .text)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        let start = CGPoint(x: 80, y: 50), end = CGPoint(x: 80 + distance, y: 50)
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
        #expect(!canvas.isEditingText)
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
        #expect(canvas.isEditingText)
        let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
        input.string = "説明"; canvas.commitText()
        let label = try #require(canvas.document.annotations.first)
        #expect(label.leaderTarget == (distance > 4 ? start : nil))
        if distance == 200 { #expect(abs(label.rect.midX - end.x) < 0.0001) }
        #expect(canvas.document.annotations.count == 1)
        canvas.undoAnnotation()
        #expect(canvas.document.annotations.isEmpty && canvas.exportLayout.right == 0)
        canvas.redoAnnotation()
        #expect(canvas.document.annotations.first == label)
    }
}

@MainActor @Test func annotationTextToolCreatesLeaderFromExistingLabel() throws {
    let existing = Annotation(tool: .text, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 80, y: 60), text: "既存")
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [existing]), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let start = CGPoint(x: 50, y: 40), end = CGPoint(x: 120, y: 75)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
    #expect(canvas.isEditingText)
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    input.string = "新規"; canvas.commitText()
    let created = try #require(canvas.document.annotations.last)
    #expect(canvas.document.annotations.count == 2 && canvas.document.annotations.first == existing)
    #expect(created.id != existing.id && created.text == "新規" && created.leaderTarget == start)
    #expect(abs(created.rect.midX - end.x) < 0.0001 && abs(created.rect.midY - end.y) < 0.0001)
    canvas.undoAnnotation(); #expect(canvas.document.annotations == [existing])
    canvas.redoAnnotation(); #expect(canvas.document.annotations == [existing, created])
}

@MainActor @Test func annotationTextToolDoubleClickReeditsExistingLabel() throws {
    let existing = Annotation(tool: .text, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 80, y: 60), text: "既存")
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [existing]), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let point = CGPoint(x: 50, y: 40)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: point))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: point))
    let pendingInput = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    pendingInput.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: point, clickCount: 2))
    #expect(canvas.isEditingText)
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    #expect(input.string == "既存")
    input.string = "編集"; canvas.commitText()
    #expect(canvas.document.annotations.count == 1)
    #expect(canvas.document.annotations.first?.id == existing.id && canvas.document.annotations.first?.text == "編集")
}

@MainActor @Test func annotationCanvasFreezesTransformDuringDragAndFitsExportWithWorkbenchOnRelease() throws {
    let label = Annotation(tool: .text, start: CGPoint(x: 60, y: 30), end: CGPoint(x: 100, y: 70), text: "説明", leaderTarget: CGPoint(x: 20, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [label]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 500, height: 400)
    let initialRect = canvas.imageRect
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 320, y: 50)))
    #expect(canvas.displayedSelection == [label.id])
    #expect(canvas.imageRect == initialRect && canvas.displayScale == 1)
    #expect(canvas.exportLayout.right > 0 && canvas.document.annotations.first?.leaderTarget == label.leaderTarget)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 320, y: 50)))
    #expect(canvas.displayScale < 1)
    let export = canvas.exportLayout.bounds, image = canvas.imageRect, scale = canvas.displayScale
    #expect(image.minX + export.minX * scale >= 120 - 0.001)
    #expect(canvas.bounds.maxX - (image.minX + export.maxX * scale) >= 120 - 0.001)
    #expect(image.minY + export.minY * scale >= 120 - 0.001)
    #expect(canvas.bounds.maxY - (image.minY + export.maxY * scale) >= 120 - 0.001)
    canvas.undoAnnotation()
    #expect(canvas.imageRect == initialRect && canvas.exportLayout.right == 0)
}

@MainActor @Test func annotationLeaderHandleClampsTargetAndDeleteRemovesLabelAndLine() throws {
    let label = Annotation(tool: .text, start: CGPoint(x: 80, y: 30), end: CGPoint(x: 130, y: 70), leaderTarget: CGPoint(x: 20, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [label]), tool: .selection)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 100, y: 50)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 50)))
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 50)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: -20, y: 130)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: -20, y: 130)))
    let adjusted = try #require(canvas.document.annotations.first)
    #expect(adjusted.leaderTarget == CGPoint(x: 0, y: 100) && adjusted.rect == label.rect)
    canvas.deleteBackward(nil)
    #expect(canvas.document.annotations.isEmpty)
    canvas.undoAnnotation()
    #expect(canvas.document.annotations.first == adjusted)
}

@MainActor @Test func annotationUndoDuringDragCancelsPreviewAndRestoresFittedTransform() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 50)))
    canvas.tool = .selection
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 320, y: 50)))
    #expect(canvas.exportLayout.right > 0)
    canvas.undoAnnotation()
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 320, y: 50)))
    #expect(canvas.document.annotations.isEmpty && canvas.exportLayout.right == 0)
    canvas.redoAnnotation()
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 80, y: 50))
}

@MainActor @Test func annotationArrowCreateResizeAndMoveKeepOutsideEndpointDespiteInsideCenter() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .arrow)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let start = CGPoint(x: 20, y: 50), end = CGPoint(x: 180, y: 50)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
    let created = try #require(canvas.document.annotations.first)
    #expect(created.start == start && created.end == end && canvas.exportLayout.right > 20)
    canvas.escape() // 選択を外す。道具は維持する。
    #expect(canvas.selection.isEmpty)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: end))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 200, y: 50)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 200, y: 50)))
    #expect(canvas.document.annotations.first?.start == start && canvas.document.annotations.first?.end == CGPoint(x: 200, y: 50))
    canvas.tool = .selection
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 100, y: 50)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 110, y: 60)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 110, y: 60)))
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 30, y: 60))
    #expect(canvas.document.annotations.first?.end == CGPoint(x: 210, y: 60))
    canvas.undoAnnotation(); canvas.undoAnnotation(); canvas.undoAnnotation()
    #expect(canvas.document.annotations.isEmpty && canvas.exportLayout.right == 0)
}

@MainActor @Test func annotationNumberClickAndDragThresholdAreDisplayPointsAtEveryZoom() throws {
    for scale in [0.5, 2.0, 4.0] {
        for distance in [4.0, 5.0] {
            let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .number)
            canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
            canvas.zoom(to: scale, around: CGPoint(x: 320, y: 240))
            let start = CGPoint(x: 80, y: 50), end = CGPoint(x: 80 + distance / scale, y: 50)
            canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
            canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
            #expect(canvas.displayScale == scale)
            canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
            let number = try #require(canvas.document.annotations.first)
            #expect(number.start == (distance > 4 ? end : start))
            #expect(number.leaderTarget == (distance > 4 ? start : nil))
            #expect(!canvas.isEditingText && canvas.document.nextNumber == 2)
            canvas.undoAnnotation(); #expect(canvas.document.annotations.isEmpty)
            canvas.redoAnnotation(); #expect(canvas.document.annotations.first == number)
        }
    }
}

@MainActor @Test func annotationUnselectedNumberTargetCanResizeAndBadgeMovesIndependently() throws {
    let number = Annotation(tool: .number, start: CGPoint(x: 120, y: 50), leaderTarget: CGPoint(x: 20, y: 50))
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [number]), tool: .number)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    #expect(canvas.selection.isEmpty)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: number.leaderTarget!))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: -30, y: 150)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: -30, y: 150)))
    #expect(canvas.document.annotations.first?.leaderTarget == CGPoint(x: 0, y: 100))
    #expect(canvas.document.annotations.first?.start == number.start)
    canvas.tool = .selection
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: number.start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 200, y: 50)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 200, y: 50)))
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 200, y: 50))
    #expect(canvas.document.annotations.first?.leaderTarget == CGPoint(x: 0, y: 100))
    canvas.deleteBackward(nil); #expect(canvas.document.annotations.isEmpty)
    canvas.undoAnnotation(); #expect(canvas.document.annotations.first?.leaderTarget == CGPoint(x: 0, y: 100))
}

@MainActor @Test func annotationNumberLeaderRendersBelowAllBadgesAndAboveArrows() throws {
    let original = try annotationFixture(width: 960, height: 600, patterned: true)
    let number = Annotation(tool: .number, start: CGPoint(x: 400, y: 120), leaderTarget: CGPoint(x: 100, y: 120))
    let label = Annotation(tool: .text, start: CGPoint(x: 240, y: 100), end: CGPoint(x: 280, y: 140))
    let arrow = Annotation(tool: .arrow, start: CGPoint(x: 200, y: 70), end: CGPoint(x: 200, y: 170))
    let image = try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [label, number, arrow]))
    for (x, y) in [(100, 120), (100, 123), (150, 120), (200, 120)] {
        #expect(try pixel(image, x: x, y: y)[0...2] == [229, 53, 42])
    }
    #expect(try pixel(image, x: 150, y: 122)[0...2] == [255, 255, 255])
    #expect(try pixel(image, x: 250, y: 120)[0...2] == [210, 49, 37])
    #expect(try pixel(image, x: 389, y: 120)[0...2] == [210, 49, 37])
}

@MainActor @Test func annotationUnselectedAreaEdgeResizesWithoutMovingAndInteriorMovesOnlyInSelection() throws {
    for tool in [AnnotationTool.rectangle, .spotlight, .mosaic] {
        let area = Annotation(tool: tool, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 140, y: 80))
        let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(annotations: [area]), tool: tool)
        canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        canvas.zoom(to: 2, around: CGPoint(x: 320, y: 240))
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 20)))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 100, y: 10)))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 100, y: 10)))
        let resized = try #require(canvas.document.annotations.first)
        #expect(resized.id == area.id && resized.rect == CGRect(x: 20, y: 10, width: 120, height: 70))
        #expect(!canvas.isEditingText && canvas.selection == [area.id])
        // 番号のツールでは、選択中の枠の角にもそのまま番号を置く。
        canvas.tool = .number
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 140, y: 10)))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 140, y: 10)))
        #expect(canvas.document.annotations.count == 2)
        #expect(canvas.document.annotations.first?.rect == CGRect(x: 20, y: 10, width: 120, height: 70))
        #expect(canvas.document.annotations.last?.tool == .number)
        canvas.tool = .selection
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 40)))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 90, y: 45)))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 90, y: 45)))
        #expect(canvas.document.annotations.first?.rect == CGRect(x: 30, y: 15, width: 120, height: 70))
        #expect(canvas.displayScale == 2)
    }
}

@MainActor @Test func annotationZoomKeysUpdateToolbarAndPreserveDocumentAndExport() throws {
    _ = NSApplication.shared
    let arrow = Annotation(tool: .arrow, start: CGPoint(x: 20, y: 50), end: CGPoint(x: 180, y: 50))
    let doc = AnnotationDocument(annotations: [arrow])
    let editor = AnnotationEditorController(image: try annotationFixture(), document: doc, screen: nil)
    defer { editor.window.close() }
    editor.canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    editor.canvas.layout()
    let fit = editor.canvas.imageRect, output = editor.canvas.exportLayout
    let initialImage = try AnnotationRenderer.compose(editor.canvas.original, document: doc)
    #expect(editor.handleEquivalent(try annotationKeyEvent(keyCode: 24, characters: "=", flags: [.command, .shift])))
    #expect(editor.canvas.displayScale == 1.25 && editor.toolbar.zoomButton.title == "125%")
    #expect(editor.handleEquivalent(try annotationKeyEvent(keyCode: 27, characters: "-", flags: .command)))
    #expect(editor.canvas.displayScale == 1)
    editor.canvas.pan(by: CGPoint(x: -120, y: 40))
    #expect(editor.handleEquivalent(try annotationKeyEvent(keyCode: 29, characters: "0", flags: .command)))
    #expect(editor.canvas.imageRect == fit)
    editor.canvas.zoom(to: 4, around: CGPoint(x: 260, y: 160))
    #expect(editor.handleEquivalent(try annotationKeyEvent(keyCode: 18, characters: "1", flags: .command)))
    #expect(editor.canvas.displayScale == 1 && editor.toolbar.zoomButton.title == "100%")
    #expect(editor.canvas.document == doc && editor.canvas.exportLayout == output)
    #expect(!editor.canvas.history.canUndo)
    let after = try AnnotationRenderer.compose(editor.canvas.original, document: editor.canvas.document)
    #expect(after.width == initialImage.width && after.height == initialImage.height)
    #expect(try pixel(after, x: 30, y: 50) == pixel(initialImage, x: 30, y: 50))
}

@MainActor
private func annotationViewMouseEvent(_ canvas: AnnotationCanvas, type: NSEvent.EventType, at viewPoint: CGPoint) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(viewPoint, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor @Test func annotationSpaceDragPansInDisplayPointsAndSpaceTypesDuringTextInput() throws {
    let number = Annotation(tool: .number, start: CGPoint(x: 80, y: 50))
    let doc = AnnotationDocument(annotations: [number])
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: doc, tool: .rectangle)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.zoom(to: 2, around: CGPoint(x: 320, y: 240))
    let initial = canvas.imageRect
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 49, characters: " "))
    canvas.mouseDown(with: try annotationViewMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 100, y: 120)))
    canvas.mouseDragged(with: try annotationViewMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 180, y: 150)))
    canvas.mouseUp(with: try annotationViewMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 180, y: 150)))
    let keyUp = try #require(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
    canvas.keyUp(with: keyUp)
    #expect(canvas.imageRect.origin == CGPoint(x: initial.minX + 80, y: initial.minY + 30))
    #expect(canvas.displayScale == 2 && canvas.document == doc && !canvas.history.canUndo)
    canvas.tool = .text
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 20, y: 20)))
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    input.insertText("前", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.keyDown(with: try annotationKeyEvent(keyCode: 49, characters: " "))
    #expect(input.string == "前 " && canvas.isEditingText)
    canvas.commitText()
    #expect(canvas.document.annotations.last?.text == "前 ")
}

private final class AnnotationNavigationEvent: NSEvent {
    var eventWindow: NSWindow?
    var eventWindowNumber = 0
    var eventKind: NSEvent.EventType = .magnify
    var eventLocation: CGPoint = .zero
    var eventFlags: NSEvent.ModifierFlags = []
    var amount: CGFloat = 0
    var scrollX: CGFloat = 0
    var scrollY: CGFloat = 0
    var precise = true
    var eventPhase: NSEvent.Phase = []
    var eventMomentum: NSEvent.Phase = []
    override var type: NSEvent.EventType { eventKind }
    override var window: NSWindow? { eventWindow }
    override var windowNumber: Int { eventWindowNumber }
    override var locationInWindow: NSPoint { eventLocation }
    override var modifierFlags: NSEvent.ModifierFlags { eventFlags }
    override var magnification: CGFloat { amount }
    override var scrollingDeltaX: CGFloat { scrollX }
    override var scrollingDeltaY: CGFloat { scrollY }
    override var hasPreciseScrollingDeltas: Bool { precise }
    override var phase: NSEvent.Phase { eventPhase }
    override var momentumPhase: NSEvent.Phase { eventMomentum }
}

private final class AnnotationRunningApplication: NSRunningApplication, @unchecked Sendable {
    let identifier: pid_t
    var mockTerminated = false
    init(identifier: pid_t) { self.identifier = identifier; super.init() }
    override var processIdentifier: pid_t { identifier }
    override var isTerminated: Bool { mockTerminated }
    override var bundleIdentifier: String? { identifier == ProcessInfo.processInfo.processIdentifier ? "com.tadashi-aikawa.utsushie" : "com.test.previous" }
}

@MainActor @Test func annotationWindowActivatesOnShowWithoutReactivationOnInput() throws {
    _ = NSApplication.shared
    let previous = AnnotationRunningApplication(identifier: -2)
    let current = AnnotationRunningApplication(identifier: ProcessInfo.processInfo.processIdentifier)
    var front: NSRunningApplication? = previous
    var active = false
    var requests = 0
    var ordinaryRequests = 0
    var restores = 0
    weak var openingWindow: NSWindow?
    let focus = AnnotationApplicationFocus(isActive: { active }, frontmostApplication: { front },
        activate: { ordinaryRequests += 1 }, activateEditor: {
            requests += 1
            // アクティベーションを拒否されても、ウィンドウの表示と入力先を先に用意している。
            #expect(openingWindow?.isVisible == true)
            #expect(openingWindow?.firstResponder is AnnotationCanvas)
        }, restore: { _ in restores += 1 })
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil, applicationFocus: focus)
    openingWindow = editor.window
    defer { editor.window.close() }
    editor.show()
    #expect(requests == 1 && ordinaryRequests == 0 && editor.window.isVisible)
    #expect(editor.window.level == .normal && editor.window.accessibilitySubrole() == .standardWindow)
    #expect(editor.window.firstResponder === editor.canvas)
    // 開いた後のクリックとスクロールによる前面化はAppKitに任せる。
    active = true
    let root = try #require(editor.window.contentView)
    root.layoutSubtreeIfNeeded()
    // キャンバス以外の操作でも追加のアクティベーション要求を出さない。
    let mouse = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: root.convert(CGPoint(x: 5, y: 20), to: nil),
        modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    editor.window.sendEvent(mouse)
    #expect(requests == 1)
    let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
    let scroll = try #require(NSEvent(cgEvent: wheel))
    editor.window.sendEvent(scroll)
    #expect(requests == 1)
    editor.window.sendEvent(mouse)
    #expect(requests == 1)
    front = current; active = false
    editor.window.sendEvent(scroll)
    editor.window.sendEvent(mouse)
    #expect(requests == 1)
    front = previous; active = true
    editor.window.sendEvent(scroll)
    #expect(requests == 1)
    front = nil
    editor.window.sendEvent(mouse)
    #expect(requests == 1)
    front = previous
    editor.window.close()
    #expect(restores == 0 && ordinaryRequests == 0)
}

@MainActor @Test func annotationWindowCloseLeavesApplicationRestorationToSystem() throws {
    _ = NSApplication.shared
    for (activeAtClose, frontmostAtClose, terminated, isSelf) in [
        (true, true, false, false), (false, true, false, false),
        (true, false, false, false), (false, false, false, false),
        (true, true, true, false), (true, true, false, true)
    ] {
        let previous = AnnotationRunningApplication(identifier: isSelf ? ProcessInfo.processInfo.processIdentifier : -2)
        let other = AnnotationRunningApplication(identifier: -3)
        let current = AnnotationRunningApplication(identifier: ProcessInfo.processInfo.processIdentifier)
        var front: NSRunningApplication = previous
        var active = false
        var restored: NSRunningApplication?
        var closed = false
        let focus = AnnotationApplicationFocus(isActive: { active }, frontmostApplication: { front },
            activate: {}, activateEditor: {}, restore: { restored = $0 })
        let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil, applicationFocus: focus)
        editor.onClose = { closed = true }
        editor.show()
        // 前面アプリや起動状態によらず、閉じた後の前面化はOSに任せる。
        front = frontmostAtClose ? current : other; active = activeAtClose; previous.mockTerminated = terminated
        editor.window.close()
        #expect(closed)
        #expect(restored == nil)
    }
}

@MainActor @Test func annotationApplicationMagnifyDiagnosticPreservesEventAndDoesNotZoom() throws {
    _ = NSApplication.shared
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.window.contentView?.layoutSubtreeIfNeeded()
    let event = AnnotationNavigationEvent()
    event.eventWindow = editor.window; event.eventWindowNumber = editor.window.windowNumber
    event.eventLocation = editor.canvas.convert(CGPoint(x: editor.canvas.bounds.midX, y: editor.canvas.bounds.midY), to: nil)
    event.amount = 0.25
    let before = editor.canvas.displayScale
    let observed = AnnotationNavigationDiagnostics.observeMagnify(event)
    #expect(observed === event && editor.canvas.displayScale == before)
    editor.window.sendEvent(observed)
    #expect(editor.canvas.displayScale == before + 0.25)
    event.eventWindow = nil; event.eventWindowNumber = 0
    #expect(AnnotationNavigationDiagnostics.observeMagnify(event) === event)
}

@MainActor @Test func annotationWindowDeliversPinchToCanvasAndTextInput() throws {
    _ = NSApplication.shared
    // 合成イベントでウィンドウ以降の配送を検証する。OSからの実ピンチ到達は受入試験で確かめる。
    let wasActive = NSApp.isActive
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    let root = try #require(editor.window.contentView)
    root.layoutSubtreeIfNeeded()
    let canvas = editor.canvas
    let cursor = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
    let event = AnnotationNavigationEvent()
    event.eventWindow = editor.window
    event.eventWindowNumber = editor.window.windowNumber
    event.eventLocation = canvas.convert(cursor, to: nil)
    event.eventPhase = .began; event.amount = 0.25
    #expect(root.hitTest(root.superview!.convert(event.eventLocation, from: nil)) === canvas)
    let imagePoint = CGPoint(x: (cursor.x - canvas.imageRect.minX) / canvas.displayScale,
                             y: (cursor.y - canvas.imageRect.minY) / canvas.displayScale)
    editor.window.sendEvent(event)
    #expect(canvas.displayScale == 1.25)
    #expect(NSApp.isActive == wasActive)
    #expect(abs(canvas.imageRect.minX + imagePoint.x * canvas.displayScale - cursor.x) < 0.0001)
    #expect(abs(canvas.imageRect.minY + imagePoint.y * canvas.displayScale - cursor.y) < 0.0001)
    canvas.tool = .text
    let click = try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50))
    canvas.mouseDown(with: click)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 50)))
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    event.eventLocation = input.convert(CGPoint(x: input.bounds.midX, y: input.bounds.midY), to: nil)
    #expect(root.hitTest(root.superview!.convert(event.eventLocation, from: nil)) === input)
    editor.window.sendEvent(event)
    #expect(canvas.displayScale == 1.5)
    #expect(canvas.isEditingText && !canvas.history.canUndo)
    #expect(editor.window.firstResponder === input)
    event.eventLocation = root.convert(CGPoint(x: 5, y: 20), to: nil)
    editor.window.sendEvent(event)
    #expect(canvas.displayScale == 1.5)
    event.eventLocation = canvas.convert(cursor, to: nil)
    canvas.isEnabled = false
    editor.window.sendEvent(event)
    #expect(canvas.displayScale == 1.5)
}

@MainActor @Test func annotationCanvasClipsZoomedImageAndTextBelowToolbar() throws {
    _ = NSApplication.shared
    let editor = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    let root = try #require(editor.window.contentView)
    root.layoutSubtreeIfNeeded()
    let canvas = editor.canvas
    #expect(canvas.clipsToBounds)
    #expect(root.subviews.first === canvas)
    let bar = try #require(root.subviews.last as? AnnotationToolbarView)
    let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
    root.cacheDisplay(in: root.bounds, to: bitmap)
    let scaleX = CGFloat(bitmap.pixelsWide) / root.bounds.width
    let scaleY = CGFloat(bitmap.pixelsHigh) / root.bounds.height
    let x = Int(5 * scaleX), y = Int(20 * scaleY)
    let toolbarBefore = try #require(bitmap.colorAt(x: x, y: y))
    canvas.zoom(to: 16, around: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
    canvas.pan(by: CGPoint(x: -canvas.imageRect.minX, y: -100 - canvas.imageRect.minY))
    #expect(canvas.imageRect.minY < 0)
    root.cacheDisplay(in: root.bounds, to: bitmap)
    #expect(bitmap.colorAt(x: x, y: y) == toolbarBefore)
    let imageColor = try #require(bitmap.colorAt(x: x, y: Int((bar.frame.maxY + 20) * scaleY))?.usingColorSpace(.sRGB))
    #expect(imageColor.redComponent > 0.99 && imageColor.greenComponent > 0.99 && imageColor.blueComponent > 0.99)
    canvas.tool = .text
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 50)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 50)))
    let input = try #require(canvas.subviews.compactMap { $0 as? AnnotationTextView }.first)
    root.cacheDisplay(in: root.bounds, to: bitmap)
    let textToolbarX = Int(60 * scaleX), textToolbarY = Int(14 * scaleY)
    let textToolbarBefore = try #require(bitmap.colorAt(x: textToolbarX, y: textToolbarY))
    canvas.pan(by: CGPoint(x: 50 - input.frame.minX, y: -40 - input.frame.minY))
    #expect(input.frame.minY < 0)
    root.cacheDisplay(in: root.bounds, to: bitmap)
    #expect(bitmap.colorAt(x: textToolbarX, y: textToolbarY) == textToolbarBefore)
    let outside = root.superview!.convert(canvas.convert(CGPoint(x: 60, y: -30), to: nil), from: nil)
    #expect(root.hitTest(outside) !== input)
    #expect(bar.frame.maxY == canvas.frame.minY)
}

@MainActor @Test func annotationPinchAndCommandScrollKeepCursorAnchorAndOrdinaryScrollPans() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .text)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let cursor = CGPoint(x: 380, y: 230)
    let initial = canvas.imageRect
    let point = CGPoint(x: (cursor.x - initial.minX) / canvas.displayScale, y: (cursor.y - initial.minY) / canvas.displayScale)
    let event = AnnotationNavigationEvent()
    event.eventLocation = canvas.convert(cursor, to: nil); event.amount = 0.5
    canvas.magnify(with: event)
    #expect(canvas.displayScale == 1.5)
    #expect(abs(canvas.imageRect.minX + point.x * canvas.displayScale - cursor.x) < 0.0001)
    #expect(abs(canvas.imageRect.minY + point.y * canvas.displayScale - cursor.y) < 0.0001)
    event.eventKind = .scrollWheel; event.eventFlags = .command; event.scrollY = 10; event.eventPhase = .began
    canvas.scrollWheel(with: event)
    #expect(canvas.displayScale > 1.5)
    #expect(abs(canvas.imageRect.minX + point.x * canvas.displayScale - cursor.x) < 0.0001)
    #expect(abs(canvas.imageRect.minY + point.y * canvas.displayScale - cursor.y) < 0.0001)
    let zoomed = canvas.imageRect
    event.eventFlags = []; event.eventPhase = []; event.eventMomentum = .changed
    canvas.scrollWheel(with: event)
    #expect(canvas.imageRect == zoomed)
    event.eventMomentum = []; event.eventPhase = .began; event.scrollX = 30; event.scrollY = -20
    canvas.scrollWheel(with: event)
    #expect(canvas.imageRect.origin == CGPoint(x: zoomed.minX + 30, y: zoomed.minY - 20))
    #expect(canvas.imageRect.size == zoomed.size && !canvas.history.canUndo)
}

@MainActor @Test func annotationCropKeyDragMakesNewImageKeepsEditingAndUndoes() throws {
    let source = try annotationFixture(patterned: true)
    let outside = Annotation(tool: .rectangle, start: CGPoint(x: 5, y: 85), end: CGPoint(x: 30, y: 95))
    let inside = Annotation(tool: .arrow, start: CGPoint(x: 60, y: 30), end: CGPoint(x: 100, y: 60))
    let initial = AnnotationDocument(annotations: [outside, inside])
    let canvas = AnnotationCanvas(image: source, document: initial, tool: .rectangle)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 40, characters: "の", flags: .function))
    #expect(canvas.tool == .crop)

    // 手ぶれとEscでは切らない。
    let start = CGPoint(x: 40, y: 20), end = CGPoint(x: 120, y: 80)
    let shake = CGPoint(x: start.x + 1 / canvas.displayScale, y: start.y + 1 / canvas.displayScale)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: shake))
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    #expect(canvas.isInteracting)
    canvas.escape()
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
    #expect(canvas.document == initial && !canvas.history.canUndo && canvas.tool == .crop)

    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: start))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: end))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: end))
    #expect(canvas.tool == .selection && canvas.selection.isEmpty)
    #expect(canvas.document.crop?.rect == CGRect(x: 40, y: 20, width: 80, height: 60))
    #expect(canvas.document.annotations.map(\.id) == [inside.id])
    #expect(canvas.document.annotations.first?.start == CGPoint(x: 20, y: 10))
    #expect(canvas.original.width == 80 && canvas.original.height == 60)
    #expect(canvas.exportLayout.bounds == CGRect(x: 0, y: 0, width: 80, height: 60))
    // 押したままのKの繰り返しでは選択に留まり、Vで切る前の枠へ戻る。
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 40, characters: "k", repeating: true))
    #expect(canvas.tool == .selection)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 9, characters: "v"))
    #expect(canvas.tool == .rectangle)
    let composed = try AnnotationRenderer.compose(canvas.original, document: AnnotationDocument(crop: canvas.document.crop))
    #expect(try pixel(composed, x: 0, y: 0) == pixel(source, x: 40, y: 20))
    #expect(try pixel(composed, x: 79, y: 59) == pixel(source, x: 119, y: 79))

    // 切った後もそのまま描ける。
    canvas.tool = .rectangle
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 5, y: 5)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 40, y: 30)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 40, y: 30)))
    #expect(canvas.document.annotations.count == 2 && canvas.document.crop != nil)

    canvas.undoAnnotation()
    canvas.undoAnnotation()
    #expect(canvas.document == initial && canvas.original.width == 160)
    canvas.redoAnnotation()
    #expect(canvas.original.width == 80 && canvas.document.annotations.count == 1)

    // 余白や画像の外から始めても範囲は画像の中へ収める。
    canvas.undoAnnotation()
    canvas.tool = .crop
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: -30, y: -30)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 50, y: 40)))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 50, y: 40)))
    #expect(canvas.document.crop?.rect == CGRect(x: 0, y: 0, width: 50, height: 40))
}

@MainActor @Test func annotationEditorDoesNotReopenWithCropTool() throws {
    let first = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { first.window.close() }
    first.canvas.selectTool(.arrow)
    first.canvas.selectTool(.crop)
    let second = AnnotationEditorController(image: try annotationFixture(), document: AnnotationDocument(), screen: nil)
    defer { second.window.close() }
    #expect(second.canvas.tool == .arrow)
}

@MainActor private func toolCursor(_ tool: AnnotationTool, displayScale: Double = 1, size: AnnotationSize = .normal, number: Int = 1,
                                   ink: InkColor = .red) -> NSCursor? {
    AnnotationToolCursor.cursor(.init(tool: tool, inkColor: ink, highlighterColor: .yellow, darkBackground: false, size: size,
                                      scale: 1, displayScale: displayScale, number: number, backingScale: 2, cursorScale: 1))
}
@MainActor @Test func toolCursorDividesBySystemPointerSizeAndKeepsPixels() throws {
    // ポインタを1.5倍にしていると、OSが引き伸ばした後に描いたときと同じ大きさになるよう縮めておく。
    for tool in [AnnotationTool.freehand, .highlighter, .number] {
        let base = try #require(toolCursor(tool))
        let sample = AnnotationToolCursor.Sample(tool: tool, inkColor: .red, highlighterColor: .yellow, darkBackground: false, size: .normal,
                                                 scale: 1, displayScale: 1, number: 1, backingScale: 2, cursorScale: 1.5)
        let scaled = try #require(AnnotationToolCursor.cursor(sample))
        #expect(abs(scaled.image.size.width * 1.5 - base.image.size.width) < 0.01)
        #expect(abs(scaled.image.size.height * 1.5 - base.image.size.height) < 0.01)
        #expect(abs(scaled.hotSpot.x * 1.5 - base.hotSpot.x) < 0.01)
        #expect(abs(scaled.hotSpot.y * 1.5 - base.hotSpot.y) < 0.01)
        // 画素数は変えず、引き伸ばされても荒くしない。
        let pixels = { (cursor: NSCursor) in cursor.image.representations.first.map { [$0.pixelsWide, $0.pixelsHigh] } }
        #expect(pixels(scaled) != nil && pixels(scaled) == pixels(base))
    }
}
@MainActor @Test func toolCursorShowsSampleOnlyForSampleTools() {
    for tool in AnnotationTool.allCases {
        #expect((toolCursor(tool) != nil) == tool.usesSampleCursor)
    }
}
@MainActor @Test func toolCursorMatchesDrawnSizeAndPlacesHotSpotWhereAnnotationIsPlaced() throws {
    let style = AnnotationStyle()
    // 手書きは線と同じ太さの点。表示倍率を掛け、中心で描き始める。
    let pen = try #require(toolCursor(.freehand))
    let diameter = style.lineWidth * 1.5 + style.edge * 2
    // NSCursorの画像の寸法は浮動小数の誤差を含む。
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
    #expect(near(pen.image.size.width, ceil(diameter) + 2))
    #expect(near(pen.hotSpot.x, pen.image.size.width / 2) && near(pen.hotSpot.y, pen.image.size.height / 2))
    let zoomed = try #require(toolCursor(.freehand, displayScale: 2))
    #expect(near(zoomed.image.size.width, ceil(diameter * 2) + 2))
    // 蛍光ペンは線の太さを高さにした縦の帯。
    let highlighter = try #require(toolCursor(.highlighter))
    #expect(near(highlighter.image.size.height, style.highlighterWidth + 2))
    #expect(highlighter.image.size.width < highlighter.image.size.height)
    // 番号はラベルの中心がクリックの点になる。
    let margin = style.edge + 4
    let badge = style.numberRect(at: .zero, number: 1)
    let number = try #require(toolCursor(.number))
    #expect(number.hotSpot == NSPoint(x: badge.width / 2 + margin, y: badge.height / 2 + margin))
}
@MainActor @Test func canvasCursorFollowsToolAndKeepsDrawingToolDuringGesture() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .freehand)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    canvas.mouseMoved(with: try annotationMouseEvent(canvas, type: .mouseMoved, at: CGPoint(x: 40, y: 40)))
    let pen = try #require(canvas.currentCursor)
    #expect(pen !== NSCursor.crosshair && pen.image.size.width == pen.image.size.height)
    canvas.selectTool(.rectangle)
    #expect(canvas.currentCursor === NSCursor.crosshair)
    // 描いている途中でツールを変えても、描いている手書きの点のまま。
    canvas.selectTool(.freehand)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 40, y: 40)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 60, y: 50)))
    for next in [AnnotationTool.highlighter, .crop] {
        canvas.selectTool(next)
        let drawing = try #require(canvas.currentCursor)
        #expect(drawing !== NSCursor.crosshair && drawing.image.size == pen.image.size)
    }
    canvas.selectTool(.highlighter)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 60, y: 50)))
    let highlighter = try #require(canvas.currentCursor)
    #expect(highlighter.image.size.width < highlighter.image.size.height)
    // 番号は置くたびに次の数字の見本になり、引き出し線を引いている間は十字にする。
    canvas.selectTool(.number)
    canvas.mouseMoved(with: try annotationMouseEvent(canvas, type: .mouseMoved, at: CGPoint(x: 120, y: 80)))
    let one = try #require(canvas.currentCursor)
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 120, y: 80)))
    canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: CGPoint(x: 150, y: 90)))
    #expect(canvas.currentCursor === NSCursor.crosshair)
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 150, y: 90)))
    canvas.mouseMoved(with: try annotationMouseEvent(canvas, type: .mouseMoved, at: CGPoint(x: 20, y: 80)))
    #expect(try #require(canvas.currentCursor) !== one)
    // 文字は押した点が引き出し線の起点になるので十字。
    canvas.selectTool(.text)
    #expect(canvas.currentCursor === NSCursor.crosshair)
}
@MainActor @Test func annotationHighlighterPaintsTraceOfTipBar() throws {
    // 1xの×1でペン先は幅6.75px・高さ22.5px。
    let white: [Int] = [255, 255, 255, 255]
    let pen = Annotation(tool: .highlighter, start: CGPoint(x: 40, y: 50), end: CGPoint(x: 120, y: 50))
    let image = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [pen]))
    // 帯の左端から右端まで塗り、丸い端で外へはみ出さない。
    #expect(try pixel(image, x: 35, y: 50) == white)
    #expect(try pixel(image, x: 37, y: 50) != white)
    #expect(try pixel(image, x: 123, y: 50) == white || pixel(image, x: 124, y: 50) == white)
    #expect(try pixel(image, x: 125, y: 50) == white)
    #expect(try pixel(image, x: 37, y: 60) != white)
    // 縦に引くと帯の幅だけの細い線になる。
    let down = Annotation(tool: .highlighter, start: CGPoint(x: 80, y: 10), points: [CGPoint(x: 80, y: 10), CGPoint(x: 80, y: 90)])
    let vertical = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [down]))
    #expect(try pixel(vertical, x: 80, y: 50) != white)
    #expect(try pixel(vertical, x: 85, y: 50) == white)
    #expect(try pixel(vertical, x: 75, y: 50) == white)
}
@MainActor @Test(arguments: [false, true]) func annotationHighlighterPaintsOverlapsOfOneStrokeOnce(darkBackground: Bool) throws {
    let source = try AnnotationRenderer.bitmap(width: 160, height: 100)
    source.setFillColor(darkBackground ? NSColor.black.cgColor : NSColor.white.cgColor)
    source.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
    let original = try #require(source.makeImage())
    func render(_ points: [CGPoint]) throws -> CGImage {
        let pen = Annotation(tool: .highlighter, start: points[0], points: points, darkBackground: darkBackground)
        return try AnnotationRenderer.compose(original, document: AnnotationDocument(annotations: [pen]))
    }
    let single = try pixel(render([CGPoint(x: 40, y: 50), CGPoint(x: 120, y: 50)]), x: 80, y: 50)
    #expect(single != (darkBackground ? [0, 0, 0, 255] : [255, 255, 255, 255]))
    // 往復した部分も、交差した部分も、1回だけ塗ったときと同じ色。折り返しの点でも抜けない。
    let back = try render([CGPoint(x: 40, y: 50), CGPoint(x: 120, y: 50), CGPoint(x: 60, y: 50)])
    #expect(try pixel(back, x: 80, y: 50) == single)
    #expect(try pixel(back, x: 119, y: 50) == single)
    let cross = try render([CGPoint(x: 40, y: 20), CGPoint(x: 120, y: 80), CGPoint(x: 120, y: 20), CGPoint(x: 40, y: 80)])
    #expect(try pixel(cross, x: 80, y: 50) == single)
    #expect(try pixel(cross, x: 120, y: 50) == single)
}
@MainActor @Test func toolCursorStaysVisibleWhenZoomedOutAndFollowsNumberAndColor() throws {
    // 縮めすぎてもラベルの高さ12ptを下回らない。
    let margin = AnnotationStyle().edge + 4
    let badge = AnnotationStyle().numberRect(at: .zero, number: 1)
    let tiny = try #require(toolCursor(.number, displayScale: 0.05))
    #expect(tiny.image.size.height >= (12 * (badge.height + margin * 2) / badge.height).rounded(.down))
    // 2桁の番号はラベルが横へ伸びる。
    let two = try #require(toolCursor(.number, number: 2)).image.size.width
    #expect(try #require(toolCursor(.number, number: 12)).image.size.width > two)
    // 大きすぎる見本はカーソルとして扱える大きさへ収める。
    let huge = try #require(toolCursor(.number, displayScale: 40, size: .largest, number: 100))
    #expect(max(huge.image.size.width, huge.image.size.height) <= 256)
    #expect(try #require(toolCursor(.freehand, displayScale: 40, size: .largest)).image.size.width <= 256)
    #expect(try #require(toolCursor(.highlighter, displayScale: 16, size: .largest)).image.size.height <= 256)
    // 同じ条件は作り直さず、色が変われば作り直す。
    let first = try #require(toolCursor(.freehand, ink: .indigo))
    #expect(try #require(toolCursor(.freehand, ink: .indigo)) === first)
    #expect(try #require(toolCursor(.freehand, ink: .green)) !== first)
}

private func isInk(_ pixel: [Int]) -> Bool {
    abs(pixel[0] - 229) <= 1 && abs(pixel[1] - 53) <= 1 && abs(pixel[2] - 42) <= 1
}
@MainActor @Test func annotationBentLinesDrawAlongTheHandleNotTheStraightLine() throws {
    let white = [255, 255, 255, 255]
    let start = CGPoint(x: 20, y: 80), end = CGPoint(x: 140, y: 80), bend = CGPoint(x: 80, y: 30)
    // 曲線は中点のハンドルを通り、元の直線の上には描かない。
    let curve = Annotation(tool: .line, start: start, end: end, bend: bend)
    let curved = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [curve]))
    #expect(isInk(try pixel(curved, x: 80, y: 30)))
    #expect(try pixel(curved, x: 80, y: 80) == white)
    // 矢印の曲線も、矢じりの手前で形を変えずにハンドルを通る。
    let curvedArrow = Annotation(tool: .arrow, start: start, end: end, size: .largest, bend: bend)
    let headed = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [curvedArrow]))
    #expect(isInk(try pixel(headed, x: 80, y: 30)))
    #expect(try pixel(headed, x: 80, y: 80) == white)
    // カギ線は上・右・下と回る。
    let elbow = Annotation(tool: .line, start: start, end: end, bend: bend, lineShape: .elbow)
    let bent = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [elbow]))
    for (x, y) in [(20, 55), (80, 30), (140, 55)] { #expect(isInk(try pixel(bent, x: x, y: y))) }
    #expect(try pixel(bent, x: 80, y: 80) == white)
    // 矢じりは最後の線分の向きで、終点へ上から入る。
    let arrow = Annotation(tool: .arrow, start: start, end: end, bend: bend, lineShape: .elbow)
    let pointed = try AnnotationRenderer.compose(annotationFixture(), document: AnnotationDocument(annotations: [arrow]))
    #expect(isInk(try pixel(pointed, x: 140, y: 72)))
    #expect(try pixel(pointed, x: 152, y: 80) == white && pixel(pointed, x: 128, y: 80) == white)
}

@MainActor @Test func annotationMidHandleBendsTheSelectedLineAndGTogglesElbow() throws {
    let canvas = AnnotationCanvas(image: try annotationFixture(), document: AnnotationDocument(), tool: .line)
    canvas.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    // 形は次に描く線へ引き継ぐ。ほかのテストへ残さない。
    defer {
        canvas.escape(); canvas.selectTool(.line)
        if canvas.lineShape != .curve { canvas.toggleLineShape() }
    }
    func drag(from a: CGPoint, to b: CGPoint) throws {
        canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: a))
        canvas.mouseDragged(with: try annotationMouseEvent(canvas, type: .leftMouseDragged, at: b))
        canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: b))
    }
    func near(_ a: CGPoint?, _ b: CGPoint) -> Bool { a.map { hypot($0.x - b.x, $0.y - b.y) < 0.01 } ?? false }
    try drag(from: CGPoint(x: 20, y: 80), to: CGPoint(x: 140, y: 80))
    let line = try #require(canvas.document.annotations.first)
    #expect(line.bend == nil && line.lineShape == .curve && canvas.selection == [line.id])
    // 描いた直後の線は選ばれている。真ん中のハンドルをドラッグすると、新しい線を描かずに曲げる。
    try drag(from: CGPoint(x: 80, y: 80), to: CGPoint(x: 80, y: 30))
    #expect(canvas.document.annotations.count == 1 && near(canvas.document.annotations[0].bend, CGPoint(x: 80, y: 30)))
    // 元の直線の近くへ戻すと直線に戻る。
    try drag(from: CGPoint(x: 80, y: 30), to: CGPoint(x: 80, y: 79))
    #expect(canvas.document.annotations[0].bend == nil)
    try drag(from: CGPoint(x: 80, y: 80), to: CGPoint(x: 80, y: 30))
    #expect(near(canvas.document.annotations[0].bend, CGPoint(x: 80, y: 30)) && canvas.selection == [line.id])
    // 大きく曲げた線は、終点を始点のそばへ寄せても線として残る。
    try drag(from: CGPoint(x: 140, y: 80), to: CGPoint(x: 21, y: 80))
    #expect(near(canvas.document.annotations[0].end, CGPoint(x: 21, y: 80)))
    canvas.undoAnnotation()
    #expect(near(canvas.document.annotations[0].end, CGPoint(x: 140, y: 80)))
    // 取り消すと選択が外れる。⇧のクリックで選び直す。
    canvas.mouseDown(with: try annotationMouseEvent(canvas, type: .leftMouseDown, at: CGPoint(x: 80, y: 30), flags: .shift))
    canvas.mouseUp(with: try annotationMouseEvent(canvas, type: .leftMouseUp, at: CGPoint(x: 80, y: 30), flags: .shift))
    #expect(canvas.selection == [line.id])
    // Gは選んだ線をカギ線にし、1回の履歴に入れる。長押しの繰り返しでは切り替えない。
    let g = try annotationKeyEvent(keyCode: 5, characters: "g")
    canvas.keyDown(with: g)
    #expect(canvas.document.annotations[0].lineShape == .elbow && canvas.lineShape == .elbow)
    canvas.keyDown(with: try annotationKeyEvent(keyCode: 5, characters: "g", repeating: true))
    #expect(canvas.document.annotations[0].lineShape == .elbow)
    canvas.undoAnnotation()
    #expect(canvas.document.annotations[0].lineShape == .curve)
    canvas.redoAnnotation()
    // 次に描く線もカギ線で始まる。
    canvas.escape()
    #expect(canvas.selection.isEmpty && canvas.lineShape == .elbow)
    try drag(from: CGPoint(x: 20, y: 95), to: CGPoint(x: 140, y: 95))
    #expect(canvas.document.annotations.count == 2 && canvas.document.annotations[1].lineShape == .elbow)
    // 枠のツールではGを受けない。
    canvas.selectTool(.rectangle)
    let before = canvas.document
    canvas.keyDown(with: g)
    #expect(canvas.document == before && !canvas.showsLineShapeControl)
}
