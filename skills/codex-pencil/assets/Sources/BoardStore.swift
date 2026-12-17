import Foundation

func L(_ en: String, _ zh: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("zh") ? zh : en
}

/// A different page per destination. A chat switch never reuses another chat's ink.
struct BoardStore {
    let root: URL

    static let shared = BoardStore(root: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Codex Pencil", isDirectory: true))

    private var selection: URL { root.appendingPathComponent("selected-chat") }

    func draft(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json")
    }

    private func draft(_ chat: Chat) -> URL {
        if chat.provider == .codex { return draft(chat.id) }
        return root.appendingPathComponent("claude-" + chat.key + ".json")
    }

    var selectedClaude: UUID? {
        guard let s = try? String(contentsOf: selection, encoding: .utf8), s.hasPrefix("claude:") else { return nil }
        return UUID(uuidString: String(s.dropFirst(7)))
    }
    func select(_ chat: Chat) throws {
        try save(Data(chat.destination.utf8), to: selection)
    }
    func save(_ page: Page, for chat: Chat) throws {
        try save(JSONEncoder().encode(page), to: draft(chat))
    }
    func load(_ chat: Chat) throws -> Page {
        let url = draft(chat)
        guard FileManager.default.fileExists(atPath: url.path) else { return Page() }
        return try JSONDecoder().decode(Page.self, from: Data(contentsOf: url))
    }

    var selected: UUID? {
        guard let s = try? String(contentsOf: selection, encoding: .utf8) else { return nil }
        return UUID(uuidString: s)
    }

    private func save(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func select(_ id: UUID) throws {
        try save(Data(id.uuidString.lowercased().utf8), to: selection)
    }

    func save(_ page: Page, for id: UUID) throws {
        try save(JSONEncoder().encode(page), to: draft(id))
    }

    func load(_ id: UUID) throws -> Page {
        let url = draft(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return Page() }
        return try JSONDecoder().decode(Page.self, from: Data(contentsOf: url))
    }
}
