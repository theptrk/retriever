import Foundation

enum SearchScope: String, Codable, CaseIterable, Sendable {
    case applications = "Applications", downloads = "Downloads"
    var roots: [URL] {
        switch self {
        case .applications:
            return [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        case .downloads:
            return [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")]
        }
    }
}
struct SearchEntry: Codable, Identifiable, Sendable {
    var path: String
    var name: String
    var scope: SearchScope
    var id: String { path }
}
struct IndexSnapshot: Codable, Sendable {
    var entries: [SearchEntry] = []
    var refreshed: [String: Date] = [:]
}
enum SearchEngine {
    static func results(_ entries: [SearchEntry], query: String, scope: SearchScope?) -> [SearchEntry] {
        let terms = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return [] }
        return entries.compactMap { entry -> (SearchEntry, Int)? in
            guard scope == nil || entry.scope == scope else { return nil }
            let name = entry.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard terms.allSatisfy({ name.contains($0) }) else { return nil }
            let joined = terms.joined(separator: " ")
            let score = name == joined ? 3 : name.hasPrefix(joined) ? 2 : 1
            return (entry, score)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            let order = $0.0.name.localizedStandardCompare($1.0.name)
            return order == .orderedSame ? $0.0.path < $1.0.path : order == .orderedAscending
        }.prefix(80).map(\.0)
    }
    static func scan(_ scope: SearchScope, roots: [URL]? = nil) -> (entries: [SearchEntry], errors: [String]) {
        let fm = FileManager.default
        var entries: [SearchEntry] = []
        var errors: [String] = []
        for root in roots ?? scope.roots {
            guard fm.fileExists(atPath: root.path) else { continue }
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, error in
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                return true
            }) else { errors.append("Could not read \(root.path)"); continue }
            for case let url as URL in walker {
                if scope == .applications && url.pathExtension.lowercased() != "app" { continue }
                entries.append(SearchEntry(path: url.path, name: scope == .applications ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent, scope: scope))
            }
        }
        return (entries, errors)
    }
}
