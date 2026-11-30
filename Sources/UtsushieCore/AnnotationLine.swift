import Foundation
import CoreGraphics

/// 矢印・直線の形。曲げていない曲線は直線になる。
public enum LineShape: String, CaseIterable, Sendable {
    case curve, elbow

    /// カギ線へ切り替える物理キーのG。
    public static func toggles(keyCode: UInt16, modified: Bool = false, editingText: Bool = false) -> Bool {
        keyCode == 5 && !modified && !editingText
    }
}

extension AnnotationTool {
    /// 中点のハンドルで曲げられる線。
    public var bends: Bool { self == .arrow || self == .line }
}

extension AnnotationGeometry {
    /// 曲線を折れ線へ近似する区間の数。当たり判定・矩形選択・外接矩形で使う。
    static let curveSegments = 24

    /// 曲線が中点のハンドルを通るための制御点。3点が1点に重なるならnilで、直線として描く。
    /// 2次ベジェがハンドルを通る位置は、始点・終点までの距離の比で決め、0.2〜0.8に収める。
    /// 真ん中のt=0.5に固定すると、ハンドルを端点のそばへ置いたときに、線が終点を大きく行き過ぎて戻る。
    /// 比のままだと、端点のそばで少し外へ出しただけで、線の真ん中が大きくふくらむ。
    public static func curveControl(from start: CGPoint, to end: CGPoint, bend: CGPoint) -> CGPoint? {
        let near = hypot(bend.x - start.x, bend.y - start.y), far = hypot(end.x - bend.x, end.y - bend.y)
        guard near + far > 0 else { return nil }
        let t = max(0.2, min(0.8, near / (near + far))), u = 1 - t
        return CGPoint(x: (bend.x - u * u * start.x - t * t * end.x) / (2 * t * u),
                       y: (bend.y - u * u * start.y - t * t * end.y) / (2 * t * u))
    }

    /// 曲げた曲線の制御点。曲線でない線と、曲げていない線はnil。
    static func curveControl(of annotation: Annotation) -> CGPoint? {
        guard annotation.tool.bends, annotation.lineShape == .curve, let bend = annotation.bend else { return nil }
        return curveControl(from: annotation.start, to: annotation.end, bend: bend)
    }

    /// カギ線の中央の線分の向きと位置。横ならy、縦ならx。
    /// ハンドルが始点と終点の外接矩形の外なら、より遠く出た軸へ回り込む。高さが同じ2点でも上・右・下と回れる。
    /// 中なら、中点から大きく動かした軸で決める。横へ動かすと縦の線分、縦へ動かすと横の線分が動く。
    static func elbowMiddle(from start: CGPoint, to end: CGPoint, bend: CGPoint?) -> (horizontal: Bool, at: Double) {
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let wide = abs(end.x - start.x) >= abs(end.y - start.y)
        guard let bend else { return wide ? (false, middle.x) : (true, middle.y) }
        let outX = max(min(start.x, end.x) - bend.x, bend.x - max(start.x, end.x), 0)
        let outY = max(min(start.y, end.y) - bend.y, bend.y - max(start.y, end.y), 0)
        let horizontal: Bool
        if outX > 0 || outY > 0 {
            horizontal = outY >= outX
        } else {
            let dx = abs(bend.x - middle.x), dy = abs(bend.y - middle.y)
            horizontal = dx == dy ? !wide : dy > dx
        }
        return (horizontal, horizontal ? bend.y : bend.x)
    }

    /// カギ線の通る点。縦と横だけで、角は2つまで。一直線に並ぶなら始点と終点だけにする。
    public static func elbowRoute(from start: CGPoint, to end: CGPoint, bend: CGPoint?) -> [CGPoint] {
        let middle = elbowMiddle(from: start, to: end, bend: bend)
        let corners = middle.horizontal
            ? [CGPoint(x: start.x, y: middle.at), CGPoint(x: end.x, y: middle.at)]
            : [CGPoint(x: middle.at, y: start.y), CGPoint(x: middle.at, y: end.y)]
        var route = [start]
        for point in corners + [end] where point != route.last { route.append(point) }
        // 行って戻る線にしない。端点を動かして一直線になったカギ線も直線として描く。
        if route.allSatisfy({ $0.x == start.x }) || route.allSatisfy({ $0.y == start.y }) { return [start, end] }
        return route
    }

    /// 線の通る点。曲線は折れ線へ近似する。当たり判定・矩形選択・外接矩形・余白で同じ点を使う。
    public static func linePoints(_ annotation: Annotation) -> [CGPoint] {
        let start = annotation.start, end = annotation.end
        guard annotation.tool.bends else { return [start, end] }
        switch annotation.lineShape {
        case .elbow: return elbowRoute(from: start, to: end, bend: annotation.bend)
        case .curve:
            guard let control = curveControl(of: annotation) else { return [start, end] }
            return curveSamples(from: start, control: control, to: end)
        }
    }

    /// 曲線の始点からlimitまでを折れ線にする。
    static func curveSamples(from start: CGPoint, control: CGPoint, to end: CGPoint, through limit: Double = 1) -> [CGPoint] {
        var steps = (0...curveSegments).map { Double($0) / Double(curveSegments) } + [limit]
        // 最も外へふくらむ点も入れる。等分の点だけでは外接矩形が足りず、画像の外へ出た線の余白を落とす。
        for (a, c, b) in [(start.x, control.x, end.x), (start.y, control.y, end.y)] where a - 2 * c + b != 0 {
            steps.append((a - c) / (a - 2 * c + b))
        }
        return Set(steps.filter { $0 >= 0 && $0 <= limit }).sorted().map { curvePoint(from: start, control: control, to: end, at: $0) }
    }

    /// 実際に描く線の通る点。当たり判定・矩形選択・余白は、描いた形で測る。
    /// 曲線の矢印は線を止めた点までで、そこから終点へは矢じりの軸。矢じりに隠して描かない曲線の端を含めない。
    public static func drawnLinePoints(_ annotation: Annotation, style: AnnotationStyle) -> [CGPoint] {
        guard annotation.tool == .arrow, let control = curveControl(of: annotation) else { return linePoints(annotation) }
        let start = annotation.start, end = annotation.end
        guard let tail = curveTail(from: start, control: control, to: end, length: arrowHeadLength(style.forAnnotation(annotation))) else {
            return [start, end]
        }
        return curveSamples(from: start, control: control, to: end, through: tail) + [end]
    }

    static func curvePoint(from start: CGPoint, control: CGPoint, to end: CGPoint, at t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }

    /// 曲線の矢印の線を止める位置。終点から曲線に沿って矢じりの長さだけ戻った点。曲線が矢じりより短ければnil。
    /// 終点だけを付け根へ移すと曲線の形が変わり、ハンドルを通らなくなる。同じ曲線を途中で切る。
    /// 沿った長さは終点から単調に増える。終点からの直線距離で探すと、きつく曲げた線で交点を取りこぼす。
    static func curveTail(from start: CGPoint, control: CGPoint, to end: CGPoint, length: Double) -> Double? {
        let steps = 128
        var remaining = length
        var next = end
        for index in stride(from: steps - 1, through: 0, by: -1) {
            let point = curvePoint(from: start, control: control, to: end, at: Double(index) / Double(steps))
            let segment = hypot(next.x - point.x, next.y - point.y)
            if segment > 0, segment >= remaining { return (Double(index + 1) - remaining / segment) / Double(steps) }
            remaining -= segment
            next = point
        }
        return nil
    }

    /// 曲線の矢印の線を止める点。曲線の矢印でないか、矢じりより短い曲線ならnil。
    static func curveTailPoint(_ annotation: Annotation, style: AnnotationStyle) -> (t: Double, point: CGPoint)? {
        guard annotation.tool == .arrow, let control = curveControl(of: annotation),
              let t = curveTail(from: annotation.start, control: control, to: annotation.end,
                                length: arrowHeadLength(style.forAnnotation(annotation))) else { return nil }
        return (t, curvePoint(from: annotation.start, control: control, to: annotation.end, at: t))
    }

    /// 中点のハンドルの位置。曲線は線の真ん中、カギ線は中央の線分の真ん中で、どちらも線の上にある。
    public static func bendHandle(for annotation: Annotation) -> CGPoint? {
        guard annotation.tool.bends else { return nil }
        let start = annotation.start, end = annotation.end
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        switch annotation.lineShape {
        case .curve: return annotation.bend ?? middle
        case .elbow:
            guard elbowRoute(from: start, to: end, bend: annotation.bend).count > 2 else { return middle }
            let segment = elbowMiddle(from: start, to: end, bend: annotation.bend)
            return segment.horizontal ? CGPoint(x: middle.x, y: segment.at) : CGPoint(x: segment.at, y: middle.y)
        }
    }

    /// 中点のハンドルを点まで動かした線。snapは吸い付ける距離で、表示上のptから換算して渡す。
    /// 曲線は元の直線の近くへ戻すと直線になる。カギ線は端点の高さ・横位置の近くで角1つのL字になる。
    /// 矢印のカギ線は、終点の側だけ矢じりの長さまで吸い付ける。矢じりより短い最後の線分を残さないため。
    public static func bending(_ annotation: Annotation, to point: CGPoint, snap: Double = 0, scale: Double = 1) -> Annotation {
        guard annotation.tool.bends else { return annotation }
        var result = annotation
        let start = annotation.start, end = annotation.end
        switch annotation.lineShape {
        case .curve:
            result.bend = distance(point, toSegmentFrom: start, to: end) <= snap ? nil : point
        case .elbow:
            let segment = elbowMiddle(from: start, to: end, bend: point)
            let head = annotation.tool == .arrow ? arrowHeadLength(AnnotationStyle(size: annotation.size, scale: scale)) : 0
            let edges: [(at: Double, snap: Double)] = [(segment.horizontal ? start.y : start.x, snap),
                                                       (segment.horizontal ? end.y : end.x, max(snap, head))]
            let nearest = edges.filter { abs($0.at - segment.at) <= $0.snap }.min { abs($0.at - segment.at) < abs($1.at - segment.at) }
            let at = nearest?.at ?? segment.at
            // ハンドルは中央の線分の真ん中へ置き直す。離した後も同じ向きの線分として読める位置にする。
            let bend = segment.horizontal ? CGPoint(x: (start.x + end.x) / 2, y: at) : CGPoint(x: at, y: (start.y + end.y) / 2)
            result.bend = elbowRoute(from: start, to: end, bend: bend).count > 2 ? bend : nil
        }
        return result
    }

    /// 終点での線の向き。矢じりをこの向きにする。
    /// 曲線の矢印は、線を止めた点から終点への向き。矢じりより短い曲線は、曲げていない矢印と同じく始点からの向き。
    public static func lineEndAngle(_ annotation: Annotation, style: AnnotationStyle = AnnotationStyle()) -> Double {
        let end = annotation.end
        var from = annotation.start
        if annotation.tool == .arrow, let control = curveControl(of: annotation) {
            if let tail = curveTailPoint(annotation, style: style)?.point, tail != end { from = tail }
            // 始点と終点が重なる短い輪は、始点からの向きを決められない。終点へ入る曲線の向きにする。
            else if from == end, control != end { from = control }
        } else if let control = curveControl(of: annotation) {
            if control != end { from = control }
        } else if annotation.tool.bends, annotation.lineShape == .elbow {
            let route = elbowRoute(from: annotation.start, to: end, bend: annotation.bend)
            from = route[route.count - 2]
        }
        return atan2(end.y - from.y, end.x - from.x)
    }

    static func arrowHeadLength(_ style: AnnotationStyle) -> Double {
        max(style.lineWidth * 6, style.fontSize * 0.9)
    }

    /// 矢じりの三角形。先端は終点。
    public static func arrowHead(_ annotation: Annotation, style: AnnotationStyle) -> CGPath {
        let style = style.forAnnotation(annotation)
        let tip = annotation.end
        let angle = lineEndAngle(annotation, style: style)
        let length = arrowHeadLength(style)
        let back = CGPoint(x: tip.x - cos(angle) * length, y: tip.y - sin(angle) * length)
        let path = CGMutablePath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: back.x - sin(angle) * length * 0.45, y: back.y + cos(angle) * length * 0.45))
        path.addLine(to: CGPoint(x: back.x + sin(angle) * length * 0.45, y: back.y - cos(angle) * length * 0.45))
        path.closeSubpath()
        return path
    }

    /// 描く線。矢印は矢じりの付け根で止め、丸い線端を先端から出さない。カギ線の角は丸める。
    public static func linePath(_ annotation: Annotation, style: AnnotationStyle) -> CGPath {
        let style = style.forAnnotation(annotation)
        let start = annotation.start, end = annotation.end
        let inset = annotation.tool == .arrow ? arrowHeadLength(style) : 0
        let path = CGMutablePath()
        path.move(to: start)
        if let control = curveControl(of: annotation) {
            // 同じ曲線の始点側だけを描く。途中で切った2次ベジェの制御点は、始点と元の制御点の間にある。
            // 矢じりより短い曲線は線を描かず、矢じりに任せる。
            guard let t = inset > 0 ? curveTail(from: start, control: control, to: end, length: inset) : 1 else { return path }
            path.addQuadCurve(to: curvePoint(from: start, control: control, to: end, at: t),
                              control: CGPoint(x: start.x + (control.x - start.x) * t, y: start.y + (control.y - start.y) * t))
            return path
        }
        let angle = lineEndAngle(annotation, style: style)
        let tail = CGPoint(x: end.x - cos(angle) * inset, y: end.y - sin(angle) * inset)
        var points = linePoints(annotation)
        let last = points.count - 1
        // 矢じりより短い最後の線分は矢じりに任せる。付け根が角の手前へ戻る線を描かない。
        if points.count > 2, inset > 0, hypot(end.x - points[last - 1].x, end.y - points[last - 1].y) <= inset { points.removeLast() }
        else { points[last] = tail }
        func length(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(b.x - a.x, b.y - a.y) }
        for index in points.indices.dropFirst().dropLast() {
            let radius = min(style.lineWidth * 2, length(points[index - 1], points[index]) / 2, length(points[index], points[index + 1]) / 2)
            path.addArc(tangent1End: points[index], tangent2End: points[index + 1], radius: radius)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}

extension AnnotationDocument {
    /// 混在する選択でも、矢印・直線だけの形を変える。曲げた位置は保つ。
    public func settingLineShape(_ ids: Set<UUID>, shape: LineShape) -> AnnotationDocument {
        var result = self
        for index in result.annotations.indices where ids.contains(result.annotations[index].id) && result.annotations[index].tool.bends {
            result.annotations[index].lineShape = shape
        }
        return result
    }
}
