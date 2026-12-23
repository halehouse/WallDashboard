import Foundation

struct StockQuote: Codable, Equatable {
    var symbol: String
    var name: String
    var price: Double
    var previousClose: Double
    var currency: String?
    var marketStart: Double?    // current/last regular session (seconds since 1970)
    var marketEnd: Double?
    var spark: [Double]         // today's closes, 5-minute steps
    var fetchedAt: Double

    func isOpen(at now: Double) -> Bool {
        guard let s = marketStart, let e = marketEnd else { return false }
        return now >= s && now < e
    }
}

/// Yahoo Finance chart endpoint (unofficial, free, no key). Failures keep the last values.
enum StockFetcher {
    /// Yahoo answers 429 to full browser user-agent strings but accepts a short one.
    static let userAgent = "Mozilla/5.0"

    static func clean(_ symbols: [String]) -> [String] {
        var seen = Set<String>()
        return symbols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    enum Failure: Error { case notFound, failed(String) }

    static func fetch(_ symbol: String) async -> Result<StockQuote, Failure> {
        let enc = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-="))) ?? symbol
        var lastError = "no answer"
        for host in ["query1", "query2"] {
            guard let url = URL(string: "https://\(host).finance.yahoo.com/v8/finance/chart/\(enc)?range=1d&interval=5m") else { break }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await DataStore.session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let chart = obj?["chart"] as? [String: Any]
                if let err = chart?["error"] as? [String: Any], (err["code"] as? String) == "Not Found" { return .failure(.notFound) }
                guard code == 200, let r = (chart?["result"] as? [[String: Any]])?.first,
                      let meta = r["meta"] as? [String: Any],
                      let price = (meta["regularMarketPrice"] as? NSNumber)?.doubleValue else {
                    lastError = "HTTP \(code)"; continue
                }
                let prev = (meta["chartPreviousClose"] as? NSNumber)?.doubleValue
                    ?? (meta["previousClose"] as? NSNumber)?.doubleValue ?? price
                let regular = (meta["currentTradingPeriod"] as? [String: Any])?["regular"] as? [String: Any]
                let quote = ((r["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first
                let closes = (quote?["close"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
                let name = (meta["shortName"] as? String) ?? (meta["longName"] as? String) ?? symbol
                return .success(StockQuote(symbol: symbol, name: name, price: price, previousClose: prev,
                                           currency: meta["currency"] as? String,
                                           marketStart: (regular?["start"] as? NSNumber)?.doubleValue,
                                           marketEnd: (regular?["end"] as? NSNumber)?.doubleValue,
                                           spark: closes, fetchedAt: Date().timeIntervalSince1970))
            } catch {
                lastError = error.localizedDescription
            }
        }
        return .failure(.failed(lastError))
    }
}
