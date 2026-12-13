import AppKit

signal(SIGPIPE, SIG_IGN)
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
