import AppKit

final class Panel: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let canvas = Canvas()
    let store: BoardStore
    let status = NSTextField(labelWithString: "")
    let title = NSTextField(labelWithString: "")
    let choose = NSButton(title: L("Choose chat…", "选择对话…"), target: nil, action: nil)
    let peek = NSButton(title: L("Open chat", "打开对话"), target: nil, action: nil)
    let submit = NSButton(title: L("Send", "发送"), target: nil, action: nil)
    let pen = NSButton(title: L("Pen", "笔"), target: nil, action: nil)
    let eraser = NSButton(title: L("Eraser", "橡皮"), target: nil, action: nil)
    let undo = NSButton(title: L("Undo", "撤销"), target: nil, action: nil)
    let up = NSButton(title: "↑", target: nil, action: nil)
    let down = NSButton(title: "↓", target: nil, action: nil)
    let clear = NSButton(title: L("Clear draft", "清空草稿"), target: nil, action: nil)
    let recover = NSButton(title: L("Reset pen", "恢复输入"), target: nil, action: nil)
    private let writer = DispatchQueue(label: "codex-pencil.draft", qos: .utility)
    private var saveJob: DispatchWorkItem?
    private var picker: ChatPicker?
    private var watcher: Timer?
    private var inbox: ClaudeHandoff { ClaudeHandoff(root: store.root) }
    private var listening = false
    private let connectHint = L("Run /codex-pencil in this Claude Code chat to receive the next draft.",
                                "请在这条 Claude Code 对话中运行 /codex-pencil，接收下一份手稿。")
    private var busy = false
    private var confirmingClear = false
    private var singleErase = false
    private(set) var chat: Chat?
    private(set) var window: NSWindow!
    lazy var board = PencilBoard(canvas: canvas, buttons: [pen, eraser, undo, up, down, clear, submit, recover, choose, peek])
    private let ready = L("Write with Pencil · scroll with two fingers", "用笔写字 · 双指滚动或点 ↓ 续写")

    init(store: BoardStore = .shared) { self.store = store }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        if !window.setFrameUsingName("CodexPencil") { window.center() }
        window.setFrameAutosaveName("CodexPencil")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--claude") {
            showPicker(warning: nil, provider: .claude)
            return
        }
        if let saved = store.selectedClaude {
            activate(Chat(claude: saved))
            return
        }
        guard let id = store.selected else { chooseChat(); return }
        busy = true
        status.stringValue = L("Checking saved chat…", "正在核对上次的对话…")
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CodexClient(executable: Desktop.locate().cli).resolve(id) }
            DispatchQueue.main.async {
                self.busy = false
                self.refresh()
                switch result {
                case .success(let c): self.activate(c)
                case .failure(let e): self.showPicker(warning: e.localizedDescription)
                }
            }
        }
    }

    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 890, height: 665),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Codex Pencil"
        window.minSize = NSSize(width: 650, height: 370)
        window.acceptsMouseMovedEvents = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        let actions: [(NSButton, Selector)] = [
            (choose, #selector(chooseChat)), (peek, #selector(openChat)),
            (submit, #selector(send)), (pen, #selector(selectTool(_:))),
            (eraser, #selector(selectTool(_:))), (undo, #selector(undoStroke)),
            (up, #selector(scroll(_:))), (down, #selector(scroll(_:))),
            (clear, #selector(newPage)), (recover, #selector(resetPen))
        ]
        for (button, action) in actions {
            button.target = self
            button.action = action
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        for button in [pen, eraser] { button.setButtonType(.pushOnPushOff) }
        pen.state = .on
        submit.bezelColor = .systemBlue
        submit.keyEquivalent = "\r"
        submit.keyEquivalentModifierMask = [.command]
        submit.toolTip = L("Send all inked pages to the shown chat (⌘ Return)", "把所有有笔迹的页面发送到上方对话（⌘ 回车）")
        choose.keyEquivalent = ","
        choose.keyEquivalentModifierMask = [.command]
        recover.keyEquivalent = "\u{1b}"
        recover.toolTip = L("Restore pen input and keep this draft", "保留当前笔迹，恢复笔输入")
        up.setAccessibilityLabel(L("Scroll up", "向上滚动"))
        down.setAccessibilityLabel(L("Scroll down", "向下滚动"))
        board.mouseButtons = [choose, peek, recover]
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        for field in [title, status] {
            field.lineBreakMode = .byTruncatingTail
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let route = NSStackView(views: [choose, title, peek, submit])
        route.distribution = .fill
        let tools = NSStackView(views: [pen, eraser, undo, up, down, clear, recover])
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.stringValue = L("Choose a local chat to start.", "先选择接收手稿的对话。")
        board.wantsLayer = true
        window.contentView = board
        for v in [route, tools, canvas, status] as [NSView] {
            board.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            route.leadingAnchor.constraint(equalTo: board.leadingAnchor, constant: 12),
            route.trailingAnchor.constraint(equalTo: board.trailingAnchor, constant: -12),
            route.topAnchor.constraint(equalTo: board.topAnchor, constant: 6),
            route.heightAnchor.constraint(equalToConstant: 30),
            tools.leadingAnchor.constraint(equalTo: route.leadingAnchor),
            tools.topAnchor.constraint(equalTo: route.bottomAnchor, constant: 3),
            tools.heightAnchor.constraint(equalToConstant: 31),
            canvas.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 4),
            canvas.leadingAnchor.constraint(equalTo: board.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: board.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -4),
            status.leadingAnchor.constraint(equalTo: route.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: route.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: board.bottomAnchor, constant: -5),
            status.heightAnchor.constraint(equalToConstant: 18)
        ])
        canvas.changed = { [weak self] in
            guard let self else { return }
            self.cancelClear()
            self.persist()
            self.refresh()
        }
        canvas.didScroll = canvas.changed
        board.pencilDoubleTapped = { [weak self] in
            guard let self, self.chat != nil, self.canvas.hasInk else { return }
            let start = self.canvas.tool == .pen
            self.setTool(start ? .eraser : .pen, once: start)
        }
        canvas.didFinishErasing = { [weak self] in
            guard let self, self.singleErase else { return }
            self.setTool(.pen)
        }
        board.needsPencilIdentification = { [weak self] unknown in
            guard let self, let _ = self.chat, !self.busy, !self.confirmingClear else { return }
            let hint = L("Lift the Pencil and try again, or press Esc.", "请把 Apple Pencil 抬离屏幕后再落笔，或按 Esc。")
            if unknown { self.status.stringValue = hint }
            else if self.status.stringValue == hint { self.status.stringValue = self.ready }
        }
        refresh()
    }

    @objc func chooseChat() { showPicker(warning: nil) }

    private func showPicker(warning: String?, provider: Provider? = nil) {
        guard !busy, picker == nil else { return }
        board.resetInput()
        cancelClear()
        let p = ChatPicker(root: store.root, provider: provider ?? chat?.provider ?? .codex)
        picker = p
        refresh()
        p.show(on: window, warning: warning) { [weak self] selection in
            guard let self else { return }
            self.picker = nil
            if let selection { self.activate(selection) }
            else if self.chat == nil { self.status.stringValue = L("Choose a chat to begin.", "请选择对话后再开始书写。") }
            self.refresh()
        }
    }

    func activate(_ next: Chat) {
        guard !busy else { return }
        board.resetInput()
        cancelClear()
        do {
            try flush()
            let draft = try store.load(next)
            try store.select(next)
            chat = next
            canvas.restore(draft)
            setTool(.pen)
            watcher?.invalidate()
            watcher = nil
            listening = false
            if next.provider == .claude {
                updateReceiver(force: true)
                watcher = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
                    self?.updateReceiver()
                }
            }
        } catch {
            status.stringValue = L("Can't switch. Check the local draft folder.", "无法切换，请检查本机草稿目录。")
        }
        refresh()
    }

    func updateReceiver(force: Bool = false) {
        guard let target = chat, target.provider == .claude, !busy else { return }
        let active = inbox.waiting(target.id)
        guard force || active != listening else { return }
        listening = active
        if !confirmingClear {
            if canvas.page.isSent {
                status.stringValue = L("The local receiver collected these pages. Check Claude Code for feedback.",
                                       "本机接收器已取走手稿，请到 Claude Code 查看讲评。")
            } else {
                status.stringValue = active ?
                    L("Claude Code is waiting. Tap Send when ready.", "Claude Code 正在等待，写完后点发送。") : connectHint
            }
        }
        refresh()
    }
    @objc private func openChat() {
        guard let chat else { return }
        if chat.provider == .claude {
            updateReceiver(force: true)
            let help = NSAlert()
            help.messageText = "Claude Code  ·  …" + chat.suffix
            help.informativeText = L(
                "In this local Claude Code conversation, run /codex-pencil. Verify the last 8 characters, then tap Send here. The receiver waits up to 8 minutes for one draft. Your ink stays on this Mac until you send it.",
                "在这台 Mac 上的 Claude Code 对话里运行 /codex-pencil。核对会话编号末 8 位，再点发送。每次接收一份手稿，最多等 8 分钟，超时后草稿仍保存在本机。")
            help.beginSheetModal(for: window)
            return
        }
        do {
            try Desktop.locate().open(chat) { [weak self] ok in
                if !ok { self?.status.stringValue = L("Open the chat in Codex.", "请在 Codex 中打开对话。") }
            }
        } catch { status.stringValue = error.localizedDescription }
    }

    func refresh() {
        if !canvas.hasInk && canvas.tool == .eraser { setTool(.pen) }
        let enabled = chat != nil && picker == nil
        board.inputEnabled = enabled
        choose.isEnabled = !busy && picker == nil
        choose.title = chat == nil ? L("Choose chat…", "选择对话…") : L("Switch chat…", "切换对话…")
        peek.isEnabled = enabled && !busy
        let isClaude = chat?.provider == .claude
        peek.title = isClaude ? L("How to connect", "连接方法") : L("Open chat", "打开对话")
        title.stringValue = chat.map { $0.title + "  ·  …" + $0.suffix } ?? L("No chat selected", "尚未选择对话")
        title.toolTip = title.stringValue
        let count = canvas.writtenCount
        let name = chat.map { String($0.title.prefix(14)) } ?? ""
        if busy && chat != nil { submit.title = L("Sending…", "发送中…") }
        else if canvas.page.isSent {
            submit.title = isClaude ? L("Collected", "已接收") : name.count <= 6 ? L("Queued for ", "已排队至 ") + name : L("Queued", "已排队")
        }
        else { submit.title = count > 1 ? L("Send \(count) pages", "发送 \(count) 页") : L("Send", "发送") }
        if enabled && !busy && !canvas.page.isSent && count <= 1 && name.count <= 6 {
            submit.title = L("Send to ", "发送到 ") + name
        }
        if isClaude && !listening && !busy && !canvas.page.isSent {
            submit.title = L("Waiting for chat", "等待接收")
            if !confirmingClear && status.stringValue == ready { status.stringValue = connectHint }
        }
        submit.isEnabled = enabled && !busy && canvas.hasInk && !canvas.page.isSent && (!isClaude || listening)
        pen.isEnabled = enabled
        up.isEnabled = enabled && canvas.canScrollUp
        down.isEnabled = enabled && canvas.canScrollDown
        eraser.isEnabled = enabled && canvas.hasInk
        undo.isEnabled = enabled && !canvas.page.strokes.isEmpty
        clear.isEnabled = !busy && undo.isEnabled
    }

    @objc private func scroll(_ sender: NSButton) {
        canvas.scrollPaper(by: (sender === down ? 1 : -1) * InkRenderer.size.height * 0.8)
    }
    @objc private func resetPen() {
        board.resetInput()
        setTool(.pen)
    }
    @objc private func selectTool(_ sender: NSButton) { setTool(sender === eraser ? .eraser : .pen) }
    private func setTool(_ tool: InkTool, once: Bool = false) {
        cancelClear()
        let erasing = tool == .eraser && canvas.hasInk
        singleErase = once && erasing
        canvas.tool = erasing ? .eraser : .pen
        pen.state = erasing ? .off : .on
        eraser.state = erasing ? .on : .off
        status.stringValue = singleErase ? L("Erase once. Lift to write again.", "橡皮 · 抬笔后自动回笔") :
            erasing ? L("Eraser · tap Pen to write again", "橡皮 · 点击笔恢复书写") : ready
    }
    @objc private func undoStroke() {
        canvas.undoStroke()
        status.stringValue = L("Last stroke undone.", "已撤销上一笔。")
    }
    private func cancelClear() {
        guard confirmingClear else { return }
        confirmingClear = false
        clear.title = L("Clear draft", "清空草稿")
        status.stringValue = ready
    }
    @objc private func newPage() {
        guard clear.isEnabled else { return }
        if !confirmingClear {
            confirmingClear = true
            clear.title = L("Clear all?", "确认清空")
            status.stringValue = L("Tap again to clear all pages in this draft.", "再点一次清空当前对话的全部草稿页。")
            return
        }
        setTool(.pen)
        canvas.newPage()
        do { try flush() } catch { status.stringValue = error.localizedDescription }
    }

    private func persist() {
        guard let target = chat else { return }
        saveJob?.cancel()
        let page = canvas.page, store = self.store
        let job = DispatchWorkItem { [weak self] in
            do { try store.save(page, for: target) }
            catch {
                DispatchQueue.main.async {
                    if self?.chat?.destination == target.destination {
                        self?.status.stringValue = L("Draft could not be saved. Keep this window open.", "草稿无法保存，请保持窗口打开。")
                    }
                }
            }
        }
        saveJob = job
        writer.asyncAfter(deadline: .now() + .milliseconds(180), execute: job)
    }
    func flush() throws {
        guard let target = chat else { return }
        saveJob?.cancel()
        saveJob = nil
        let page = canvas.page
        try writer.sync { try store.save(page, for: target) }
    }

    @objc func send() {
        board.cancelContact()
        guard submit.isEnabled, let target = chat, !busy, picker == nil else { return }
        cancelClear()
        if target.provider == .claude && !inbox.waiting(target.id) { updateReceiver(force: true); return }
        let local = inbox
        let pages = canvas.writtenImages
        guard !pages.isEmpty else { return }
        let revision = canvas.page.revision
        do { try flush() } catch { status.stringValue = error.localizedDescription; return }
        busy = true
        refresh()
        status.stringValue = L("Sending the current ink. You can keep writing.", "正在发送现有笔迹，可以继续写。")
        DispatchQueue.global(qos: .userInitiated).async {
            let sent = Result { () throws -> Desktop? in
                let images = try pages.map { image -> Data in
                    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                        throw ChatDeliveryError(L("Could not render ink.", "无法生成手写图片。"))
                    }
                    return png
                }
                if target.provider == .claude {
                    try local.send(images, to: target, revision: revision)
                    return nil
                }
                let desktop = try Desktop.locate()
                try CodexClient(executable: desktop.cli).enqueue(images, to: target, revision: revision)
                return desktop
            }
            DispatchQueue.main.async {
                self.busy = false
                switch sent {
                case .success(let desktop):
                    let current = self.canvas.markSubmitted(revision: revision)
                    if current { self.persist() }
                    guard let desktop else {
                        self.listening = false
                        self.status.stringValue = current ?
                            L("Local receiver confirmed. Check Claude Code for the reply.", "本机已接收手稿。请到 Claude Code 查看回复。") :
                            L("Previous draft collected. Run /codex-pencil for the new ink.", "已接收上一份手稿。新笔迹需再运行 /codex-pencil。")
                        self.status.toolTip = self.status.stringValue
                        self.refresh()
                        return
                    }
                    self.status.stringValue = current ?
                        L("Queued. Open the chat to see the response.", "已加入对话队列，请在 Codex 查看回复。") :
                        L("Previous ink queued. New changes have not been sent.", "上一版已排队，新笔迹尚未发送。")
                    desktop.open(target, wake: true) { ok in
                        if !ok && self.chat?.destination == target.destination && self.canvas.page.revision == revision {
                            self.status.stringValue = L("Queued. Open the chat in Codex.", "已排队，请手动打开对应对话。")
                        }
                    }
                case .failure(let e): self.status.stringValue = e.localizedDescription
                }
                self.status.toolTip = self.status.stringValue
                self.refresh()
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { canvas.refreshPenCursor() }
    func windowDidResignKey(_ notification: Notification) { board.resetInput(); cancelClear() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if busy { sender.miniaturize(nil); return false }
        do { try flush(); return true }
        catch { status.stringValue = error.localizedDescription; return false }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !busy else { return .terminateCancel }
        board.cancelContact()
        do { try flush(); return .terminateNow }
        catch {
            let alert = NSAlert(error: error)
            alert.addButton(withTitle: L("Keep open", "保持打开"))
            alert.addButton(withTitle: L("Quit without saving", "不保存并退出"))
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
