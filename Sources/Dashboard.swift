import AppKit
import WebKit
import UniformTypeIdentifiers

/// Serves wall://app/... from the bundled web folder, and wall://app/wallpaper/... from Application Support.
final class WallSchemeHandler: NSObject, WKURLSchemeHandler {
    let webRoot = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true).standardizedFileURL

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path
        let file: URL
        if path.hasPrefix("/wallpaper/") {
            file = Paths.wallpaperDir.appendingPathComponent(url.lastPathComponent)
        } else {
            let f = webRoot.appendingPathComponent(String(path.drop(while: { $0 == "/" }))).standardizedFileURL
            guard f.path.hasPrefix(webRoot.path + "/") else { return fail(task, url) }
            file = f
        }
        guard let data = try? Data(contentsOf: file) else { return fail(task, url) }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Cache-Control": "no-store"])!
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, _ url: URL) {
        let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
        task.didReceive(resp); task.didReceive(Data()); task.didFinish()
    }
}

final class DashboardWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Avoids WKUserContentController keeping the dashboard alive.
private final class WeakMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

/// The full-screen dashboard windows (one per chosen display).
final class Dashboard: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private struct Panel { let window: DashboardWindow; let web: WKWebView; let screen: NSScreen }
    private var panels: [Panel] = []
    private var monitors: [Any] = []
    private let scheme = WallSchemeHandler()
    private(set) var shownAt = Date.distantPast
    private var previousApp: NSRunningApplication?

    /// JSON for the page's wallSetData(), per screen.
    var payload: ((NSScreen) -> [String: Any])?
    /// Any key, click, scroll or mouse movement while shown.
    var onUserInput: (() -> Void)?
    /// Edit mode: the page saved a layout (array of widget dictionaries) or was cancelled.
    var onSaveLayout: (([Any]) -> Void)?
    var onEditEnded: (() -> Void)?
    var onStocksPercent: ((Bool) -> Void)?
    private(set) var isEditing = false

    var isShown: Bool { !panels.isEmpty }
    var inGracePeriod: Bool { Date().timeIntervalSince(shownAt) < 1.5 }

    func show(on screens: [NSScreen], editing: Bool = false) {
        hide(restoreFocus: false)
        guard !screens.isEmpty else { return }
        shownAt = Date()
        isEditing = editing
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }

        for screen in screens {
            let config = WKWebViewConfiguration()
            config.setURLSchemeHandler(scheme, forURLScheme: "wall")
            config.userContentController.add(WeakMessageProxy(self), name: "wall")
            config.suppressesIncrementalRendering = true

            let window = DashboardWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.backgroundColor = NSColor(red: 0x0e / 255, green: 0x11 / 255, blue: 0x13 / 255, alpha: 1)
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.acceptsMouseMovedEvents = true
            window.alphaValue = 0
            window.title = "Wall Dashboard"

            let web = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: config)
            web.autoresizingMask = [.width, .height]
            web.setValue(false, forKey: "drawsBackground")
            web.navigationDelegate = self
            window.contentView = web
            web.load(URLRequest(url: URL(string: editing ? "wall://app/index.html?tv&edit" : "wall://app/index.html?tv")!))
            panels.append(Panel(window: window, web: web, screen: screen))
            window.orderFrontRegardless()
        }

        NSApp.activate(ignoringOtherApps: true)
        panels.first?.window.makeKeyAndOrderFront(nil)
        if editing {
            NSCursor.unhide()
            return   // edit mode: input is for the editor, not a reason to close
        }
        NSCursor.setHiddenUntilMouseMoves(true)

        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                             .scrollWheel, .leftMouseDragged, .flagsChanged]
        if let m = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] e in
            guard let self, self.isShown, e.window is DashboardWindow || e.window == nil else { return e }
            if !self.inGracePeriod { self.onUserInput?() }
            return nil
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in
            guard let self, self.isShown, !self.inGracePeriod else { return }
            self.onUserInput?()
        }) { monitors.append(m) }

        // If the page never says it's ready, show it anyway.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.panels.forEach { if $0.window.alphaValue == 0 { self?.reveal($0) } }
        }
    }

    func hide(restoreFocus: Bool = true) {
        guard isShown || !monitors.isEmpty else { return }
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        for p in panels {
            p.web.configuration.userContentController.removeScriptMessageHandler(forName: "wall")
            p.web.stopLoading()
            p.window.orderOut(nil)
            p.window.close()
        }
        panels = []
        isEditing = false
        NSCursor.unhide()
        if restoreFocus {
            let othersVisible = NSApp.windows.contains { $0.isVisible && !($0 is DashboardWindow) && $0.level == .normal }
            if let prev = previousApp, !prev.isTerminated { prev.activate() }
            else if !othersVisible { NSApp.hide(nil) }
        }
        previousApp = nil
    }

    /// Sends fresh data and settings to every open dashboard.
    func push() {
        for p in panels { send(to: p) }
    }

    private func send(to p: Panel, startEdit: Bool = false) {
        guard let payload = payload?(p.screen),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.wallSetData && wallSetData(\(json));" + (startEdit ? " window.wallStartEdit && wallStartEdit();" : "")
        p.web.evaluateJavaScript(js) { _, err in
            if let err { wlog("page update failed: \(err.localizedDescription)") }
        }
    }

    /// Debug: saves a PNG of the first dashboard, plus whether its window is on screen.
    func snapshot(to url: URL) {
        guard let p = panels.first else { wlog("snapshot: dashboard not shown"); return }
        wlog("snapshot: window visible=\(p.window.isVisible) onActiveSpace=\(p.window.isOnActiveSpace) alpha=\(p.window.alphaValue) level=\(p.window.level.rawValue) frame=\(p.window.frame)")
        p.web.takeSnapshot(with: nil) { img, err in
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { wlog("snapshot failed: \(String(describing: err))"); return }
            try? png.write(to: url)
            wlog("snapshot saved")
        }
    }

    private func reveal(_ p: Panel) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            p.window.animator().alphaValue = 1
        }
    }

    /// The dashboard may only show the app's own page: never navigate to a web address.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let ok = action.request.url?.scheme == "wall" || action.request.url?.scheme == "about"
        if !ok { wlog("blocked the dashboard from opening \(action.request.url?.host ?? "?")") }
        decisionHandler(ok ? .allow : .cancel)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let p = panels.first(where: { $0.web === message.webView }) else { return }
        if let m = message.body as? [String: Any], let type = m["type"] as? String {
            if type == "stocksPercent", let v = m["value"] as? Bool { onStocksPercent?(v); return }
            if type == "saveLayout", let l = m["layout"] as? [Any] { onSaveLayout?(l) }
            if type == "saveLayout" || type == "cancelEdit" { onEditEnded?() }
            return
        }
        if message.body as? String == "ready" {
            send(to: p, startEdit: isEditing)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                if self?.panels.contains(where: { $0.window === p.window }) == true, p.window.alphaValue == 0 { self?.reveal(p) }
            }
        }
    }
}
