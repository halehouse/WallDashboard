import Foundation

/// Last good copy of everything downloaded, kept on disk so the dashboard works offline and after a restart.
struct DataCache: Codable {
    var weather: Data?
    var weatherAt: Double?
    var weatherKey: String?          // location + unit the weather belongs to
    var gcal: Data?
    var gcalAt: Double?
    var ics: [String: Data] = [:]    // by feed URL
    var icsAt: Double?
    var stocks: [String: StockQuote] = [:]
    var stocksAt: Double?
    var cars: [CarState] = []
    var carsAt: Double?

    init() {}
    /// Tolerant: fields added in later versions may be missing from an older cache.json.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weather = try? c.decodeIfPresent(Data.self, forKey: .weather)
        weatherAt = try? c.decodeIfPresent(Double.self, forKey: .weatherAt)
        weatherKey = try? c.decodeIfPresent(String.self, forKey: .weatherKey)
        gcal = try? c.decodeIfPresent(Data.self, forKey: .gcal)
        gcalAt = try? c.decodeIfPresent(Double.self, forKey: .gcalAt)
        ics = ((try? c.decodeIfPresent([String: Data].self, forKey: .ics)) ?? nil) ?? [:]
        icsAt = try? c.decodeIfPresent(Double.self, forKey: .icsAt)
        stocks = ((try? c.decodeIfPresent([String: StockQuote].self, forKey: .stocks)) ?? nil) ?? [:]
        stocksAt = try? c.decodeIfPresent(Double.self, forKey: .stocksAt)
        cars = ((try? c.decodeIfPresent([CarState].self, forKey: .cars)) ?? nil) ?? []
        carsAt = try? c.decodeIfPresent(Double.self, forKey: .carsAt)
    }
}

/// Fetches weather and calendars. Failures keep the previous data.
final class DataStore {
    private(set) var cache: DataCache
    private var busy = false
    private var stocksBusy = false
    /// Symbols Yahoo didn't know, from the last stocks refresh.
    private(set) var unknownSymbols: [String] = []
    private(set) var stocksError: String?
    private var carsBusy = false
    /// Why the last Tessie check failed, if it did.
    private(set) var carsError: String?

    init() {
        if let d = try? Data(contentsOf: Paths.cache), let c = try? JSONDecoder().decode(DataCache.self, from: d) {
            cache = c
        } else {
            cache = DataCache()
        }
    }

    private func saveCache() {
        do { try JSONEncoder().encode(cache).write(to: Paths.cache, options: .atomic) }
        catch { wlog("could not save cache: \(error.localizedDescription)") }
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 120
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static func get(_ url: URL, timeout: TimeInterval = 60) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("WallDashboard/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw NSError(domain: "WallDashboard", code: h.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(h.statusCode)"])
        }
        return data
    }

    static func weatherKey(_ s: AppSettings) -> String {
        String(format: "%.4f,%.4f,%@", s.latitude, s.longitude, s.fahrenheit ? "F" : "C")
    }

    static func weatherURL(_ s: AppSettings) -> URL {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", s.latitude)),
            .init(name: "longitude", value: String(format: "%.4f", s.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            .init(name: "temperature_unit", value: s.fahrenheit ? "fahrenheit" : "celsius"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "6"),
        ]
        return c.url!
    }

    static func googleFeedURL(_ s: AppSettings) -> URL? {
        guard var c = URLComponents(string: s.googleFeedURL.trimmingCharacters(in: .whitespaces)) else { return nil }
        c.queryItems = (c.queryItems ?? []).filter { $0.name != "key" } + [.init(name: "key", value: s.googleFeedKey)]
        return c.url
    }

    static func icalURL(_ raw: String) -> URL? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("webcal://") { t = "https://" + t.dropFirst(9) }
        return URL(string: t)
    }

    /// True if the Apps Script answer looks usable ({"events": [...]}).
    static func parseGoogleFeed(_ data: Data) -> [String: Any]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["events"] is [Any] else { return nil }
        return obj
    }

    /// Downloads everything. Calls `done` on the main thread after the weather and again after the calendars.
    func refresh(_ s: AppSettings, done: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            await self.fetchWeather(s)
            await MainActor.run { self.saveCache(); done() }
            await self.fetchCalendars(s)
            await MainActor.run { self.busy = false; self.saveCache(); done() }
        }
    }

    private func fetchWeather(_ s: AppSettings) async {
        let now = Date().timeIntervalSince1970
        let w: Data? = await {
            do {
                let d = try await Self.get(Self.weatherURL(s), timeout: 30)
                if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["current"] != nil, o["daily"] != nil { return d }
                wlog("weather answer not understood; keeping the last copy")
            } catch { wlog("weather download failed (\(error.localizedDescription)); keeping the last copy") }
            return nil
        }()
        await MainActor.run {
            if let w { cache.weather = w; cache.weatherAt = now; cache.weatherKey = Self.weatherKey(s) }
        }
    }

    private func fetchCalendars(_ s: AppSettings) async {
        let now = Date().timeIntervalSince1970
        async let gcal: Data? = {
            guard !s.googleFeedURL.isEmpty, let url = Self.googleFeedURL(s) else { return nil }
            do {
                let d = try await Self.get(url, timeout: 90)
                if Self.parseGoogleFeed(d) != nil { return d }
                wlog("Google Calendar feed failed (\(String(decoding: d.prefix(120), as: UTF8.self))); keeping the last copy")
            } catch { wlog("Google Calendar feed failed (\(error.localizedDescription)); keeping the last copy") }
            return nil
        }()

        var ics: [String: Data] = [:]
        for raw in s.icalURLs {
            guard let url = Self.icalURL(raw) else { continue }
            do {
                let d = try await Self.get(url, timeout: 60)
                if String(decoding: d.prefix(4096), as: UTF8.self).contains("BEGIN:VCALENDAR") { ics[raw] = d }
                else { wlog("calendar link \(url.host ?? "?") gave something that isn't a calendar; keeping the last copy") }
            } catch { wlog("calendar link \(url.host ?? "?") failed (\(error.localizedDescription)); keeping the last copy") }
        }

        let g = await gcal
        let icsDone = ics
        await MainActor.run {
            let ics = icsDone
            if let g { cache.gcal = g; cache.gcalAt = now }
            if s.googleFeedURL.isEmpty { cache.gcal = nil; cache.gcalAt = nil }
            for (k, v) in ics { cache.ics[k] = v }
            cache.ics = cache.ics.filter { s.icalURLs.contains($0.key) }
            if !ics.isEmpty { cache.icsAt = now }
            if s.icalURLs.isEmpty { cache.icsAt = nil }
        }
    }

    /// True while any market we show is in its regular session.
    func anyMarketOpen(_ s: AppSettings) -> Bool {
        let now = Date().timeIntervalSince1970
        return StockFetcher.clean(s.stockSymbols).contains { cache.stocks[$0]?.isOpen(at: now) == true }
    }

    func refreshStocks(_ s: AppSettings, done: @escaping () -> Void) {
        let symbols = StockFetcher.clean(s.stockSymbols)
        guard !stocksBusy, !symbols.isEmpty else { return }
        stocksBusy = true
        Task {
            var got: [String: StockQuote] = [:], unknown: [String] = [], failed: [String] = []
            for sym in symbols {   // one at a time, to be gentle with Yahoo
                switch await StockFetcher.fetch(sym) {
                case .success(let q): got[sym] = q
                case .failure(.notFound): unknown.append(sym)
                case .failure(.failed(let why)): failed.append("\(sym) (\(why))")
                }
            }
            let (g, u, f) = (got, unknown, failed)
            await MainActor.run {
                for (k, v) in g { self.cache.stocks[k] = v }
                self.cache.stocks = self.cache.stocks.filter { symbols.contains($0.key) }
                if !g.isEmpty { self.cache.stocksAt = Date().timeIntervalSince1970 }
                self.unknownSymbols = u
                self.stocksError = f.isEmpty ? nil : "Couldn't update " + f.joined(separator: ", ")
                if !f.isEmpty { wlog("stocks: \(self.stocksError!); keeping the last values") }
                if !u.isEmpty { wlog("stocks: Yahoo doesn't know \(u.joined(separator: ", "))") }
                self.stocksBusy = false
                self.saveCache()
                done()
            }
        }
    }

    func refreshCars(done: @escaping () -> Void) {
        let token = Tessie.token
        guard !carsBusy else { return }
        guard !token.isEmpty else { carsError = nil; done(); return }
        carsBusy = true
        Task {
            let r = await Tessie.fetch(token: token)
            await MainActor.run {
                switch r {
                case .success(let cars):
                    self.cache.cars = cars; self.cache.carsAt = Date().timeIntervalSince1970; self.carsError = nil
                case .failure(.badToken):
                    self.carsError = "Tessie didn't accept the access token"
                case .failure(.failed(let why)):
                    self.carsError = why
                }
                if let e = self.carsError { wlog("Tesla: \(e); keeping the last values") }
                self.carsBusy = false
                self.saveCache()
                done()
            }
        }
    }

    /// The object handed to the page's wallSetData().
    func payload(_ s: AppSettings, wallpaper: String?) -> [String: Any] {
        let night = s.nightDimming && s.nightStart != s.nightEnd
        var d: [String: Any] = [
            "WALL_SETTINGS": [
                "nightStart": night ? s.nightStart : 0,
                "nightEnd": night ? s.nightEnd : 0,
                "h24": s.use24h,
                "wallpaper": wallpaper ?? NSNull(),
                "layout": s.layout.flatMap { l in (try? JSONEncoder().encode(l)).flatMap { try? JSONSerialization.jsonObject(with: $0) } } ?? NSNull(),
            ] as [String: Any],
            "NO_CALENDAR": !s.hasCalendar,
        ]
        let now = Date().timeIntervalSince1970
        d["STOCKS"] = [
            "at": cache.stocksAt ?? NSNull(),
            "pct": s.stocksShowPercent,
            "quotes": StockFetcher.clean(s.stockSymbols).map { sym -> [String: Any] in
                guard let q = cache.stocks[sym] else { return ["s": sym, "missing": true, "unknown": unknownSymbols.contains(sym)] }
                return ["s": sym, "name": q.name, "price": q.price, "prev": q.previousClose, "cur": q.currency ?? "",
                        "open": q.isOpen(at: now), "spark": q.spark]
            },
        ] as [String: Any]
        let hasToken = !Tessie.token.isEmpty
        d["CARS"] = [
            "at": cache.carsAt ?? NSNull(),
            "noToken": !hasToken,
            "error": carsError ?? NSNull(),
            "cars": hasToken ? cache.cars.map { c -> [String: Any] in
                ["name": c.name, "level": c.level, "unit": c.unit, "charging": c.charging,
                 "range": (s.teslaRange == "rated" ? c.range : s.teslaRange == "estimated" ? c.estRange : nil) ?? NSNull(),
                 "mins": c.minutesToFull, "limit": c.limit, "at": c.at, "state": c.state ?? ""]
            } : [],
        ] as [String: Any]
        if let w = cache.weather, cache.weatherKey == Self.weatherKey(s),
           let o = try? JSONSerialization.jsonObject(with: w) {
            d["WEATHER"] = o; d["WEATHER_AT"] = cache.weatherAt ?? NSNull()
        } else {
            d["WEATHER"] = NSNull()
        }
        let feeds = s.icalURLs.compactMap { cache.ics[$0]?.base64EncodedString() }
        if feeds.isEmpty { d["ICS_FEEDS"] = NSNull() }
        else { d["ICS_FEEDS"] = feeds; d["CALENDAR_AT"] = cache.icsAt ?? NSNull() }
        if !s.googleFeedURL.isEmpty, let g = cache.gcal, let o = Self.parseGoogleFeed(g) {
            d["GCAL"] = o; d["GCAL_AT"] = cache.gcalAt ?? NSNull()
        } else {
            d["GCAL"] = NSNull()
        }
        return d
    }
}
