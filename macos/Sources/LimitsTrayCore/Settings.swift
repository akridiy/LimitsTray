import Foundation

public final class Settings: Codable {
    public var hideEmpty: Bool
    public var resetNews: Bool
    public var showForecast: Bool
    public var theme: String
    public var hidden: Set<String>

    public init(hideEmpty: Bool = true, resetNews: Bool = false, showForecast: Bool = true, theme: String = "dark", hidden: Set<String> = []) {
        self.hideEmpty = hideEmpty
        self.resetNews = resetNews
        self.showForecast = showForecast
        self.theme = theme
        self.hidden = hidden
    }

    enum CodingKeys: String, CodingKey {
        case hideEmpty, resetNews, showForecast, theme, hidden
    }

    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hideEmpty = try container.decodeIfPresent(Bool.self, forKey: .hideEmpty) ?? true
        self.resetNews = try container.decodeIfPresent(Bool.self, forKey: .resetNews) ?? false
        self.showForecast = try container.decodeIfPresent(Bool.self, forKey: .showForecast) ?? true
        self.theme = try container.decodeIfPresent(String.self, forKey: .theme) ?? "dark"
        self.hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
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
