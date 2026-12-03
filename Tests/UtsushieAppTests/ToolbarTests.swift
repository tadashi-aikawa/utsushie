import AppKit
import Testing
import UtsushieCore
@testable import Utsushie

@MainActor private func toolbarImage() throws -> CGImage {
    let context = try AnnotationRenderer.bitmap(width: 960, height: 600)
    return try #require(context.makeImage())
}
@MainActor private func toolbarKey(_ code: UInt16) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
}
@MainActor private func toolbarMouse(_ canvas: AnnotationCanvas, type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
    let location = canvas.convert(CGPoint(x: canvas.imageRect.minX + point.x * canvas.displayScale,
                                         y: canvas.imageRect.minY + point.y * canvas.displayScale), to: nil)
    return try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
        windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor private func toolbarBitmap(width: Int, height: Int, draw: () -> Void) throws -> CGImage {
    let context = try AnnotationRenderer.bitmap(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    UITheme.ink.setFill(); CGRect(x: 0, y: 0, width: width, height: height).fill()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return try #require(context.makeImage())
}

private func brightToolbarColumns(_ image: CGImage) throws -> [Int] {
    let bytes = try #require(image.dataProvider?.data) as Data
    return (0..<image.width).filter { x in
        (0..<image.height).contains { y in
            let offset = y * image.bytesPerRow + x * 4
            return bytes[offset] > 190 && bytes[offset + 1] > 190 && bytes[offset + 2] > 190
        }
    }
}

@MainActor @Test func toolbarKeyGlyphsHavePaddingOnBothSides() throws {
    for key in ["Tab", "W", "C", "Esc", "R", "S", "A", "T", "N", "M", "H", "Q", "⏎", "⇧⏎", "⌘↩"] {
        let rect = CGRect(x: 8, y: 8, width: ToolbarDrawing.keyWidth(key), height: 17)
        #expect(rect.width >= ToolbarDrawing.width(key, size: 10.5) + 8)
        for strong in [false, true] {
            let bitmap = try toolbarBitmap(width: Int(ceil(rect.maxX + 8)), height: 33) {
                ToolbarDrawing.key(key, in: rect, strong: strong)
            }
            let columns = try brightToolbarColumns(bitmap)
            let first = try #require(columns.first), last = try #require(columns.last)
            #expect(CGFloat(first) - rect.minX >= 3)
            #expect(rect.maxX - CGFloat(last + 1) >= 3)
            #expect(abs(CGFloat(first + last + 1) / 2 - rect.midX) <= 2)
        }
    }
}

@MainActor @Test func fixedAIButtonCentersNormalAndSearchingContent() throws {
    let button = AnnotationToolbarView().aiButton
    let width = button.naturalWidth
    for (title, key) in [("AIで隠す", "H"), ("探しています", "Esc")] {
        button.title = title; button.key = key
        #expect(button.naturalWidth == width)
        let image = try toolbarBitmap(width: Int(ceil(width)), height: 28) {
            ToolbarDrawing.item(title: title, key: key, in: CGRect(x: 0, y: 0, width: width, height: 28), style: .outline, centered: true)
        }
        let columns = try brightToolbarColumns(image)
        let first = try #require(columns.first), last = try #require(columns.last)
        #expect(abs(CGFloat(first + last + 1) / 2 - width / 2) <= 3)
    }
}

@MainActor @Test func rangeToolbarOutputsUseOwnColorOnlyWhenSelectedWithoutRecordingDot() throws {
    func pixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
        let bytes = try #require(image.dataProvider?.data) as Data
        let offset = y * image.bytesPerRow + x * 4
        return bytes[offset..<(offset + 3)].map(Int.init)
    }
    // 墨の背景の上で、面の左端の中ほどを見る。
    let background = try pixel(try toolbarBitmap(width: 100, height: 28) {}, x: 3, y: 14)
    for (index, output) in OverlayView.outputs.enumerated() {
        for selectedOutput in OverlayView.outputs {
            let item = OverlayPresentation.items(output: selectedOutput, target: .area, hasLast: false)[index]
            let image = try toolbarBitmap(width: 100, height: 28) {
                OverlayView.drawOutput(item, output: output, in: CGRect(x: 0, y: 0, width: 100, height: 28))
            }
            let face = try pixel(image, x: 3, y: 14)
            if output == selectedOutput {
                let color = try #require(UITheme.outputFace(output).usingColorSpace(.sRGB))
                let expected = [color.redComponent, color.greenComponent, color.blueComponent].enumerated().map { channel, value in
                    Int((value * color.alphaComponent * 255 + CGFloat(background[channel]) * (1 - color.alphaComponent)).rounded())
                }
                #expect(zip(face, expected).allSatisfy { abs($0 - $1) <= 2 }, "\(output) \(face) \(expected)")
            } else {
                #expect(face == background, "\(output)")
            }
            // 動画を選んでも録画の赤い●は描かない。中央寄せで位置が動くので、描画領域全体で探す。
            let pixels = try (0..<image.height).flatMap { y in try (0..<image.width).map { x in try pixel(image, x: x, y: y) } }
            #expect(!pixels.contains { zip($0, [229, 53, 42]).allSatisfy { abs($0 - $1) <= 6 } }, "\(output)")
        }
    }
}

@MainActor @Test func annotationToolbarGroupsFitAtMinimumWidthAndKeepCanvasHeight() throws {
    let editor = AnnotationEditorController(image: try toolbarImage(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    let bar = editor.toolbar
    bar.frame = CGRect(x: 0, y: 0, width: editor.window.minSize.width, height: 75)
    bar.layoutSubtreeIfNeeded()
    #expect(bar.trays.map { $0.buttons.map(\.title) } == [["選択", "トリミング"], ["枠", "スポット", "矢印", "直線", "手書き", "蛍光ペン"], ["文字", "番号"], ["モザイク", "AIで隠す"]])
    #expect(bar.trays.last!.frame.maxX + 10 <= bar.undoButton.frame.minX)
    #expect(bar.finishButton.frame.maxX <= bar.bounds.maxX - 14)
    #expect(bar.hintView.frame.maxX < bar.dimensions.frame.minX)
    for tray in bar.trays { for button in tray.buttons {
        #expect(tray.bounds.contains(button.frame))
        #expect(button.acceptsFirstMouse(for: nil) && button.needsPanelToBecomeKey)
    }}
    #expect(bar.toolButtons[.selection]?.key == "V")
    #expect(bar.toolButtons[.crop]?.key == "K")
    #expect(bar.aiButton.face == .outline && bar.aiButton.dimmed && bar.aiButton.isEnabled)
    let root = try #require(editor.window.contentView)
    root.frame.size = CGSize(width: 1200, height: 915)
    root.layoutSubtreeIfNeeded()
    #expect(editor.canvas.frame == CGRect(x: 0, y: 75, width: 1200, height: 840))
    #expect(editor.canvas.displayScale == 1)
}

@MainActor @Test func annotationHighlighterToolbarChangesSelectedPensAndFitsLowerRow() throws {
    let image = try toolbarImage()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .highlighter)
    let oldColor = try #require(defaults.highlighterColor), oldDark = try #require(defaults.highlighterDarkBackground)
    defer {
        defaults.applyHighlighterAction(.color(oldColor))
        if defaults.highlighterDarkBackground != oldDark { defaults.applyHighlighterAction(.toggleDarkBackground) }
    }
    let a = Annotation(tool: .highlighter, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 250, y: 100), highlighterColor: .cyan)
    let b = Annotation(tool: .highlighter, start: CGPoint(x: 100, y: 200), end: CGPoint(x: 250, y: 200), highlighterColor: .pink, darkBackground: true)
    let initial = AnnotationDocument(annotations: [a, b])
    let editor = AnnotationEditorController(image: image, document: initial, screen: nil)
    defer { editor.window.close() }
    let bar = editor.toolbar, canvas = editor.canvas, controls = bar.highlighterControls
    editor.window.contentView?.layoutSubtreeIfNeeded()
    bar.toolButtons[.selection]?.performClick(nil)
    #expect(controls.isHidden && !bar.hintView.isHidden)
    canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
    canvas.mouseDragged(with: try toolbarMouse(canvas, type: .leftMouseDragged, at: CGPoint(x: 300, y: 300)))
    canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: CGPoint(x: 300, y: 300)))
    #expect(!controls.isHidden && bar.hintView.isHidden)
    #expect(controls.colorButtons.values.allSatisfy { $0.state == .off })
    #expect(controls.darkButton.state == .mixed && controls.darkButton.face == .outline)
    controls.colorButtons[.green]?.performClick(nil)
    let colored = initial.settingHighlighter([a.id, b.id], color: .green)
    #expect(canvas.document == colored && controls.colorButtons[.green]?.state == .on)
    controls.darkButton.performClick(nil)
    #expect(canvas.document == colored.settingHighlighter([a.id, b.id], darkBackground: true))
    #expect(controls.darkButton.state == .on && editor.window.firstResponder === canvas)
    bar.frame = CGRect(x: 0, y: 0, width: bar.minimumWidth, height: 75)
    bar.layoutSubtreeIfNeeded()
    #expect(controls.frame.origin == CGPoint(x: 16, y: 46) && controls.frame.height == 25)
    #expect(controls.frame.maxX < bar.dimensions.frame.minX)
    for button in controls.colorButtons.values {
        #expect(controls.bounds.contains(button.frame))
        #expect(button.needsPanelToBecomeKey && button.acceptsFirstMouse(for: nil))
        #expect(button.toolTip?.contains("C / ⇧C で順送り") == true)
    }
    #expect(controls.bounds.contains(controls.darkButton.frame))
    if let directory = ProcessInfo.processInfo.environment["UTSUSHIE_UI_PREVIEW_DIR"] {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let bitmap = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: bitmap)
        let image = try #require(bitmap.cgImage)
        try WebPEncoder.encode(image, quality: 90, lossless: false).write(to: url.appendingPathComponent("annotation-toolbar-highlighter.webp"))
    }
    canvas.undoAnnotation(); #expect(canvas.document == colored && controls.isHidden)
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    bar.toolButtons[.highlighter]?.performClick(nil)
    #expect(!controls.isHidden && bar.hintView.isHidden)
    controls.colorButtons[.yellow]?.performClick(nil)
    #expect(canvas.document == initial && !canvas.history.canUndo)
    bar.toolButtons[.number]?.performClick(nil)
    #expect(controls.isHidden && !bar.inkControls.isHidden && bar.hintView.isHidden)
}

@MainActor @Test func annotationToolbarButtonsClearAIMessageAndOnlyOfferUndoRedoFinish() throws {
    let editor = AnnotationEditorController(image: try toolbarImage(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.toolbar.aiButton.performClick(nil)
    #expect(editor.hintText == AnnotationToolbarPresentation.aiDisabled)
    #expect(!editor.toolbar.hintView.isHidden && editor.toolbar.inkControls.isHidden && editor.toolbar.highlighterControls.isHidden)
    editor.toolbar.toolButtons[.number]?.performClick(nil)
    #expect(editor.canvas.tool == .number && editor.hintText == "クリックで1 ・ 指す点からドラッグで引き出し線")
    editor.canvas.appendPrivacyAnnotations([Annotation(tool: .number, start: CGPoint(x: 100, y: 100))])
    editor.toolbar.layoutSubtreeIfNeeded()
    #expect(editor.toolbar.subviews.compactMap { $0 as? ToolbarButton }.filter { $0 !== editor.toolbar.zoomButton }.map(\.title) == ["↶", "↷", "完了"])
    #expect(editor.hintText == "クリックで2 ・ 指す点からドラッグで引き出し線")
    editor.toolbar.toolButtons[.rectangle]?.performClick(nil)
    #expect(editor.hintText.isEmpty)
}

@MainActor @Test func annotationInkToolbarChangesMixedSelectionInOneUndoAndFitsLowerRow() throws {
    let image = try toolbarImage()
    let defaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .rectangle)
    let oldColor = try #require(defaults.inkColor)
    let penDefaults = AnnotationCanvas(image: image, document: AnnotationDocument(), tool: .highlighter)
    let oldPenColor = try #require(penDefaults.highlighterColor)
    defer { defaults.applyInkColor(oldColor); penDefaults.applyHighlighterAction(.color(oldPenColor)) }
    let a = Annotation(tool: .rectangle, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 250, y: 150), inkColor: .indigo)
    let b = Annotation(tool: .line, start: CGPoint(x: 100, y: 200), end: CGPoint(x: 250, y: 200), inkColor: .white)
    let pen = Annotation(tool: .highlighter, start: CGPoint(x: 100, y: 250), end: CGPoint(x: 250, y: 250), highlighterColor: .pink)
    let mosaic = Annotation(tool: .mosaic, start: CGPoint(x: 100, y: 300), end: CGPoint(x: 250, y: 350))
    let unselected = Annotation(tool: .number, start: CGPoint(x: 600, y: 500), inkColor: .black)
    let initial = AnnotationDocument(annotations: [a, b, pen, mosaic, unselected])
    let editor = AnnotationEditorController(image: image, document: initial, screen: nil)
    defer { editor.window.close() }
    let bar = editor.toolbar, canvas = editor.canvas, controls = bar.inkControls
    editor.window.contentView?.layoutSubtreeIfNeeded()
    bar.toolButtons[.selection]?.performClick(nil)
    func selectMixed() throws {
        canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: CGPoint(x: 20, y: 20)))
        canvas.mouseDragged(with: try toolbarMouse(canvas, type: .leftMouseDragged, at: CGPoint(x: 400, y: 400)))
        canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: CGPoint(x: 400, y: 400)))
    }
    try selectMixed()
    #expect(canvas.selection == [a.id, b.id, pen.id, mosaic.id])
    #expect(!controls.isHidden && bar.highlighterControls.isHidden && bar.hintView.isHidden)
    #expect(controls.colorButtons.count == 8 && controls.colorButtons.values.allSatisfy { $0.state == .off })
    #expect(controls.naturalWidth == CGFloat(InkColor.allCases.count) * 26)
    controls.colorButtons[.green]?.performClick(nil)
    let colored = initial.settingInk([a.id, b.id], color: .green)
    #expect(canvas.document == colored && controls.colorButtons[.green]?.state == .on)
    #expect(editor.window.firstResponder === canvas)
    canvas.keyDown(with: try toolbarKey(2)) // Dはインクの色を変えない。
    #expect(canvas.document == colored)
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    try selectMixed()
    canvas.keyDown(with: try toolbarKey(28))
    #expect(canvas.document == initial.settingInk([a.id, b.id], color: .white))
    canvas.undoAnnotation(); #expect(canvas.document == initial && !canvas.history.canUndo)
    bar.toolButtons[.rectangle]?.performClick(nil)
    bar.frame = CGRect(x: 0, y: 0, width: bar.minimumWidth, height: 75)
    bar.layoutSubtreeIfNeeded()
    #expect(controls.frame.origin == CGPoint(x: 16, y: 46) && controls.frame.height == 25)
    #expect(controls.frame.maxX < bar.dimensions.frame.minX)
    for button in controls.colorButtons.values {
        #expect(controls.bounds.contains(button.frame))
        #expect(button.needsPanelToBecomeKey && button.acceptsFirstMouse(for: nil))
        #expect(button.toolTip?.contains("C / ⇧C で順送り") == true)
    }
    #expect(!controls.subviews.contains { $0 is ToolbarButton })
    bar.toolButtons[.highlighter]?.performClick(nil)
    #expect(controls.isHidden && !bar.highlighterControls.isHidden)
    bar.highlighterControls.colorButtons[.cyan]?.performClick(nil)
    #expect(canvas.document == initial && !canvas.history.canUndo)
    bar.toolButtons[.mosaic]?.performClick(nil)
    #expect(controls.isHidden && bar.highlighterControls.isHidden && !bar.hintView.isHidden)
    bar.toolButtons[.text]?.performClick(nil)
    canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: CGPoint(x: 500, y: 100)))
    canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: CGPoint(x: 500, y: 100)))
    #expect(canvas.isEditingText && controls.isHidden && !bar.hintView.isHidden)
    #expect(editor.hintText == "⏎で確定 ・ ⇧⏎で改行")
}

@MainActor @Test func annotationToolbarOffersElbowOnlyForArrowsAndLines() throws {
    let line = Annotation(tool: .line, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 300, y: 100))
    let area = Annotation(tool: .rectangle, start: CGPoint(x: 100, y: 200), end: CGPoint(x: 300, y: 300))
    let initial = AnnotationDocument(annotations: [line, area])
    let editor = AnnotationEditorController(image: try toolbarImage(), document: initial, screen: nil)
    defer { editor.window.close() }
    let bar = editor.toolbar, canvas = editor.canvas, controls = bar.lineShapeControls
    editor.window.contentView?.layoutSubtreeIfNeeded()
    bar.toolButtons[.rectangle]?.performClick(nil)
    #expect(controls.isHidden && !bar.inkControls.isHidden)
    // 選択ツールで直線を選ぶと出る。枠だけなら出ない。
    bar.toolButtons[.selection]?.performClick(nil)
    #expect(controls.isHidden)
    canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: CGPoint(x: 150, y: 100)))
    canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: CGPoint(x: 150, y: 100)))
    #expect(canvas.selection == [line.id] && !controls.isHidden && controls.elbowButton.state == .off)
    bar.frame = CGRect(x: 0, y: 0, width: bar.minimumWidth, height: 75)
    bar.layoutSubtreeIfNeeded()
    #expect(controls.frame.minX == bar.sizeControls.frame.maxX + 10 && controls.frame.minY == 46 && controls.frame.height == 25)
    #expect(controls.frame.maxX < bar.dimensions.frame.minX)
    #expect(controls.elbowButton.title == "カギ線" && controls.elbowButton.key == "G" && controls.elbowButton.face == .outline)
    controls.elbowButton.performClick(nil)
    #expect(canvas.document == initial.settingLineShape([line.id], shape: .elbow) && controls.elbowButton.state == .on)
    #expect(editor.window.firstResponder === canvas)
    // 戻して、次に描く線の形をほかのテストへ残さない。
    controls.elbowButton.performClick(nil)
    #expect(canvas.document == initial && controls.elbowButton.state == .off)
    canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: CGPoint(x: 200, y: 200)))
    canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: CGPoint(x: 200, y: 200)))
    #expect(canvas.selection == [area.id] && controls.isHidden)
}

/// 任意のプレビュー出力先は検証用。曲げた線とハンドル、下段の「カギ線」を編集画面ごと描く。
@MainActor @Test func annotationBentLinesPreview() throws {
    guard let directory = ProcessInfo.processInfo.environment["UTSUSHIE_UI_PREVIEW_DIR"] else { return }
    func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    let context = try AnnotationRenderer.bitmap(width: 960, height: 600)
    context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 960, height: 600))
    context.setFillColor(CGColor(gray: 0.78, alpha: 1))
    for row in 0..<4 { context.fill(CGRect(x: 300, y: 250 + row * 26, width: 380 - row * 40, height: 10)) }
    let image = try #require(context.makeImage())
    let selected = Annotation(tool: .arrow, start: p(760, 420), end: p(200, 150), bend: p(240, 400))
    let annotations = [
        selected,
        Annotation(tool: .arrow, start: p(760, 470), end: p(120, 150), inkColor: .indigo, bend: p(120, 310), lineShape: .elbow),
        Annotation(tool: .arrow, start: p(300, 120), end: p(660, 120), inkColor: .green, bend: p(480, 50), lineShape: .elbow),
        Annotation(tool: .line, start: p(720, 60), end: p(900, 200), inkColor: .purple, lineShape: .elbow),
        Annotation(tool: .line, start: p(720, 230), end: p(900, 330), inkColor: .orange, size: .largest, bend: p(860, 240)),
        Annotation(tool: .arrow, start: p(60, 560), end: p(260, 500), inkColor: .black, size: .smallest, bend: p(150, 500)),
        Annotation(tool: .arrow, start: p(420, 560), end: p(560, 470), size: .large, bend: p(555, 515), lineShape: .elbow),
    ]
    let editor = AnnotationEditorController(image: image, document: AnnotationDocument(annotations: annotations), screen: nil)
    defer { editor.window.close() }
    editor.toolbar.toolButtons[.selection]?.performClick(nil)
    let canvas = editor.canvas
    editor.window.contentView?.layoutSubtreeIfNeeded()
    let handle = p(240, 400)
    canvas.mouseDown(with: try toolbarMouse(canvas, type: .leftMouseDown, at: handle))
    canvas.mouseUp(with: try toolbarMouse(canvas, type: .leftMouseUp, at: handle))
    let root = try #require(editor.window.contentView)
    root.layoutSubtreeIfNeeded()
    let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
    root.cacheDisplay(in: root.bounds, to: bitmap)
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try bitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("bent-lines.png"))
}

@MainActor @Test func whiteInkColorButtonKeepsDarkEdgeAndShowsSelectedRing() throws {
    let button = InkColorButton(color: .white)
    button.frame = CGRect(x: 0, y: 0, width: 24, height: 25)
    var rings: [Int] = []
    for state in [NSControl.StateValue.off, .on] {
        button.state = state
        let image = try toolbarBitmap(width: 24, height: 25) {
            NSColor.gray.setFill(); button.bounds.fill()
            button.draw(button.bounds)
        }
        let bytes = try #require(image.dataProvider?.data) as Data
        let edge = 12 * image.bytesPerRow + 4 * 4
        #expect(bytes[edge] < 100 && bytes[edge + 1] < 100 && bytes[edge + 2] < 100)
        rings.append(Int(bytes[12 * image.bytesPerRow + 3 * 4]))
    }
    #expect(rings[0] < 170 && rings[1] > 220)
}

@MainActor @Test func annotationToolbarDimensionsFollowOutsideArrowDuringDrag() throws {
    let editor = AnnotationEditorController(image: try toolbarImage(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.canvas.frame = CGRect(x: 0, y: 75, width: 1200, height: 840)
    #expect(editor.toolbar.dimensions.stringValue == "書き出し 960 × 600")
    editor.toolbar.toolButtons[.arrow]?.performClick(nil)
    editor.canvas.mouseDown(with: try toolbarMouse(editor.canvas, type: .leftMouseDown, at: CGPoint(x: 900, y: 300)))
    editor.canvas.mouseDragged(with: try toolbarMouse(editor.canvas, type: .leftMouseDragged, at: CGPoint(x: 1040, y: 300)))
    let size = editor.canvas.exportLayout.bounds.size
    #expect(size.width > 960)
    #expect(editor.toolbar.dimensions.stringValue == "書き出し \(Int(size.width)) × \(Int(size.height))")
    editor.canvas.mouseUp(with: try toolbarMouse(editor.canvas, type: .leftMouseUp, at: CGPoint(x: 1040, y: 300)))
    editor.canvas.undoAnnotation()
    #expect(editor.toolbar.dimensions.stringValue == "書き出し 960 × 600")
}

@MainActor @Test func annotationToolbarZoomMenuUsesSameViewportOperations() throws {
    let editor = AnnotationEditorController(image: try toolbarImage(), document: AnnotationDocument(), screen: nil)
    defer { editor.window.close() }
    editor.canvas.frame = CGRect(x: 0, y: 75, width: 1200, height: 840)
    let initial = editor.canvas.document
    let item = NSMenuItem()
    for (tag, scale) in [(3, 1.0), (0, 1.25), (1, 1.0), (2, 1.0)] {
        item.tag = tag; editor.changeZoom(item)
        #expect(editor.canvas.displayScale == scale)
    }
    #expect(editor.canvas.document == initial)
    #expect(editor.toolbar.zoomButton.title == "100%")
}

@MainActor @Test func annotationAIButtonKeepsWidthAcrossSearchAndClearsResultOnNextOperation() async throws {
    let service = PrivacyDetectionService(recognize: { _ in
        PrivacyRecognition(faces: [CGRect(x: 50, y: 50, width: 30, height: 30)])
    })
    var config = PrivacyConfig(); config.ai = true
    let editor = AnnotationEditorController(image: try toolbarImage(), document: AnnotationDocument(), screen: nil,
        privacyConfig: config, privacyService: service)
    defer { editor.window.close() }
    editor.toolbar.toolButtons[.rectangle]?.performClick(nil)
    let width = editor.toolbar.aiButton.naturalWidth
    editor.toolbar.aiButton.performClick(nil)
    #expect(editor.toolbar.aiButton.title == "探しています" && editor.toolbar.aiButton.key == "Esc")
    #expect(editor.hintText.isEmpty && editor.toolbar.aiButton.naturalWidth == width)
    // 全件の実行では、ほかの試験の描画などでメインスレッドが数秒埋まり、結果をメインアクターへ戻す番が遅れる。
    let deadline = ContinuousClock.now.advanced(by: .seconds(30))
    while editor.isFindingPrivacy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!editor.isFindingPrivacy && editor.hintText == "1 か所にモザイクを入れました")
    #expect(editor.toolbar.aiButton.title == "AIで隠す" && editor.toolbar.aiButton.naturalWidth == width)
    // スペースは注釈を変えない操作でも結果を消す。
    editor.canvas.keyDown(with: try toolbarKey(49))
    #expect(editor.hintText.isEmpty)
    editor.canvas.releaseSpace()
    editor.toolbar.aiButton.performClick(nil)
    editor.toolbar.aiButton.performClick(nil)
    #expect(!editor.isFindingPrivacy && editor.hintText == "隠す箇所の検索を中止しました")
}

/// 通常のテストでは画面を開かない。指定時だけ同じ描画部品から状態別PNGを出す。
@MainActor @Test func annotationToolbarStatePreviews() throws {
    guard let directory = ProcessInfo.processInfo.environment["UTSUSHIE_UI_PREVIEW_DIR"] else { return }
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let states: [(String, AnnotationTool, Bool, Bool, ToolbarHint?)] = [
        ("number", .number, false, false, nil),
        ("rectangle", .rectangle, false, false, nil),
        ("selection", .selection, false, false, nil),
        ("text", .text, false, false, nil),
        ("editing-text", .text, true, false, nil),
        ("ai-searching", .rectangle, false, true, nil),
        ("ai-result", .rectangle, false, false, ToolbarHint("3 か所にモザイクを入れました")),
        ("ai-error", .rectangle, false, false, ToolbarHint("隠す箇所を探せませんでした", isError: true)),
        ("ai-disabled", .rectangle, false, false, ToolbarHint(AnnotationToolbarPresentation.aiDisabled))
    ]
    for width: CGFloat in [AnnotationToolbarView().minimumWidth, 1200] {
        for (name, tool, editing, searching, message) in states {
            let bar = AnnotationToolbarView()
            bar.appearance = NSAppearance(named: .darkAqua)
            bar.frame = CGRect(x: 0, y: 0, width: width, height: AnnotationToolbarPresentation.height)
            bar.toolButtons[tool]?.state = .on
            bar.aiButton.title = searching ? "探しています" : "AIで隠す"
            bar.aiButton.key = searching ? "Esc" : "H"
            bar.aiButton.dimmed = name == "ai-disabled"
            bar.redoButton.isEnabled = false
            bar.dimensions.stringValue = "書き出し 960 × 600"
            bar.zoomButton.title = "100%"
            bar.hintView.hint = AnnotationToolbarPresentation.hint(tool: tool, nextNumber: 4,
                editingText: editing, findingPrivacy: searching, message: message)
            bar.layoutSubtreeIfNeeded()
            let bitmap = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
            bar.cacheDisplay(in: bar.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("annotation-toolbar-\(name)-\(Int(width)).png"))
        }
    }
}

@MainActor @Test func rangeToolbarReservesEveryVideoToggleCombination() {
    func width(_ item: HUDItem) -> CGFloat { ToolbarDrawing.itemWidth(title: item.title, key: item.key, face: .tool) }
    for downscale in [true, false] {
        for audio in VideoAudio.allCases {
            for compression in [VideoCompression.compact, .standard] {
                let items = [OverlayPresentation.resolutionItem(downscale: downscale),
                             OverlayPresentation.audioItem(output: .video, audio: audio),
                             OverlayPresentation.compressionItem(output: .video, compression: compression)]
                let used = items.map(width).reduce(0, +) + CGFloat(items.count - 1) * 10
                // 確保した幅に収まれば、Tab・R・A・Sで対象の台が動かない。
                #expect(used <= OverlayView.toggleSpace)
            }
        }
    }
}
