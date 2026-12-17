import AppKit
import Darwin

signal(SIGPIPE, SIG_IGN)
let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
typealias Object = [String: Any]

func check(_ b: @autoclosure () -> Bool, _ label: String) {
    if !b() { fatalError("FAILED: " + label) }
    print("ok · " + label)
}
func mustFail(_ label: String, _ f: () throws -> Void) {
    do { try f(); fatalError("Expected failure: " + label) }
    catch { print("ok · " + label) }
}

// The test executable is its own stdio peer. No desktop service, user files,
// network, model invocation, or real Codex chat is needed.
if CommandLine.arguments.dropFirst().first == "app-server" {
    let a = env["TEST_A"]!
    let b = env["TEST_B"]!
    let mode = env["TEST_MODE"]!
    let path = URL(fileURLWithPath: env["TEST_RECORD"]!)
    func emit(_ obj: Object) {
        var bytes = try! JSONSerialization.data(withJSONObject: obj)
        bytes.append(10)
        FileHandle.standardOutput.write(bytes)
    }
    while let line = readLine() {
        let obj = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! Object
        let params = obj["params"] as! Object
        let method = obj["method"] as! String
        let number = obj["id"] as? Int ?? -1
        var res = Object()
        switch method {
        case "initialize":
            if mode == "broken" { exit(0) }
            emit(["method": "test", "params": ["data": String(repeating: "x", count: 130000)]])
        case "initialized": continue
        case "thread/list":
            precondition(params["currentAccountOnly"] as? Bool == true && params["archived"] as? Bool == false)
            let items: [Object] = [
                ["id": a, "name": "Practice"], ["id": b, "name": "Practice"],
                ["id": UUID().uuidString, "name": "Child", "parentThreadId": a],
                ["id": UUID().uuidString, "canAcceptDirectInput": false],
                ["id": "not a uuid"]
            ]
            if let ids = params["includedThreadIds"] as? [String] {
                if mode == "missing" { res = ["data": []] }
                else if mode == "different" { res = ["data": [items[1]]] }
                else { res = ["data": items.filter { ids.contains($0["id"] as! String) }] }
            } else if params["cursor"] as? String == "next" {
                res = ["data": [items[1]]]
            } else if let s = params["searchTerm"] as? String {
                res = ["data": s == "Practice" ? items : []]
            } else { res = ["data": items, "nextCursor": "next"] }
        case "thread/queue/add":
            try! Data("called".utf8).write(to: path)
            precondition(params["threadId"] as? String == a)
            let input = params["input"] as! [[String: String]]
            precondition(input.count == 3 && input[0]["type"] == "text")
            precondition(input[1]["url"]!.hasPrefix("data:image/png;base64,"))
            var item = params
            item["id"] = "test-receipt"
            if mode == "bad" { item["input"] = [input[0]] }
            if mode == "mismatch" { item["clientUserMessageId"] = UUID().uuidString }
            if mode == "fail" { emit(["id": number, "error": ["message": "unavailable"]]); continue }
            res = ["queuedSubmission": item]
        default: fatalError("Unexpected RPC " + method)
        }
        emit(["id": number, "result": res])
    }
    exit(0)
}

if CommandLine.arguments[1] == "--test-receiver" {
    let testRoot = URL(fileURLWithPath: CommandLine.arguments[2])
    let inbox = ClaudeHandoff(root: testRoot)
    if let delivery = try inbox.receive(UUID(uuidString: CommandLine.arguments[3])!, timeout: 12) {
        try JSONEncoder().encode(delivery).write(to: URL(fileURLWithPath: CommandLine.arguments[4]))
        exit(0)
    }
    exit(2)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Test Drafts")
let record = root.deletingLastPathComponent().appendingPathComponent("calls")
let idA = UUID(), idB = UUID()
let a = Chat(["id": idA.uuidString, "name": "Practice"])!
let b = Chat(["id": idB.uuidString, "name": "Practice"])!
setenv("TEST_A", a.key, 1)
setenv("TEST_B", b.key, 1)
setenv("TEST_RECORD", record.path, 1)
func peer(_ mode: String) throws -> CodexClient {
    setenv("TEST_MODE", mode, 1)
    return try CodexClient(executable: URL(fileURLWithPath: CommandLine.arguments[0]))
}
let store = BoardStore(root: root)
check(store.selected == nil, "no built-in destination")
check(Chat.parseID(" codex://threads/" + a.key + " ") == idA, "local deep link")
check(Chat.parseID("https://example.org/" + a.key) == nil, "ignore unrelated URLs")
let revision = UUID()
check(a.submissionID(revision: revision) == a.submissionID(revision: revision), "stable retry ID")
check(a.submissionID(revision: revision) != b.submissionID(revision: revision), "same title, distinct routes")
let listed = try peer("ok").list()
check(listed.items.map(\.id) == [idA, idB] && listed.next == "next", "filters and pagination")
let found = try peer("ok").list(search: "Practice")
check(found.items.count == 2, "title search")
let more = try peer("ok").list(cursor: "next")
check(more.items.first?.id == idB, "cursor forwarded")
let resolved = try peer("ok").resolve(idB)
check(resolved.id == idB, "exact destination")
let sample = [Data(repeating: 0x21, count: 460000), Data("page 2".utf8)]
for mode in ["missing", "different", "broken"] {
    mustFail("fails closed on " + mode) { try peer(mode).enqueue(sample, to: a, revision: revision) }
}
mustFail("no blank submission") { try peer("ok").enqueue([], to: a, revision: revision) }
check(!fm.fileExists(atPath: record.path), "no upload when destination check fails")
try peer("ok").enqueue(sample, to: a, revision: revision)
check(fm.fileExists(atPath: record.path), "large upload and intact receipt")
for mode in ["bad", "mismatch", "fail"] {
    mustFail("rejects receipt " + mode) { try peer(mode).enqueue(sample, to: a, revision: revision) }
}

let ink = Stroke(tool: .pen, points: [CGPoint(x: 25,y: 25),CGPoint(x: 75,y: 25)])
let erase = Stroke(tool: .eraser, points: ink.points)
let page = Page(strokes: [ink])
try store.save(page, for: idA)
try store.select(idA)
let reloaded = try store.load(idA)
check(store.selected == idA && reloaded.revision == page.revision, "restore draft and choice")
let attrs = try fm.attributesOfItem(atPath: store.draft(idA).path)
check((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "draft is owner-only")
let bitmap = ScrollingPaper()
bitmap.rebuild(from: Page(strokes: [ink, erase]))
check(!bitmap.hasInk && bitmap.writtenImages.isEmpty, "erasing all ink disables sending")
let lower = Stroke(tool: .pen, points: [CGPoint(x: 25,y: 1380)])
bitmap.rebuild(from: Page(strokes: [ink, lower]))
check(bitmap.writtenCount == 2 && bitmap.writtenImages.count == 2, "omit empty sheet between inked sheets")
let png = NSBitmapImageRep(cgImage: bitmap.writtenImages[0]).representation(using: .png, properties: [:])
check(png != nil && png!.starts(with: [137,80,78,71]), "PNG export")

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
if env["TEST_CAPTURE_PICKER"] != nil { app.appearance = NSAppearance(named: .aqua) }
let panel = Panel(store: store)
panel.buildWindow()
panel.window.contentView!.layoutSubtreeIfNeeded()
check(!panel.submit.isEnabled && !panel.board.inputEnabled, "no implicit destination")
panel.activate(a)
check(panel.submit.isEnabled && panel.canvas.hasInk, "restored page is sendable")
panel.board.pencilDoubleTapped()
check(panel.canvas.tool == .eraser, "double tap switches to eraser")
panel.canvas.didFinishErasing()
check(panel.canvas.tool == .pen, "lift returns to pen")
panel.activate(b)
check(!panel.canvas.hasInk && !panel.submit.isEnabled && store.selected == idB, "switch has isolated draft")
panel.activate(a)
check(panel.canvas.page.revision == page.revision && panel.canvas.hasInk, "original chat retained ink")
let retained = panel.canvas.markSubmitted(revision: UUID())
check(!retained && !panel.canvas.page.isSent, "late receipt cannot mark newer ink")
_ = panel.canvas.markSubmitted(revision: page.revision)
panel.refresh()
check(!panel.submit.isEnabled && panel.canvas.page.isSent, "disable repeat submit")
try panel.flush()
let sent = try store.load(idA)
check(sent.isSent, "persist sent revision")
try Data("broken".utf8).write(to: store.draft(idB))
panel.activate(b)
check(panel.chat?.id == idA && store.selected == idA, "failed draft load preserves prior route")
let picker = ChatPicker()
picker.sheet.contentView!.layoutSubtreeIfNeeded()
check(picker.sheet.contentView!.bounds.width > 500, "picker layout")

let inbox = ClaudeHandoff(root: root)
let claudeA = Chat(claude: idA)
let claudeB = Chat(claude: idB)
check(claudeA.destination != a.destination && claudeA.submissionID(revision: revision) != a.submissionID(revision: revision), "separate provider identity")
let blankClaude = try store.load(claudeA)
check(blankClaude.strokes.isEmpty, "same UUID cannot share ink across apps")
panel.activate(claudeA)
check(store.selected == nil && store.selectedClaude == idA, "restore Claude selection independently")
check(!panel.submit.isEnabled && !panel.canvas.hasInk, "receiver required")
try store.save(page, for: claudeA)
let legacy = try store.load(a)
check(legacy.isSent, "preserve original sent revision")
mustFail("do not route Claude chat through Codex") { try peer("ok").enqueue(sample,to:claudeA,revision:revision) }
let images = try bitmap.writtenImages.map { image -> Data in
    guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw ChatDeliveryError("No PNG") }
    return bytes
}
mustFail("inactive receiver") { try inbox.send(images,to:claudeA,revision:revision) }
mustFail("avoid cross-provider delivery to Claude") { try inbox.send(images,to:a,revision:revision) }
let timedOut = try inbox.receive(idA,timeout:0.03)
check(timedOut == nil && inbox.list().isEmpty, "expired connection omitted")
func receiver(_ c: Chat) throws -> (Process, URL) {
    let p = Process()
    let path = root.appendingPathComponent(UUID().uuidString)
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    p.arguments = ["--test-receiver",root.path,c.key,path.path]
    try p.run()
    for _ in 0..<100 {
        if inbox.waiting(c.id) { break }
        Thread.sleep(forTimeInterval: 0.03)
    }
    check(inbox.waiting(c.id), "new receiver appears")
    return (p,path)
}
let (second,unused) = try receiver(claudeB)
let (first,delivered) = try receiver(claudeA)
check(inbox.list().count == 2 && inbox.list(search:claudeA.suffix).map(\.id) == [idA], "choose exact session by suffix")
mustFail("one receiver per session") { _ = try inbox.receive(idA, timeout:0.03) }
mustFail("no empty handoff") { try inbox.send([],to:claudeA,revision:revision) }
mustFail("no arbitrary file payloads") { try inbox.send(sample,to:claudeA,revision:revision) }
let claudePicker = ChatPicker(root:root, provider:.claude)
claudePicker.show(on:panel.window){ _ in }
claudePicker.sheet.contentView!.layoutSubtreeIfNeeded()
check(claudePicker.sheet.contentView!.bounds.height > 400, "Claude picker layout")
if let capture = env["TEST_CAPTURE_PICKER"] {
    let view = claudePicker.sheet.contentView!
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    let opts = descendants(view)
    if let table = opts.first(where: { $0 is NSTableView }) as? NSTableView {
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }
    claudePicker.sheet.appearance = NSAppearance(named:.aqua)
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.white.cgColor
    view.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fatalError("No test image") }
    view.cacheDisplay(in:view.bounds,to:rep)
    try rep.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:capture))
}
panel.window.endSheet(claudePicker.sheet)
let liveDraft = Page(strokes: [ink, lower])
panel.canvas.restore(liveDraft)
panel.updateReceiver(force:true)
check(panel.submit.isEnabled, "live receiver enables explicit send")
precondition(panel.chat?.provider == .claude)
panel.send()
for _ in 0..<160 {
    if panel.canvas.page.isSent { break }
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
first.waitUntilExit()
check(panel.canvas.page.isSent && !panel.submit.isEnabled, "board receives Claude confirmation")
try panel.flush()
check(first.terminationStatus == 0, "receipt came from separate process")
let data = try JSONDecoder().decode(ClaudeHandoff.Delivery.self,from: Data(contentsOf:delivered))
let readback = try data.files.map { try Data(contentsOf:URL(fileURLWithPath:$0)) }
check(data.status == "received" && readback == images && images.count == 2, "exact multi-page PNG handoff")
let permissions = try fm.attributesOfItem(atPath: data.files.first!)
check((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o600, "handoff images private")
check(!fm.fileExists(atPath: unused.path) && inbox.waiting(idB) && !inbox.waiting(idA), "other session untouched")
mustFail("one-shot receive prevents duplicate") { try inbox.send(images,to:claudeA,revision:revision) }
mustFail("cannot clean another chat") { try inbox.finish(idB,receipt:data.receipt) }
try inbox.finish(idA, receipt: data.receipt)
check(data.files.allSatisfy { !fm.fileExists(atPath:$0) }, "remove confirmed transfer only")
let privatePage = try store.load(claudeA)
check(privatePage.revision == liveDraft.revision && privatePage.isSent, "cleanup retains the original draft")
second.terminate()
second.waitUntilExit()
check(!inbox.waiting(idB) && inbox.list().isEmpty, "dead receiver lock is not a session")
panel.canvas.restore(page)
panel.updateReceiver(force:true)
check(!panel.submit.isEnabled && panel.canvas.hasInk, "inactive chat keeps the page without sending")
print("All local checks passed.")
