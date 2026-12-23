import AppKit

/// Checks GitHub Releases for a newer version. Nothing is installed automatically:
/// the person is shown what's new and a button that downloads the zip.
final class Updater {
    static let repo = "halehouse/WallDashboard"

    struct Release { let version: String; let notes: String; let page: URL; let download: URL? }

    /// Set when a check finds a newer version (shown in the menu).
    private(set) var available: Release?
    private var lastCheck = Date.distantPast
    var onFound: (() -> Void)?

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// "1.10.0" > "1.9.2"
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Quiet daily check; only updates the menu.
    func checkInBackground() {
        guard Date().timeIntervalSince(lastCheck) > 24 * 3600 else { return }
        lastCheck = Date()
        fetch { [weak self] result in
            guard let self, case .success(let r) = result, let r, Self.isNewer(r.version, than: Self.currentVersion) else { return }
            if self.available?.version != r.version { wlog("update available: \(r.version)") }
            self.available = r
            self.onFound?()
        }
    }

    /// From the menu: always says something.
    func checkNow() {
        lastCheck = Date()
        fetch { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let e):
                self.alert("Couldn't check for updates", e.localizedDescription)
            case .success(let r):
                if let r, Self.isNewer(r.version, than: Self.currentVersion) {
                    self.available = r
                    self.onFound?()
                    self.offer(r)
                } else {
                    self.available = nil
                    self.onFound?()
                    self.alert("Wall Dashboard is up to date", "You have version \(Self.currentVersion), the newest one.")
                }
            }
        }
    }

    func offer(_ r: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Wall Dashboard \(r.version) is available"
        let notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        a.informativeText = "You have \(Self.currentVersion).\n\n"
            + (notes.isEmpty ? "" : notes + "\n\n")
            + "To update: download it, quit Wall Dashboard (TV icon > Quit), drag the new app into Applications "
            + "and click Replace. Your settings and layout are kept.\n\n"
            + "The first time you open the new version, macOS may ask again: System Settings > Privacy & Security > Open Anyway."
        a.addButton(withTitle: "Download")
        a.addButton(withTitle: "Later")
        if a.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(r.download ?? r.page)
        }
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// Latest published release, or nil when there are none yet.
    private func fetch(_ done: @escaping (Result<Release?, Error>) -> Void) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("WallDashboard/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let result: Result<Release?, Error>
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let err {
                result = .failure(err)
            } else if code == 404 {
                result = .success(nil)
            } else if code != 200 {
                result = .failure(NSError(domain: "Updater", code: code,
                                          userInfo: [NSLocalizedDescriptionKey: "GitHub answered with error \(code). Try again later."]))
            } else if let data,
                      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = j["tag_name"] as? String,
                      let page = (j["html_url"] as? String).flatMap(URL.init(string:)) {
                let assets = j["assets"] as? [[String: Any]] ?? []
                let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
                let dl = (zip?["browser_download_url"] as? String).flatMap(URL.init(string:))
                result = .success(Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                                          notes: j["body"] as? String ?? "", page: page, download: dl))
            } else {
                result = .failure(NSError(domain: "Updater", code: 0,
                                          userInfo: [NSLocalizedDescriptionKey: "GitHub's answer wasn't understood."]))
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}
