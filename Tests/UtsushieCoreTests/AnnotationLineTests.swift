import Foundation
import Testing
@testable import UtsushieCore

private func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

@Test func unbentLinesStayStraightAndPutTheHandleAtTheMiddle() {
    for tool in [AnnotationTool.arrow, .line] {
        let line = Annotation(tool: tool, start: p(10, 20), end: p(110, 60))
        #expect(line.bend == nil && line.lineShape == .curve)
        #expect(AnnotationGeometry.linePoints(line) == [p(10, 20), p(110, 60)])
        #expect(AnnotationGeometry.bendHandle(for: line) == p(60, 40))
        #expect(line.rect == CGRect(x: 10, y: 20, width: 100, height: 40))
        #expect(abs(AnnotationGeometry.lineEndAngle(line) - atan2(40, 100)) < 1e-9)
    }
    // 曲げられるのは矢印と直線だけ。ほかの注釈は形と曲げた位置を持たない。
    let area = Annotation(tool: .rectangle, start: p(0, 0), end: p(10, 10), bend: p(5, 50), lineShape: .elbow)
    #expect(area.bend == nil && area.lineShape == .curve && AnnotationGeometry.bendHandle(for: area) == nil)
}

@Test func curvePassesThroughTheHandleAndGrowsItsBounds() {
    let curve = AnnotationGeometry.bending(Annotation(tool: .line, start: p(0, 100), end: p(200, 100)), to: p(100, 20))
    #expect(curve.bend == p(100, 20))
    let points = AnnotationGeometry.linePoints(curve)
    #expect(points.first == p(0, 100) && points.last == p(200, 100))
    #expect(points.contains(p(100, 20)))
    #expect(AnnotationGeometry.bendHandle(for: curve) == p(100, 20))
    #expect(curve.rect == CGRect(x: 0, y: 20, width: 200, height: 80))
    let document = AnnotationDocument(annotations: [curve])
    let style = document.style()
    // 当たりは曲がった線の上。元の直線の上では当たらない。
    #expect(document.hit(at: p(100, 20), style: style, tolerance: 4) == curve.id)
    #expect(document.hit(at: p(100, 100), style: style, tolerance: 4) == nil)
    #expect(document.intersecting(CGRect(x: 90, y: 10, width: 20, height: 20), style: style) == [curve.id])
    #expect(document.intersecting(CGRect(x: 90, y: 80, width: 20, height: 30), style: style).isEmpty)
}

@Test func curveSnapsBackToStraightNearTheOriginalLine() {
    let line = Annotation(tool: .arrow, start: p(0, 0), end: p(100, 0), bend: p(50, 40))
    #expect(AnnotationGeometry.bending(line, to: p(40, 5), snap: 6).bend == nil)
    #expect(AnnotationGeometry.bending(line, to: p(40, 7), snap: 6).bend == p(40, 7))
}

@Test func arrowHeadFollowsTheCurveAtItsEnd() {
    // 上へふくらむ曲線は、終点へ下向きに入る。
    let arrow = Annotation(tool: .arrow, start: p(0, 100), end: p(200, 100), bend: p(100, 20))
    let angle = AnnotationGeometry.lineEndAngle(arrow)
    #expect(sin(angle) > 0.5 && cos(angle) > 0)
    let head = AnnotationGeometry.arrowHead(arrow, style: AnnotationStyle()).boundingBoxOfPath
    #expect(head.maxY <= 100 + 1e-9 && head.minY < 90)
    // 線は曲線に沿って矢じりの長さ18pxだけ手前で止まり、矢じりの付け根の真ん中に重なる。
    let shaft = AnnotationGeometry.linePath(arrow, style: AnnotationStyle())
    let tail = shaft.currentPoint
    #expect(abs(hypot(200 - tail.x, 100 - tail.y) - 18) < 0.1)
    #expect(abs(atan2(100 - tail.y, 200 - tail.x) - angle) < 1e-9)
    // 途中で切っても同じ曲線。描く線は中点のハンドルを通り、当たり判定の点とずれない。
    let stroke = shaft.copy(strokingWithWidth: 0.2, lineCap: .butt, lineJoin: .round, miterLimit: 10)
    #expect(stroke.contains(p(100, 20)))
    for point in AnnotationGeometry.linePoints(arrow) where hypot(200 - point.x, 100 - point.y) > 19 {
        #expect(stroke.contains(point))
    }
}

@Test func curvedArrowsStaySaneWhenShortOrTightlyBent() {
    // 矢じりより短い曲線は、曲げていない短い矢印と同じく、始点からの向きの矢じりだけにする。
    let short = Annotation(tool: .arrow, start: p(0, 0), end: p(10, 0), bend: p(5, 4))
    #expect(AnnotationGeometry.linePath(short, style: AnnotationStyle()).currentPoint == p(0, 0))
    #expect(AnnotationGeometry.lineEndAngle(short) == 0)
    #expect(abs(AnnotationGeometry.arrowHead(short, style: AnnotationStyle()).boundingBoxOfPath.width - 18) < 1e-9)
    // 2xの最大の矢じりは72px。端点の近い線を大きく曲げても、曲がって入る向きの矢じりにする。
    let style = AnnotationStyle(scale: 2)
    let looped = Annotation(tool: .arrow, start: p(80, 100), end: p(100, 100), size: .largest, bend: p(90, 55))
    #expect(sin(AnnotationGeometry.lineEndAngle(looped, style: style)) > 0.5)
    // 始点の先へ大きく回り込む線は、回り込んだ側から終点へ入る。始点から終点への向きにしない。
    let around = Annotation(tool: .arrow, start: p(124, 100), end: p(100, 100), size: .largest, bend: p(30, 115))
    #expect(cos(AnnotationGeometry.lineEndAngle(around, style: style)) > 0.9)
}

@Test func curveHandleNearAnEndpointDoesNotOvershootTheEnd() {
    // ハンドルを通る位置は端点までの距離の比で、0.2〜0.8に収める。
    // 直線の上のハンドルを終点のそばへ寄せても、行き過ぎは長さの1.25%まで。真ん中に固定すると12%を超える。
    let near = Annotation(tool: .arrow, start: p(20, 100), end: p(260, 100), bend: p(259, 100))
    #expect(near.rect.maxX < 263 && near.rect.height < 1e-9)
    #expect(abs(AnnotationGeometry.lineEndAngle(near)) < 1e-9)
    // 行き過ぎた端は矢じりに隠して描かない。余白と選択の枠は、描いた線と矢じりだけで測る。
    let style = AnnotationStyle(size: .largest, scale: 2)
    var wide = near; wide.size = .largest
    #expect(AnnotationGeometry.drawnLinePoints(wide, style: style).map(\.x).max() == 260)
    #expect(AnnotationGeometry.inkBounds(of: wide, bounds: wide.rect, style: style).maxX <= 260 + style.lineWidth * 0.75 + style.edge)
    #expect(AnnotationDocument(annotations: [wide], scale: 2).exportLayout(imageSize: CGSize(width: 280, height: 200)).right == 0)
    // ハンドルを端点のそばで少し外へ出しても、線の真ん中は大きくふくらまない。
    let lifted = Annotation(tool: .line, start: p(20, 100), end: p(260, 100), bend: p(250, 92))
    #expect(lifted.rect.maxX < 263 && lifted.rect.minY > 85)
    let stroke = AnnotationGeometry.linePath(lifted, style: AnnotationStyle()).copy(strokingWithWidth: 0.2, lineCap: .butt, lineJoin: .round, miterLimit: 10)
    #expect(stroke.contains(p(250, 92)))
    // 終点をハンドルの手前から重なる所まで動かしても、矢じりの向きは変わらない。
    for x in [39.0, 40, 41] {
        let arrow = Annotation(tool: .arrow, start: p(0, 0), end: p(x, 0), bend: p(40, 0))
        #expect(cos(AnnotationGeometry.lineEndAngle(arrow)) > 0.99)
        #expect(abs(AnnotationGeometry.arrowHead(arrow, style: AnnotationStyle()).boundingBoxOfPath.width - 18) < 0.1)
    }
    // 始点と終点が重なる短い輪は、終点へ入る曲線の向き。上へ出て戻る輪なら下向き。
    let loop = Annotation(tool: .arrow, start: p(100, 100), end: p(100, 100), size: .largest, bend: p(100, 80))
    #expect(abs(AnnotationGeometry.lineEndAngle(loop, style: AnnotationStyle(scale: 2)) - .pi / 2) < 1e-9)
    // 3点が1点に重なる線だけは、形を決められないので直線として扱う。
    let dot = Annotation(tool: .arrow, start: p(50, 50), end: p(50, 50), bend: p(50, 50))
    #expect(AnnotationGeometry.linePoints(dot) == [p(50, 50), p(50, 50)])
    #expect(AnnotationGeometry.lineEndAngle(dot) == 0)
}

@Test func tightlyBentArrowIsHitOnlyWhereItIsDrawn() {
    // 2xの最大の矢じりは72px。端点の近い線を大きく曲げると、線は始点の側の一部だけになる。
    let looped = Annotation(tool: .arrow, start: p(80, 100), end: p(100, 100), size: .largest, bend: p(90, 55))
    let document = AnnotationDocument(annotations: [looped], scale: 2)
    let style = document.style()
    // 描いていないハンドルの周りは、当たりにも矩形選択にも入れない。
    #expect(document.intersecting(CGRect(x: 89, y: 20, width: 2, height: 2), style: style).isEmpty)
    let drawn = AnnotationGeometry.drawnLinePoints(looped, style: style)
    #expect(drawn.first == p(80, 100) && drawn.last == p(100, 100))
    let tail = AnnotationGeometry.linePath(looped, style: style).currentPoint
    #expect(drawn.contains { hypot($0.x - tail.x, $0.y - tail.y) < 1e-9 })
}

@Test func elbowWithLevelEndpointsGoesUpAcrossAndDown() {
    let line = Annotation(tool: .line, start: p(20, 100), end: p(180, 100), lineShape: .elbow)
    // 曲げる前は直線で、ハンドルは真ん中。
    #expect(AnnotationGeometry.linePoints(line) == [p(20, 100), p(180, 100)])
    #expect(AnnotationGeometry.bendHandle(for: line) == p(100, 100))
    let up = AnnotationGeometry.bending(line, to: p(90, 40), snap: 6)
    #expect(AnnotationGeometry.linePoints(up) == [p(20, 100), p(20, 40), p(180, 40), p(180, 100)])
    // ハンドルは中央の線分の真ん中へ置き直す。
    #expect(up.bend == p(100, 40) && AnnotationGeometry.bendHandle(for: up) == p(100, 40))
    #expect(up.rect == CGRect(x: 20, y: 40, width: 160, height: 60))
    let down = AnnotationGeometry.bending(line, to: p(120, 150), snap: 6)
    #expect(AnnotationGeometry.linePoints(down) == [p(20, 100), p(20, 150), p(180, 150), p(180, 100)])
    // 元の高さへ戻すと直線に戻る。
    #expect(AnnotationGeometry.bending(up, to: p(100, 103), snap: 6).bend == nil)
    // 矢印は最後の線分の向きで終点へ入る。
    var arrow = up; arrow.tool = .arrow
    #expect(abs(AnnotationGeometry.lineEndAngle(arrow) - .pi / 2) < 1e-9)
}

@Test func elbowInsideTheBoxMovesTheSegmentAcrossTheDragAxis() {
    let line = Annotation(tool: .line, start: p(0, 0), end: p(200, 100), lineShape: .elbow)
    // 既定は長い軸を2つに分ける階段。
    #expect(AnnotationGeometry.linePoints(line) == [p(0, 0), p(100, 0), p(100, 100), p(200, 100)])
    // 横へ動かすと縦の線分が動く。
    let shifted = AnnotationGeometry.bending(line, to: p(150, 50), snap: 6)
    #expect(AnnotationGeometry.linePoints(shifted) == [p(0, 0), p(150, 0), p(150, 100), p(200, 100)])
    #expect(shifted.bend == p(150, 50))
    // 縦へ動かすと横の線分が動く。
    let lifted = AnnotationGeometry.bending(line, to: p(100, 20), snap: 6)
    #expect(AnnotationGeometry.linePoints(lifted) == [p(0, 0), p(0, 20), p(200, 20), p(200, 100)])
    #expect(lifted.bend == p(100, 20))
    // 終点の横位置の近くでは角1つのL字へ吸い付く。
    let corner = AnnotationGeometry.bending(line, to: p(196, 50), snap: 6)
    #expect(AnnotationGeometry.linePoints(corner) == [p(0, 0), p(200, 0), p(200, 100)])
    #expect(AnnotationGeometry.bendHandle(for: corner) == p(200, 50))
    // 外へ出すと、より遠く出た軸へ回り込む。
    let around = AnnotationGeometry.bending(line, to: p(260, 110), snap: 6)
    #expect(AnnotationGeometry.linePoints(around) == [p(0, 0), p(260, 0), p(260, 100), p(200, 100)])
}

@Test func elbowThatBecomesCollinearDrawsAsAStraightLine() {
    // 端点を動かして一直線に並んでも、行って戻る線にしない。
    var line = Annotation(tool: .line, start: p(0, 0), end: p(100, 60), bend: p(150, 30), lineShape: .elbow)
    #expect(AnnotationGeometry.linePoints(line).count == 4)
    line.end = p(100, 0)
    #expect(AnnotationGeometry.linePoints(line) == [p(0, 0), p(100, 0)])
    #expect(AnnotationGeometry.bendHandle(for: line) == p(50, 0))
}

@Test func elbowPathRoundsCornersWithoutLeavingItsRoute() {
    let line = Annotation(tool: .line, start: p(0, 0), end: p(200, 100), lineShape: .elbow)
    let path = AnnotationGeometry.linePath(line, style: AnnotationStyle())
    #expect(path.currentPoint == p(200, 100))
    let box = path.boundingBoxOfPath
    #expect(box.minX >= -1e-6 && box.minY >= -1e-6 && box.maxX <= 200 + 1e-6 && box.maxY <= 100 + 1e-6)
    // 角は丸めるので、角の点そのものは通らない。
    #expect(!path.copy(strokingWithWidth: 0.5, lineCap: .butt, lineJoin: .miter, miterLimit: 10).contains(p(100, 0)))
    // 矢じりより短い最後の線分は描かず、矢じりに任せる。
    let short = Annotation(tool: .arrow, start: p(0, 0), end: p(200, 100), bend: p(195, 50), lineShape: .elbow)
    #expect(AnnotationGeometry.linePath(short, style: AnnotationStyle()).currentPoint == p(195, 100))
}

@Test func arrowElbowSnapsToACornerBeforeItsLastSegmentGetsShorterThanTheHead() {
    // 1xの×1の矢じりは18px。直線は吸い付ける距離の6pxだけで決める。
    for (tool, x, expected) in [(AnnotationTool.arrow, 185.0, 200.0), (.arrow, 180, 180), (.line, 185, 185), (.line, 195, 200)] {
        let line = Annotation(tool: tool, start: p(0, 0), end: p(200, 100), lineShape: .elbow)
        let bent = AnnotationGeometry.resized(line, handle: .bend, to: p(x, 50), shift: false, imageSize: CGSize(width: 300, height: 200), snap: 6)
        #expect(bent.bend == p(expected, 50))
    }
    // 2xの画像と大きい矢印では、矢じりに合わせて広げる。始点の側は広げない。
    let large = Annotation(tool: .arrow, start: p(0, 0), end: p(400, 200), size: .largest, lineShape: .elbow)
    let size = CGSize(width: 600, height: 400)
    #expect(AnnotationGeometry.resized(large, handle: .bend, to: p(340, 100), shift: false, imageSize: size, scale: 2, snap: 6).bend == p(400, 100))
    #expect(AnnotationGeometry.resized(large, handle: .bend, to: p(60, 100), shift: false, imageSize: size, scale: 2, snap: 6).bend == p(60, 100))
}

@Test func bendHandleIsGrabbedOnlyWhileTheLineIsSelected() {
    let line = Annotation(tool: .line, start: p(0, 100), end: p(200, 100))
    let document = AnnotationDocument(annotations: [line])
    let style = document.style()
    // 選んでいない線の真ん中は、つかんで動かす場所。
    #expect(document.interaction(at: p(100, 100), selected: [], tool: .selection, style: style, tolerance: 7) == .move(line.id))
    #expect(document.interaction(at: p(100, 100), selected: [line.id], tool: .selection, style: style, tolerance: 7) == .resize(line.id, .bend))
    #expect(document.interaction(at: p(100, 100), selected: [line.id], tool: .line, style: style, tolerance: 7) == .resize(line.id, .bend))
    // 別の種類のツールでは、線の上へ新しい注釈を置く。
    #expect(document.interaction(at: p(100, 100), selected: [line.id], tool: .number, style: style, tolerance: 7) == .create)
    // 同じ種類のツールでも、選んでいなければ真ん中から新しい線を描ける。
    #expect(document.interaction(at: p(100, 100), selected: [], tool: .line, style: style, tolerance: 7) == .create)
    // 端点は中点のハンドルより優先する。
    let short = Annotation(tool: .line, start: p(0, 0), end: p(8, 0))
    #expect(AnnotationGeometry.resizeHandle(at: p(4, 0), annotation: short, tolerance: 7) == .arrowStart)
    #expect(AnnotationInteraction.resize(line.id, .bend).cursor(tool: .selection) == .crosshair)
}

@Test func resizingByTheBendHandleBendsAndKeepsTheEndpoints() {
    let line = Annotation(tool: .arrow, start: p(0, 100), end: p(200, 100))
    let size = CGSize(width: 300, height: 200)
    let bent = AnnotationGeometry.resized(line, handle: .bend, to: p(100, 30), shift: false, imageSize: size, snap: 6)
    #expect(bent.start == line.start && bent.end == line.end && bent.bend == p(100, 30))
    // 端点を動かしても、ハンドルの位置は保つ。
    let moved = AnnotationGeometry.resized(bent, handle: .arrowEnd, to: p(250, 150), shift: false, imageSize: size)
    #expect(moved.bend == p(100, 30) && moved.end == p(250, 150))
    // 画像の外へも曲げられる。
    #expect(AnnotationGeometry.resized(line, handle: .bend, to: p(100, -40), shift: false, imageSize: size, snap: 6).bend == p(100, -40))
}

@Test func bentLinesKeepTheirShapeThroughMoveCopyAndCrop() throws {
    let curve = Annotation(tool: .arrow, start: p(20, 100), end: p(180, 100), bend: p(100, 40))
    let elbow = Annotation(tool: .line, start: p(20, 150), end: p(180, 150), bend: p(100, 120), lineShape: .elbow)
    var document = AnnotationDocument(annotations: [curve, elbow])
    let size = CGSize(width: 300, height: 200)
    #expect(curve.translated(by: p(5, -3)).bend == p(105, 37))
    let moved = document.moving([curve.id, elbow.id], by: p(10, 10), imageSize: size)
    #expect(moved.annotations.map(\.bend) == [p(110, 50), p(110, 130)])
    let copies = document.duplicate([curve.id, elbow.id], imageSize: size)
    let offset = document.style().pasteOffset
    let duplicated = document.annotations.filter { copies.contains($0.id) }
    #expect(duplicated.map(\.bend) == [p(100 + offset, 40 + offset), p(100 + offset, 120 + offset)])
    #expect(duplicated.map(\.lineShape) == [.curve, .elbow])
    // トリミングは、端点が外でも曲げた線が範囲を通れば残す。
    let source = AnnotationDocument(annotations: [curve, elbow])
    let cropped = try #require(source.cropping(to: CGRect(x: 60, y: 30, width: 80, height: 40), imageSize: size))
    #expect(cropped.annotations.map(\.id) == [curve.id])
    #expect(cropped.annotations.first?.bend == p(40, 10) && cropped.annotations.first?.start == p(-40, 70))
}

@Test func bentLineOutsideTheImageAddsMarginEvenWithEndpointsInside() {
    let size = CGSize(width: 200, height: 100)
    let inside = Annotation(tool: .line, start: p(20, 50), end: p(180, 50), bend: p(100, 20))
    #expect(AnnotationDocument(annotations: [inside]).exportLayout(imageSize: size).bounds == CGRect(origin: .zero, size: size))
    let outside = Annotation(tool: .line, start: p(20, 50), end: p(180, 50), bend: p(100, -30))
    let layout = AnnotationDocument(annotations: [outside]).exportLayout(imageSize: size)
    #expect(layout.top > 30 && layout.left == 0 && layout.right == 0 && layout.bottom == 0)
    // 斜めの曲線は、等分した点の間で最も外へ出る。その点も外接矩形と余白に入れる。
    let slanted = Annotation(tool: .line, start: p(100, 1249), end: p(2500, 1057), bend: p(1300, 0))
    // 画像の縁に沿う曲線は、計算の誤差だけでは余白を広げない。
    let edge = Annotation(tool: .line, start: p(50, 100), end: p(100, 100), bend: p(120, 100))
    #expect(AnnotationDocument(annotations: [edge]).exportLayout(imageSize: size).bounds == CGRect(origin: .zero, size: size))
    #expect(slanted.rect.minY < 0)
    #expect(AnnotationDocument(annotations: [slanted]).exportLayout(imageSize: CGSize(width: 2600, height: 1400)).top > 0)
}

@Test func lineShapeAppliesOnlyToArrowsAndLinesAndShowsItsControlForThem() {
    let arrow = Annotation(tool: .arrow, start: p(0, 0), end: p(50, 50), bend: p(40, 10))
    let area = Annotation(tool: .rectangle, start: p(0, 0), end: p(50, 50))
    let document = AnnotationDocument(annotations: [arrow, area]).settingLineShape([arrow.id, area.id], shape: .elbow)
    #expect(document.annotations.map(\.lineShape) == [.elbow, .curve])
    // 曲げた位置は形を変えても保つ。
    #expect(document.annotations[0].bend == p(40, 10))
    #expect(AnnotationToolbarPresentation.showsLineShapeControl(tool: .arrow, selectedTools: []))
    #expect(AnnotationToolbarPresentation.showsLineShapeControl(tool: .line, selectedTools: []))
    #expect(AnnotationToolbarPresentation.showsLineShapeControl(tool: .selection, selectedTools: [.rectangle, .line]))
    #expect(!AnnotationToolbarPresentation.showsLineShapeControl(tool: .selection, selectedTools: [.rectangle, .freehand]))
    #expect(!AnnotationToolbarPresentation.showsLineShapeControl(tool: .rectangle, selectedTools: [.arrow]))
    #expect(LineShape.toggles(keyCode: 5))
    #expect(!LineShape.toggles(keyCode: 5, modified: true) && !LineShape.toggles(keyCode: 5, editingText: true) && !LineShape.toggles(keyCode: 4))
}
