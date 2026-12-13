import Foundation

struct SearchScope: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }

    static let applications = Self(rawValue: "Applications")
    static let downloads = Self(rawValue: "Downloads")
    static let desktop = Self(rawValue: "Desktop")
    static let documents = Self(rawValue: "Documents")
    static let systemSettings = Self(rawValue: "System Settings")
    static let allCases = [applications, downloads, desktop, documents]
    static let defaults: Set<Self> = [applications, downloads]

    init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    var roots: [URL] {
        let files = FileManager.default
        switch self {
        case .applications:
            return [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications")]
                + files.urls(for: .applicationDirectory, in: .userDomainMask).filter { files.fileExists(atPath: $0.path) }
        case .downloads: return files.urls(for: .downloadsDirectory, in: .userDomainMask)
        case .desktop: return files.urls(for: .desktopDirectory, in: .userDomainMask)
        case .documents: return files.urls(for: .documentDirectory, in: .userDomainMask)
        default: return []
        }
    }
}

struct AddedLocation: Codable, Sendable {
    let scope: SearchScope
    let path: String
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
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
    var isSystemSetting: Bool { scope == .systemSettings }
    static let appearance = Self(
        path: "x-apple.systempreferences:com.apple.Appearance-Settings.extension",
        name: "Appearance",
        scope: .systemSettings,
        aliases: ["Dark", "Dark Mode", "Light Mode"]
    )
    func subtitle(location: String) -> String {
        if isSystemSetting { return "System Settings · Light, Dark, and Auto" }
        if scope == .applications { return "Application" }
        let ext = URL(fileURLWithPath: path).pathExtension.uppercased()
        var parts = [isDirectory == true ? "Folder" : ext.isEmpty ? "File" : ext, location]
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
    var enabledLocations: Set<SearchScope>? = nil
    var addedLocations: [AddedLocation]? = nil
    var learnsFromOpens: Bool? = nil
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
        if entry.isSystemSetting { return settingsScore(entry, query: query) }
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
    private static func settingsScore(_ entry: SearchEntry, query: String) -> Int? {
        guard query.count >= 3 else { return nil }
        let names = ([entry.name] + (entry.aliases ?? [])).map(normalized)
        let phrase = query.trimmingCharacters(in: CharacterSet(charactersIn: "?!"))
            .trimmingCharacters(in: .whitespaces)
        if names.contains(phrase) { return 550 }
        for prefix in ["how to ", "how do i ", "how can i "] where phrase.hasPrefix(prefix) {
            let request = String(phrase.dropFirst(prefix.count))
            for action in ["change to ", "switch to ", "turn on ", "enable ", "open "] where request.hasPrefix(action) {
                if names.contains(String(request.dropFirst(action.count))) { return 550 }
            }
        }
        return names.contains(where: { $0.hasPrefix(query) }) ? 400 : nil
    }
    static func results(_ entries: [SearchEntry], query: String, scope: SearchScope?, usage: [String: UseRecord] = [:], enabled: Set<SearchScope>? = nil) -> [SearchEntry] {
        let query = normalized(query)
        guard !query.isEmpty else { return [] }
        let ranked = entries.compactMap { entry -> (entry: SearchEntry, score: Int, opened: Date)? in
            guard enabled?.contains(entry.scope) != false, scope == nil || entry.scope == scope,
                  let score = score(entry, query: query) else { return nil }
            let opened = usage[usageKey(query, entry.path)]?.lastUsed ?? .distantPast
            return (entry, score, opened)
        }.sorted {
            if $0.opened != $1.opened { return $0.opened > $1.opened }
            if $0.score != $1.score { return $0.score > $1.score }
            let order = $0.entry.name.localizedStandardCompare($1.entry.name)
            if order != .orderedSame { return order == .orderedAscending }
            if $0.entry.path != $1.entry.path { return $0.entry.path < $1.entry.path }
            if ($0.entry.scope == .applications) != ($1.entry.scope == .applications) {
                return $0.entry.scope == .applications
            }
            return $0.entry.scope.rawValue < $1.entry.scope.rawValue
        }
        var seen = Set<String>()
        var results: [SearchEntry] = []
        for candidate in ranked where seen.insert(candidate.entry.path).inserted {
            results.append(candidate.entry)
            if results.count == 80 { break }
        }
        return results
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
            do {
                guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    errors.append("Not a folder: \(root.lastPathComponent)")
                    continue
                }
            } catch {
                errors.append("Could not access \(root.lastPathComponent): \(error.localizedDescription)")
                continue
            }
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
