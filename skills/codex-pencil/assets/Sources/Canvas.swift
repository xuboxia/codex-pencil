import AppKit

extension NSEvent {
    func inkLocation(in target: NSWindow?) -> NSPoint {
        if window == nil, let target {
            return target.convertPoint(fromScreen: locationInWindow)
        }
        return locationInWindow
    }
}

// The transparent layer repaints only the unfinished line. The sheet beneath it
// stays cached between chunk commits, even when it already contains many strokes.
private final class StrokePreview: NSView {
    var gesture: InkGesture?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if gesture != nil { InkDiagnostics.count("preview-draw") }
        gesture?.paintTail(in: ctx)
    }
}

final class Canvas: NSView {
    private let bitmap = ScrollingPaper()
    var didScroll: () -> Void = {}
    private let preview = StrokePreview()
    private(set) var page = Page()
    private(set) var hasInk = false
    var changed: () -> Void = {}
    var didFinishErasing: () -> Void = {}
    private var paperTrackingArea: NSTrackingArea?
    private var penCursorHidden = false
    var tool: InkTool = .pen {
        didSet {
            window?.invalidateCursorRects(for: self)
            refreshPenCursor()
        }
    }
    private var lastSampleTime: TimeInterval = 0
    private var previousCoalescing = true
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        preview.wantsLayer = true
        preview.layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(preview)
    }
    required init?(coder: NSCoder) { fatalError("Canvas is created programmatically") }

    private var sheetFrame: CGRect {
        let size = InkRenderer.size
        let scale = min(bounds.width/size.width, bounds.height/size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: bounds.midX-w/2, y: bounds.midY-h/2, width: w, height: h)
    }
    override func layout() {
        super.layout()
        updateViewport()
    }
    private var paperViewport: CGRect {
        InkRenderer.sheet.offsetBy(dx: 0, dy: page.scrollOffset ?? 0)
    }
    private var maximumOffset: CGFloat {
        CGFloat(bitmap.lastTile + 1) * InkRenderer.size.height
    }
    var canScrollUp: Bool { (page.scrollOffset ?? 0) > 0 }
    var canScrollDown: Bool { (page.scrollOffset ?? 0) < maximumOffset }

    func scrollPaper(by distance: CGFloat) {
        guard preview.gesture == nil, distance.isFinite else { return }
        let offset = page.scrollOffset ?? 0
        let next = min(maximumOffset, max(0, offset + distance))
        guard next != offset else { return }
        page.scrollOffset = next
        updateViewport()
        didScroll()
    }
    func scrollWithWheel(_ event: NSEvent) {
        let units: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
        scrollByViewPoints(-event.scrollingDeltaY * units)
    }
    func scrollByViewPoints(_ distance: CGFloat) {
        guard sheetFrame.width > 0 else { return }
        scrollPaper(by: distance * InkRenderer.size.width / sheetFrame.width)
    }
    private func updateViewport() {
        guard !sheetFrame.isEmpty, preview.frame != sheetFrame || preview.bounds != paperViewport else { return }
        preview.frame = sheetFrame
        preview.bounds = paperViewport
        preview.needsDisplay = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        preview.needsDisplay = true
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        let sheet = sheetFrame
        guard sheet.intersects(dirtyRect) else { return }
        ctx.saveGState()
        ctx.clip(to: sheet)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(sheet)
        let top = paperViewport.minY / InkRenderer.size.height
        for index in Int(floor(top))..<Int(ceil(top + 1)) {
            guard let image = bitmap.image(at: index) else { continue }
            let y = sheet.minY + (CGFloat(index) - top) * sheet.height
            ctx.saveGState()
            ctx.translateBy(x: sheet.minX, y: y + sheet.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: sheet.size))
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard !sheetFrame.isEmpty else { return }
        guard tool == .eraser else { return }
        let d = max(3, InkTool.eraser.diameter * sheetFrame.width / InkRenderer.size.width)
        let size = NSSize(width:ceil(d)+4,height:ceil(d)+4)
        let image = NSImage(size:size, flipped:false) { _ in
            let ring = NSBezierPath(ovalIn:NSRect(x:(size.width-d)/2,y:(size.height-d)/2,width:d,height:d))
            ring.lineWidth = 2.5
            NSColor.white.setStroke()
            ring.stroke()
            ring.lineWidth = 1
            NSColor.black.setStroke()
            ring.stroke()
            return true
        }
        addCursorRect(sheetFrame, cursor:NSCursor(image:image,hotSpot:NSPoint(x:size.width/2,y:size.height/2)))
    }

    // A single balanced hide covers the entire time spent over the paper, including pen lifts.
    func setPenCursorOverPaper(_ overPaper: Bool) {
        let hide = overPaper && tool == .pen && window?.isKeyWindow == true
        guard hide != penCursorHidden else { return }
        penCursorHidden = hide
        if hide { NSCursor.hide() } else { NSCursor.unhide() }
    }
    func refreshPenCursor() {
        guard let window else { setPenCursorOverPaper(false); return }
        updatePenCursor(at: window.mouseLocationOutsideOfEventStream)
    }
    func updatePenCursor(at windowPoint: NSPoint) {
        setPenCursorOverPaper(sheetFrame.contains(convert(windowPoint, from: nil)))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let rect = sheetFrame.intersection(visibleRect)
        if let area = paperTrackingArea, area.rect == rect { return }
        if let area = paperTrackingArea { removeTrackingArea(area) }
        paperTrackingArea = nil
        guard !rect.isEmpty else { setPenCursorOverPaper(false); return }
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeInKeyWindow, .enabledDuringMouseDrag], owner: self, userInfo: nil)
        addTrackingArea(area)
        paperTrackingArea = area
        refreshPenCursor()
    }
    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === paperTrackingArea { setPenCursorOverPaper(true) }
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === paperTrackingArea { setPenCursorOverPaper(false) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        setPenCursorOverPaper(false)
        super.viewWillMove(toWindow: newWindow)
    }

    private func paperPoint(_ event: NSEvent) -> CGPoint {
        preview.convert(event.inkLocation(in: window), from: nil)
    }
    func beginStroke(with event: NSEvent) -> Bool {
        let first = paperPoint(event)
        guard preview.gesture == nil, paperViewport.contains(first), tool == .pen || hasInk else { return false }
        previousCoalescing = NSEvent.isMouseCoalescingEnabled
        NSEvent.isMouseCoalescingEnabled = false
        lastSampleTime = event.timestamp
        InkDiagnostics.count(tool == .pen ? "pen-start" : "erase-start")
        let gesture = InkGesture(tool: tool, first: first)
        preview.gesture = gesture
        setPenCursorOverPaper(true)
        preview.setNeedsDisplay(gesture.remainingBounds)
        return true
    }
    private func takeSample(_ event: NSEvent, final: Bool = false) {
        guard let gesture = preview.gesture, event.timestamp >= lastSampleTime else { return }
        lastSampleTime = event.timestamp
        let location = paperPoint(event)
        let viewport = paperViewport
        let sample = CGPoint(x: min(viewport.maxX, max(viewport.minX, location.x)),
                             y: min(viewport.maxY, max(viewport.minY, location.y)))
        let dirty = gesture.advance(to: sample, final: final) { path in
            self.bitmap.bake(path, tool: gesture.tool)
            let pad = gesture.tool.diameter / 2 + 2
            self.invalidatePaper(path.boundingBoxOfPath.insetBy(dx:-pad,dy:-pad))
        }
        InkDiagnostics.count(dirty == nil ? "same-position" : "advanced")
        if let dirty { preview.setNeedsDisplay(dirty) }
    }
    func moveStroke(with event: NSEvent) { takeSample(event) }
    func endStroke(with event: NSEvent) {
        takeSample(event, final: true)
        finishStroke()
    }
    func finishStroke() {
        guard let gesture = preview.gesture else { return }
        NSEvent.isMouseCoalescingEnabled = previousCoalescing
        InkDiagnostics.count(gesture.points.count == 1 ? "dot" : "line")
        bitmap.finish(gesture)
        let dirty = gesture.remainingBounds
        preview.gesture = nil
        preview.setNeedsDisplay(dirty)
        invalidatePaper(dirty)
        page.strokes.append(Stroke(tool:gesture.tool,points:gesture.points))
        page.revision = UUID()
        hasInk = gesture.tool == .pen || bitmap.hasInk
        if gesture.tool == .eraser { didFinishErasing() }
        changed()
    }
    private func invalidatePaper(_ rect: CGRect) {
        setNeedsDisplay(convert(rect, from: preview))
    }

    func restore(_ saved: Page) {
        page = saved
        bitmap.rebuild(from: saved)
        page.scrollOffset = min(maximumOffset, max(0, saved.scrollOffset ?? 0))
        updateViewport()
        hasInk = !saved.strokes.isEmpty && bitmap.hasInk
        needsDisplay = true
    }
    func undoStroke() {
        guard preview.gesture == nil, !page.strokes.isEmpty else { return }
        page.strokes.removeLast()
        page.revision = UUID()
        restore(page)
        changed()
    }
    func newPage() {
        restore(Page())
        changed()
    }
    @discardableResult
    func markSubmitted(revision: UUID) -> Bool {
        guard page.revision == revision else { return false }
        page.submitted = revision
        return true
    }
    var writtenCount: Int { bitmap.writtenCount }
    var writtenImages: [CGImage] { bitmap.writtenImages }
}
