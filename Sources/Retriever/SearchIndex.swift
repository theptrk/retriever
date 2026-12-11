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
    var aliases: [String]? = nil
    var modified: Date? = nil
    var bytes: Int64? = nil
    var isDirectory: Bool? = nil
    var id: String { path }
    var subtitle: String {
        if scope == .applications { return "Application" }
        let ext = URL(fileURLWithPath: path).pathExtension.uppercased()
        var parts = [isDirectory == true ? "Folder" : ext.isEmpty ? "File" : ext, "Downloads"]
        if let bytes, isDirectory != true { parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        if let modified { parts.append(modified.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }
}
struct UseRecord: Codable, Sendable {
    var count: Int = 0
    var lastUsed: Date = .distantPast
}
struct IndexSnapshot: Codable, Sendable {
    var entries: [SearchEntry] = []
    var refreshed: [String: Date] = [:]
    var usage: [String: UseRecord]? = nil
}
enum SearchEngine {
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    static func usageKey(_ query: String, _ path: String) -> String { normalized(query) + "\u{0}" + path }
    static func initials(_ name: String) -> String {
        String(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).compactMap(\.first)).lowercased()
    }
    // At most one insertion, deletion, substitution, or adjacent transposition.
    static func oneEdit(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        guard abs(a.count - b.count) <= 1 else { return false }
        if a.count == b.count {
            let diffs = a.indices.filter { a[$0] != b[$0] }
            if diffs.count <= 1 { return true }
            return diffs.count == 2 && diffs[1] == diffs[0] + 1 && a[diffs[0]] == b[diffs[1]] && a[diffs[1]] == b[diffs[0]]
        }
        let short = a.count < b.count ? a : b, long = a.count < b.count ? b : a
        var i = 0, j = 0, skipped = false
        while i < short.count && j < long.count {
            if short[i] == long[j] { i += 1; j += 1 }
            else if !skipped { skipped = true; j += 1 }
            else { return false }
        }
        return true
    }
    static func score(_ entry: SearchEntry, query: String) -> Int? {
        let terms = query.split(separator: " ").map(String.init)
        return ([entry.name] + (entry.aliases ?? [])).compactMap { candidate -> Int? in
            let name = normalized(candidate)
            if name == query { return 500 }
            if name.hasPrefix(query) { return 400 }
            if terms.allSatisfy({ name.contains($0) }) { return 300 }
            guard entry.scope == .applications else { return nil }
            if query.count >= 2 && initials(candidate) == query { return 200 }
            if query.count >= 4 && !query.contains(" ") && name.split(separator: " ").contains(where: { oneEdit(query, String($0)) }) { return 100 }
            return nil
        }.max()
    }
    static func results(_ entries: [SearchEntry], query: String, scope: SearchScope?, usage: [String: UseRecord] = [:], now: Date = Date()) -> [SearchEntry] {
        let query = normalized(query)
        guard !query.isEmpty else { return [] }
        return entries.compactMap { entry -> (SearchEntry, Int, Double)? in
            guard scope == nil || entry.scope == scope, let score = score(entry, query: query) else { return nil }
            let record = usage[usageKey(query, entry.path)]
            let learned = record.map { log2(Double($0.count) + 1) + max(0, 1 - now.timeIntervalSince($0.lastUsed) / (7 * 86400)) } ?? 0
            return (entry, score, learned)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.2 != $1.2 { return $0.2 > $1.2 }
            let order = $0.0.name.localizedStandardCompare($1.0.name)
            return order == .orderedSame ? $0.0.path < $1.0.path : order == .orderedAscending
        }.prefix(80).map(\.0)
    }
    static func highlightRanges(in name: String, query: String) -> [Range<String.Index>] {
        let terms = query.split(whereSeparator: { $0.isWhitespace })
        var ranges: [Range<String.Index>] = []
        for term in terms {
            var start = name.startIndex
            while start < name.endIndex, let range = name.range(of: String(term), options: [.caseInsensitive, .diacriticInsensitive], range: start..<name.endIndex) {
                ranges.append(range); start = range.upperBound
            }
        }
        if ranges.isEmpty && initials(name) == normalized(query) {
            var boundary = true
            for i in name.indices {
                if name[i].isLetter || name[i].isNumber {
                    if boundary { ranges.append(i..<name.index(after: i)) }; boundary = false
                } else { boundary = true }
            }
        }
        return ranges
    }
    static func scan(_ scope: SearchScope, roots: [URL]? = nil) -> (entries: [SearchEntry], errors: [String]) {
        let fm = FileManager.default
        var entries: [SearchEntry] = []
        var errors: [String] = []
        for root in roots ?? scope.roots {
            guard fm.fileExists(atPath: root.path) else { continue }
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, error in
                let ns = error as NSError
                let denied = ns.code == NSFileReadNoPermissionError || (ns.domain == NSPOSIXErrorDomain && [1, 13].contains(ns.code))
                errors.append(denied ? "Permission needed for \(url.lastPathComponent). Allow folder access in System Settings → Privacy & Security → Files and Folders." : "\(url.lastPathComponent): \(error.localizedDescription)")
                return true
            }) else { errors.append("Could not read \(root.path)"); continue }
            for case let url as URL in walker {
                if scope == .applications && url.pathExtension.lowercased() != "app" { continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                let filename = scope == .applications ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
                var name = filename
                var aliases: [String] = []
                if scope == .applications {
                    let bundle = Bundle(url: url)
                    let display = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    let finderName = fm.displayName(atPath: url.path)
                    name = display ?? (finderName.hasSuffix(".app") ? String(finderName.dropLast(4)) : finderName)
                    aliases = [filename, bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String].compactMap { $0 }.filter { $0 != name }
                    walker.skipDescendants()
                }
                entries.append(SearchEntry(path: url.path, name: name, scope: scope, aliases: aliases, modified: values?.contentModificationDate, bytes: values?.fileSize.map(Int64.init), isDirectory: values?.isDirectory))
            }
        }
        return (entries, errors)
    }
}
