import AppKit
import IOKit
import IOKit.pwr_mgt

/// What the old wall-dashboard.sh did: watch idle time, show/hide the dashboard, keep the display awake, turn it off.
final class Controller {
    let store: SettingsStore
    let data = DataStore()
    let dashboard = Dashboard()

    private var timer: Timer?
    private var assertion: IOPMAssertionID = 0
    private var holdingAwake = false
    private var lastRealIdle: Double = 0
    private var shownByIdle = false   // shown automatically during the current idle stretch
    private var displayOff = false
    private var lastRefresh = Date.distantPast
    private var lastStocks = Date.distantPast
    private var lastCars = Date.distantPast
    /// Debug: added to the real idle time ("Pretend idle"). Cleared on any input.
    private var fakeIdle: Double = 0

    /// Called after data or settings change (for the Settings window and menu).
    var onStatusChange: (() -> Void)?

    init(store: SettingsStore) {
        self.store = store
        dashboard.payload = { [unowned self] screen in
            self.data.payload(self.store.s, wallpaper: Wallpaper.pagePath(for: screen, settings: self.store.s))
        }
        dashboard.onUserInput = { [unowned self] in self.hideDashboard("activity detected") }
        dashboard.onSaveLayout = { [unowned self] list in
            guard let d = try? JSONSerialization.data(withJSONObject: list),
                  let frames = try? JSONDecoder().decode([WidgetFrame].self, from: d) else { wlog("layout from the editor not understood"); return }
            wlog("layout saved (\(frames.count) widgets)")
            self.store.s.layout = frames
        }
        dashboard.onStocksPercent = { [unowned self] pct in self.store.s.stocksShowPercent = pct }
        dashboard.onEditEnded = { [unowned self] in
            DispatchQueue.main.async { self.dashboard.hide() }
        }
    }

    func start() {
        wlog("app started (version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))")
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.5
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.lastRefresh = .distantPast
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.dashboard.isShown else { return }
            self.dashboard.show(on: self.chosenScreens())
        }
    }

    func stop() {
        dashboard.hide(restoreFocus: false)
        setAwake(false)
    }

    // MARK: idle

    /// Seconds since the last keyboard/mouse/trackpad input (same source the old script used).
    static func hidIdleSeconds() -> Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        guard let prop = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else { return 0 }
        if let n = prop as? NSNumber { return n.doubleValue / 1e9 }
        if let d = prop as? Data, d.count >= 8 { return Double(d.withUnsafeBytes { $0.load(as: UInt64.self) }) / 1e9 }
        return 0
    }

    private func tick() {
        let s = store.s
        let real = Self.hidIdleSeconds()
        let inputHappened = real + 0.5 < lastRealIdle
        lastRealIdle = real
        if dashboard.isEditing { setAwake(true); return }   // layout editor open: leave it alone
        if inputHappened {
            fakeIdle = 0
            if dashboard.isShown && !dashboard.inGracePeriod { hideDashboard("activity detected") }
        }
        let idle = real + fakeIdle
        let launch = Double(max(1, s.launchAfterMin) * 60)
        let off = Double(max(1, s.offAfterHours) * 3600)

        if Date().timeIntervalSince(lastRefresh) >= Double(max(1, s.refreshMin) * 60) { refresh() }
        if s.usesStocks && Date().timeIntervalSince(lastStocks) >= (data.anyMarketOpen(s) || data.cache.stocks.isEmpty ? 300 : 3600) {
            refreshStocks()
        }
        if s.usesCars && Date().timeIntervalSince(lastCars) >= 300 { refreshCars() }

        if idle < off {
            setAwake(true)
            if displayOff { displayOff = false; wlog("activity after display off; back to normal") }
        }

        if dashboard.isShown {
            if idle >= off { hideDashboard("turn-off time reached") }
        } else if idle >= launch && idle < off && !shownByIdle {
            shownByIdle = true
            showDashboard(reason: "idle \(Int(idle))s")
        }
        if idle < launch { shownByIdle = false }

        if idle >= off && !displayOff {
            displayOff = true
            setAwake(false)
            wlog("idle \(Int(idle))s; turning the display off")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            try? p.run()
        }
    }

    private func setAwake(_ on: Bool) {
        guard on != holdingAwake else { return }
        if on {
            let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "Wall Dashboard keeps the screen on" as CFString, &assertion)
            holdingAwake = r == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            holdingAwake = false
        }
    }

    // MARK: show / hide

    func chosenScreens() -> [NSScreen] {
        let all = NSScreen.screens
        switch store.s.display {
        case "all": return all
        case "main": return all.first.map { [$0] } ?? []
        default:
            let named = all.filter { $0.localizedName == store.s.display }
            return named.isEmpty ? Array(all.prefix(1)) : named
        }
    }

    func showDashboard(reason: String) {
        wlog("\(reason); dashboard shown")
        dashboard.show(on: chosenScreens())
        if Date().timeIntervalSince(lastRefresh) > 5 * 60 { refresh() }
    }

    /// Opens the dashboard in edit mode on the first chosen display.
    func editLayout() {
        wlog("layout editor opened")
        dashboard.show(on: Array(chosenScreens().prefix(1)), editing: true)
    }

    func hideDashboard(_ reason: String) {
        guard dashboard.isShown else { return }
        dashboard.hide()
        wlog("\(reason); dashboard closed")
    }

    // MARK: data

    func refresh() {
        lastRefresh = Date()
        data.refresh(store.s) { [weak self] in
            self?.dashboard.push()
            self?.onStatusChange?()
        }
    }

    func refreshStocks() {
        lastStocks = Date()
        data.refreshStocks(store.s) { [weak self] in
            self?.dashboard.push()
            self?.onStatusChange?()
        }
    }

    func refreshCars() {
        lastCars = Date()
        data.refreshCars { [weak self] in
            self?.dashboard.push()
            self?.onStatusChange?()
        }
    }

    /// Re-apply settings to the open dashboard (and fetch again when location or units changed).
    func settingsChanged(from old: AppSettings, to new: AppSettings) {
        if old.latitude != new.latitude || old.longitude != new.longitude || old.fahrenheit != new.fahrenheit
            || old.googleFeedURL != new.googleFeedURL || old.googleFeedKey != new.googleFeedKey || old.icalURLs != new.icalURLs {
            refresh()
        }
        if new.usesStocks && (old.stockSymbols != new.stockSymbols || !old.usesStocks) { refreshStocks() }
        if new.usesCars && !old.usesCars { refreshCars() }
        if dashboard.isShown && old.display != new.display { dashboard.show(on: chosenScreens()) }
        dashboard.push()
        onStatusChange?()
    }

    // MARK: debug

    /// Makes the app believe the Mac has been idle long enough to show the dashboard (or to turn the display off).
    func pretendIdle(pastTurnOff: Bool) {
        let s = store.s
        let target = pastTurnOff ? Double(s.offAfterHours * 3600) + 5 : Double(s.launchAfterMin * 60) + 1
        wlog("debug: pretending to be idle \(Int(target))s")
        // Wait a moment so the click on the menu doesn't count as activity.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            let real = Self.hidIdleSeconds()
            lastRealIdle = real
            fakeIdle = max(0, target - real)
            shownByIdle = false
            tick()
        }
    }

    var statusLine: String {
        let s = store.s
        let h = s.offAfterHours
        return "Shows after \(s.launchAfterMin) min idle · display off after \(h) h"
    }
}
