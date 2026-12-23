import Foundation

/// One car's battery, as last reported to Tessie.
struct CarState: Codable, Equatable {
    var vin: String
    var name: String
    var level: Double          // %
    var range: Double          // rated (EPA) range, in `unit`
    var estRange: Double?      // estimated from recent driving, in `unit`
    var unit: String           // "mi" or "km"
    var charging: String       // Tesla's charging_state: Charging, Complete, Stopped, Disconnected, NoPower, Starting
    var minutesToFull: Int
    var limit: Int             // charge limit %
    var at: Double             // when the car reported it (seconds since 1970)
    var state: String?         // online, asleep, offline
}

/// Reads battery levels from Tessie (tessie.com). Tessie returns its last copy of each car's state,
/// so checking doesn't wake the cars.
enum Tessie {
    enum Failure: Error { case badToken, failed(String) }

    /// The access token lives in its own file (owner-only), not in settings.json. Not the Keychain:
    /// the app isn't Developer ID signed, so every update would ask for the Keychain password again.
    static var tokenFile: URL { Paths.support.appendingPathComponent("tessie-token") }

    static var token: String {
        get { ((try? String(contentsOf: tokenFile, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set {
            let t = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { try? FileManager.default.removeItem(at: tokenFile); return }
            try? Data(t.utf8).write(to: tokenFile, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
        }
    }

    static func fetch(token: String) async -> Result<[CarState], Failure> {
        var req = URLRequest(url: URL(string: "https://api.tessie.com/vehicles?only_active=true")!, timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await DataStore.session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 || code == 403 { return .failure(.badToken) }
            guard code == 200 else { return .failure(.failed("Tessie answered with error \(code)")) }
            guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = j["results"] as? [[String: Any]] else { return .failure(.failed("Tessie's answer wasn't understood")) }
            return .success(results.compactMap(parse))
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    static func parse(_ v: [String: Any]) -> CarState? {
        let s = v["last_state"] as? [String: Any] ?? [:]
        guard let c = s["charge_state"] as? [String: Any],
              let level = num(c["battery_level"]) ?? num(c["usable_battery_level"]) else { return nil }
        let vin = v["vin"] as? String ?? s["vin"] as? String ?? ""
        let vs = s["vehicle_state"] as? [String: Any] ?? [:]
        let name = [s["display_name"], vs["vehicle_name"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "Tesla"
        let km = ((s["gui_settings"] as? [String: Any])?["gui_distance_units"] as? String ?? "").hasPrefix("km")
        let miles = num(c["battery_range"]) ?? 0          // Tesla always reports miles
        let estMiles = num(c["est_battery_range"])
        let conv = { (m: Double) in (km ? m * 1.609344 : m).rounded() }
        var at = num(c["timestamp"]) ?? Date().timeIntervalSince1970
        if at > 1e11 { at /= 1000 }                         // milliseconds
        return CarState(vin: vin, name: name, level: level.rounded(),
                        range: conv(miles), estRange: estMiles.map(conv), unit: km ? "km" : "mi",
                        charging: c["charging_state"] as? String ?? "",
                        minutesToFull: Int(num(c["minutes_to_full_charge"]) ?? 0),
                        limit: Int(num(c["charge_limit_soc"]) ?? 0), at: at, state: s["state"] as? String)
    }

    private static func num(_ x: Any?) -> Double? {
        if let n = x as? NSNumber { return n.doubleValue }
        if let s = x as? String { return Double(s) }
        return nil
    }
}
