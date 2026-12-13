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
print("All local checks passed.")
