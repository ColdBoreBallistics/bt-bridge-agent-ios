import Foundation

/// Broker-IP history in UserDefaults (most-recent-first, deduped, max 5).
enum Prefs {
    private static let key = "ip_history"
    private static let maxHistory = 5

    static func loadHosts() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func saveHost(_ host: String) {
        var hosts = loadHosts().filter { $0 != host }
        hosts.insert(host, at: 0)
        if hosts.count > maxHistory { hosts = Array(hosts.prefix(maxHistory)) }
        UserDefaults.standard.set(hosts, forKey: key)
    }
}
