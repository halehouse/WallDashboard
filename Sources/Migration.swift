import Foundation
import CoreLocation

/// Imports settings from the old bash + Chrome version in ~/WallDashboard and turns that version off.
enum Migration {
    static let oldDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("WallDashboard", isDirectory: true)
    static let agentLabel = "local.walldashboard"
    static var agentPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    static var oldVersionPresent: Bool {
        FileManager.default.fileExists(atPath: oldDir.appendingPathComponent("config.sh").path)
            || FileManager.default.fileExists(atPath: agentPlist.path)
    }

    /// KEY=value pairs from a shell file (quotes and trailing comments removed), plus the CALENDARS=( ... ) list.
    static func parseShell(_ text: String) -> (values: [String: String], calendars: [String]) {
        var values: [String: String] = [:]
        var calendars: [String] = []
        var inArray = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty { continue }
            if inArray || line.hasPrefix("CALENDARS=(") {
                let rest = line.hasPrefix("CALENDARS=(") ? String(line.dropFirst(11)) : line
                calendars += quoted(in: rest)
                let outsideQuotes = rest.replacingOccurrences(of: #"'[^']*'|"[^"]*""#, with: "", options: .regularExpression)
                inArray = !outsideQuotes.contains(")")
                continue
            }
            guard let eq = line.firstIndex(of: "="), line[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
            let key = String(line[..<eq])
            var value = String(line[line.index(after: eq)...])
            if let q = value.first, q == "'" || q == "\"", let end = value.dropFirst().firstIndex(of: q) {
                value = String(value[value.index(after: value.startIndex)..<end])
            } else if let hash = value.range(of: " #") {
                value = String(value[..<hash.lowerBound])
            }
            values[key] = value.trimmingCharacters(in: .whitespaces)
        }
        return (values, calendars.filter { !$0.isEmpty && !$0.hasPrefix("PASTE_") })
    }

    private static func quoted(in s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"'([^']*)'|"([^"]*)""#)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            for i in 1...2 { if let r = Range(m.range(at: i), in: s) { return String(s[r]) } }
            return nil
        }
    }

    /// Copies what it can into `s`. Returns a short list of what was imported.
    static func importSettings(into s: inout AppSettings) -> [String] {
        var notes: [String] = []
        if let text = try? String(contentsOf: oldDir.appendingPathComponent("config.sh"), encoding: .utf8) {
            let (v, cals) = parseShell(text)
            if let n = v["LAUNCH_AFTER_MIN"].flatMap(Int.init) { s.launchAfterMin = n }
            if let n = v["OFF_AFTER_HOURS"].flatMap(Int.init) { s.offAfterHours = n }
            if let a = v["LAT"].flatMap(Double.init), let b = v["LON"].flatMap(Double.init) {
                s.latitude = a; s.longitude = b; s.locationName = String(format: "%.3f, %.3f", a, b)
            }
            if let a = v["NIGHT_START"].flatMap(Int.init), let b = v["NIGHT_END"].flatMap(Int.init) {
                s.nightStart = a; s.nightEnd = b; s.nightDimming = a != b
            }
            if let n = v["REFRESH_MIN"].flatMap(Int.init), n > 0 { s.refreshMin = n }
            s.icalURLs = cals
            notes.append("settings (show after \(s.launchAfterMin) min, display off after \(s.offAfterHours) h, night \(s.nightStart)–\(s.nightEnd))")
            if !cals.isEmpty { notes.append("\(cals.count) calendar link\(cals.count == 1 ? "" : "s")") }
        }
        if let text = try? String(contentsOf: oldDir.appendingPathComponent("google/feed.conf"), encoding: .utf8) {
            let (v, _) = parseShell(text)
            if let u = v["GOOGLE_FEED_URL"], !u.isEmpty, let k = v["GOOGLE_FEED_KEY"] {
                s.googleFeedURL = u; s.googleFeedKey = k
                notes.append("Google Calendar connection")
            }
        }
        let wall = oldDir.appendingPathComponent("data/wallpaper.jpg")
        if FileManager.default.fileExists(atPath: wall.path), Wallpaper.importPicture(wall) {
            s.background = .picture
            s.pictureName = "the picture from the old version"
            notes.append("background picture")
        }
        return notes
    }

    /// Looks up a readable name for imported coordinates (no permission needed).
    static func nameLocation(lat: Double, lon: Double, done: @escaping (String) -> Void) {
        CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)) { marks, _ in
            guard let m = marks?.first, let city = m.locality else { return }
            let name = [city, m.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            DispatchQueue.main.async { done(name) }
        }
    }

    /// Stops the launchd watcher, removes its plist and closes the Chrome kiosk window.
    static func stopOldVersion() {
        run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(agentLabel)"])
        if FileManager.default.fileExists(atPath: agentPlist.path) {
            do { try FileManager.default.removeItem(at: agentPlist) }
            catch { wlog("could not remove \(agentPlist.path): \(error.localizedDescription)") }
        }
        run("/usr/bin/pkill", ["-f", "--", oldDir.appendingPathComponent("wall-dashboard.sh").path])
        run("/usr/bin/pkill", ["-f", "--", "--user-data-dir=\(oldDir.appendingPathComponent(".chrome-profile").path)"])
        wlog("old Chrome/launchd version turned off")
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }
}
