import Foundation

/// Where PortConnect keeps its data. `PORTCONNECT_HOME` overrides the location (used by CI).
public enum Paths {
    public static let root: URL = {
        if let custom = ProcessInfo.processInfo.environment["PORTCONNECT_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("PortConnect", isDirectory: true)
    }()

    public static var runtimes: URL { root.appendingPathComponent("Runtimes", isDirectory: true) }
    public static var bottles: URL { root.appendingPathComponent("Bottles", isDirectory: true) }
    public static var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }
    public static var downloads: URL { root.appendingPathComponent("Downloads", isDirectory: true) }
    public static var components: URL { root.appendingPathComponent("Components", isDirectory: true) }

    /// Launchpad / Finder shortcuts for games.
    public static var shortcuts: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/PortConnect", isDirectory: true)
    }

    @discardableResult
    public static func ensure(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension FileManager {
    func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Breadth-first search for a directory satisfying `predicate`, up to `maxDepth` levels below `root`.
    func findDirectory(under root: URL, maxDepth: Int, where predicate: (URL) -> Bool) -> URL? {
        var level = [root]
        for _ in 0...maxDepth {
            var next: [URL] = []
            for dir in level {
                if predicate(dir) { return dir }
                let children = (try? contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
                for child in children where isDirectory(child) {
                    let isLink = (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
                    if !isLink { next.append(child) }
                }
            }
            level = next
            if level.isEmpty { break }
        }
        return nil
    }
}

public extension String {
    /// A filesystem-friendly identifier made from a display name.
    var slug: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let latin = self.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? self
        let parts = latin.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(parts).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "bottle" : String(collapsed.prefix(48))
    }
}
