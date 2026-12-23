import AppKit
import SwiftUI
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = SettingsStore()
    lazy var controller = Controller(store: store)
    lazy var settingsModel = SettingsModel(store: store)
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var assistantWindow: NSWindow?
    private let statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let updateMenuItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    let updater = Updater()
    private var updateTimer: Timer?
    private let args = ProcessInfo.processInfo.arguments

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        store.onChange = { [weak self] old, new in self?.controller.settingsChanged(from: old, to: new) }
        settingsModel.data = controller.data
        settingsModel.refreshCars = { [weak self] in self?.controller.refreshCars() }
        controller.onStatusChange = { [weak self] in self?.settingsModel.updateWallpaper(); self?.settingsModel.updateStocksNote(); self?.settingsModel.updateTeslaNote() }
        settingsModel.setUpCalendar = { [weak self] in self?.openAssistant(at: .calendar) }
        settingsModel.editLayout = { [weak self] in
            self?.settingsWindow?.orderOut(nil)
            self?.controller.editLayout()
        }

        let firstRun = store.isFirstRun
        if firstRun { store.s.save() }
        if !store.s.oldVersionHandled && !args.contains("--no-migrate") && Migration.oldVersionPresent {
            offerMigration()
        }
        if firstRun && !args.contains("--no-login-item") {
            do { try SMAppService.mainApp.register(); wlog("registered as a login item") }
            catch { wlog("could not register as a login item: \(error.localizedDescription)") }
        }
        controller.start()
        updater.onFound = { [weak self] in self?.refreshUpdateItem() }
        if !args.contains("--no-update-check") {
            if args.contains("--install-update-now") {   // test helper: install whatever is newer, no questions
                updater.checkInBackground { [weak self] r in self?.updater.install(r, quiet: true) }
            } else {
                updater.checkInBackground()
            }
            updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.updater.checkInBackground() }
        }
        if args.contains("--show") { controller.showDashboard(reason: "started with --show") }
        else if args.contains("--edit") { controller.editLayout() }
        else if firstRun && !store.s.oldVersionHandled && !args.contains("--assistant-step") { openAssistant(at: .welcome) }
        debugOptions()
    }

    /// Test helpers (see README): --snapshot PATH, --assistant-step N, --snapshot-ui PATH.
    private func debugOptions() {
        func arg(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let p = arg("--snapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { self.controller.dashboard.snapshot(to: URL(fileURLWithPath: p)) }
        }
        let step = arg("--assistant-step").flatMap(Int.init).flatMap(SetupAssistant.Step.init(rawValue:))
        if let step { openAssistant(at: step) }
        if let p = arg("--snapshot-ui") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let view = SetupAssistant(store: self.store, model: self.settingsModel, step: step ?? .welcome, onShowNow: {}, onClose: {}, forSnapshot: true)
                    .background(Color.white)
                let r = ImageRenderer(content: view)
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: p))
                    wlog("ui snapshot saved")
                }
            }
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        controller.stop()
        wlog("app quit")
    }

    // MARK: migration from the bash + Chrome version

    private func offerMigration() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Replace the old Wall Dashboard?"
        a.informativeText = "The Chrome-based version in your home folder is still installed. Wall Dashboard can import its settings "
            + "(idle time, location, night hours, Google Calendar connection, background picture) and turn the old one off.\n\n"
            + "The ~/WallDashboard folder is left in place; you can delete it later."
        a.addButton(withTitle: "Import and Turn Off Old Version")
        a.addButton(withTitle: "Not Now")
        guard a.runModal() == .alertFirstButtonReturn else { wlog("migration postponed"); return }

        var s = store.s
        let notes = Migration.importSettings(into: &s)
        s.oldVersionHandled = true
        store.s = s
        Migration.stopOldVersion()
        wlog("imported from the old version: \(notes.joined(separator: ", "))")
        Migration.nameLocation(lat: s.latitude, lon: s.longitude) { [weak self] name in self?.store.s.locationName = name }

        let done = NSAlert()
        done.messageText = "Imported"
        done.informativeText = (notes.isEmpty ? "Nothing to import." : "Brought over: " + notes.joined(separator: "; ") + ".")
            + "\n\nThe old version is turned off. Wall Dashboard lives in the menu bar (TV icon)."
        done.runModal()
    }

    // MARK: menu bar

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "tv", accessibilityDescription: "Wall Dashboard")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.toolTip = "Wall Dashboard"

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Show Dashboard Now", action: #selector(showNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Edit Layout…", action: #selector(editLayout), keyEquivalent: "").target = self
        menu.addItem(.separator())
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Setup Assistant…", action: #selector(openAssistantMenu), keyEquivalent: "").target = self
        updateMenuItem.action = #selector(checkForUpdates)
        updateMenuItem.target = self
        menu.addItem(updateMenuItem)

        let debug = NSMenu()
        debug.addItem(withTitle: "Pretend Idle (dashboard appears in 3 s)", action: #selector(pretendIdle), keyEquivalent: "").target = self
        debug.addItem(withTitle: "Pretend Idle Past Turn-Off Time (display sleeps)", action: #selector(pretendOff), keyEquivalent: "").target = self
        debug.addItem(withTitle: "Refresh Data Now", action: #selector(refreshNow), keyEquivalent: "").target = self
        debug.addItem(withTitle: "Show Files in Finder", action: #selector(revealFiles), keyEquivalent: "").target = self
        let debugItem = NSMenuItem(title: "Troubleshooting", action: nil, keyEquivalent: "")
        debugItem.submenu = debug
        menu.addItem(debugItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Wall Dashboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        statusMenuItem.title = controller.statusLine
    }

    @objc private func showNow() {
        // Give the hand a moment to leave the mouse after clicking the menu.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.controller.showDashboard(reason: "Show Now") }
    }
    @objc private func editLayout() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.controller.editLayout() }
    }
    @objc private func pretendIdle() { controller.pretendIdle(pastTurnOff: false) }
    @objc private func pretendOff() { controller.pretendIdle(pastTurnOff: true) }
    @objc private func refreshNow() {
        controller.refresh()
        if store.s.usesStocks { controller.refreshStocks() }
        if store.s.usesCars { controller.refreshCars() }
    }
    @objc private func revealFiles() { NSWorkspace.shared.activateFileViewerSelecting([Paths.settings]) }

    private func refreshUpdateItem() {
        updateMenuItem.isEnabled = !updater.installing
        if updater.installing { updateMenuItem.title = "Installing Update…" }
        else if let r = updater.available { updateMenuItem.title = "Update Available: \(r.version)…" }
        else { updateMenuItem.title = "Check for Updates…" }
    }

    @objc private func checkForUpdates() {
        if let r = updater.available { updater.offer(r) } else { updater.checkNow() }
    }

    @objc private func openAssistantMenu() { openAssistant(at: .welcome) }

    func openAssistant(at step: SetupAssistant.Step) {
        assistantWindow?.close()
        settingsWindow?.orderOut(nil)
        settingsModel.reload()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Set Up Wall Dashboard"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SetupAssistant(
            store: store, model: settingsModel, step: step,
            onShowNow: { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.controller.showDashboard(reason: "setup assistant") }
            },
            onClose: { [weak w] in w?.close() }))
        w.center()
        assistantWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Wall Dashboard Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(store: store, model: settingsModel))
            w.center()
            w.setFrameAutosaveName("SettingsWindow")
            settingsWindow = w
        }
        settingsModel.reload()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
