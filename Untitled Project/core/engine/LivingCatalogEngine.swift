import Foundation
import Combine

// MARK: - Always-Updated Online Living Catalog Engine
/// Dynamically builds and refreshes the top 3 personalized catalog rows on every launch (and daily rotation)
/// using live TMDB Recommendations, TMDB Discover, Letterboxd RSS/Watchlist data, and Cinema DNA.
/// Automatically filters out films already logged on Letterboxd or watched in Somnius!
@MainActor
final class LivingCatalogEngine: ObservableObject {
    static let shared = LivingCatalogEngine()

    static let autoRow1ID = "auto.somnius.living_dna_resonance"
    static let autoRow2ID = "auto.somnius.living_letterboxd_orbit"
    static let autoRow3ID = "auto.somnius.living_unseen_gems"
    static let allAutoIDs: [String] = [autoRow1ID, autoRow2ID, autoRow3ID]

    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var lastRefreshedDate: Date? = nil
    @Published private(set) var rotationSeed: Int = 0

    private let tmdb = TMDBService()

    private init() {
        // Rotate living picks naturally each calendar day
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        self.rotationSeed = dayOfYear
    }

    /// Re-shuffles the 3 living lists on demand with fresh rotating anchors & Letterboxd/TMDB queries.
    func shuffleAndRefresh() async {
        rotationSeed += 1
        await refreshLivingCatalogs(force: true)
    }

    /// Rebuilds the 3 always-updated personalized rows and injects them into LiveCatalogService
    /// (preserving all defaults, user custom catalogs, drag order, and deleted auto-list choices).
    func refreshLivingCatalogs(force: Bool = false) async {
        guard !isRefreshing else { return }
        if !force, let last = lastRefreshedDate, Date().timeIntervalSince(last) < 600 {
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        let lbProfile = LetterboxdImportEngine.shared.profile
        let history = WatchlistManager.shared.history
        let watchlist = WatchlistManager.shared.watchlist
        let favorites = WatchlistManager.shared.favorites
        let dna = TasteProfileEngine.analyze(
            history: history,
            watchlist: watchlist,
            favorites: favorites,
            letterboxd: lbProfile
        )

        // Build fast set of already-watched film keys so recommendations stay genuinely unseen!
        var seenIDs = Set<String>()
        var seenNormalizedTitles = Set<String>()
        if let lb = lbProfile {
            seenNormalizedTitles.formUnion(lb.watchedTitleKeys)
        }
        for h in history {
            seenIDs.insert(h.mediaItem.id)
            if let im = h.mediaItem.resolvedIMDbID { seenIDs.insert(im) }
            seenNormalizedTitles.insert(Self.normalize(h.mediaItem.title))
        }

        let seed = rotationSeed

        async let row1 = buildRow1DNAResonance(
            lbProfile: lbProfile,
            favorites: favorites,
            history: history,
            dna: dna,
            seed: seed,
            seenIDs: seenIDs,
            seenTitles: seenNormalizedTitles
        )
        async let row2 = buildRow2LetterboxdOrbit(
            lbProfile: lbProfile,
            dna: dna,
            seed: seed,
            seenIDs: seenIDs,
            seenTitles: seenNormalizedTitles
        )
        async let row3 = buildRow3UnseenGemsAndWatchlist(
            lbProfile: lbProfile,
            dna: dna,
            seed: seed,
            seenIDs: seenIDs,
            seenTitles: seenNormalizedTitles
        )

        let built = await [row1, row2, row3].filter { !$0.items.isEmpty }
        if !built.isEmpty {
            for cat in built {
                UniversalPosterCache.shared.prefetchIMDbIDs(for: cat.items)
            }
            LiveCatalogService.shared.upsertAutoPersonalizedCatalogs(built)
            self.lastRefreshedDate = Date()
            print("✨ [LivingCatalogEngine] Updated \(built.count) live personalized catalogs (seed=\(seed), LB=\(lbProfile?.username ?? "none"))")
        }
    }

    // MARK: - Row 1: DNA Resonance ("Because You Loved [Anchor]" or Live Critical Pulse)
    private func buildRow1DNAResonance(
        lbProfile: LetterboxdProfileData?,
        favorites: [MediaItem],
        history: [WatchHistoryItem],
        dna: CinemaDNAProfile,
        seed: Int,
        seenIDs: Set<String>,
        seenTitles: Set<String>
    ) async -> LiveCatalog {
        // Gather anchor candidates: Letterboxd 4.5-5★ favorites -> Somnius favorites -> Recent watches
        var anchors: [MediaItem] = []
        if let lb = lbProfile {
            anchors.append(contentsOf: lb.resolvedFavorites)
        }
        anchors.append(contentsOf: favorites)
        anchors.append(contentsOf: history.map(\.mediaItem))

        // Deduplicate anchors
        var uniqAnchors: [MediaItem] = []
        var aSeen = Set<String>()
        for a in anchors where aSeen.insert(a.id).inserted {
            uniqAnchors.append(a)
        }

        if !uniqAnchors.isEmpty {
            let primary = uniqAnchors[seed % uniqAnchors.count]
            let secondary: MediaItem? = uniqAnchors.count > 1 ? uniqAnchors[(seed + 1) % uniqAnchors.count] : nil

            async let recs1 = tmdb.fetchRecommendations(
                id: primary.id,
                imdbID: primary.resolvedIMDbID,
                type: primary.type,
                title: primary.title,
                year: primary.releaseYear
            )
            async let sim1 = tmdb.fetchSimilarMedia(
                id: primary.id,
                imdbID: primary.resolvedIMDbID,
                type: primary.type,
                title: primary.title,
                year: primary.releaseYear
            )
            async let recs2: [MediaItem] = {
                guard let sec = secondary else { return [] }
                return await tmdb.fetchRecommendations(
                    id: sec.id,
                    imdbID: sec.resolvedIMDbID,
                    type: sec.type,
                    title: sec.title,
                    year: sec.releaseYear
                )
            }()

            let combined = await (recs1 + recs2 + sim1)
            let filtered = Self.dedupeAndFilter(
                combined,
                excludingIDs: seenIDs.union([primary.id]),
                excludingTitles: seenTitles.union([Self.normalize(primary.title)]),
                limit: 26
            )

            if !filtered.isEmpty {
                let sourceTag = (lbProfile != nil && lbProfile!.resolvedFavorites.contains(where: { $0.id == primary.id }))
                    ? "LETTERBOXD DNA"
                    : "SOMNIUS DNA"
                let sub = secondary != nil
                    ? "Live resonance from \(primary.title) & \(secondary!.title) · Unseen picks"
                    : "Live recommendations tuned to \(primary.title) · Updated online"
                return LiveCatalog(
                    id: Self.autoRow1ID,
                    name: "Because You Loved \(primary.title)",
                    type: primary.type == .series ? "series" : "movie",
                    endpointPath: nil,
                    category: "For You · Live",
                    items: filtered,
                    lastUpdated: Date(),
                    isEnabled: true,
                    isAutoPersonalized: true,
                    subtitle: sub,
                    accentHex: "#9EC2A8", // SoftTone.sage
                    sourceBadge: sourceTag,
                    isUserCustom: false
                )
            }
        }

        // Fresh profile without history/Letterboxd yet -> vibrant rotating live cinema pulse
        let page = (seed % 3) + 1
        let livePulse = await tmdb.discoverMedia(
            type: .movie,
            genres: [],
            keywordIDs: [],
            minRating: 7.4,
            sortBy: "popularity.desc",
            page: page
        )
        let trending = await tmdb.fetchTrendingMovies()
        let filtered = Self.dedupeAndFilter(
            livePulse + trending,
            excludingIDs: seenIDs,
            excludingTitles: seenTitles,
            limit: 26
        )

        return LiveCatalog(
            id: Self.autoRow1ID,
            name: "Tonight's Acclaimed Pulse",
            type: "movie",
            endpointPath: nil,
            category: "For You · Live",
            items: filtered,
            lastUpdated: Date(),
            isEnabled: true,
            isAutoPersonalized: true,
            subtitle: "Live critically acclaimed cinema · Connect Letterboxd to personalize",
            accentHex: "#9EC2A8",
            sourceBadge: "LIVE ENGINE",
            isUserCustom: false
        )
    }

    // MARK: - Row 2: Letterboxd Orbit (Era & Rotating Curated Cinephile Lens)
    private func buildRow2LetterboxdOrbit(
        lbProfile: LetterboxdProfileData?,
        dna: CinemaDNAProfile,
        seed: Int,
        seenIDs: Set<String>,
        seenTitles: Set<String>
    ) async -> LiveCatalog {
        // Rotating vivid Letterboxd-inspired editorial lenses!
        struct CinephileLens {
            let title: String
            let subtitle: String
            let genres: [Int]
            let minRating: Double
            let sortBy: String
            let accentHex: String
        }

        let lenses: [CinephileLens] = [
            CinephileLens(
                title: "Neon Nocturnes & Midnight Thrillers",
                subtitle: "Hypnotic neo-noir, razor-sharp crime & late-night tension",
                genres: [80, 53],
                minRating: 7.3,
                sortBy: "vote_average.desc",
                accentHex: "#C5B4D4" // lavender
            ),
            CinephileLens(
                title: "Visionary Sci-Fi & Mind-Benders",
                subtitle: "Cerebral futures, fractured realities & bold speculative cinema",
                genres: [878, 9648],
                minRating: 7.3,
                sortBy: "popularity.desc",
                accentHex: "#A8C3D6" // mist
            ),
            CinephileLens(
                title: "Festival Laureates & Modern Auteurs",
                subtitle: "Cannes, Venice & Letterboxd-beloved contemporary masterworks",
                genres: [18],
                minRating: 7.7,
                sortBy: "vote_average.desc",
                accentHex: "#DEC7A4" // sand
            ),
            CinephileLens(
                title: "Atmospheric Dread & Folk Horror",
                subtitle: "Elevated psychological terror & arthouse nightmares",
                genres: [27, 9648],
                minRating: 7.0,
                sortBy: "popularity.desc",
                accentHex: "#D9A7AE" // rose
            ),
            CinephileLens(
                title: "Grand Visual Epics & World Cinema",
                subtitle: "Sweeping cinematography, mythic scale & international icons",
                genres: [12, 18],
                minRating: 7.5,
                sortBy: "vote_average.desc",
                accentHex: "#DEC7A4" // sand
            )
        ]

        let lens = lenses[seed % lenses.count]

        // Apply user's Letterboxd / DNA favorite decade when available for extra personalization!
        let minYear: Int?
        let maxYear: Int?
        let titleText: String
        let subText: String
        let badgeText: String

        if let dec = lbProfile?.dominantDecade, (seed % 2 == 0) {
            minYear = dec
            maxYear = dec + 9
            titleText = "Letterboxd Orbit · \(dec)s Masterworks"
            subText = "Calibrated to your \(dec)s Letterboxd taste · \(dna.archetypeTitle)"
            badgeText = lbProfile?.username != nil ? "@\(lbProfile!.username!.uppercased()) ORBIT" : "LETTERBOXD ORBIT"
        } else {
            minYear = 1990
            maxYear = nil
            titleText = lens.title
            subText = "\(lens.subtitle) · Rotates daily"
            badgeText = "LETTERBOXD LENS"
        }

        let page1 = (seed % 3) + 1
        async let batchA = tmdb.discoverMedia(
            type: .movie,
            genres: lens.genres,
            keywordIDs: [],
            yearMin: minYear,
            yearMax: maxYear,
            minRating: lens.minRating,
            sortBy: lens.sortBy,
            page: page1
        )
        async let batchB = tmdb.discoverMedia(
            type: .movie,
            genres: [lens.genres.first ?? 18],
            keywordIDs: [],
            yearMin: minYear,
            yearMax: maxYear,
            minRating: lens.minRating,
            sortBy: "popularity.desc",
            page: (page1 % 4) + 1
        )

        let combined = await (batchA + batchB)
        let filtered = Self.dedupeAndFilter(
            combined,
            excludingIDs: seenIDs,
            excludingTitles: seenTitles,
            limit: 26
        )

        return LiveCatalog(
            id: Self.autoRow2ID,
            name: titleText,
            type: "movie",
            endpointPath: nil,
            category: "For You · Live",
            items: filtered,
            lastUpdated: Date(),
            isEnabled: true,
            isAutoPersonalized: true,
            subtitle: subText,
            accentHex: lens.accentHex,
            sourceBadge: badgeText,
            isUserCustom: false
        )
    }

    // MARK: - Row 3: Letterboxd Watchlist Queue OR Rotating Unseen Hidden Gems
    private func buildRow3UnseenGemsAndWatchlist(
        lbProfile: LetterboxdProfileData?,
        dna: CinemaDNAProfile,
        seed: Int,
        seenIDs: Set<String>,
        seenTitles: Set<String>
    ) async -> LiveCatalog {
        let wlItems = lbProfile?.resolvedWatchlist ?? []

        // Also fetch fresh high-acclaim underseen hidden gems from TMDB online
        let page = (seed % 5) + 1
        let gemGenres = [[18, 53], [878, 18], [9648, 80], [16, 14], [35, 18]]
        let pickedGenres = gemGenres[seed % gemGenres.count]

        let discoveredGems = await tmdb.discoverMedia(
            type: .movie,
            genres: pickedGenres,
            keywordIDs: [],
            yearMin: 1980,
            yearMax: nil,
            minRating: 7.4,
            minVotes: 120,
            maxVotes: 2400,
            releasedOnly: true,
            sortBy: "vote_average.desc",
            page: page
        )

        if !wlItems.isEmpty {
            let merged = Self.dedupeAndFilter(
                wlItems + discoveredGems,
                excludingIDs: seenIDs,
                excludingTitles: seenTitles,
                limit: 26
            )
            let userSuffix = lbProfile?.username.map { " (@\($0))" } ?? ""
            return LiveCatalog(
                id: Self.autoRow3ID,
                name: "From Your Letterboxd Watchlist\(userSuffix)",
                type: "movie",
                endpointPath: nil,
                category: "For You · Live",
                items: merged,
                lastUpdated: Date(),
                isEnabled: true,
                isAutoPersonalized: true,
                subtitle: "Synced live from Letterboxd + kindred unseen gems",
                accentHex: "#A8C3D6", // mist
                sourceBadge: "WATCHLIST SYNC",
                isUserCustom: false
            )
        }

        // Otherwise: Rotating high-acclaim Unseen Cinema Gems + prestige series blend
        let prestigeSeries = await tmdb.discoverMedia(
            type: .series,
            genres: [18, 9648],
            keywordIDs: [],
            yearMin: 2012,
            yearMax: nil,
            minRating: 7.8,
            sortBy: "vote_average.desc",
            page: (seed % 3) + 1
        )

        let interleaved: [MediaItem] = {
            var out: [MediaItem] = []
            let count = max(discoveredGems.count, prestigeSeries.count)
            for i in 0..<count {
                if i < discoveredGems.count { out.append(discoveredGems[i]) }
                if i < prestigeSeries.count && i % 2 == 0 { out.append(prestigeSeries[i]) }
            }
            return out
        }()

        let filtered = Self.dedupeAndFilter(
            interleaved,
            excludingIDs: seenIDs,
            excludingTitles: seenTitles,
            limit: 26
        )

        return LiveCatalog(
            id: Self.autoRow3ID,
            name: "Unseen Hidden Gems · \(dna.archetypeTitle)",
            type: "movie",
            endpointPath: nil,
            category: "For You · Live",
            items: filtered,
            lastUpdated: Date(),
            isEnabled: true,
            isAutoPersonalized: true,
            subtitle: "Overlooked 7.5+ cinema & prestige series curated fresh online",
            accentHex: "#DEC7A4", // sand
            sourceBadge: "AUTO DISCOVERY",
            isUserCustom: false
        )
    }

    // MARK: - Helpers
    private static func normalize(_ title: String) -> String {
        title.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    private static func dedupeAndFilter(
        _ items: [MediaItem],
        excludingIDs: Set<String>,
        excludingTitles: Set<String>,
        limit: Int
    ) -> [MediaItem] {
        let currentYear = Calendar.current.component(.year, from: Date())
        let signals = LiveCurationScorer.currentUserSignals(seed: LivingCatalogEngine.shared.rotationSeed)
        let eligible = items.filter { item in
            guard item.posterURL != nil else { return false }
            if let ry = item.releaseYear, ry > currentYear { return false }
            let norm = normalize(item.title)
            if excludingIDs.contains(item.id) || excludingTitles.contains(norm) { return false }
            if let im = item.resolvedIMDbID, excludingIDs.contains(im) { return false }
            return true
        }
        return LiveCurationScorer.rank(
            candidates: eligible,
            signals: signals,
            strictlyUnseen: true,
            limit: limit
        )
    }
}
