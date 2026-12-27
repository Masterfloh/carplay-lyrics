import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct LyricsRecord: Codable, Sendable {
    public var id: Int
    public var trackName: String
    public var artistName: String
    public var albumName: String
    public var duration: Double
    public var instrumental: Bool
    public var plainLyrics: String?
    public var syncedLyrics: String?
    public init(id: Int, trackName: String, artistName: String, albumName: String = "", duration: Double,
                instrumental: Bool = false, plainLyrics: String? = nil, syncedLyrics: String? = nil) {
        self.id = id; self.trackName = trackName; self.artistName = artistName; self.albumName = albumName
        self.duration = duration; self.instrumental = instrumental; self.plainLyrics = plainLyrics; self.syncedLyrics = syncedLyrics
    }
    /// Community data: only the ID is required, so one incomplete record cannot spoil a whole search.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(Int.self, forKey: .id),
                  trackName: (try? c.decode(String.self, forKey: .trackName)) ?? "",
                  artistName: (try? c.decode(String.self, forKey: .artistName)) ?? "",
                  albumName: (try? c.decode(String.self, forKey: .albumName)) ?? "",
                  duration: (try? c.decode(Double.self, forKey: .duration)) ?? 0,
                  instrumental: (try? c.decode(Bool.self, forKey: .instrumental)) ?? false,
                  plainLyrics: try? c.decode(String.self, forKey: .plainLyrics),
                  syncedLyrics: try? c.decode(String.self, forKey: .syncedLyrics))
    }
    public var result: LyricsResult {
        if instrumental { return LyricsResult(status: .instrumental, sourceID: id) }
        let lines = LRCParser.parse(syncedLyrics ?? "")
        if lines.contains(where: { !$0.text.isEmpty }) { return LyricsResult(status: .synced, lines: lines, sourceID: id) }
        return LyricsResult(status: (plainLyrics?.isEmpty == false) ? .unsynced : .notFound, sourceID: id)
    }
}
public enum LyricsMatcher {
    /// Removes what Spotify appends without changing the recording: featured artists and remaster notes.
    public static func searchTitle(_ value: String) -> String {
        var title = value
        for pattern in [#"(?i)\s*[\(\[](?:feat\.?|ft\.?|featuring|with)\s[^\)\]]*[\)\]]"#,
                        #"(?i)\s+(?:feat\.?|ft\.?|featuring)\s+(?:(?!\s-\s).)*"#,
                        #"(?i)\s*[\(\[](?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?(?:\s+version)?(?:\s+\d{4})?[\)\]]"#,
                        #"(?i)\s+-\s+(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?(?:\s+version)?(?:\s+\d{4})?\s*$"#] {
            title = title.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? value : title
    }
    public static func normalized(_ value: String) -> String {
        let folded = searchTitle(value).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        // Titles made only of symbols still have to differ from each other.
        return words.isEmpty ? folded.trimmingCharacters(in: .whitespaces) : words
    }
    public static func score(_ record: LyricsRecord, track: Track, tolerance: Double = 3) -> Double? {
        guard record.duration.isFinite, abs(record.duration - track.duration) <= tolerance,
              // "U & I" and "U&I" are the same title, so spacing does not count.
              normalized(record.trackName).filter({ $0 != " " }) == normalized(track.title).filter({ $0 != " " }) else { return nil }
        let candidate = Set(normalized(record.artistName).split(separator: " ").map(String.init))
        let match = track.artists.contains { artist in
            let words = Set(normalized(artist).split(separator: " ").map(String.init))
            return !words.isEmpty && words.isSubset(of: candidate)
        }
        guard match else { return nil }
        // Synced lyrics outweigh everything else: another release of the same recording is more useful than plain text.
        return 100 - abs(record.duration - track.duration) * 5
            + (normalized(record.albumName) == normalized(track.album) ? 10 : 0)
            + (record.syncedLyrics?.isEmpty == false ? 50 : 0)
    }
    public static func best(_ records: [LyricsRecord], track: Track) -> LyricsRecord? {
        var best: LyricsRecord?
        var bestScore = -Double.infinity
        for record in records {
            guard let value = score(record, track: track) else { continue }
            if value > bestScore || (value == bestScore && record.id < (best?.id ?? .max)) {
                best = record; bestScore = value
            }
        }
        return best
    }
}

public struct LRCLIBClient: Sendable {
    private let http: any HTTPTransport
    public init(http: any HTTPTransport) { self.http = http }
    public func lyrics(for track: Track, now: Date) async throws -> LyricsResult {
        var fields = ["track_name": track.title, "artist_name": track.artists.joined(separator: ", "), "album_name": track.album]
        if (1...3600).contains(track.duration) { fields["duration"] = String(track.duration) }
        var exact: LyricsRecord?
        do {
            let record = try HTTPValidation.decode(LyricsRecord.self, response: try await request("get", fields: fields, now: now))
            if LyricsMatcher.score(record, track: track) != nil { exact = record }
        } catch APIError.notFound { /* Only a metadata miss warrants a search; other errors are reported. */ }
        if let exact, [.synced, .instrumental].contains(exact.result.status) { return exact.result }
        // Records name artists differently ("A", "A & B", "A feat. B"), so search only for the main one.
        let search = ["track_name": LyricsMatcher.searchTitle(track.title), "artist_name": track.artists.first ?? ""]
        let candidates = try HTTPValidation.decode([LyricsRecord].self, response: try await request("search", fields: search, now: now))
        return LyricsMatcher.best(candidates + (exact.map { [$0] } ?? []), track: track)?.result ?? LyricsResult(status: .notFound)
    }
    private func request(_ endpoint: String, fields: [String: String], now: Date) async throws -> HTTPResponse {
        var components = URLComponents(string: "https://lrclib.net/api/" + endpoint)!
        components.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.setValue("CarPlayLyrics/1.0 (https://github.com/Masterfloh/carplay-lyrics)", forHTTPHeaderField: "User-Agent")
        let response = try await http.send(request)
        try HTTPValidation.validate(response, now: now)
        return response
    }
}

public actor LyricsRepository {
    private struct Cached: Codable { var key: String; var result: LyricsResult; var expires: Date; var used: Date }
    private let store: any DataStore
    private let client: LRCLIBClient
    private var entries: [Cached]?
    private var blockedUntil = Date.distantPast
    public init(store: any DataStore, client: LRCLIBClient) { self.store = store; self.client = client }
    public var count: Int { entries?.count ?? 0 }
    public func lookup(_ track: Track, now: Date) async throws -> LyricsResult {
        if entries == nil {
            let data = (try? await store.read("lyrics-cache")) ?? nil
            entries = data.flatMap { try? JSONDecoder().decode([Cached].self, from: $0) } ?? []
        }
        entries?.removeAll { $0.expires <= now }
        if let index = entries?.firstIndex(where: { $0.key == track.cacheKey }) {
            entries?[index].used = now
            return entries![index].result
        }
        guard now >= blockedUntil else { throw APIError.throttled(until: blockedUntil) }
        let result: LyricsResult
        do { result = try await client.lyrics(for: track, now: now) }
        catch APIError.throttled(let until) { blockedUntil = until; throw APIError.throttled(until: until) }
        let lifetime: Double = result.status == .notFound ? 6 * 3600 : 7 * 86400
        entries?.removeAll { $0.key == track.cacheKey }
        entries?.append(Cached(key: track.cacheKey, result: result, expires: now.addingTimeInterval(lifetime), used: now))
        entries?.sort { $0.used > $1.used }
        if let count = entries?.count, count > 40 { entries?.removeLast(count - 40) }
        // Bound both record count and encoded size; oversized results remain usable for this song only.
        while let values = entries, try JSONEncoder().encode(values).count > 1_500_000, !values.isEmpty { entries?.removeLast() }
        // The cache is a convenience: a full disk must not hide lyrics that were just found.
        try? await store.write(JSONEncoder().encode(entries ?? []), for: "lyrics-cache")
        return result
    }
}

public actor DirectoryStore: DataStore {
    private let directory: URL
    public init(directory: URL) { self.directory = directory }
    private func url(_ key: String) throws -> URL {
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { throw APIError.malformed }
        return directory.appendingPathComponent(key + ".json")
    }
    public func read(_ key: String) throws -> Data? {
        let path = try url(key)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try Data(contentsOf: path)
    }
    public func write(_ data: Data?, for key: String) throws {
        let path = try url(key)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data { try data.write(to: path, options: .atomic) }
        else if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }
}
