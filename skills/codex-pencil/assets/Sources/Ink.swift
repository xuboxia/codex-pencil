import AppKit

enum InkTool: String, Codable {
    case pen, eraser

    var diameter: CGFloat { self == .pen ? 2.2 : 17 }
    var gray: CGFloat { self == .pen ? 0.09 : 1 }
}

struct Stroke: Codable {
    var tool: InkTool
    var points: [CGPoint]

    var clippedToFirstPage = false

    enum CodingKeys: String, CodingKey { case tool, points, clippedToFirstPage }

    init(tool: InkTool, points: [CGPoint]) {
        self.tool = tool
        self.points = points
    }

    init(from decoder: Decoder) throws {
        if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            clippedToFirstPage = try fields.decodeIfPresent(Bool.self, forKey: .clippedToFirstPage) ?? true
            tool = try fields.decode(InkTool.self, forKey: .tool)
            points = try fields.decode([CGPoint].self, forKey: .points)
        } else {
            // The original panel stored each pen stroke as a bare array of points.
            clippedToFirstPage = true
            tool = .pen
            points = try [CGPoint](from: decoder)
        }
    }
}

struct Page: Codable {
    var strokes = [Stroke]()
    var revision = UUID()
    var submitted: UUID?
    var scrollOffset: CGFloat?
    var isSent: Bool { submitted == revision }

}

// Only the short tail can change shape when the next Pencil sample arrives.
struct InkCurve {
    private var previous: CGPoint?
    private(set) var tip: CGPoint
    private(set) var midpoint: CGPoint

    init(start: CGPoint) {
        tip = start
        midpoint = start
    }

    mutating func advance(to point: CGPoint, on path: CGMutablePath) {
        let mid = CGPoint(x: (tip.x + point.x) / 2, y: (tip.y + point.y) / 2)
        if let previous {
            let ax = tip.x - previous.x, ay = tip.y - previous.y
            let bx = point.x - tip.x, by = point.y - tip.y
            let dot = ax * bx + ay * by
            let lengthProductSquared = (ax * ax + ay * ay) * (bx * bx + by * by)
            // Retain deliberate corners and reversals in numbers and operators.
            if dot <= 0 || dot * dot < 0.08 * lengthProductSquared {
                path.addLine(to: tip)
                path.addLine(to: mid)
            } else {
                path.addQuadCurve(to: mid, control: tip)
            }
        } else {
            path.addLine(to: mid)
        }
        previous = tip
        tip = point
        midpoint = mid
    }
}

enum InkRenderer {
    static let size = CGSize(width: 960, height: 640)
    static let sheet = CGRect(origin: .zero, size: size)

    static func dot(at point: CGPoint, tool: InkTool, in ctx: CGContext) {
        let r = tool.diameter / 2
        ctx.setFillColor(gray: tool.gray, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: 2*r, height: 2*r))
    }

    static func paint(_ path: CGPath, tool: InkTool, in ctx: CGContext) {
        ctx.setLineWidth(tool.diameter)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(gray: tool.gray, alpha: 1)
        ctx.addPath(path)
        ctx.strokePath()
    }
}

// Both live drawing and draft replay use this same stream of curve segments.
// Settle long strokes in bounded chunks so their early segments cost nothing per move.
final class InkGesture {
    let tool: InkTool
    private(set) var points: [CGPoint]
    private var curve: InkCurve
    private var path = CGMutablePath()
    private var segments = 0

    init(tool: InkTool, first: CGPoint) {
        self.tool = tool
        points = [first]
        curve = InkCurve(start: first)
        path.move(to: first)
    }

    func advance(to p: CGPoint, final: Bool = false, bake: (CGPath) -> Void) -> CGRect? {
        let oldTip = curve.tip
        let dx = oldTip.x - p.x, dy = oldTip.y - p.y
        guard dx * dx + dy * dy > (final ? 0 : 0.04) else { return nil }
        let oldMid = curve.midpoint
        var dirty = CGRect(x: min(oldMid.x,oldTip.x,p.x), y: min(oldMid.y,oldTip.y,p.y),
                           width: max(oldMid.x,oldTip.x,p.x) - min(oldMid.x,oldTip.x,p.x),
                           height: max(oldMid.y,oldTip.y,p.y) - min(oldMid.y,oldTip.y,p.y))
        curve.advance(to: p, on: path)
        points.append(p)
        segments += 1
        if segments == 64 {
            dirty = dirty.union(path.boundingBoxOfPath)
            bake(path)
            path = CGMutablePath()
            path.move(to: curve.midpoint)
            segments = 0
        }
        return padded(dirty)
    }

    private func padded(_ rect: CGRect) -> CGRect {
        let margin = tool.diameter / 2 + 2
        return rect.insetBy(dx: -margin, dy: -margin)
    }

    var remainingBounds: CGRect {
        if points.count == 1 { return padded(CGRect(origin:curve.tip,size:.zero)) }
        return padded(path.boundingBoxOfPath.union(CGRect(origin:curve.tip,size:.zero))
                          .union(CGRect(origin:curve.midpoint,size:.zero)))
    }

    func paintTail(in ctx: CGContext) {
        if points.count == 1 {
            InkRenderer.dot(at: curve.tip, tool: tool, in: ctx)
        } else {
            // Connect all the way to the current tip, including while waiting for another sample.
            let tail = path.mutableCopy()!
            tail.addLine(to: curve.tip)
            InkRenderer.paint(tail, tool: tool, in: ctx)
        }
    }
}

final class PaperBitmap {
    private let ctx: CGContext
    private var cachedImage: CGImage?
    private var knownInk: Bool?

    init(index: Int) {
        let size = InkRenderer.size
        ctx = CGContext(data: nil, width: Int(size.width)*2, height: Int(size.height)*2,
                        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.translateBy(x: 0, y: size.height*2)
        ctx.scaleBy(x: 2, y: -2)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(InkRenderer.sheet)
        ctx.translateBy(x: 0, y: -CGFloat(index) * size.height)
    }

    func bake(_ path: CGPath, tool: InkTool) {
        cachedImage = nil
        knownInk = nil
        InkRenderer.paint(path, tool: tool, in: ctx)
    }

    func finish(_ gesture: InkGesture) {
        cachedImage = nil
        knownInk = nil
        gesture.paintTail(in: ctx)
    }

    var image: CGImage {
        if let cachedImage { return cachedImage }
        let snapshot = ctx.makeImage()!
        cachedImage = snapshot
        return snapshot
    }

    var hasInk: Bool {
        if let knownInk { return knownInk }
        ctx.flush()
        let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<ctx.height {
            let row = UnsafeBufferPointer(start: bytes + y * ctx.bytesPerRow, count: ctx.width)
            if row.contains(where: { $0 < 250 }) { knownInk = true; return true }
        }
        knownInk = false
        return false
    }
}

// Keep separate, fixed-resolution bitmaps. Scrolling through empty paper allocates no images.
final class ScrollingPaper {
    private var tiles: [Int: PaperBitmap] = [:]
    private(set) var lastTile = 0
    private var replayingFirstPage = false

    private func paint(in bounds: CGRect, tool: InkTool, _ draw: (PaperBitmap) -> Void) {
        guard !bounds.isNull, bounds.maxX >= 0, bounds.minX < InkRenderer.size.width,
              bounds.maxY >= 0 else { return }
        let height = InkRenderer.size.height
        let first = max(0, Int(floor(bounds.minY / height)))
        let last = replayingFirstPage ? 0 : Int(floor(bounds.maxY / height))
        guard first <= last else { return }
        for index in first...last {
            if let tile = tiles[index] {
                draw(tile)
            } else if tool == .pen {
                let tile = PaperBitmap(index: index)
                draw(tile)
                tiles[index] = tile
                lastTile = max(lastTile, index)
            }
        }
    }

    func bake(_ path: CGPath, tool: InkTool) {
        let inset = -(tool.diameter / 2 + 2)
        paint(in: path.boundingBoxOfPath.insetBy(dx: inset, dy: inset), tool: tool) {
            $0.bake(path, tool: tool)
        }
    }

    func finish(_ gesture: InkGesture) {
        paint(in: gesture.remainingBounds, tool: gesture.tool) { $0.finish(gesture) }
    }

    func rebuild(from page: Page) {
        tiles.removeAll()
        lastTile = 0
        for stroke in page.strokes {
            guard let first = stroke.points.first else { continue }
            replayingFirstPage = stroke.clippedToFirstPage
            let gesture = InkGesture(tool: stroke.tool, first: first)
            for sample in stroke.points.dropFirst() {
                _ = gesture.advance(to: sample, final: true) { self.bake($0, tool: stroke.tool) }
            }
            finish(gesture)
        }
        replayingFirstPage = false
    }

    func image(at index: Int) -> CGImage? { tiles[index]?.image }
    var hasInk: Bool { tiles.values.contains { $0.hasInk } }
    var writtenCount: Int { tiles.values.lazy.filter { $0.hasInk }.count }
    var writtenImages: [CGImage] {
        tiles.keys.sorted().compactMap { index in
            guard let tile = tiles[index], tile.hasInk else { return nil }
            return tile.image
        }
    }
}
