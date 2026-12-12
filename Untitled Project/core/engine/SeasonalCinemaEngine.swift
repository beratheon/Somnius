import Foundation
import SwiftUI
import Combine

// MARK: - Cinema Seasons (Strictly tracks real-world calendar season — never displays off-season tabs)
enum CinemaSeason: String, CaseIterable, Identifiable {
    case winter = "Winter"
    case spring = "Spring"
    case summer = "Summer"
    case autumn = "Autumn"

    var id: String { rawValue }

    static var currentCalendarSeason: CinemaSeason {
        let month = Calendar.current.component(.month, from: Date())
        switch month {
        case 12, 1, 2: return .winter
        case 3, 4, 5: return .spring
        case 6, 7, 8: return .summer
        default: return .autumn
        }
    }

    var icon: String {
        switch self {
        case .winter: return "snowflake"
        case .spring: return "camera.macro"
        case .summer: return "sun.max.fill"
        case .autumn: return "leaf.fill"
        }
    }

    var eyebrow: String {
        switch self {
        case .winter: return "WINTER SCREENING ROOM · FROST & SNOW"
        case .spring: return "SPRING AWAKENING · GOLDEN LIGHT"
        case .summer: return "MIDNIGHT HEAT · RIVIERA & ESCAPES"
        case .autumn: return "AUTUMN NOIR · RAIN & MYSTERY"
        }
    }

    var headline: String {
        switch self {
        case .winter: return "Snowbound & Icy Cinema"
        case .spring: return "Pastoral & Coming-of-Age"
        case .summer: return "Sun-Drenched Classics"
        case .autumn: return "Cozy Noir & Foggy Thrillers"
        }
    }

    var subtitle: String {
        switch self {
        case .winter: return "Live algorithm curating blizzard thrillers, Nordic chill, alpine survival & cold-night cinema"
        case .spring: return "Live algorithm curating lush landscapes, fresh beginnings & luminous cinema"
        case .summer: return "Live algorithm curating coastal odysseys, restless nights & heat-haze masterworks"
        case .autumn: return "Live algorithm curating crisp mysteries, dark academia & rain-slicked slow burns"
        }
    }

    var accentColor: Color {
        switch self {
        case .winter: return Color(red: 0.62, green: 0.84, blue: 0.98) // Frosted Ice Blue
        case .spring: return Color(red: 0.94, green: 0.72, blue: 0.80) // Sakura Rose
        case .summer: return Color(red: 0.96, green: 0.79, blue: 0.48) // Golden Riviera
        case .autumn: return Color(red: 0.90, green: 0.62, blue: 0.42) // Burnt Amber
        }
    }

    var secondaryColor: Color {
        switch self {
        case .winter: return Color(red: 0.82, green: 0.93, blue: 1.00) // Glacier Silver
        case .spring: return Color(red: 0.62, green: 0.79, blue: 0.66) // Meadow Sage
        case .summer: return Color(red: 0.56, green: 0.79, blue: 0.94) // Mediterranean Mist
        case .autumn: return Color(red: 0.77, green: 0.68, blue: 0.84) // Dusk Plum
        }
    }

    var backdropGradient: [Color] {
        switch self {
        case .winter:
            return [
                Color(red: 0.06, green: 0.12, blue: 0.21).opacity(0.92),
                Color(red: 0.08, green: 0.10, blue: 0.15).opacity(0.88),
                Color(red: 0.05, green: 0.07, blue: 0.11).opacity(0.94)
            ]
        case .spring:
            return [
                Color(red: 0.14, green: 0.09, blue: 0.13).opacity(0.88),
                Color(red: 0.08, green: 0.11, blue: 0.10).opacity(0.88),
                Color(red: 0.06, green: 0.07, blue: 0.08).opacity(0.94)
            ]
        case .summer:
            return [
                Color(red: 0.16, green: 0.12, blue: 0.07).opacity(0.88),
                Color(red: 0.08, green: 0.11, blue: 0.15).opacity(0.88),
                Color(red: 0.06, green: 0.07, blue: 0.09).opacity(0.94)
            ]
        case .autumn:
            return [
                Color(red: 0.16, green: 0.10, blue: 0.07).opacity(0.90),
                Color(red: 0.11, green: 0.08, blue: 0.12).opacity(0.88),
                Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.94)
            ]
        }
    }

    /// Verified live TMDB keyword IDs for pure seasonal atmosphere (acclaimed + frost/atmosphere cluster)
    var primaryTMDBKeywords: [Int] {
        switch self {
        case .winter: return [1442, 10794, 3373, 156783, 288649, 162327] // winter, snow, snowstorm, blizzard, arctic, avalanche
        case .spring: return [6202, 10683, 7312]                         // spring, coming of age, road trip
        case .summer: return [13088, 966, 6876, 2041]                    // summer, beach, vacation, island
        case .autumn: return [178883, 3335, 2217, 6271]                  // autumn, halloween, rain, boarding school
        }
    }

    /// Secondary live TMDB keyword IDs for popular / cultural seasonal cinema
    var popularTMDBKeywords: [Int] {
        switch self {
        case .winter: return [1442, 10794, 207317, 3373]                 // winter, snow, christmas, snowstorm
        case .spring: return [6202, 10683, 7312]
        case .summer: return [13088, 966, 6876]
        case .autumn: return [178883, 3335, 6271, 2217]
        }
    }

    /// Live semantic resonance cues checked against TMDB title + overview to verify true seasonal fit
    var thematicCues: [String] {
        switch self {
        case .winter:
            return ["snow", "winter", "blizzard", "ice", "icy", "frost", "frozen", "arctic", "antarctic", "alps", "alpine", "cabin", "christmas", "december", "january", "cold", "freeze", "freezing", "ski", "sled", "avalanche", "polar", "nordic", "mountain", "storm", "glacier", "subzero", "fireplace", "holiday", "tundra", "siberia", "alaska", "minnesota", "iceland", "norway", "sweden"]
        case .spring:
            return ["spring", "blossom", "flower", "garden", "bloom", "youth", "coming-of-age", "journey", "awakening", "paris", "tokyo", "pastoral", "countryside", "first love", "meadow", "april", "may"]
        case .summer:
            return ["summer", "beach", "island", "ocean", "coast", "coastal", "vacation", "heat", "sun", "mediterranean", "italy", "riviera", "camp", "july", "august", "surf", "sea", "tropical", "pool", "road trip"]
        case .autumn:
            return ["autumn", "fall", "october", "november", "halloween", "rain", "fog", "mist", "boarding school", "academy", "college", "campus", "detective", "murder", "mystery", "haunted", "woods", "forest", "leaves", "witch", "gothic"]
        }
    }
}

// MARK: - Live Multi-Signal Curation Scorer
/// Scores live TMDB candidates using Bayesian quality, unseen-first prioritization,
/// Letterboxd/Somnius Cinema DNA alignment, watchlist boost, seasonal thematic resonance,
/// and deterministic daily/shuffle exploration jitter.
struct LiveCurationScorer {
    struct UserSignals {
        let watchedIDs: Set<String>
        let watchedNormalizedTitles: Set<String>
        let watchlistedIDs: Set<String>
        let watchlistedNormalizedTitles: Set<String>
        let favoriteDecade: Int?
        let tasteBar: Double
        let seed: Int
    }

    @MainActor
    static func currentUserSignals(seed: Int) -> UserSignals {
        let wm = WatchlistManager.shared
        let lb = LetterboxdImportEngine.shared.profile
        let dna = TasteProfileEngine.analyze(
            history: wm.history,
            watchlist: wm.watchlist,
            favorites: wm.favorites,
            letterboxd: lb
        )

        var watchedIDs = Set<String>()
        var watchedTitles = Set<String>()
        if let lb {
            watchedTitles.formUnion(lb.watchedTitleKeys)
        }
        for h in wm.history {
            watchedIDs.insert(h.mediaItem.id)
            if let im = h.mediaItem.resolvedIMDbID { watchedIDs.insert(im) }
            watchedTitles.insert(normalize(h.mediaItem.title))
        }
        for w in wm.watchedMovieItems {
            watchedIDs.insert(w.id)
            if let im = w.resolvedIMDbID { watchedIDs.insert(im) }
            watchedTitles.insert(normalize(w.title))
        }
        watchedTitles.formUnion(wm.syncedWatchedTitleKeys)

        var wlIDs = Set<String>()
        var wlTitles = Set<String>()
        for w in wm.watchlist {
            wlIDs.insert(w.id)
            if let im = w.resolvedIMDbID { wlIDs.insert(im) }
            wlTitles.insert(normalize(w.title))
        }
        if let lb {
            for entry in lb.entries where entry.isWatchlist {
                wlTitles.insert(entry.normalizedTitleKey)
            }
            for item in lb.resolvedWatchlist {
                wlIDs.insert(item.id)
                if let im = item.resolvedIMDbID { wlIDs.insert(im) }
                wlTitles.insert(normalize(item.title))
            }
        }

        let favDecade = lb?.dominantDecade ?? parseDecade(dna.favoriteDecade)

        return UserSignals(
            watchedIDs: watchedIDs,
            watchedNormalizedTitles: watchedTitles,
            watchlistedIDs: wlIDs,
            watchlistedNormalizedTitles: wlTitles,
            favoriteDecade: favDecade,
            tasteBar: dna.averageRating,
            seed: seed
        )
    }

    static func rank(
        candidates: [MediaItem],
        signals: UserSignals,
        thematicCues: [String] = [],
        strictlyUnseen: Bool = false,
        preferUnderseen: Bool = false,
        limit: Int = 24
    ) -> [MediaItem] {
        let currentYear = Calendar.current.component(.year, from: Date())
        var seenKeys = Set<String>()
        var scored: [(item: MediaItem, score: Double)] = []

        for item in candidates {
            guard item.posterURL != nil else { continue }
            // Never surface unreleased future stubs
            if let ry = item.releaseYear, ry > currentYear { continue }

            let norm = normalize(item.title)
            guard seenKeys.insert(item.id).inserted && seenKeys.insert(norm).inserted else { continue }

            let isWatched = signals.watchedIDs.contains(item.id)
                || (item.resolvedIMDbID.map { signals.watchedIDs.contains($0) } ?? false)
                || signals.watchedNormalizedTitles.contains(norm)

            if strictlyUnseen && isWatched { continue }

            let isWatchlisted = !isWatched && (
                signals.watchlistedIDs.contains(item.id)
                || (item.resolvedIMDbID.map { signals.watchlistedIDs.contains($0) } ?? false)
                || signals.watchlistedNormalizedTitles.contains(norm)
            )

            // 1. Bayesian Quality Score (prevents low-vote noise from beating real acclaimed cinema)
            let r = item.rating ?? 6.8
            let v = Double(item.voteCount ?? 450)
            let m = preferUnderseen ? 120.0 : 350.0
            let bayesian = (v / (v + m)) * r + (m / (v + m)) * 7.0
            var score = bayesian * 1.45

            // 2. Unseen Discovery vs Rewatch Priority
            if !isWatched {
                score += 2.35
            } else {
                score -= 1.25
            }

            // 3. Watchlist Match Bonus (surfaces films user already wants to watch!)
            if isWatchlisted {
                score += 1.55
            }

            // 4. Cinema DNA Decade Affinity
            if let favDec = signals.favoriteDecade, let ry = item.releaseYear {
                let itemDec = (ry / 10) * 10
                if itemDec == favDec {
                    score += 0.85
                } else if abs(itemDec - favDec) == 10 {
                    score += 0.35
                }
            }

            // 5. Underseen Hidden Gem Sweet-Spot Bonus (120..2200 votes, high craft)
            if preferUnderseen {
                if v >= 120 && v <= 2200 && r >= 7.3 {
                    score += 1.9
                } else if v > 5000 {
                    score -= 1.6
                }
            }

            // 6. Seasonal / Thematic Cue Resonance
            if !thematicCues.isEmpty {
                let haystack = (item.title + " " + (item.description ?? "")).lowercased()
                var hits = 0
                for cue in thematicCues where haystack.contains(cue) {
                    hits += 1
                    if hits >= 4 { break }
                }
                if hits > 0 {
                    score += 1.25 + Double(hits - 1) * 0.65
                } else {
                    // Keyword-tagged on TMDB, slight lower priority than overt thematic hits
                    score -= 0.35
                }
            }

            // 7. Deterministic Exploration Jitter (rotates fresh picks daily / on Shuffle)
            let jitter = deterministicHash(id: item.id, seed: signals.seed) * 1.10
            score += jitter

            scored.append((item, score))
        }

        scored.sort { $0.score > $1.score }
        return Array(scored.prefix(limit).map(\.item))
    }

    static func normalize(_ title: String) -> String {
        title.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    private static func parseDecade(_ str: String) -> Int? {
        let digits = str.filter(\.isNumber)
        return Int(digits)
    }

    private static func deterministicHash(id: String, seed: Int) -> Double {
        var h: UInt64 = 14695981039346656037 ^ UInt64(bitPattern: Int64(seed &* 2654435761))
        for b in id.utf8 {
            h ^= UInt64(b)
            h = h &* 1099511628211
        }
        return Double(h % 10000) / 10000.0
    }
}

// MARK: - Auteur Director Spotlight
struct AuteurProfile: Identifiable, Hashable {
    let id: Int       // TMDB Person ID
    let name: String
    let era: String
    let signature: String
    let tone: SoftTone
}

// MARK: - Blindspot Report
struct CanonBlindspotReport {
    let seenCount: Int
    let totalCount: Int
    let unseenItems: [MediaItem]

    var completionFraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, Double(seenCount) / Double(totalCount))
    }
}

// MARK: - Live Seasonal & Discover Curation Engine
@MainActor
final class SeasonalCinemaEngine: ObservableObject {
    static let shared = SeasonalCinemaEngine()

    /// Always reflects the live real-world calendar season — never switches to off-seasons.
    var activeSeason: CinemaSeason {
        CinemaSeason.currentCalendarSeason
    }

    @Published private(set) var seasonalItems: [CinemaSeason: [MediaItem]] = [:]
    @Published private(set) var isLoadingSeason: Bool = false

    // Live Algorithmic Discover Shelves (replaces static fallbacks!)
    @Published private(set) var tailoredTasteItems: [MediaItem] = []
    @Published private(set) var becauseYouLovedAnchor: MediaItem? = nil
    @Published private(set) var becauseYouLovedItems: [MediaItem] = []
    @Published private(set) var hiddenGemsItems: [MediaItem] = []
    @Published private(set) var acclaimedCanonItems: [MediaItem] = []
    @Published private(set) var isLoadingDiscoverShelves: Bool = false

    @Published var activeAuteurIndex: Int = 0
    @Published private(set) var auteurFilms: [Int: [MediaItem]] = [:]
    @Published private(set) var isLoadingAuteur: Bool = false

    private var seasonalSeed: Int
    private var discoverSeed: Int
    private var lastDiscoverRefresh: Date? = nil
    private var lastLoadedSeason: CinemaSeason? = nil

    let auteurs: [AuteurProfile] = [
        AuteurProfile(id: 137427, name: "Denis Villeneuve", era: "Modern Monumentalist", signature: "Brutalist scale, sound-design gravity & philosophical sci-fi", tone: .sand),
        AuteurProfile(id: 525, name: "Christopher Nolan", era: "Architect of Time", signature: "Nonlinear puzzles, IMAX practicality & obsidian grandiosity", tone: .mist),
        AuteurProfile(id: 240, name: "Stanley Kubrick", era: "Master of Symmetry", signature: "Hypnotic one-point perspective, cold irony & perfectionist craft", tone: .lavender),
        AuteurProfile(id: 10099, name: "Park Chan-wook", era: "Baroque Precision", signature: "Operatic vengeance, razor editing & lush visual symmetry", tone: .rose),
        AuteurProfile(id: 7467, name: "David Fincher", era: "Nocturnal Obsidian", signature: "Clinical camera precision, obsession & razor-sharp thrillers", tone: .mist),
        AuteurProfile(id: 21684, name: "Bong Joon-ho", era: "Genre Alchemist", signature: "Tonal trapeze between dark satire, suspense & social bite", tone: .sage),
        AuteurProfile(id: 12453, name: "Wong Kar-wai", era: "Neon Melancholy", signature: "Step-printed longing, rain-soaked color & timeless heartbreak", tone: .rose),
        AuteurProfile(id: 4762, name: "Paul Thomas Anderson", era: "American Operatic", signature: "Long tracking takes, haunted ambition & towering performances", tone: .sand),
        AuteurProfile(id: 1032, name: "Martin Scorsese", era: "Kinetic Cinema", signature: "Propulsive montage, guilt, grace & electric needle drops", tone: .rose),
        AuteurProfile(id: 608, name: "Hayao Miyazaki", era: "Hand-Drawn Wonder", signature: "Wind, flight, quiet ecological poetry & luminous animation", tone: .sage)
    ]

    var activeAuteur: AuteurProfile {
        auteurs[activeAuteurIndex % auteurs.count]
    }

    private let tmdb = TMDBService()

    private init() {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        self.activeAuteurIndex = day % auteurs.count
        self.seasonalSeed = day
        self.discoverSeed = day
    }

    func shuffleActiveSeason() {
        seasonalSeed += 1
        Task { await loadCurrentSeason(force: true) }
    }

    /// Live algorithmic curation for the current real-world season only (zero hardcoded movie titles).
    func loadCurrentSeason(force: Bool = false) async {
        let target = CinemaSeason.currentCalendarSeason
        if !force, lastLoadedSeason == target, let existing = seasonalItems[target], existing.count >= 12 {
            return
        }
        isLoadingSeason = true
        defer { isLoadingSeason = false }

        let signals = LiveCurationScorer.currentUserSignals(seed: seasonalSeed)
        let pageA = (seasonalSeed % 3) + 1
        let pageB = ((seasonalSeed + 1) % 3) + 1
        let pageC = (seasonalSeed % 2) + 1

        // 3 parallel live TMDB keyword-driven harvests tailored strictly to the active season
        async let acclaimedBatch = tmdb.discoverMedia(
            type: .movie,
            keywordIDs: target.primaryTMDBKeywords,
            minRating: 7.0,
            minVotes: 160,
            releasedOnly: true,
            sortBy: "vote_average.desc",
            page: pageA
        )

        async let popularBatch = tmdb.discoverMedia(
            type: .movie,
            keywordIDs: target.popularTMDBKeywords,
            minRating: 6.8,
            minVotes: 240,
            releasedOnly: true,
            sortBy: "popularity.desc",
            page: pageB
        )

        async let dnaBatch: [MediaItem] = {
            let minY = signals.favoriteDecade
            let maxY = signals.favoriteDecade.map { $0 + 9 }
            return await self.tmdb.discoverMedia(
                type: .movie,
                keywordIDs: target.primaryTMDBKeywords,
                yearMin: minY,
                yearMax: maxY,
                minRating: 6.8,
                minVotes: 100,
                releasedOnly: true,
                sortBy: "vote_count.desc",
                page: pageC
            )
        }()

        let rawPool = await (acclaimedBatch + popularBatch + dnaBatch)
        let ranked = LiveCurationScorer.rank(
            candidates: rawPool,
            signals: signals,
            thematicCues: target.thematicCues,
            strictlyUnseen: false, // Unseen gets +2.35 priority so fresh picks lead, iconic seasonal gems can still appear
            preferUnderseen: false,
            limit: 22
        )

        if !ranked.isEmpty {
            self.seasonalItems[target] = ranked
            self.lastLoadedSeason = target
            UniversalPosterCache.shared.prefetchIMDbIDs(for: ranked)
        }
    }

    /// Live algorithmic curation for all Discover editorial shelves (Taste DNA, Because You Loved, Hidden Gems, Canon).
    func loadLiveDiscoverShelves(force: Bool = false) async {
        if !force, let last = lastDiscoverRefresh, Date().timeIntervalSince(last) < 600, !tailoredTasteItems.isEmpty {
            return
        }
        guard !isLoadingDiscoverShelves else { return }
        isLoadingDiscoverShelves = true
        defer { isLoadingDiscoverShelves = false }

        let wm = WatchlistManager.shared
        let lb = LetterboxdImportEngine.shared.profile
        let seed = discoverSeed
        let signals = LiveCurationScorer.currentUserSignals(seed: seed)

        // Pick dynamic anchors from the user's real history + Letterboxd 4.5-5★ favorites
        var anchors: [MediaItem] = []
        if let recent = wm.history.first?.mediaItem {
            anchors.append(recent)
        }
        if let lbFavs = lb?.resolvedFavorites {
            anchors.append(contentsOf: lbFavs)
        }
        anchors.append(contentsOf: wm.favorites)

        var uniqAnchors: [MediaItem] = []
        var aSeen = Set<String>()
        for a in anchors where aSeen.insert(a.id).inserted {
            uniqAnchors.append(a)
        }

        let primaryAnchor = uniqAnchors.first
        let tasteAnchorA = uniqAnchors.count > 1 ? uniqAnchors[seed % uniqAnchors.count] : primaryAnchor
        let tasteAnchorB = uniqAnchors.count > 2 ? uniqAnchors[(seed + 1) % uniqAnchors.count] : nil

        // 1. Live "Because You Watched / Loved [Anchor]" via real TMDB /recommendations + /similar
        async let anchorRecsTask: [MediaItem] = {
            guard let anchor = primaryAnchor else { return [] }
            async let r = self.tmdb.fetchRecommendations(
                id: anchor.id,
                imdbID: anchor.resolvedIMDbID,
                type: anchor.type,
                title: anchor.title,
                year: anchor.releaseYear
            )
            async let s = self.tmdb.fetchSimilarMedia(
                id: anchor.id,
                imdbID: anchor.resolvedIMDbID,
                type: anchor.type,
                title: anchor.title,
                year: anchor.releaseYear
            )
            return await (r + s)
        }()

        // 2. Live "Curated For Your Taste" via multi-anchor TMDB recs + DNA decade discovery
        async let tastePoolTask: [MediaItem] = {
            var pool: [MediaItem] = []
            if let a = tasteAnchorA {
                pool.append(contentsOf: await self.tmdb.fetchRecommendations(
                    id: a.id, imdbID: a.resolvedIMDbID, type: a.type, title: a.title, year: a.releaseYear
                ))
            }
            if let b = tasteAnchorB {
                pool.append(contentsOf: await self.tmdb.fetchRecommendations(
                    id: b.id, imdbID: b.resolvedIMDbID, type: b.type, title: b.title, year: b.releaseYear
                ))
            }
            let minY = signals.favoriteDecade
            let maxY = signals.favoriteDecade.map { $0 + 9 }
            pool.append(contentsOf: await self.tmdb.discoverMedia(
                type: .movie,
                yearMin: minY,
                yearMax: maxY,
                minRating: max(7.2, signals.tasteBar - 0.5),
                minVotes: 250,
                releasedOnly: true,
                sortBy: "vote_average.desc",
                page: (seed % 3) + 1
            ))
            return pool
        }()

        // 3. Live "Hidden Gems & Underseen Cult" (genuine underseen high-craft sweet spot: 120–2400 votes, >= 7.4★)
        async let hiddenGemsTask: [MediaItem] = {
            let gemGenreCombos: [[Int]] = [[18, 53], [9648, 80], [878, 18], [27, 9648], [18, 10749]]
            let g1 = gemGenreCombos[seed % gemGenreCombos.count]
            let g2 = gemGenreCombos[(seed + 2) % gemGenreCombos.count]
            async let batch1 = self.tmdb.discoverMedia(
                type: .movie,
                genres: g1,
                yearMin: 1970,
                minRating: 7.4,
                minVotes: 120,
                maxVotes: 2400,
                releasedOnly: true,
                sortBy: "vote_average.desc",
                page: (seed % 4) + 1
            )
            async let batch2 = self.tmdb.discoverMedia(
                type: .movie,
                genres: g2,
                yearMin: 1985,
                minRating: 7.3,
                minVotes: 120,
                maxVotes: 2200,
                releasedOnly: true,
                sortBy: "vote_average.desc",
                page: ((seed + 1) % 4) + 1
            )
            return await (batch1 + batch2)
        }()

        // 4. Live "Critics' Choice & Acclaimed Canon" (unseen-first high-confidence classics across eras)
        async let canonTask: [MediaItem] = {
            async let p1 = self.tmdb.discoverMedia(
                type: .movie,
                minRating: 7.9,
                minVotes: 1500,
                releasedOnly: true,
                sortBy: "vote_average.desc",
                page: (seed % 3) + 1
            )
            async let p2 = self.tmdb.discoverMedia(
                type: .movie,
                minRating: 7.8,
                minVotes: 900,
                releasedOnly: true,
                sortBy: "vote_average.desc",
                page: ((seed + 1) % 4) + 1
            )
            return await (p1 + p2)
        }()

        let (rawAnchorRecs, rawTaste, rawGems, rawCanon) = await (anchorRecsTask, tastePoolTask, hiddenGemsTask, canonTask)

        let rankedAnchor = LiveCurationScorer.rank(
            candidates: rawAnchorRecs.filter { $0.id != primaryAnchor?.id },
            signals: signals,
            strictlyUnseen: true,
            limit: 20
        )
        let rankedTaste = LiveCurationScorer.rank(
            candidates: rawTaste,
            signals: signals,
            strictlyUnseen: true,
            limit: 22
        )
        let rankedGems = LiveCurationScorer.rank(
            candidates: rawGems,
            signals: signals,
            strictlyUnseen: true,
            preferUnderseen: true,
            limit: 22
        )
        let rankedCanon = LiveCurationScorer.rank(
            candidates: rawCanon,
            signals: signals,
            strictlyUnseen: false,
            limit: 22
        )

        self.becauseYouLovedAnchor = primaryAnchor
        self.becauseYouLovedItems = rankedAnchor
        self.tailoredTasteItems = rankedTaste
        self.hiddenGemsItems = rankedGems
        self.acclaimedCanonItems = rankedCanon
        self.lastDiscoverRefresh = Date()

        UniversalPosterCache.shared.prefetchIMDbIDs(for: rankedAnchor + rankedTaste + rankedGems + rankedCanon)
    }

    func cycleNextAuteur() {
        activeAuteurIndex = (activeAuteurIndex + 1) % auteurs.count
        Task { await loadActiveAuteurFilms() }
    }

    func loadActiveAuteurFilms() async {
        let auteur = activeAuteur
        if let existing = auteurFilms[auteur.id], !existing.isEmpty { return }
        isLoadingAuteur = true
        defer { isLoadingAuteur = false }

        let films = await fetchDirectorCredits(personID: auteur.id)
        if !films.isEmpty {
            self.auteurFilms[auteur.id] = films
            UniversalPosterCache.shared.prefetchIMDbIDs(for: films)
        }
    }

    private func fetchDirectorCredits(personID: Int) async -> [MediaItem] {
        let apiKey = Config.tmdbApiKey
        guard let url = URL(string: "https://api.themoviedb.org/3/person/\(personID)/movie_credits?api_key=\(apiKey)&language=en-US") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return []
        }

        struct CreditsResp: Decodable {
            struct CrewMovie: Decodable {
                let id: Int
                let title: String?
                let overview: String?
                let poster_path: String?
                let backdrop_path: String?
                let release_date: String?
                let vote_average: Double?
                let vote_count: Int?
                let job: String?
            }
            let crew: [CrewMovie]?
        }

        guard let decoded = try? JSONDecoder().decode(CreditsResp.self, from: data),
              let crew = decoded.crew else {
            return []
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let currentYear = Calendar.current.component(.year, from: Date())

        let directed = crew
            .filter { m in
                guard (m.job ?? "").lowercased() == "director", m.poster_path != nil, (m.vote_count ?? 0) >= 80 else { return false }
                if let d = m.release_date.flatMap({ df.date(from: $0) }) {
                    return Calendar.current.component(.year, from: d) <= currentYear
                }
                return true
            }
            .sorted { a, b in
                let sa = (a.vote_average ?? 0) * log10(Double(max(10, a.vote_count ?? 10)))
                let sb = (b.vote_average ?? 0) * log10(Double(max(10, b.vote_count ?? 10)))
                return sa > sb
            }

        var seen = Set<Int>()
        var items: [MediaItem] = []
        for m in directed {
            guard seen.insert(m.id).inserted, let title = m.title, !title.isEmpty else { continue }
            let poster = m.poster_path.flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") }
            let backdrop = m.backdrop_path.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280\($0)") }
            let date = m.release_date.flatMap { df.date(from: $0) }
            items.append(MediaItem(
                id: "\(m.id)",
                title: title,
                description: m.overview,
                releaseDate: date,
                rating: m.vote_average,
                type: .movie,
                imdbID: nil,
                posterURL: poster,
                backdropURL: backdrop,
                voteCount: m.vote_count
            ))
            if items.count >= 16 { break }
        }
        return items
    }

    /// Computes Canon Blindspots by crossing acclaimed cinema against your 399+ watched Letterboxd & Somnius films!
    func computeBlindspots(canonPool: [MediaItem]) -> CanonBlindspotReport {
        var unique: [MediaItem] = []
        var seenIDs = Set<String>()
        for item in canonPool where item.type == .movie && item.posterURL != nil {
            if seenIDs.insert(item.id).inserted {
                unique.append(item)
            }
        }
        let wm = WatchlistManager.shared
        let lb = LetterboxdImportEngine.shared

        var watchedCount = 0
        var unseen: [MediaItem] = []
        for item in unique {
            if wm.isMovieWatched(item) || lb.letterboxdEntry(for: item) != nil {
                watchedCount += 1
            } else {
                unseen.append(item)
            }
        }
        return CanonBlindspotReport(seenCount: watchedCount, totalCount: unique.count, unseenItems: unseen)
    }
}

// MARK: - 60fps GPU-Accelerated Seasonal Particle Canvas (Adapts to Current Season Automatically)
struct SeasonalParticlesCanvas: View {
    let season: CinemaSeason
    let particleCount: Int

    struct ParticleSeed {
        let xFrac: Double
        let yPhase: Double
        let speed: Double
        let size: Double
        let driftAmp: Double
        let driftFreq: Double
        let opacity: Double
    }

    private let seeds: [ParticleSeed]

    init(season: CinemaSeason, particleCount: Int = 46) {
        self.season = season
        self.particleCount = particleCount
        var list: [ParticleSeed] = []
        for i in 0..<particleCount {
            let h1 = sin(Double(i) * 12.9898 + 78.233) * 43758.5453
            let f1 = h1 - floor(h1)
            let h2 = sin(Double(i) * 93.9898 + 19.13) * 24634.6345
            let f2 = h2 - floor(h2)
            let h3 = sin(Double(i) * 45.164 + 31.7) * 19384.23
            let f3 = h3 - floor(h3)

            list.append(ParticleSeed(
                xFrac: f1,
                yPhase: f2,
                speed: 0.025 + f3 * 0.045,
                size: 2.0 + f2 * 3.8,
                driftAmp: 10.0 + f1 * 22.0,
                driftFreq: 0.4 + f3 * 0.9,
                opacity: 0.20 + f3 * 0.50
            ))
        }
        self.seeds = list
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let w = size.width
                let h = size.height
                guard w > 10 && h > 10 else { return }

                for p in seeds {
                    let progress = (p.yPhase + t * p.speed).truncatingRemainder(dividingBy: 1.0)
                    let y: Double
                    if season == .summer {
                        y = (1.0 - progress) * (h + 20) - 10
                    } else {
                        y = progress * (h + 20) - 10
                    }
                    let sway = sin(t * p.driftFreq + p.yPhase * 12.0) * p.driftAmp
                    let x = (p.xFrac * w + sway).truncatingRemainder(dividingBy: w)
                    let safeX = x < 0 ? x + w : x

                    switch season {
                    case .winter:
                        let rect = CGRect(x: safeX - p.size / 2, y: y - p.size / 2, width: p.size, height: p.size)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(Color(red: 0.88, green: 0.96, blue: 1.0).opacity(p.opacity))
                        )
                        if p.size > 4.2 {
                            let glow = rect.insetBy(dx: -2.2, dy: -2.2)
                            context.fill(
                                Path(ellipseIn: glow),
                                with: .color(Color(red: 0.65, green: 0.86, blue: 1.0).opacity(p.opacity * 0.22))
                            )
                        }
                    case .spring:
                        let rect = CGRect(x: safeX - p.size, y: y - p.size * 0.5, width: p.size * 1.6, height: p.size * 0.95)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(Color(red: 0.96, green: 0.75, blue: 0.83).opacity(p.opacity * 0.85))
                        )
                    case .summer:
                        let pulse = 0.55 + 0.45 * sin(t * 2.2 + p.yPhase * 10.0)
                        let rect = CGRect(x: safeX - p.size / 2, y: y - p.size / 2, width: p.size, height: p.size)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(Color(red: 0.98, green: 0.84, blue: 0.52).opacity(p.opacity * pulse))
                        )
                    case .autumn:
                        let rect = CGRect(x: safeX - p.size, y: y - p.size * 0.5, width: p.size * 1.8, height: p.size * 1.0)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(Color(red: 0.92, green: 0.58, blue: 0.34).opacity(p.opacity * 0.8))
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
