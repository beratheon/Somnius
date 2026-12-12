import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

// MARK: - Letterboxd Film Entry & Profile Models
struct LetterboxdFilmEntry: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(normalizedTitleKey)|\(year ?? 0)|\(isWatchlist ? "w" : "l")" }
    let title: String
    let year: Int?
    let rating: Double?       // 0.5 ... 5.0 stars
    let tmdbId: String?       // Often embedded directly in Letterboxd RSS (<tmdb:movieId>)
    let letterboxdURI: String?
    let watchedDate: Date?
    let isLiked: Bool
    let isWatchlist: Bool
    let isRewatch: Bool

    init(
        title: String,
        year: Int?,
        rating: Double?,
        tmdbId: String?,
        letterboxdURI: String?,
        watchedDate: Date?,
        isLiked: Bool,
        isWatchlist: Bool,
        isRewatch: Bool = false
    ) {
        self.title = title
        self.year = year
        self.rating = rating
        self.tmdbId = tmdbId
        self.letterboxdURI = letterboxdURI
        self.watchedDate = watchedDate
        self.isLiked = isLiked
        self.isWatchlist = isWatchlist
        self.isRewatch = isRewatch
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.title = try c.decode(String.self, forKey: .title)
        self.year = try c.decodeIfPresent(Int.self, forKey: .year)
        self.rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        self.tmdbId = try c.decodeIfPresent(String.self, forKey: .tmdbId)
        self.letterboxdURI = try c.decodeIfPresent(String.self, forKey: .letterboxdURI)
        self.watchedDate = try c.decodeIfPresent(Date.self, forKey: .watchedDate)
        self.isLiked = (try? c.decode(Bool.self, forKey: .isLiked)) ?? false
        self.isWatchlist = (try? c.decode(Bool.self, forKey: .isWatchlist)) ?? false
        self.isRewatch = (try? c.decodeIfPresent(Bool.self, forKey: .isRewatch)) ?? false
    }

    var normalizedTitleKey: String {
        title.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }
}

struct LetterboxdProfileData: Codable, Equatable {
    var username: String?
    var lastSynced: Date
    var entries: [LetterboxdFilmEntry]
    var resolvedFavorites: [MediaItem]   // Top 4.5★–5.0★ films resolved to rich TMDB MediaItems
    var resolvedWatchlist: [MediaItem]   // Letterboxd watchlist films resolved to TMDB MediaItems
    var importSource: String             // "live", "csv", "zip", or "live+zip"
    var remoteReportedTotalFilms: Int?   // Exact total films reported by Letterboxd /films/ header

    var totalLogged: Int { entries.filter { !$0.isWatchlist }.count }
    var ratedCount: Int { entries.filter { !$0.isWatchlist && ($0.rating ?? 0) > 0 }.count }
    var likedCount: Int { entries.filter { !$0.isWatchlist && $0.isLiked }.count }
    var rewatchCount: Int { entries.filter { !$0.isWatchlist && $0.isRewatch }.count }
    var watchlistCount: Int { entries.filter { $0.isWatchlist }.count }
    var fiveStarCount: Int { entries.filter { !$0.isWatchlist && ($0.rating ?? 0) >= 4.5 }.count }

    /// True when Letterboxd reports more total films than public unchallenged pages expose (e.g. 400+ library)
    /// so we can prompt a 1-time official Letterboxd ZIP backfill that merges permanently with live auto-sync!
    var needsOneTimeFullArchiveBackfill: Bool {
        guard let remoteTotal = remoteReportedTotalFilms, remoteTotal > 0 else { return false }
        return remoteTotal > totalLogged + 15
    }

    var averageStarRating: Double? {
        let rated = entries.filter { !$0.isWatchlist }.compactMap(\.rating).filter { $0 > 0 }
        guard !rated.isEmpty else { return nil }
        return rated.reduce(0, +) / Double(rated.count)
    }

    /// Fast lookup set of already-watched film keys (`title` and `tmdbId`) so personalized
    /// Living Catalogs automatically filter out every movie the user already logged on Letterboxd!
    var watchedTitleKeys: Set<String> {
        var set = Set<String>()
        for e in entries where !e.isWatchlist {
            set.insert(e.normalizedTitleKey)
            if let tid = e.tmdbId, !tid.isEmpty {
                set.insert("tmdb:\(tid)")
                set.insert(tid)
            }
        }
        return set
    }

    var dominantDecade: Int? {
        var counts: [Int: Int] = [:]
        for e in entries where !e.isWatchlist {
            if let y = e.year, y >= 1920 && y <= 2035 {
                let dec = (y / 10) * 10
                let weight = (e.rating ?? 3.0) >= 4.0 ? 2 : 1
                counts[dec, default: 0] += weight
            }
        }
        return counts.max(by: { $0.value < $1.value })?.key
    }
}

// MARK: - Letterboxd Import Engine (Live Public Endpoints + Full Official ZIP/CSV Archive)
@MainActor
final class LetterboxdImportEngine: ObservableObject {
    static let shared = LetterboxdImportEngine()

    static let officialExportURL = URL(string: "https://letterboxd.com/settings/data/")!

    @Published private(set) var profile: LetterboxdProfileData? = nil {
        didSet { rebuildEntryIndex() }
    }
    @Published private(set) var isImporting: Bool = false
    @Published private(set) var isSyncingLibrary: Bool = false
    @Published var librarySyncStatus: String? = nil
    @Published var statusMessage: String? = nil
    @Published var statusIsError: Bool = false

    // Fast O(1) lookup tables for instant Watched / ★ Star / ♥ Heart badges on any poster or detail screen!
    private var loggedByTitleYear: [String: LetterboxdFilmEntry] = [:]
    private var loggedByTitle: [String: LetterboxdFilmEntry] = [:]
    private var loggedByTMDB: [String: LetterboxdFilmEntry] = [:]
    private var watchlistByTitle: [String: LetterboxdFilmEntry] = [:]

    private func rebuildEntryIndex() {
        loggedByTitleYear.removeAll(keepingCapacity: true)
        loggedByTitle.removeAll(keepingCapacity: true)
        loggedByTMDB.removeAll(keepingCapacity: true)
        watchlistByTitle.removeAll(keepingCapacity: true)

        guard let entries = profile?.entries else { return }
        for e in entries {
            let norm = e.normalizedTitleKey
            if e.isWatchlist {
                watchlistByTitle[norm] = e
            } else {
                if let yr = e.year {
                    loggedByTitleYear["\(norm)|\(yr)"] = e
                }
                if loggedByTitle[norm] == nil || (e.rating ?? 0) > (loggedByTitle[norm]?.rating ?? 0) {
                    loggedByTitle[norm] = e
                }
                if let tid = e.tmdbId, !tid.isEmpty {
                    loggedByTMDB[tid] = e
                }
            }
        }
    }

    /// O(1) lookup returning the user's Letterboxd log (star rating, ♥ liked, rewatch) for any MediaItem!
    func letterboxdEntry(for item: MediaItem) -> LetterboxdFilmEntry? {
        if let tid = item.cleanTMDBID, let hit = loggedByTMDB[tid] { return hit }
        if let hit = loggedByTMDB[item.id] { return hit }
        let norm = WatchlistManager.normalizedTitleKey(item.title)
        if let yr = item.releaseYear, let hit = loggedByTitleYear["\(norm)|\(yr)"] { return hit }
        if let hit = loggedByTitle[norm] {
            if let itemYr = item.releaseYear, let entryYr = hit.year, abs(itemYr - entryYr) > 2 {
                return nil
            }
            return hit
        }
        return nil
    }

    func isWatchlistedOnLetterboxd(_ item: MediaItem) -> Bool {
        let norm = WatchlistManager.normalizedTitleKey(item.title)
        return watchlistByTitle[norm] != nil
    }

    static func formattedStars(_ rating: Double) -> String {
        let full = Int(rating)
        let half = (rating - Double(full)) >= 0.4
        return String(repeating: "★", count: max(0, min(5, full))) + (half ? "½" : "")
    }

    struct StarBucket: Identifiable {
        let id: String
        let label: String
        let count: Int
        let fraction: Double
    }

    /// Live star distribution histogram for Discover & DNA!
    var starHistogram: [StarBucket] {
        guard let entries = profile?.entries else { return [] }
        let rated = entries.filter { !$0.isWatchlist }.compactMap(\.rating).filter { $0 > 0 }
        guard !rated.isEmpty else { return [] }

        let b5 = rated.filter { $0 >= 4.75 }.count
        let b4 = rated.filter { $0 >= 3.75 && $0 < 4.75 }.count
        let b3 = rated.filter { $0 >= 2.75 && $0 < 3.75 }.count
        let b2 = rated.filter { $0 >= 1.75 && $0 < 2.75 }.count
        let b1 = rated.filter { $0 < 1.75 }.count
        let maxC = max(1, max(b5, max(b4, max(b3, max(b2, b1)))))

        return [
            StarBucket(id: "5", label: "5★", count: b5, fraction: Double(b5) / Double(maxC)),
            StarBucket(id: "4", label: "4–4.5★", count: b4, fraction: Double(b4) / Double(maxC)),
            StarBucket(id: "3", label: "3–3.5★", count: b3, fraction: Double(b3) / Double(maxC)),
            StarBucket(id: "2", label: "2–2.5★", count: b2, fraction: Double(b2) / Double(maxC)),
            StarBucket(id: "1", label: "≤1.5★", count: b1, fraction: Double(b1) / Double(maxC))
        ]
    }

    /// Syncs your Letterboxd Watched films & Watchlist directly into Somnius's WatchlistManager!
    /// - Immediately marks ALL 399+ logged films as Watched across Home, Discover & Detail (0ms).
    /// - Resolves Letterboxd Watchlist & Watched movies into rich poster cards in Somnius (incremental, skips already-synced items!).
    func syncLibraryToSomnius(maxWatchlistBatch: Int = 60, maxWatchedBatch: Int = 60) async {
        guard let p = profile, !p.entries.isEmpty, !isSyncingLibrary else { return }
        isSyncingLibrary = true
        librarySyncStatus = "Syncing \(p.totalLogged) watched & \(p.watchlistCount) watchlist titles…"
        defer { isSyncingLibrary = false }

        // 1. Build comprehensive watched title keys for ALL logged films (instant O(1) badges across the whole app!)
        var allWatchedKeys = Set<String>()
        for e in p.entries where !e.isWatchlist {
            let norm = e.normalizedTitleKey
            allWatchedKeys.insert(norm)
            if let yr = e.year {
                allWatchedKeys.insert("\(norm)|\(yr)")
            }
            if let tid = e.tmdbId, !tid.isEmpty {
                allWatchedKeys.insert(tid)
            }
        }

        // Push instant keys + already-resolved items right away!
        WatchlistManager.shared.syncFromLetterboxd(
            watchedItems: p.resolvedFavorites,
            watchlistItems: p.resolvedWatchlist,
            favoriteItems: p.resolvedFavorites,
            watchedTitleKeys: allWatchedKeys
        )

        // 2. Incrementally resolve Watchlist items not yet in Somnius Watchlist
        let existingWLKeys = Set(WatchlistManager.shared.watchlist.map { WatchlistManager.normalizedTitleKey($0.title) })
        let pendingWL = p.entries.filter { $0.isWatchlist && !existingWLKeys.contains($0.normalizedTitleKey) }
        let wlBatch = Array(pendingWL.prefix(maxWatchlistBatch))

        // 3. Incrementally resolve Watched items not yet in Somnius Watched grid (most recent + top rated first!)
        let existingWatchedKeys = Set(WatchlistManager.shared.watchedMovieItems.map { WatchlistManager.normalizedTitleKey($0.title) })
        let pendingWatched = p.entries
            .filter { !$0.isWatchlist && !existingWatchedKeys.contains($0.normalizedTitleKey) }
            .sorted { a, b in
                if let da = a.watchedDate, let db = b.watchedDate, da != db { return da > db }
                let ra = (a.rating ?? 0) + (a.isLiked ? 0.5 : 0)
                let rb = (b.rating ?? 0) + (b.isLiked ? 0.5 : 0)
                return ra > rb
            }
        let watchedBatch = Array(pendingWatched.prefix(maxWatchedBatch))

        var newlyResolvedWL: [MediaItem] = []
        var newlyResolvedWatched: [MediaItem] = []

        if !wlBatch.isEmpty {
            librarySyncStatus = "Syncing \(wlBatch.count) Letterboxd watchlist titles…"
            newlyResolvedWL = await resolveEntriesBatch(wlBatch)
        }

        if !watchedBatch.isEmpty {
            librarySyncStatus = "Syncing \(watchedBatch.count) watched film posters…"
            newlyResolvedWatched = await resolveEntriesBatch(watchedBatch)
        }

        WatchlistManager.shared.syncFromLetterboxd(
            watchedItems: newlyResolvedWatched,
            watchlistItems: newlyResolvedWL,
            favoriteItems: p.resolvedFavorites,
            watchedTitleKeys: allWatchedKeys
        )

        let totalWL = WatchlistManager.shared.watchlist.count
        let totalWatchedCards = WatchlistManager.shared.watchedMovieItems.count
        librarySyncStatus = "✓ Synced \(totalWL) Watchlist & \(p.totalLogged) Watched (\(totalWatchedCards) posters loaded)"
    }

    private func resolveEntriesBatch(_ targets: [LetterboxdFilmEntry]) async -> [MediaItem] {
        guard !targets.isEmpty else { return [] }
        let tmdb = TMDBService()
        var resolved: [MediaItem] = []
        for start in stride(from: 0, to: targets.count, by: 10) {
            let chunk = Array(targets[start..<min(start + 10, targets.count)])
            let wave: [MediaItem] = await withTaskGroup(of: MediaItem?.self) { group in
                for entry in chunk {
                    group.addTask {
                        if let found = await tmdb.searchSingleMedia(title: entry.title, year: entry.year, type: .movie) {
                            return found
                        }
                        return await tmdb.searchSingleMedia(title: entry.title, year: nil, type: .movie)
                    }
                }
                var out: [MediaItem] = []
                for await item in group {
                    if let item { out.append(item) }
                }
                return out
            }
            for item in wave {
                if !resolved.contains(where: { $0.id == item.id }) {
                    resolved.append(item)
                }
            }
        }
        UniversalPosterCache.shared.prefetchIMDbIDs(for: resolved)
        return resolved
    }

    private var storageKey: String {
        let acct = AccountManager.shared.activeAccount?.id.uuidString ?? "default"
        return "Somnius_Letterboxd_Profile_v1_\(acct)"
    }

    private let legacyFallbackKey = "Somnius_Letterboxd_Profile_v1_default"

    private init() {
        loadForCurrentProfile()
    }

    var isConnected: Bool {
        guard let p = profile else { return false }
        return !p.entries.isEmpty || !(p.username ?? "").isEmpty
    }

    func reloadForCurrentProfile() {
        loadForCurrentProfile()
    }

    func clearImport() {
        profile = nil
        statusMessage = nil
        statusIsError = false
        if let fileURL = profileFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        UserDefaults.standard.removeObject(forKey: storageKey)
        UserDefaults.standard.removeObject(forKey: legacyFallbackKey)
        Task {
            await LivingCatalogEngine.shared.refreshLivingCatalogs(force: true)
        }
    }

    // MARK: - Method 1: Live Username Sync (/films/ + /watchlist/ + /rss/ in parallel!)
    /// Pulls ALL open Letterboxd public endpoints concurrently:
    /// 1. `/films/` (72 films with exact half-star `rated-1..10`, `liked-micro`, AND exact total film count!)
    /// 2. `/rss/` (latest 50 diary logs/reviews/ratings WITH `<tmdb:movieId>` and watch dates!)
    /// 3. `/watchlist/` (public watchlist titles & years!)
    /// Always merges with any previously backfilled full `.zip`/`.csv` history so every launch keeps all 400+ films live!
    @discardableResult
    func syncUsername(_ rawUsername: String, silent: Bool = false) async -> Bool {
        let clean = Self.extractUsername(from: rawUsername)
        guard !clean.isEmpty else {
            if !silent {
                statusIsError = true
                statusMessage = "Enter a valid Letterboxd username."
            }
            return false
        }

        isImporting = true
        if !silent {
            statusIsError = false
            statusMessage = "Pulling films, star ratings & watchlist for @\(clean)…"
        }
        defer { isImporting = false }

        // Fetch all 3 unchallenged public Letterboxd endpoints concurrently!
        async let filmsPage = Self.fetchPublicFilmsPage(username: clean)
        async let rssEntries = Self.fetchRSSEntries(username: clean)
        async let watchlistEntries = Self.fetchPublicWatchlistEntries(username: clean)

        let (filmsResult, rssResult, wlResult) = await (filmsPage, rssEntries, watchlistEntries)

        let combinedIncoming = filmsResult.entries + rssResult + wlResult
        let remoteTotal = filmsResult.reportedTotal ?? profile?.remoteReportedTotalFilms

        if combinedIncoming.isEmpty {
            if !silent {
                statusIsError = true
                if filmsResult.wasNotFound {
                    statusMessage = "Letterboxd user '@\(clean)' was not found (or profile is private)."
                } else {
                    statusMessage = "Could not fetch public films for @\(clean). Make sure the profile is public, or drop your Letterboxd export .zip below."
                }
            }
            return false
        }

        // Preserve any previously imported 400+ film ZIP/CSV history and merge new live data on top!
        let existingEntries = (profile?.username?.lowercased() == clean.lowercased() || profile?.username == nil)
            ? (profile?.entries ?? [])
            : []
        let merged = Self.mergeEntries(existing: existingEntries, incoming: combinedIncoming)

        let resolvedFavs = await resolveTopMediaItems(from: merged, watchlistOnly: false, limit: 32)
        let resolvedWL = await resolveTopMediaItems(from: merged, watchlistOnly: true, limit: 24)

        let sourceTag: String = {
            if let prev = profile?.importSource, prev.contains("csv") || prev.contains("zip") {
                return "live+zip"
            }
            return "live"
        }()

        let updated = LetterboxdProfileData(
            username: clean,
            lastSynced: Date(),
            entries: merged,
            resolvedFavorites: resolvedFavs,
            resolvedWatchlist: resolvedWL,
            importSource: sourceTag,
            remoteReportedTotalFilms: remoteTotal
        )
        self.profile = updated
        saveToDisk(updated)

        if !silent {
            statusIsError = false
            if updated.needsOneTimeFullArchiveBackfill, let total = remoteTotal {
                statusMessage = "Synced \(updated.totalLogged) of \(total) films (\(updated.ratedCount) rated) for @\(clean). Drop your 1-time Letterboxd Export .zip below to load all \(total) films permanently!"
            } else {
                let wlPart = updated.watchlistCount > 0 ? " · \(updated.watchlistCount) watchlist" : ""
                statusMessage = "Synced @\(clean): \(updated.totalLogged) films · \(updated.ratedCount) rated · \(updated.fiveStarCount) 4.5–5★\(wlPart). Auto-updates every launch!"
            }
        }

        await LivingCatalogEngine.shared.refreshLivingCatalogs(force: true)
        Task { await syncLibraryToSomnius(maxWatchlistBatch: 45, maxWatchedBatch: 45) }
        return true
    }

    // MARK: - Method 2: Full Lifetime Archive Import (Official Letterboxd .zip, Unzipped Folder, or .csv)
    /// Imports EVERY SINGLE film, star rating, like, diary date, rewatch, review, and watchlist item
    /// (400+, 1,000+, or 5,000+ films!) from:
    /// - Official Letterboxd export `.zip` (flat OR subfolder-nested)
    /// - Safari auto-unzipped `letterboxd-.../` folder
    /// - One or more individual `.csv` files
    func presentFileImporterAndImport() {
        let panel = NSOpenPanel()
        panel.title = "Import Letterboxd Export (.zip, Folder, or .csv)"
        panel.message = "Select your Letterboxd export .zip, the unzipped letterboxd-... folder (if Safari extracted it), or .csv files."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.zip, .commaSeparatedText, .folder]
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            panel.directoryURL = downloads
        }

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            Task {
                await importFromFileURLs(urls)
            }
        }
    }

    /// Extracts file URLs cleanly from macOS SwiftUI `onDrop(of: [UTType.fileURL])` providers.
    nonisolated static func extractDroppedFileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var found: [URL] = []
        let lock = NSLock()
        let group = DispatchGroup()

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var resolved: URL? = nil
                    if let data = item as? Data {
                        resolved = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolved = url
                    } else if let str = item as? String {
                        resolved = URL(string: str)
                    }
                    if let url = resolved {
                        lock.lock()
                        found.append(url)
                        lock.unlock()
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            completion(found)
        }
    }

    @discardableResult
    func importFromFileURLs(_ urls: [URL], alsoAddWatchlistToSomnius: Bool = true) async -> Bool {
        guard !urls.isEmpty else { return false }
        isImporting = true
        statusIsError = false
        statusMessage = "Reading Letterboxd export…"
        defer { isImporting = false }

        var collected: [LetterboxdFilmEntry] = []
        var detectedUsername: String? = profile?.username
        var usedZip = false

        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            guard exists else { continue }

            let ext = url.pathExtension.lowercased()
            if isDir.boolValue {
                usedZip = true
                let extracted = await Self.extractEntriesFromDirectory(dirURL: url)
                collected.append(contentsOf: extracted.entries)
                if let u = extracted.username, !u.isEmpty {
                    detectedUsername = Self.extractUsername(from: u)
                }
            } else if ext == "zip" {
                usedZip = true
                let extracted = await Self.extractEntriesFromLetterboxdZip(url: url)
                collected.append(contentsOf: extracted.entries)
                if let u = extracted.username, !u.isEmpty {
                    detectedUsername = Self.extractUsername(from: u)
                }
            } else if ext == "csv" {
                if let content = Self.readUTF8OrLatin1(url: url) {
                    let filename = url.lastPathComponent.lowercased()
                    if filename == "profile.csv", let u = Self.parseUsernameFromProfileCSV(content) {
                        detectedUsername = Self.extractUsername(from: u)
                    } else {
                        collected.append(contentsOf: Self.parseCSVContent(content, filenameHint: url.path))
                    }
                }
            }
        }

        guard !collected.isEmpty else {
            statusIsError = true
            statusMessage = "No films found in the selected file(s). Please select a .zip, folder, or .csv containing film titles."
            return false
        }

        let merged = Self.mergeEntries(existing: profile?.entries ?? [], incoming: collected)
        let loggedCount = merged.filter { !$0.isWatchlist }.count
        let ratedCount = merged.filter { !$0.isWatchlist && ($0.rating ?? 0) > 0 }.count
        statusMessage = "Parsed \(loggedCount) films (\(ratedCount) rated)! Matching top favorites & watchlist on TMDB…"

        let resolvedFavs = await resolveTopMediaItems(from: merged, watchlistOnly: false, limit: 36)
        let resolvedWL = await resolveTopMediaItems(from: merged, watchlistOnly: true, limit: 28)

        if alsoAddWatchlistToSomnius && !resolvedWL.isEmpty {
            for item in resolvedWL.prefix(20) {
                if !WatchlistManager.shared.isWatchlisted(id: item.id) {
                    WatchlistManager.shared.toggleWatchlist(item)
                }
            }
        }

        let updated = LetterboxdProfileData(
            username: detectedUsername,
            lastSynced: Date(),
            entries: merged,
            resolvedFavorites: resolvedFavs,
            resolvedWatchlist: resolvedWL,
            importSource: detectedUsername != nil ? "live+zip" : (usedZip ? "zip" : "csv"),
            remoteReportedTotalFilms: max(profile?.remoteReportedTotalFilms ?? 0, loggedCount)
        )
        self.profile = updated
        saveToDisk(updated)

        statusIsError = false
        let userTag = detectedUsername.map { " (@\($0) auto-sync armed)" } ?? ""
        statusMessage = "✓ Imported all \(updated.totalLogged) films · \(updated.ratedCount) star ratings · \(updated.likedCount) likes · \(updated.watchlistCount) watchlist\(userTag)!"

        await LivingCatalogEngine.shared.refreshLivingCatalogs(force: true)
        Task { await syncLibraryToSomnius(maxWatchlistBatch: 45, maxWatchedBatch: 45) }
        return true
    }

    /// Automatically pulls fresh Letterboxd ratings, likes, diary & watchlist on EVERY app start,
    /// merging new activity seamlessly on top of your full imported archive!
    func syncOnAppLaunch() {
        guard let user = profile?.username, !user.isEmpty else { return }
        Task {
            print("🎞️ [LetterboxdImportEngine] Auto-syncing @\(user) on app start…")
            await syncUsername(user, silent: true)
        }
    }

    // MARK: - Live Letterboxd Public Fetchers (Sanctioned HTTP 200 Endpoints)
    nonisolated private static func fetchPublicFilmsPage(username: String) async -> (entries: [LetterboxdFilmEntry], reportedTotal: Int?, wasNotFound: Bool) {
        guard let url = URL(string: "https://letterboxd.com/\(username)/films/") else {
            return ([], nil, false)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return ([], nil, false)
        }
        if http.statusCode == 404 {
            return ([], nil, true)
        }
        guard (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            return ([], nil, false)
        }

        // Extract exact total logged films from `<span class="tooltip" title="2,627&nbsp;films">Watched</span>`
        var reportedTotal: Int? = nil
        if let totalRegex = try? NSRegularExpression(pattern: #"title="([0-9,]+)(?:&nbsp;|\s+)films?""#, options: .caseInsensitive),
           let match = totalRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r = Range(match.range(at: 1), in: html) {
            let numStr = String(html[r]).replacingOccurrences(of: ",", with: "")
            reportedTotal = Int(numStr)
        }

        let entries = parseFilmsGridHTML(html, isWatchlist: false)
        return (entries, reportedTotal, false)
    }

    nonisolated private static func fetchRSSEntries(username: String) async -> [LetterboxdFilmEntry] {
        guard let url = URL(string: "https://letterboxd.com/\(username)/rss/") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        return LetterboxdRSSParser.parse(data: data)
    }

    nonisolated private static func fetchPublicWatchlistEntries(username: String) async -> [LetterboxdFilmEntry] {
        guard let url = URL(string: "https://letterboxd.com/\(username)/watchlist/") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 9.0
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            return []
        }
        return parseFilmsGridHTML(html, isWatchlist: true)
    }

    /// Parses Letterboxd `<li class="griditem">` blocks — capturing exact title, year, half-star rating (`rated-1..10`),
    /// liked status (`liked-micro`/`icon-liked`), and film link (`/film/.../`)!
    nonisolated static func parseFilmsGridHTML(_ html: String, isWatchlist: Bool) -> [LetterboxdFilmEntry] {
        let chunks = html.components(separatedBy: "<li class=\"griditem\"")
        guard chunks.count > 1 else {
            return parseLegacyPosterGridHTML(html, isWatchlist: isWatchlist)
        }

        let nameRegex = try? NSRegularExpression(pattern: #"data-item-name="([^"]+)""#)
        let linkRegex = try? NSRegularExpression(pattern: #"data-item-link="([^"]+)""#)
        let ratedRegex = try? NSRegularExpression(pattern: #"\brated-(\d{1,2})\b"#)

        var out: [LetterboxdFilmEntry] = []
        var seen = Set<String>()

        for chunk in chunks.dropFirst() {
            // Trim to end of this griditem
            let block = chunk.components(separatedBy: "</li>").first ?? String(chunk.prefix(2400))
            guard let nMatch = nameRegex?.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let nRange = Range(nMatch.range(at: 1), in: block) else {
                continue
            }

            let rawName = decodeHTMLEntities(String(block[nRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawName.isEmpty else { continue }

            let (title, year) = splitTitleAndYear(rawName)
            guard !title.isEmpty else { continue }

            var linkURI: String? = nil
            if let lMatch = linkRegex?.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
               let lRange = Range(lMatch.range(at: 1), in: block) {
                linkURI = "https://letterboxd.com\(block[lRange])"
            }

            var starRating: Double? = nil
            if !isWatchlist,
               let rMatch = ratedRegex?.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
               let rRange = Range(rMatch.range(at: 1), in: block),
               let halfSteps = Int(block[rRange]), (1...10).contains(halfSteps) {
                starRating = Double(halfSteps) / 2.0
            }

            let isLiked = !isWatchlist && (block.contains("icon-liked") || block.contains("liked-micro"))

            let key = "\(title.lowercased())|\(year ?? 0)"
            if seen.insert(key).inserted {
                out.append(LetterboxdFilmEntry(
                    title: title,
                    year: year,
                    rating: starRating,
                    tmdbId: nil,
                    letterboxdURI: linkURI,
                    watchedDate: nil,
                    isLiked: isLiked,
                    isWatchlist: isWatchlist
                ))
            }
        }
        return out
    }

    nonisolated private static func parseLegacyPosterGridHTML(_ html: String, isWatchlist: Bool) -> [LetterboxdFilmEntry] {
        var results: [LetterboxdFilmEntry] = []
        var seen = Set<String>()
        for pattern in [#"data-item-name="([^"]+)""#, #"data-film-name="([^"]+)""#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let raw = decodeHTMLEntities(String(html[r])).trimmingCharacters(in: .whitespacesAndNewlines)
                let (title, year) = splitTitleAndYear(raw)
                guard !title.isEmpty else { continue }
                let key = "\(title.lowercased())|\(year ?? 0)"
                if seen.insert(key).inserted {
                    results.append(LetterboxdFilmEntry(
                        title: title,
                        year: year,
                        rating: nil,
                        tmdbId: nil,
                        letterboxdURI: nil,
                        watchedDate: nil,
                        isLiked: false,
                        isWatchlist: isWatchlist
                    ))
                }
            }
            if !results.isEmpty { break }
        }
        return results
    }

    nonisolated private static func splitTitleAndYear(_ raw: String) -> (String, Int?) {
        if let yrMatch = raw.range(of: #"\s*\((\d{4})\)$"#, options: .regularExpression) {
            let yrStr = raw[yrMatch].replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
            let year = Int(yrStr)
            let title = String(raw[..<yrMatch.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (title, year)
        }
        return (raw, nil)
    }

    nonisolated private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&rsquo;", with: "’")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    // MARK: - TMDB Resolution (Fast Bounded Concurrency)
    private func resolveTopMediaItems(
        from entries: [LetterboxdFilmEntry],
        watchlistOnly: Bool,
        limit: Int
    ) async -> [MediaItem] {
        let filtered: [LetterboxdFilmEntry]
        if watchlistOnly {
            filtered = entries.filter { $0.isWatchlist }
        } else {
            filtered = entries
                .filter { !$0.isWatchlist }
                .sorted { a, b in
                    let ra = (a.rating ?? 0) + (a.isLiked ? 0.55 : 0) + (a.isRewatch ? 0.25 : 0)
                    let rb = (b.rating ?? 0) + (b.isLiked ? 0.55 : 0) + (b.isRewatch ? 0.25 : 0)
                    if abs(ra - rb) > 0.05 { return ra > rb }
                    return (a.watchedDate ?? .distantPast) > (b.watchedDate ?? .distantPast)
                }
        }

        let targets = Array(filtered.prefix(limit))
        guard !targets.isEmpty else { return [] }

        let tmdb = TMDBService()
        var resolved: [MediaItem] = []

        for start in stride(from: 0, to: targets.count, by: 8) {
            let chunk = Array(targets[start..<min(start + 8, targets.count)])
            let waveResults: [MediaItem] = await withTaskGroup(of: MediaItem?.self) { group in
                for entry in chunk {
                    group.addTask {
                        if let found = await tmdb.searchSingleMedia(title: entry.title, year: entry.year, type: .movie) {
                            return found
                        }
                        return await tmdb.searchSingleMedia(title: entry.title, year: nil, type: .movie)
                    }
                }
                var out: [MediaItem] = []
                for await item in group {
                    if let item { out.append(item) }
                }
                return out
            }
            for item in waveResults {
                if !resolved.contains(where: { $0.id == item.id }) {
                    resolved.append(item)
                }
            }
        }
        UniversalPosterCache.shared.prefetchIMDbIDs(for: resolved)
        return resolved
    }

    // MARK: - Bulletproof ZIP & Directory Extraction (Native macOS `ditto -x -k` + Recursive Scanner)
    /// Handles flat `.zip`, subfolder-nested `.zip` (e.g. `letterboxd-user-.../ratings.csv`), AND Safari-extracted folders!
    nonisolated private static func extractEntriesFromLetterboxdZip(url: URL) async -> (entries: [LetterboxdFilmEntry], username: String?) {
        await Task.detached(priority: .userInitiated) {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("somnius_lb_\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let extractedOK = runDittoUnzip(zipPath: url.path, destinationPath: tempDir.path)
            if !extractedOK {
                // Fallback to `/usr/bin/unzip -oq`
                _ = runSystemUnzip(zipPath: url.path, destinationPath: tempDir.path)
            }
            return scanDirectorySync(dirURL: tempDir)
        }.value
    }

    nonisolated private static func extractEntriesFromDirectory(dirURL: URL) async -> (entries: [LetterboxdFilmEntry], username: String?) {
        await Task.detached(priority: .userInitiated) {
            scanDirectorySync(dirURL: dirURL)
        }.value
    }

    nonisolated private static func scanDirectorySync(dirURL: URL) -> (entries: [LetterboxdFilmEntry], username: String?) {
        var entries: [LetterboxdFilmEntry] = []
        var username: String? = nil

        guard let enumerator = FileManager.default.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], nil)
        }

        // Skip Letterboxd `deleted/` and `orphaned/` folders so deleted ratings aren't re-imported!
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "csv" else { continue }
            let relPath = fileURL.path.lowercased()
            if relPath.contains("/__macosx/") || relPath.contains("/deleted/") || relPath.contains("/orphaned/") || relPath.contains("/comments.csv") {
                continue
            }

            guard let content = readUTF8OrLatin1(url: fileURL), !content.isEmpty else { continue }
            let name = fileURL.lastPathComponent.lowercased()

            if name == "profile.csv" {
                if let u = parseUsernameFromProfileCSV(content), !u.isEmpty {
                    username = u
                }
            } else if name == "ratings.csv" || name == "diary.csv" || name == "watched.csv" || name == "watchlist.csv" || name == "reviews.csv" || (relPath.contains("/likes/") && name == "films.csv") {
                entries.append(contentsOf: parseCSVContent(content, filenameHint: relPath))
            }
        }

        // If user dropped a folder of custom CSVs (none named ratings/watched/etc.), still parse every valid film CSV!
        if entries.isEmpty,
           let fallbackEnum = FileManager.default.enumerator(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in fallbackEnum {
                guard fileURL.pathExtension.lowercased() == "csv" else { continue }
                let relPath = fileURL.path.lowercased()
                if relPath.contains("/__macosx/") || relPath.contains("/deleted/") || fileURL.lastPathComponent.lowercased() == "profile.csv" {
                    continue
                }
                if let content = readUTF8OrLatin1(url: fileURL) {
                    entries.append(contentsOf: parseCSVContent(content, filenameHint: relPath))
                }
            }
        }

        return (entries, username)
    }

    nonisolated private static func readUTF8OrLatin1(url: URL) -> String? {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let s = try? String(contentsOf: url, encoding: .isoLatin1) { return s }
        return nil
    }

    nonisolated private static func parseUsernameFromProfileCSV(_ content: String) -> String? {
        let rows = parseRFC4180CSV(content)
        guard rows.count >= 2 else { return nil }
        let headers = rows[0].map { $0.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let uIdx = headers.firstIndex(of: "username"), uIdx < rows[1].count else { return nil }
        let u = rows[1][uIdx].trimmingCharacters(in: .whitespacesAndNewlines)
        return u.isEmpty ? nil : u
    }

    nonisolated private static func runDittoUnzip(zipPath: String, destinationPath: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", zipPath, destinationPath]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func runSystemUnzip(zipPath: String, destinationPath: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-oq", zipPath, "-d", destinationPath]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - RFC-4180 CSV Parser for ALL Letterboxd Export Files (CRLF-Safe, Any Filename!)
    nonisolated static func parseCSVContent(_ content: String, filenameHint: String) -> [LetterboxdFilmEntry] {
        let rows = parseRFC4180CSV(content)
        guard rows.count >= 2 else { return [] }

        // Scan up to first 8 rows to find the header row (handles standard exports AND Letterboxd list CSVs with metadata preambles!)
        var headerRowIdx: Int? = nil
        var headers: [String] = []
        var nameIdx: Int? = nil

        for rIdx in 0..<min(8, rows.count) {
            let candidateHeaders = rows[rIdx].map {
                $0.replacingOccurrences(of: "\u{FEFF}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            }
            if let foundName = candidateHeaders.firstIndex(where: { $0 == "name" || $0 == "title" || $0 == "film" || $0 == "film title" || $0 == "movie" }) {
                headerRowIdx = rIdx
                headers = candidateHeaders
                nameIdx = foundName
                break
            }
        }

        guard let hIdx = headerRowIdx, let titleCol = nameIdx, hIdx + 1 < rows.count else {
            return []
        }

        let yearIdx = headers.firstIndex(where: { $0 == "year" || $0 == "release year" })
        let ratingIdx = headers.firstIndex(where: { $0 == "rating" || $0 == "your rating" || $0 == "stars" })
        let uriIdx = headers.firstIndex(where: { $0 == "letterboxd uri" || $0 == "uri" || $0 == "url" })
        let dateIdx = headers.firstIndex(where: { $0 == "watched date" || $0 == "date" })
        let rewatchIdx = headers.firstIndex(of: "rewatch")

        let hintLower = filenameHint.lowercased()
        let isWatchlistFile = hintLower.contains("watchlist")
        let isLikesFile = hintLower.contains("likes")

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        var out: [LetterboxdFilmEntry] = []
        for row in rows[(hIdx + 1)...] {
            guard titleCol < row.count else { continue }
            let title = row[titleCol].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let year: Int? = yearIdx.flatMap { $0 < row.count ? Int(row[$0].trimmingCharacters(in: .whitespacesAndNewlines)) : nil }
            let rating: Double? = ratingIdx.flatMap { $0 < row.count ? Double(row[$0].trimmingCharacters(in: .whitespacesAndNewlines)) : nil }
            let uri: String? = uriIdx.flatMap { $0 < row.count ? row[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            let date: Date? = dateIdx.flatMap { $0 < row.count ? df.date(from: row[$0].trimmingCharacters(in: .whitespacesAndNewlines)) : nil }
            let isRewatch: Bool = rewatchIdx.map { $0 < row.count && row[$0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "yes" } ?? false

            out.append(LetterboxdFilmEntry(
                title: title,
                year: year,
                rating: rating,
                tmdbId: nil,
                letterboxdURI: uri,
                watchedDate: date,
                isLiked: isLikesFile,
                isWatchlist: isWatchlistFile,
                isRewatch: isRewatch
            ))
        }
        return out
    }

    /// Strict RFC-4180 CSV parser operating on normalized LF newlines (fixes Swift `\r\n` grapheme cluster trap!).
    nonisolated static func parseRFC4180CSV(_ text: String) -> [[String]] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(normalized)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if c == "\n" || c.isNewline {
                    currentRow.append(currentField)
                    if currentRow.contains(where: { !$0.isEmpty }) {
                        rows.append(currentRow)
                    }
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(c)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    // MARK: - Helpers & Persistence
    nonisolated static func extractUsername(from raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("@") { s = String(s.dropFirst()) }
        if let range = s.range(of: "letterboxd.com/", options: .caseInsensitive) {
            s = String(s[range.upperBound...])
        }
        if let slash = s.firstIndex(of: "/") {
            s = String(s[..<slash])
        }
        return s
            .trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-")).inverted)
            .lowercased()
    }

    nonisolated private static func mergeEntries(existing: [LetterboxdFilmEntry], incoming: [LetterboxdFilmEntry]) -> [LetterboxdFilmEntry] {
        var map: [String: LetterboxdFilmEntry] = [:]
        for item in existing + incoming {
            // Merge logged vs watchlist intelligently: if logged, mark as logged (not watchlist)
            let baseKey = "\(item.normalizedTitleKey)|\(item.year ?? 0)"
            let key = "\(baseKey)|\(item.isWatchlist ? "w" : "l")"
            if let prev = map[key] {
                map[key] = LetterboxdFilmEntry(
                    title: prev.title,
                    year: prev.year ?? item.year,
                    rating: item.rating ?? prev.rating,
                    tmdbId: item.tmdbId ?? prev.tmdbId,
                    letterboxdURI: item.letterboxdURI ?? prev.letterboxdURI,
                    watchedDate: maxDate(prev.watchedDate, item.watchedDate),
                    isLiked: prev.isLiked || item.isLiked,
                    isWatchlist: prev.isWatchlist && item.isWatchlist,
                    isRewatch: prev.isRewatch || item.isRewatch
                )
            } else {
                map[key] = item
            }
        }
        // Remove watchlist duplicates for films that are already logged as watched
        let watchedBases = Set(map.values.filter { !$0.isWatchlist }.map { "\($0.normalizedTitleKey)|\($0.year ?? 0)" })
        return map.values.filter { item in
            if item.isWatchlist && watchedBases.contains("\(item.normalizedTitleKey)|\(item.year ?? 0)") {
                return false
            }
            return true
        }
    }

    nonisolated private static func maxDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case (let d1?, let d2?): return max(d1, d2)
        case (let d1?, nil): return d1
        case (nil, let d2?): return d2
        case (nil, nil): return nil
        }
    }

    private var profileFileURL: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("Somnius", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let acct = AccountManager.shared.activeAccount?.id.uuidString ?? "default"
        return dir.appendingPathComponent("letterboxd_\(acct).json")
    }

    private func saveToDisk(_ data: LetterboxdProfileData) {
        guard let encoded = try? JSONEncoder().encode(data) else { return }
        if let fileURL = profileFileURL {
            try? encoded.write(to: fileURL, options: .atomic)
        }
        // Keep lightweight UserDefaults copy if under 512 KB for seamless compatibility
        if encoded.count < 512_000 {
            UserDefaults.standard.set(encoded, forKey: storageKey)
            UserDefaults.standard.set(encoded, forKey: legacyFallbackKey)
        }
    }

    private func loadForCurrentProfile() {
        if let fileURL = profileFileURL,
           let fileData = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(LetterboxdProfileData.self, from: fileData) {
            self.profile = decoded
            pushInstantWatchedKeys(from: decoded)
            return
        }
        let raw = UserDefaults.standard.data(forKey: storageKey) ?? UserDefaults.standard.data(forKey: legacyFallbackKey)
        if let data = raw, let decoded = try? JSONDecoder().decode(LetterboxdProfileData.self, from: data) {
            self.profile = decoded
            pushInstantWatchedKeys(from: decoded)
        } else {
            self.profile = nil
        }
    }

    private func pushInstantWatchedKeys(from p: LetterboxdProfileData) {
        var keys = Set<String>()
        for e in p.entries where !e.isWatchlist {
            keys.insert(e.normalizedTitleKey)
            if let yr = e.year { keys.insert("\(e.normalizedTitleKey)|\(yr)") }
            if let tid = e.tmdbId, !tid.isEmpty { keys.insert(tid) }
        }
        guard !keys.isEmpty else { return }
        WatchlistManager.shared.syncFromLetterboxd(
            watchedItems: p.resolvedFavorites,
            watchlistItems: p.resolvedWatchlist,
            favoriteItems: p.resolvedFavorites,
            watchedTitleKeys: keys
        )
    }
}

// MARK: - Lightweight Letterboxd RSS XML Parser
private final class LetterboxdRSSParser: NSObject, XMLParserDelegate {
    private var entries: [LetterboxdFilmEntry] = []
    private var inItem = false
    private var buffer = ""

    private var filmTitle = ""
    private var filmYear: Int? = nil
    private var memberRating: Double? = nil
    private var tmdbId: String? = nil
    private var linkURI: String? = nil
    private var watchedDateStr = ""
    private var isRewatch = false

    static func parse(data: Data) -> [LetterboxdFilmEntry] {
        let parser = XMLParser(data: data)
        let delegate = LetterboxdRSSParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        buffer = ""
        if elementName == "item" {
            inItem = true
            filmTitle = ""
            filmYear = nil
            memberRating = nil
            tmdbId = nil
            linkURI = nil
            watchedDateStr = ""
            isRewatch = false
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inItem { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inItem else { return }
        let val = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

        switch elementName {
        case "letterboxd:filmTitle":
            filmTitle = val
        case "letterboxd:filmYear":
            filmYear = Int(val)
        case "letterboxd:memberRating":
            memberRating = Double(val)
        case "letterboxd:rewatch":
            isRewatch = (val.lowercased() == "yes")
        case "tmdb:movieId":
            if !val.isEmpty { tmdbId = val }
        case "link":
            if !val.isEmpty { linkURI = val }
        case "letterboxd:watchedDate":
            watchedDateStr = val
        case "item":
            if !filmTitle.isEmpty {
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.dateFormat = "yyyy-MM-dd"
                let wDate = df.date(from: watchedDateStr)

                entries.append(LetterboxdFilmEntry(
                    title: filmTitle,
                    year: filmYear,
                    rating: memberRating,
                    tmdbId: tmdbId,
                    letterboxdURI: linkURI,
                    watchedDate: wDate,
                    isLiked: (memberRating ?? 0) >= 4.5,
                    isWatchlist: false,
                    isRewatch: isRewatch
                ))
            }
            inItem = false
        default:
            break
        }
    }
}
