import Foundation

/// Where the app keeps its files. Set WALLDASH_HOME to use a different folder (handy for testing).
enum Paths {
    static let support: URL = {
        let fm = FileManager.default
        let url: URL
        if let h = ProcessInfo.processInfo.environment["WALLDASH_HOME"], !h.isEmpty {
            url = URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("WallDashboard", isDirectory: true)
        }
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static var settings: URL { support.appendingPathComponent("settings.json") }
    static var cache: URL { support.appendingPathComponent("cache.json") }
    static var logFile: URL { support.appendingPathComponent("wall-dashboard.log") }
    static var wallpaperDir: URL {
        let u = support.appendingPathComponent("wallpaper", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

private let logQueue = DispatchQueue(label: "walldashboard.log")
private let logDateFormat: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
}()

/// Appends a line to wall-dashboard.log (kept under ~1 MB).
func wlog(_ message: String) {
    let line = "\(logDateFormat.string(from: Date())) \(message)\n"
    logQueue.async {
        let url = Paths.logFile
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
            try? fm.removeItem(at: url.deletingPathExtension().appendingPathExtension("old.log"))
            try? fm.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("old.log"))
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// One widget on the 48x28 layout grid.
struct WidgetFrame: Codable, Equatable {
    var id: String?
    var type: String
    var x: Int
    var y: Int
    var w: Int
    var h: Int

    /// Same place and size (ignores id).
    func sameSpot(_ o: WidgetFrame) -> Bool { type == o.type && x == o.x && y == o.y && w == o.w && h == o.h }
}

/// Layout presets, read from web/layouts.js (shared with the page).
struct LayoutPreset: Identifiable {
    let id: String
    let name: String
    let widgets: [WidgetFrame]

    static let all: [LayoutPreset] = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("web/layouts.js"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: [String: Any]]
        else { return [] }
        let order = ["current", "calendar", "bigclock"]
        return obj.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }.compactMap { key in
            guard let p = obj[key], let name = p["name"] as? String, let ws = p["widgets"],
                  let d = try? JSONSerialization.data(withJSONObject: ws),
                  let frames = try? JSONDecoder().decode([WidgetFrame].self, from: d) else { return nil }
            return LayoutPreset(id: key, name: name, widgets: frames)
        }
    }()

    /// Which preset a layout matches, if any.
    static func matching(_ layout: [WidgetFrame]?) -> String? {
        guard let layout else { return "current" }
        return all.first { p in p.widgets.count == layout.count && zip(p.widgets, layout).allSatisfy { $0.sameSpot($1) } }?.id
            ?? all.first { p in p.widgets.count == layout.count && p.widgets.allSatisfy { w in layout.contains { $0.sameSpot(w) } } }?.id
    }
}

struct AppSettings: Codable, Equatable {
    enum Background: String, Codable, CaseIterable { case desktop, picture, none }

    var launchAfterMin = 10
    var offAfterHours = 24
    var display = "main"                 // "main", "all", or a display's name
    var locationName = "St. Louis, Missouri"
    var latitude = 38.6270
    var longitude = -90.1994
    var fahrenheit = true
    var use24h = false
    var nightDimming = true
    var nightStart = 23
    var nightEnd = 6
    var background = Background.desktop
    var pictureName = ""                 // name of the picked picture, for display in Settings
    var googleFeedURL = ""
    var googleFeedKey = ""
    var icalURLs: [String] = []
    var refreshMin = 10
    var oldVersionHandled = false        // the bash/Chrome version was imported or dismissed
    var layout: [WidgetFrame]? = nil     // nil = the "Current" preset
    var stockSymbols: [String] = ["^GSPC", "^DJI", "^IXIC", "AAPL"]
    var stocksShowPercent = true         // change pill: percent (true) or points

    var teslaRange = "estimated"            // range on the Tesla widget: hide, estimated (recent driving), rated (EPA)
    var usesCars: Bool { (layout ?? []).contains { $0.type == "cars" } }
    var usesStocks: Bool { (layout ?? []).contains { $0.type == "stocks" } && !stockSymbols.isEmpty }

    var hasCalendar: Bool { !googleFeedURL.isEmpty || !icalURLs.isEmpty }

    /// Loads settings; keys missing from the file get their defaults. nil if there is no file yet.
    static func load() -> AppSettings? {
        guard let data = try? Data(contentsOf: Paths.settings),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaults = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings())) as? [String: Any]
        else { return nil }
        let merged = defaults.merging(saved) { _, new in new }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged),
              let s = try? JSONDecoder().decode(AppSettings.self, from: mergedData) else {
            wlog("settings.json could not be read; using defaults")
            return AppSettings()
        }
        return s
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try enc.encode(self).write(to: Paths.settings, options: .atomic) }
        catch { wlog("could not save settings: \(error.localizedDescription)") }
    }
}

final class SettingsStore: ObservableObject {
    let isFirstRun: Bool
    /// Called on the main thread after any change, with the old and new values.
    var onChange: ((AppSettings, AppSettings) -> Void)?

    @Published var s: AppSettings {
        didSet {
            guard s != oldValue else { return }
            s.save()
            onChange?(oldValue, s)
        }
    }

    init() {
        if let loaded = AppSettings.load() { s = loaded; isFirstRun = false }
        else { s = AppSettings(); isFirstRun = true }
    }
}
