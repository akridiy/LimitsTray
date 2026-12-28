import Foundation

public final class Settings: Codable {
    public var hideEmpty: Bool
    public var resetNews: Bool
    public var hidden: Set<String>

    public init(hideEmpty: Bool = true, resetNews: Bool = false, hidden: Set<String> = []) {
        self.hideEmpty = hideEmpty
        self.resetNews = resetNews
        self.hidden = hidden
    }

    public func shouldShow(_ row: Limit) -> Bool {
        if hidden.contains(row.name) { return false }
        return !hideEmpty || row.left != nil || row.reset != nil
    }

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("LimitsTray", isDirectory: true)
    }

    public static var defaultFileURL: URL {
        appSupportDirectory.appendingPathComponent("settings.json")
    }

    public static func load(from url: URL = defaultFileURL) -> Settings {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Settings()
        }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            return Settings()
        }
    }

    @discardableResult
    public func save(to url: URL = defaultFileURL) -> Bool {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(self)
            let tmp = url.appendingPathExtension("tmp")
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: url)
            }
            return true
        } catch {
            return false
        }
    }
}
