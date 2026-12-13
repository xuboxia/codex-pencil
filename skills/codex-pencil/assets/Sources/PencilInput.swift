import AppKit
import os

// Optional on-device troubleshooting. Aggregate categories only, never sample positions.
enum InkDiagnostics {
    private static let enabled = CommandLine.arguments.contains("--inspect-ink")
    private static let logger = Logger(subsystem: "io.github.xuboxia.codex-pencil", category: "ink")
    private static var counts: [String: Int] = [:]

    static func count(_ name: @autoclosure () -> String) {
        guard enabled else { return }
        if counts.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                let report = counts.keys.sorted().map { "\($0)=\(counts[$0]!)" }.joined(separator: " ")
                counts.removeAll(keepingCapacity: true)
                logger.notice("\(report, privacy: .public)")
            }
        }
        counts[name(), default: 0] += 1
    }
}

// Sidecar sends a proximity event identifying the tool, followed by tablet-point
// samples carrying the same deviceID. Plain mouse events carry no such identity.
final class PencilBoard: NSView, NSGestureRecognizerDelegate {
    private let paperPan = NSPanGestureRecognizer()
    let canvas: Canvas
    let buttons: [NSButton]
    // Settings, navigation and input recovery also work with a Mac mouse.
    var mouseButtons: [NSButton] = []
    var inputEnabled = false
    var needsPencilIdentification: (Bool) -> Void = { _ in }
    var pencilDoubleTapped: () -> Void = {}
    private var pencilIDs: Set<Int> = []
    private var lastProximity: [Int: TimeInterval] = [:]
    private var contactID: Int?
    private var contactStart: TimeInterval = 0
    private var ownsMouseDrag = false
    private var mouseNumber: Int?
    private var pendingDown: NSEvent?
    private var tipDownIDs: Set<Int> = []
    private var sawTipContact = false
    private var pressedButton: NSButton?
    private var lastContactUpdate: TimeInterval = 0
    private var idleCheck: Timer?
    private var proximityMonitor: Any?
    private var outsideProximityMonitor: Any?

    init(canvas: Canvas, buttons: [NSButton]) {
        self.canvas = canvas
        self.buttons = buttons
        super.init(frame: .zero)
        // Sidecar sends direct finger input to recognizers on the hit-tested view.
        allowedTouchTypes = [.direct]
        paperPan.allowedTouchTypes = [.direct]
        paperPan.numberOfTouchesRequired = 2
        paperPan.buttonMask = 0
        paperPan.delaysPrimaryMouseButtonEvents = false
        paperPan.delegate = self
        paperPan.target = self
        paperPan.action = #selector(panPaper(_:))
        addGestureRecognizer(paperPan)
        // Proximity can be delivered without a window or embedded in a mouse event.
        let mask: NSEvent.EventTypeMask = [.tabletProximity, .tabletPoint, .mouseMoved,
                                           .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        proximityMonitor = NSEvent.addLocalMonitorForEvents(matching: mask.union(.changeMode)) { [weak self] event in
            if event.type == .changeMode {
                guard let self, self.window?.isKeyWindow == true, self.window?.attachedSheet == nil else { return event }
                InkDiagnostics.count("pencil-double-tap")
                self.pencilDoubleTapped()
                return nil
            }
            if let self, let window = self.window, event.window === window || (window.isKeyWindow && event.window == nil) {
                if event.type == .mouseMoved || event.type == .leftMouseDown || event.type == .leftMouseDragged {
                    self.canvas.updatePenCursor(at: event.inkLocation(in: window))
                }
                let native = event.type == .tabletPoint || event.type == .tabletProximity
                InkDiagnostics.count("event-\(event.type.rawValue)-\(native ? -1 : event.subtype.rawValue)")
            }
            // A new press starts a different drag sequence, including one on the window chrome.
            if event.type == .leftMouseDown {
                self?.ownsMouseDrag = false
                self?.pendingDown = nil
            }
            if event.type == .tabletPoint || (event.type == .mouseMoved && event.subtype == .tabletPoint) {
                // Standalone tablet samples need not reach the hit-tested mouse responder.
                if let self, self.receivesTabletSample(event) {
                    if event.type == .tabletPoint {
                        self.tabletPoint(with: event)
                        return nil
                    }
                    // NSEvent.pressure is not valid on mouseMoved. Read its tablet payload.
                    let pressure = event.cgEvent?.getDoubleValueField(.tabletEventPointPressure) ?? 0
                    self.trackTabletPoint(event, touching: event.buttonMask.contains(.penTip) || pressure > 0)
                }
            } else if Self.isProximity(event) {
                self?.observeProximity(event)
            }
            return event
        }
        // The pen can enter range while the student is reading the question in another app.
        // Only device enter/leave notifications are needed outside the board.
        outsideProximityMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask.subtracting(.tabletPoint)) { [weak self] event in
            guard Self.isProximity(event) else { return }
            self?.observeProximity(event)
        }
    }
    required init?(coder: NSCoder) { fatalError("PencilBoard is created programmatically") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cancelContact()
    }
    deinit {
        idleCheck?.invalidate()
        if let proximityMonitor { NSEvent.removeMonitor(proximityMonitor) }
        if let outsideProximityMonitor { NSEvent.removeMonitor(outsideProximityMonitor) }
    }

    private static func isProximity(_ event: NSEvent) -> Bool {
        event.type == .tabletProximity || event.subtype == .tabletProximity
    }

    private func receivesTabletSample(_ event: NSEvent) -> Bool {
        guard let window, window.attachedSheet == nil else { return false }
        if let target = event.window {
            guard target === window else { return false }
        } else {
            guard window.isKeyWindow else { return false }
            if contactID == nil {
                let hit = NSWindow.windowNumber(at: event.locationInWindow, belowWindowWithWindowNumber: 0)
                guard hit == window.windowNumber else { return false }
            }
        }
        return contactID != nil || isOver(self, event)
    }

    func observeProximity(_ event: NSEvent) {
        let id = event.deviceID
        InkDiagnostics.count(event.isEnteringProximity ? "proximity-enter" : "proximity-exit")
        if let last = lastProximity[id], event.timestamp < last { return }
        lastProximity[id] = event.timestamp
        if event.isEnteringProximity && event.vendorID == 0x05ac && event.pointingDeviceType == .pen {
            InkDiagnostics.count("apple-pen")
            pencilIDs.insert(id)
        } else {
            tipDownIDs.remove(id)
            pencilIDs.remove(id)
            if contactID == id { cancelContact() }
        }
    }

    // Own the content hit test, including the toolbar. Native button tracking and
    // Sidecar direct-touch recognizers must not activate commands on a finger tap.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if mouseButtons.contains(where: { $0 === hit }) { return hit }
        return self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var panningPaper: Bool {
        paperPan.state == .began || paperPan.state == .changed
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                           shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        // Mouse and tablet-point streams belong to the Pencil input path.
        false
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                           shouldReceive touch: NSTouch) -> Bool {
        touch.type == .direct && contactID == nil
            && canvas.bounds.contains(touch.location(in: canvas))
    }

    @objc private func panPaper(_ gesture: NSPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed, .ended:
            // The board is unflipped: an upward finger movement reveals lower paper.
            let dy = gesture.translation(in: self).y
            gesture.setTranslation(.zero, in: self)
            if contactID == nil { canvas.scrollByViewPoints(dy) }
        default:
            break
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !panningPaper, contactID == nil, isOver(canvas, event) else { return }
        canvas.scrollWithWheel(event)
    }

    private func pencilID(_ event: NSEvent) -> Int? {
        if event.type != .tabletPoint && event.subtype != .tabletPoint {
            guard event.subtype == .tabletProximity, event.isEnteringProximity else { return nil }
        }
        let id = event.deviceID
        return pencilIDs.contains(id) ? id : nil
    }

    private func isOver(_ view: NSView, _ event: NSEvent) -> Bool {
        view.bounds.contains(view.convert(event.inkLocation(in: window), from: nil))
    }

    private func begin(_ event: NSEvent, id: Int, down: NSEvent?) {
        guard contactID == nil else { return }
        // If Sidecar lost the two-finger release, a fresh, verified pen press
        // should still work. Never infer a toolbar press from a drag.
        if panningPaper {
            guard down != nil else { return }
            resetPan()
        }
        if let button = buttons.first(where: { $0.isEnabled && isOver($0, event) }) {
            canvas.setPenCursorOverPaper(false)
            // A recovered drag may start ink, but crossing a button must not press it.
            guard let down, isOver(button, down) else { return }
            pressedButton = button
            button.highlight(true)
        } else if !inputEnabled || !canvas.beginStroke(with: event) {
            return
        }
        contactID = id
        contactStart = event.timestamp
        noteContact()
        mouseNumber = down?.type == .leftMouseDown ? down?.eventNumber : nil
        needsPencilIdentification(false)
    }

    private func move(_ event: NSEvent, id: Int) {
        guard contactID == id, event.timestamp >= contactStart else { return }
        noteContact()
        if let button = pressedButton {
            button.highlight(isOver(button, event))
        } else {
            canvas.moveStroke(with: event)
        }
    }

    private func end(_ event: NSEvent, id: Int, sampleTip: Bool = true) {
        guard contactID == id, event.timestamp >= contactStart else { return }
        pendingDown = nil
        tipDownIDs.remove(id)
        contactID = nil
        ownsMouseDrag = false
        mouseNumber = nil
        sawTipContact = false
        if let button = pressedButton {
            pressedButton = nil
            button.highlight(false)
            if button.isEnabled && isOver(button, event) { button.performClick(nil) }
        } else if sampleTip {
            canvas.endStroke(with: event)
        } else {
            // A hover or an untagged release has no new ink coordinate.
            canvas.finishStroke()
        }
    }

    // A missing up event must never leave the toolbar highlighted or the
    // unfinished stroke blocking scrolling. Do not interrupt a held mouse press.
    private func noteContact() {
        lastContactUpdate = ProcessInfo.processInfo.systemUptime
        guard idleCheck == nil else { return }
        idleCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.contactID != nil || self.pendingDown != nil || !self.tipDownIDs.isEmpty else {
                timer.invalidate()
                self?.idleCheck = nil
                return
            }
            if ProcessInfo.processInfo.systemUptime - self.lastContactUpdate >= 1.5,
               NSEvent.pressedMouseButtons & 1 == 0 {
                self.cancelContact()
            }
        }
    }

    private func resetPan() {
        paperPan.isEnabled = false
        paperPan.isEnabled = true
    }

    func resetInput() {
        cancelContact()
        resetPan()
        canvas.setPenCursorOverPaper(false)
    }

    func cancelContact() {
        pressedButton?.highlight(false)
        pressedButton = nil
        tipDownIDs.removeAll()
        contactID = nil
        ownsMouseDrag = false
        mouseNumber = nil
        pendingDown = nil
        sawTipContact = false
        canvas.finishStroke()
    }

    override func mouseDown(with event: NSEvent) {
        ownsMouseDrag = false
        guard let id = pencilID(event) else {
            // A down may precede the first tablet point. It cannot start ink by itself.
            pendingDown = event.subtype == .mouseEvent ? event : nil
            if pendingDown != nil { noteContact() }
            if event.subtype == .tabletPoint { needsPencilIdentification(true) }
            return
        }
        // A new down also closes an earlier stroke whose up was lost.
        cancelContact()
        begin(event, id: id, down: event)
        ownsMouseDrag = contactID == id
    }
    override func mouseDragged(with event: NSEvent) {
        InkDiagnostics.count("drag-delivered")
        if let id = pencilID(event) {
            trackContact(event, id: id)
            ownsMouseDrag = contactID == id && event.timestamp >= contactStart
        } else if event.subtype == .mouseEvent {
            // AppKit can deliver the rest of a confirmed pen drag as ordinary
            // drag events. Only extend existing ink during that same press.
            if ownsMouseDrag, pressedButton == nil, let id = contactID {
                move(event, id: id)
            } else { InkDiagnostics.count("unbound-drag") }
        } else {
            ownsMouseDrag = false
        }
    }
    override func mouseUp(with event: NSEvent) {
        guard contactID == nil || event.timestamp >= contactStart else { return }
        let endsOwnedPress = ownsMouseDrag && (pressedButton == nil || mouseNumber == event.eventNumber)
        ownsMouseDrag = false
        defer { pendingDown = nil }
        if let id = pencilID(event) {
            tipDownIDs.remove(id)
            end(event, id: id)
        } else if endsOwnedPress, event.subtype == .mouseEvent, let id = contactID {
            end(event, id: id, sampleTip: false)
        } else if event.subtype == .mouseEvent, let number = mouseNumber,
                  number != 0, number == event.eventNumber, let id = contactID {
            end(event, id: id, sampleTip: false)
        } else if contactID == nil, event.subtype == .mouseEvent,
                  pendingDown?.eventNumber == event.eventNumber {
            needsPencilIdentification(true)
        }
    }
    override func tabletPoint(with event: NSEvent) {
        trackTabletPoint(event, touching: event.buttonMask.contains(.penTip) || event.pressure > 0)
    }

    private func trackTabletPoint(_ event: NSEvent, touching: Bool) {
        guard let id = pencilID(event) else {
            if touching { InkDiagnostics.count("unidentified-tip"); needsPencilIdentification(true) }
            return
        }
        if touching {
            noteContact()
            // Sidecar can deliver a whole toolbar tap as tablet samples alone.
            // Only its first confirmed tip contact can supply a button origin.
            let firstTip = tipDownIDs.insert(id).inserted
            if firstTip, contactID == nil, pendingDown == nil {
                begin(event, id: id, down: event)
            } else {
                trackContact(event, id: id)
            }
            if contactID == id { sawTipContact = true }
        } else {
            tipDownIDs.remove(id)
            if sawTipContact {
                InkDiagnostics.count("tablet-lift")
                end(event, id: id, sampleTip: false)
            }
        }
    }

    private func trackContact(_ event: NSEvent, id: Int) {
        if let active = contactID, active != id {
            guard event.timestamp >= contactStart else { return }
            cancelContact()
        }
        // A generic down followed by its tagged drag is a new stroke even when the
        // previous lift went missing. Never use the generic event's position for ink.
        if let down = pendingDown, contactID == id, event.type == .leftMouseDragged,
           down.timestamp >= contactStart, down.timestamp <= event.timestamp,
           down.eventNumber != 0, event.eventNumber == down.eventNumber {
            cancelContact()
            begin(event, id: id, down: down)
            return
        }
        if contactID == nil {
            begin(event, id: id, down: pendingDown)
            pendingDown = nil
        } else {
            move(event, id: id)
        }
    }
}
