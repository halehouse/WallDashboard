import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

struct Place: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let detail: String
    let lat: Double
    let lon: Double
}

/// State for the Settings window that isn't stored in settings.json.
final class SettingsModel: ObservableObject {
    let store: SettingsStore
    @Published var query = ""
    @Published var places: [Place] = []
    @Published var searchNote = ""
    @Published var loginEnabled = false
    @Published var loginNote = ""
    @Published var wallpaperNote = ""
    @Published var feedURL = ""
    @Published var feedKey = ""
    @Published var icalText = ""
    @Published var calendarNote = ""
    @Published var calendarOK = false
    @Published var testing = false
    var editLayout: (() -> Void)?
    var setUpCalendar: (() -> Void)?
    @Published var symbolsText = ""
    @Published var stocksNote = ""
    @Published var teslaToken = ""
    @Published var teslaNote = ""
    @Published var teslaOK = false
    @Published var teslaTesting = false
    var refreshCars: (() -> Void)?
    weak var data: DataStore?

    func saveSymbols() {
        let list = StockFetcher.clean(symbolsText.components(separatedBy: CharacterSet(charactersIn: ", \n")))
        symbolsText = list.joined(separator: ", ")
        store.s.stockSymbols = list
        stocksNote = list.isEmpty ? "No symbols." : "Saved. Checking with Yahoo…"
    }

    func updateStocksNote() {
        guard let data, !store.s.stockSymbols.isEmpty else { return }
        var parts: [String] = []
        if !data.unknownSymbols.isEmpty { parts.append("Yahoo doesn't know: \(data.unknownSymbols.joined(separator: ", ")).") }
        if let e = data.stocksError { parts.append(e + ".") }
        if parts.isEmpty, let at = data.cache.stocksAt {
            parts.append("Updated \(DateFormatter.localizedString(from: Date(timeIntervalSince1970: at), dateStyle: .none, timeStyle: .short)).")
        }
        if !store.s.usesStocks { parts.append("Add the Stocks widget with Edit Layout > + Add widget.") }
        stocksNote = parts.joined(separator: " ")
    }

    func testTesla() {
        let token = teslaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        teslaTesting = true
        teslaNote = "Asking Tessie…"
        Task {
            let r = await Tessie.fetch(token: token)
            await MainActor.run {
                self.teslaTesting = false
                switch r {
                case .success(let cars) where cars.isEmpty:
                    self.teslaOK = false
                    self.teslaNote = "The token works, but Tessie has no active cars on this account."
                case .success(let cars):
                    Tessie.token = token
                    self.teslaOK = true
                    self.teslaNote = "Saved. Found " + cars.map { "\($0.name) (\(Int($0.level))%)" }.joined(separator: " and ") + "."
                        + (self.store.s.usesCars ? "" : " Add the Tesla widget with Edit Layout > + Add widget.")
                    self.refreshCars?()
                case .failure(.badToken):
                    self.teslaOK = false
                    self.teslaNote = "Tessie didn't accept that token. Copy it again from Tessie and paste the whole thing."
                case .failure(.failed(let why)):
                    self.teslaOK = false
                    self.teslaNote = "Couldn't reach Tessie: \(why)."
                }
            }
        }
    }

    func removeTesla() {
        Tessie.token = ""
        teslaToken = ""
        teslaOK = false
        teslaNote = "Removed."
        refreshCars?()
    }

    func updateTeslaNote() {
        guard let data, !Tessie.token.isEmpty, !teslaTesting else { return }
        if let e = data.carsError { teslaOK = false; teslaNote = e + "."; return }
        teslaOK = true
        var parts: [String] = []
        if let at = data.cache.carsAt {
            parts.append("Updated \(DateFormatter.localizedString(from: Date(timeIntervalSince1970: at), dateStyle: .none, timeStyle: .short)): "
                + data.cache.cars.map { "\($0.name) \(Int($0.level))%" }.joined(separator: ", ") + ".")
        }
        if !store.s.usesCars { parts.append("Add the Tesla widget with Edit Layout > + Add widget.") }
        teslaNote = parts.joined(separator: " ")
    }

    init(store: SettingsStore) {
        self.store = store
        reload()
    }

    func reload() {
        feedURL = store.s.googleFeedURL
        feedKey = store.s.googleFeedKey
        icalText = store.s.icalURLs.joined(separator: "\n")
        symbolsText = store.s.stockSymbols.joined(separator: ", ")
        updateStocksNote()
        teslaToken = Tessie.token
        updateTeslaNote()
        updateLogin()
        updateWallpaper()
    }

    // MARK: login item

    func updateLogin() {
        switch SMAppService.mainApp.status {
        case .enabled: loginEnabled = true; loginNote = ""
        case .requiresApproval: loginEnabled = true; loginNote = "Allow Wall Dashboard in System Settings > General > Login Items."
        default: loginEnabled = false; loginNote = ""
        }
    }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginNote = "Couldn't change it: \(error.localizedDescription)"
        }
        updateLogin()
    }

    // MARK: background

    func updateWallpaper() {
        let screen = NSScreen.screens.first { $0.localizedName == store.s.display } ?? NSScreen.screens.first
        wallpaperNote = Wallpaper.status(store.s, screen: screen)
    }

    func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/System/Library/Desktop Pictures")
        panel.message = "Pick a picture for the dashboard background"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Wallpaper.importPicture(url) {
            store.s.pictureName = url.lastPathComponent
            store.s.background = .picture
            // same settings value but a new file: make sure the dashboard reloads it
            store.onChange?(store.s, store.s)
        } else {
            wallpaperNote = "Couldn't read \(url.lastPathComponent) as a picture."
            return
        }
        updateWallpaper()
    }

    // MARK: location

    func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: q), .init(name: "count", value: "8"),
                        .init(name: "language", value: "en"), .init(name: "format", value: "json")]
        searchNote = "Searching…"
        Task {
            var found: [Place] = []
            var note = ""
            do {
                let d = try await DataStore.get(c.url!, timeout: 20)
                let results = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["results"] as? [[String: Any]] ?? []
                found = results.compactMap { r in
                    guard let n = r["name"] as? String, let la = r["latitude"] as? Double, let lo = r["longitude"] as? Double else { return nil }
                    let detail = [r["admin1"] as? String, r["country"] as? String].compactMap { $0 }.joined(separator: ", ")
                    return Place(name: n, detail: detail, lat: la, lon: lo)
                }
                if found.isEmpty { note = "No places found for “\(q)”." }
            } catch {
                note = "Search failed: \(error.localizedDescription)"
            }
            let (f, n) = (found, note)
            await MainActor.run { self.places = f; self.searchNote = n }
        }
    }

    func choose(_ p: Place) {
        let region = p.detail.split(separator: ",").first.map { String($0) }
        store.s.locationName = [p.name, region].compactMap { $0 }.joined(separator: ", ")
        store.s.latitude = p.lat
        store.s.longitude = p.lon
        places = []; query = ""; searchNote = ""
    }

    // MARK: calendar

    func testAndSaveCalendar() {
        let url = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = feedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let icals = icalText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        calendarOK = false

        if url.isEmpty {
            store.s.googleFeedURL = ""; store.s.googleFeedKey = ""
            store.s.icalURLs = icals
            calendarOK = true
            calendarNote = icals.isEmpty ? "No calendar connected." : "Saved \(icals.count) calendar link\(icals.count == 1 ? "" : "s")."
            return
        }
        if url.hasSuffix("/dev") {
            calendarNote = "That's the test (/dev) address. Use the Web app address that ends in /exec (Deploy > Manage deployments)."
            return
        }
        guard url.hasPrefix("https://script.google.com/") || url.hasPrefix("https://script.googleusercontent.com/"), url.hasSuffix("/exec") else {
            calendarNote = "The address should start with https://script.google.com/ and end with /exec."
            return
        }
        guard !key.isEmpty else { calendarNote = "Enter the key that's in the script (const KEY = '…')."; return }

        var trial = store.s
        trial.googleFeedURL = url; trial.googleFeedKey = key
        testing = true
        calendarNote = "Testing… (Google can take up to a minute)"
        Task {
            var note: String
            var ok = false
            do {
                let d = try await DataStore.get(DataStore.googleFeedURL(trial)!, timeout: 90)
                if let o = DataStore.parseGoogleFeed(d) {
                    let cals = o["calendars"] as? [String] ?? []
                    let failed = o["failed"] as? [String] ?? []
                    let events = (o["events"] as? [Any])?.count ?? 0
                    note = "Works. \(cals.count) calendar\(cals.count == 1 ? "" : "s"): \(cals.joined(separator: ", ")). \(events) events this month."
                    if !failed.isEmpty { note += " Couldn't read: \(failed.joined(separator: ", "))." }
                    ok = true
                } else if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let e = o["error"] as? String {
                    note = e == "bad key" ? "The script answered “bad key”: the key here doesn't match the one in the script." : "The script answered: \(e)"
                } else if String(decoding: d.prefix(300), as: UTF8.self).lowercased().contains("<html") {
                    note = "Google sent a web page instead of calendar data. In the deployment, set “Who has access” to Anyone, then deploy again."
                } else {
                    note = "The answer wasn't calendar data."
                }
            } catch {
                note = "Couldn't reach the script: \(error.localizedDescription)"
            }
            let (note2, ok2) = (note, ok)
            await MainActor.run {
                let note = note2, ok = ok2
                self.testing = false
                self.calendarOK = ok
                self.calendarNote = ok ? note + " Saved." : note + " Not saved."
                if ok {
                    UserDefaults.standard.removeObject(forKey: "pendingGoogleKey")
                    self.store.s.googleFeedURL = url
                    self.store.s.googleFeedKey = key
                    self.store.s.icalURLs = icals
                }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var model: SettingsModel

    private func hourLabel(_ h: Int) -> String {
        if store.s.use24h { return String(format: "%02d:00", h) }
        return "\(h % 12 == 0 ? 12 : h % 12) \(h < 12 ? "AM" : "PM")"
    }

    var body: some View {
        Form {
            Section("When to show") {
                Stepper(value: $store.s.launchAfterMin, in: 1...600, step: store.s.launchAfterMin >= 30 ? 5 : 1) {
                    LabeledContent("Show after the Mac is idle", value: "\(store.s.launchAfterMin) min")
                }
                Picker("Turn the display off after", selection: $store.s.offAfterHours) {
                    ForEach(Array(Set([1, 2, 3, 4, 6, 8, 12, 24, 48, 72, store.s.offAfterHours])).sorted(), id: \.self) {
                        Text("\($0) hour\($0 == 1 ? "" : "s") idle").tag($0)
                    }
                }
                Picker("Display", selection: $store.s.display) {
                    Text("Main display").tag("main")
                    if NSScreen.screens.count > 1 { Text("All displays").tag("all") }
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { Text($0).tag($0) }
                    if !["main", "all"].contains(store.s.display) && !NSScreen.screens.contains(where: { $0.localizedName == store.s.display }) {
                        Text("\(store.s.display) (not connected)").tag(store.s.display)
                    }
                }
                Toggle("Open at login", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                if !model.loginNote.isEmpty {
                    HStack {
                        Text(model.loginNote).font(.callout).foregroundStyle(.secondary)
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }

            Section("Weather and clock") {
                LabeledContent("Location", value: store.s.locationName)
                HStack {
                    TextField("Search for a city", text: $model.query).onSubmit { model.search() }
                    Button("Search") { model.search() }.disabled(model.query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !model.searchNote.isEmpty { Text(model.searchNote).font(.callout).foregroundStyle(.secondary) }
                ForEach(model.places) { p in
                    Button { model.choose(p) } label: {
                        HStack { Text(p.name).fontWeight(.medium); Text(p.detail).foregroundStyle(.secondary); Spacer() }
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Picker("Temperature", selection: $store.s.fahrenheit) {
                    Text("°F").tag(true); Text("°C").tag(false)
                }.pickerStyle(.segmented)
                Picker("Clock", selection: $store.s.use24h) {
                    Text("12-hour").tag(false); Text("24-hour").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Dim at night", isOn: $store.s.nightDimming)
                if store.s.nightDimming {
                    Picker("From", selection: $store.s.nightStart) { ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) } }
                    Picker("Until", selection: $store.s.nightEnd) { ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) } }
                }
            }

            Section("Layout") {
                Picker("Layout", selection: Binding(
                    get: { LayoutPreset.matching(store.s.layout) ?? "custom" },
                    set: { key in
                        guard let p = LayoutPreset.all.first(where: { $0.id == key }) else { return }
                        store.s.layout = key == "current" ? nil : p.widgets
                    })) {
                    ForEach(LayoutPreset.all) { Text($0.name).tag($0.id) }
                    if LayoutPreset.matching(store.s.layout) == nil { Text("Custom").tag("custom") }
                }
                HStack {
                    Button("Edit Layout…") { model.editLayout?() }
                    Text("Drag to move, drag the corner to resize, × to remove, + to add. Esc cancels.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    TextField("Symbols, separated by commas", text: $model.symbolsText).onSubmit { model.saveSymbols() }
                    Button("Save") { model.saveSymbols() }
                }
                Picker("Show change as", selection: $store.s.stocksShowPercent) {
                    Text("Percent").tag(true); Text("Points").tag(false)
                }.pickerStyle(.segmented)
                if !model.stocksNote.isEmpty { Text(model.stocksNote).font(.callout).foregroundStyle(.secondary) }
            } header: {
                Text("Stocks")
            } footer: {
                Text("Prices from Yahoo Finance, may be delayed. Use Yahoo's symbols: ^GSPC (S&P 500), ^DJI (Dow), ^IXIC (Nasdaq), BTC-USD, VTI…")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    SecureField("Tessie access token", text: $model.teslaToken).onSubmit { model.testTesla() }
                    Button("Test and Save") { model.testTesla() }.disabled(model.teslaTesting || model.teslaToken.isEmpty)
                    if !Tessie.token.isEmpty { Button("Remove") { model.removeTesla() } }
                }
                Picker("Show range", selection: $store.s.teslaRange) {
                    Text("Don't show").tag("hide")
                    Text("Estimated (recent driving)").tag("estimated")
                    Text("Rated (EPA)").tag("rated")
                }
                if !model.teslaNote.isEmpty {
                    Text(model.teslaNote).font(.callout).foregroundStyle(model.teslaOK ? Color.secondary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Tesla")
            } footer: {
                Text("Battery levels come from your Tessie account (tessie.com). Get an access token on the Tessie website under Settings > API, then paste it here. Checked every 5 minutes; this doesn't wake the cars.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Background") {
                Picker("Background", selection: $store.s.background) {
                    Text("Match my desktop picture").tag(AppSettings.Background.desktop)
                    Text("A picture I choose").tag(AppSettings.Background.picture)
                    Text("None (plain dark)").tag(AppSettings.Background.none)
                }.pickerStyle(.radioGroup).labelsHidden()
                if store.s.background == .picture {
                    Button("Choose Picture…") { model.choosePicture() }
                }
                Text(model.wallpaperNote).font(.callout).foregroundStyle(.secondary)
            }

            Section {
                TextField("Apps Script address (ends in /exec)", text: $model.feedURL)
                TextField("Key", text: $model.feedKey)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Other calendar links (iCal), one per line").font(.callout).foregroundStyle(.secondary)
                    TextEditor(text: $model.icalText)
                        .font(.system(.callout, design: .monospaced))
                        .frame(height: 54)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
                }
                HStack {
                    Button(model.feedURL.isEmpty ? "Save" : "Test and Save") { model.testAndSaveCalendar() }.disabled(model.testing)
                    Button("Set Up Google Calendar…") { model.setUpCalendar?() }
                    if model.testing { ProgressView().controlSize(.small) }
                }
                if !model.calendarNote.isEmpty {
                    Text(model.calendarNote).font(.callout).foregroundStyle(model.calendarOK ? Color.secondary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Calendar")
            } footer: {
                Text("Uses the Google Apps Script feed, so every calendar ticked in Google Calendar shows up, family and shared ones included.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 560, idealHeight: 760)
        .onChange(of: store.s) { _ in model.updateWallpaper() }
    }
}
