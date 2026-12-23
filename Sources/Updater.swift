import AppKit
import CryptoKit

/// Checks GitHub Releases for a newer version and installs it in place.
///
/// Safety: every release zip is signed on the developer's Mac (tools/release-sign.swift) and the app refuses
/// any update whose signature doesn't match the public key below. Someone who got into the GitHub account
/// could publish a release, but not one this app will install.
///
/// The app downloads the zip itself, so macOS doesn't flag it as downloaded from the internet and
/// there's no "Open Anyway" step.
final class Updater {
    static let repo = "halehouse/WallDashboard"
    /// Ed25519 public key; the private half is ~/.walldashboard-release-key on the developer's Mac.
    static let publicKey = "+k8NGYwFq8qP/NlhMtDOufIZfxHDxENQhdg1J8Gylpk="
    static let bundleID = "local.walldashboard.app"

    struct Release { let version: String; let notes: String; let page: URL; let zip: URL?; let sig: URL? }

    /// Set when a check finds a newer version (shown in the menu).
    private(set) var available: Release?
    private(set) var installing = false
    private var lastCheck = Date.distantPast
    var onFound: (() -> Void)?

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Tests can point the check at a local server.
    static var apiURL: URL {
        if let s = ProcessInfo.processInfo.environment["WALLDASH_UPDATE_API"], let u = URL(string: s) { return u }
        return URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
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
    func checkInBackground(then: ((Release) -> Void)? = nil) {
        guard Date().timeIntervalSince(lastCheck) > 24 * 3600 || then != nil else { return }
        lastCheck = Date()
        fetch { [weak self] result in
            guard let self, case .success(let r) = result, let r, Self.isNewer(r.version, than: Self.currentVersion) else { return }
            if self.available?.version != r.version { wlog("update available: \(r.version)") }
            self.available = r
            self.onFound?()
            then?(r)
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
        guard !installing else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Wall Dashboard \(r.version) is available"
        let notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let canInstall = r.zip != nil && r.sig != nil
        a.informativeText = "You have \(Self.currentVersion).\n\n" + (notes.isEmpty ? "" : notes + "\n\n")
            + (canInstall ? "Your settings and layout are kept." : "Download it, quit Wall Dashboard, drag the new app into Applications and click Replace.")
        a.addButton(withTitle: canInstall ? "Install and Relaunch" : "Download")
        a.addButton(withTitle: "Later")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if canInstall { install(r) } else { NSWorkspace.shared.open(r.zip ?? r.page) }
    }

    // MARK: install

    enum InstallError: LocalizedError {
        case notMovable, badSignature, notOurApp(String), step(String)
        var errorDescription: String? {
            switch self {
            case .notMovable: return "Wall Dashboard is running from a place it can't update (for example straight from Downloads). Move it into your Applications folder, open it from there and try again."
            case .badSignature: return "The download's signature didn't match, so it was NOT installed. This can mean it was damaged or tampered with."
            case .notOurApp(let why): return "The download doesn't look like Wall Dashboard (\(why)), so it was not installed."
            case .step(let why): return why
            }
        }
    }

    /// Downloads, verifies, swaps the app in place and relaunches.
    func install(_ r: Release, quiet: Bool = false) {
        guard !installing, let zipURL = r.zip, let sigURL = r.sig else { return }
        installing = true
        onFound?()
        wlog("installing update \(r.version)")
        Task {
            do {
                let newApp = try await Self.prepare(zipURL: zipURL, sigURL: sigURL, version: r.version)
                try await MainActor.run { try Self.swapAndRelaunch(newApp) }
            } catch {
                wlog("update failed: \(error.localizedDescription)")
                await MainActor.run {
                    self.installing = false
                    self.onFound?()
                    if quiet { return }
                    NSApp.activate(ignoringOtherApps: true)
                    let a = NSAlert()
                    a.messageText = "The update wasn't installed"
                    a.informativeText = error.localizedDescription + "\n\nWall Dashboard is unchanged."
                    a.addButton(withTitle: "OK")
                    a.addButton(withTitle: "Open Download Page")
                    if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(r.page) }
                }
            }
        }
    }

    private static func download(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.setValue("WallDashboard/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await DataStore.session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw InstallError.step("Download failed (error \(code)).") }
        return data
    }

    /// Returns the verified new app, unpacked next to the current one (same disk, so the swap is atomic).
    private static func prepare(zipURL: URL, sigURL: URL, version: String) async throws -> URL {
        let current = Bundle.main.bundleURL
        let parent = current.deletingLastPathComponent()
        guard !current.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: parent.path) else {
            throw InstallError.notMovable
        }

        let zip = try await download(zipURL)
        let sigText = String(decoding: try await download(sigURL), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sig = Data(base64Encoded: sigText),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: publicKey)!),
              key.isValidSignature(sig, for: zip) else { throw InstallError.badSignature }
        wlog("update signature verified")

        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        let zipFile = work.appendingPathComponent("update.zip")
        try zip.write(to: zipFile)
        try run("/usr/bin/ditto", ["-x", "-k", zipFile.path, work.appendingPathComponent("x").path])

        guard let app = FileManager.default.enumerator(at: work.appendingPathComponent("x"), includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL }).first(where: { $0.pathExtension == "app" }) else { throw InstallError.notOurApp("no app inside") }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleID else { throw InstallError.notOurApp("different app") }
        guard info?["CFBundleShortVersionString"] as? String == version else { throw InstallError.notOurApp("wrong version") }
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        try run("/usr/bin/codesign", ["--verify", "--deep", app.path])
        return app
    }

    private static func swapAndRelaunch(_ newApp: URL) throws {
        let current = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp)
        } catch {
            throw InstallError.step("macOS didn't let Wall Dashboard replace itself (\(error.localizedDescription)). "
                + "If System Settings > Privacy & Security > App Management lists Wall Dashboard, turn it on and try again.")
        }
        wlog("update installed; relaunching")
        // Start the new copy once this one has quit. Test runs (WALLDASH_HOME) relaunch the binary directly to keep their settings folder.
        let pid = ProcessInfo.processInfo.processIdentifier
        let env = ProcessInfo.processInfo.environment
        let relaunch: String
        if env["WALLDASH_HOME"] != nil {
            let args = CommandLine.arguments.dropFirst().filter { $0 != "--install-update-now" }.map { "'\($0)'" }.joined(separator: " ")
            relaunch = "exec '\(current.path)/Contents/MacOS/WallDashboard' \(args)"
        } else {
            relaunch = "/usr/bin/open '\(current.path)'"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; \(relaunch)"]
        try p.run()
        NSApp.terminate(nil)
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = out
        p.standardError = out
        try p.run()
        p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw InstallError.step("\((tool as NSString).lastPathComponent) failed: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return text
    }

    // MARK: check

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// Latest published release, or nil when there are none yet.
    private func fetch(_ done: @escaping (Result<Release?, Error>) -> Void) {
        var req = URLRequest(url: Self.apiURL)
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
                func asset(_ suffix: String) -> URL? {
                    (assets.first { ($0["name"] as? String)?.hasSuffix(suffix) == true }?["browser_download_url"] as? String)
                        .flatMap(URL.init(string:))
                }
                result = .success(Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                                          notes: j["body"] as? String ?? "", page: page, zip: asset(".zip"), sig: asset(".zip.sig")))
            } else {
                result = .failure(NSError(domain: "Updater", code: 0,
                                          userInfo: [NSLocalizedDescriptionKey: "GitHub's answer wasn't understood."]))
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}
