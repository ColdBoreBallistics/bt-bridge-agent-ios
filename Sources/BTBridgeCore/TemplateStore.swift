import Foundation

/// Persists templates to disk + an in-memory cache, keyed by (id, version).
/// Layout: <root>/<namespace>/<local>/<version>.json — id splits on the first
/// '.' (namespace fallback "unknown"). Mirrors the Android TemplateStore,
/// including its SAFE_ID/SAFE_VERSION validation and path-traversal containment.
public final class TemplateStore {
    private let root: URL
    private var cache: [String: [String: Any]] = [:]   // key = "\(id)\u{0}\(version)"

    private static let safeId = try! NSRegularExpression(pattern: "^[a-z0-9]+([._-][a-z0-9]+)*$")
    private static let safeVersion = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9._-]*$")

    public init(root: URL) {
        self.root = root
        loadFromDisk()
    }

    private func key(_ id: String, _ version: String) -> String { "\(id)\u{0}\(version)" }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return re.firstMatch(in: s, range: range) != nil
    }

    private func fileFor(id: String, version: String) -> URL {
        let parts = id.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let namespace = parts.count == 2 ? String(parts[0]) : "unknown"
        let local = parts.count == 2 ? String(parts[1]) : id
        return root.appendingPathComponent(namespace)
                   .appendingPathComponent(local)
                   .appendingPathComponent("\(version).json")
    }

    @discardableResult
    public func save(id: String, version: String, content: String) -> Bool {
        guard !id.isEmpty, !version.isEmpty else { return false }
        guard Self.matches(Self.safeId, id), Self.matches(Self.safeVersion, version) else { return false }
        guard let data = content.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        let file = fileFor(id: id, version: version)

        // Defense-in-depth: canonical path must stay under root.
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalFile = file.standardizedFileURL.resolvingSymlinksInPath().path
        guard canonicalFile.hasPrefix(canonicalRoot + "/") || canonicalFile.hasPrefix(canonicalRoot) else {
            return false
        }

        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted])
            try pretty.write(to: file)
            cache[key(id, version)] = obj
            return true
        } catch {
            return false
        }
    }

    public func get(id: String, version: String) -> [String: Any]? {
        cache[key(id, version)]
    }

    public func localVersions() -> [TemplateRef] {
        cache.keys.compactMap { k in
            let comps = k.components(separatedBy: "\u{0}")
            guard comps.count == 2 else { return nil }
            return TemplateRef(id: comps[0], version: comps[1])
        }
    }

    public func loadFromDisk() {
        cache.removeAll()
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            // Reconstruct (id, version) from the path: <root>/<ns>/<local>/<version>.json
            let version = url.deletingPathExtension().lastPathComponent
            let local = url.deletingLastPathComponent().lastPathComponent
            let namespace = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            let id = namespace == "unknown" ? local : "\(namespace).\(local)"
            guard Self.matches(Self.safeId, id), Self.matches(Self.safeVersion, version) else { continue }
            cache[key(id, version)] = obj
        }
    }
}
