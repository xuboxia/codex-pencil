import AppKit

signal(SIGPIPE, SIG_IGN)
umask(0o077)
let args = CommandLine.arguments
if args.count >= 2 && ["--receive","--finish"].contains(args[1]) {
    guard args.count == (args[1] == "--receive" ? 3 : 4),
          let session = UUID(uuidString: args[2]) else {
        print("Use an expanded Claude Code session UUID in the current local chat.")
        exit(2)
    }
    let handoff = ClaudeHandoff(root: BoardStore.shared.root)
    do {
        if args[1] == "--receive" {
            if let result = try handoff.receive(session) {
                var json = try JSONEncoder().encode(result)
                json.append(10)
                FileHandle.standardOutput.write(json)
            } else {
                print(#"{"status":"timeout","files":[]}"#)
            }
        } else {
            guard let id = UUID(uuidString: args[3]) else { exit(2) }
            try handoff.finish(session, receipt: id)
            print(#"{"status":"cleaned"}"#)
        }
    } catch {
        print((error as? ChatDeliveryError)?.message ?? "Claude Code handoff unavailable. Check the local folder.")
        exit(1)
    }
    exit(0)
}
if CommandLine.arguments.contains("--doctor") {
    do {
        let desktop = try Desktop.locate()
        let client = try CodexClient(executable: desktop.cli)
        let list = try client.list()
        if let chat = list.items.first { _ = try client.resolve(chat.id) }
        print(list.items.isEmpty ? "Connected. Create a local Codex chat and send it a prompt first." :
              "Connected. Chat listing and exact ID lookup work. No handwriting sent.")
        exit(0)
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menu = NSMenu()
let applicationMenu = NSMenu()
let mainItem = NSMenuItem()
mainItem.submenu = applicationMenu
menu.addItem(mainItem)
applicationMenu.addItem(withTitle: L("Quit Codex Pencil", "退出 Codex Pencil"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let edit = NSMenu(title: L("Edit", "编辑"))
let item = NSMenuItem(title: edit.title, action: nil, keyEquivalent: "")
item.submenu = edit
menu.addItem(item)
for (name, action, key) in [(L("Cut", "剪切"), "cut:", "x"), (L("Copy", "复制"), "copy:", "c"),
                            (L("Paste", "粘贴"), "paste:", "v"), (L("Select All", "全选"), "selectAll:", "a")] {
    edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
}
app.mainMenu = menu
let panel = Panel()
app.delegate = panel
app.run()
