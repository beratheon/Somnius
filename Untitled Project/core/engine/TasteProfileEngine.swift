import Foundation
import SwiftUI

// MARK: - Cinephile DNA Profile
struct CinemaDNAProfile {
    let archetypeTitle: String
    let archetypeSubtitle: String
    let archetypeIcon: String
    let accentTone: SoftTone
    let totalHoursWatched: Double
    let titlesWatched: Int
    let savedCount: Int
    let averageRating: Double
    let filmRatio: Double // 0.0 (all series) -> 1.0 (all films)
    let favoriteDecade: String
    let completedCount: Int
    let letterboxdUsername: String?
    let letterboxdLoggedCount: Int
    let letterboxdFiveStarCount: Int
    let topAnchorTitles: [String]
}

// MARK: - Taste Profile Analyzer
enum TasteProfileEngine {
    static func analyze(
        history: [WatchHistoryItem],
        watchlist: [MediaItem],
        favorites: [MediaItem],
        letterboxd: LetterboxdProfileData? = nil
    ) -> CinemaDNAProfile {
        let allItems: [MediaItem] = {
            var seen = Set<String>()
            var out: [MediaItem] = []
            for h in history {
                if seen.insert(h.mediaItem.id).inserted { out.append(h.mediaItem) }
            }
            for f in favorites {
                if seen.insert(f.id).inserted { out.append(f) }
            }
            if let lb = letterboxd {
                for lf in lb.resolvedFavorites {
                    if seen.insert(lf.id).inserted { out.append(lf) }
                }
            }
            for w in watchlist {
                if seen.insert(w.id).inserted { out.append(w) }
            }
            return out
        }()

        // Total watch time (seconds -> hours)
        let totalSeconds = history.reduce(0.0) { acc, item in
            acc + max(item.progressSeconds, item.progressFraction > 0.85 ? item.totalDurationSeconds : 0)
        }
        let hours = totalSeconds / 3600.0
        let completed = history.filter { $0.progressFraction >= 0.85 }.count

        let lbLogged = letterboxd?.totalLogged ?? 0
        let lbFiveStar = letterboxd?.fiveStarCount ?? 0
        let lbUser = letterboxd?.username

        // Ratings (blend Letterboxd 0–5★ -> 0–10 scale with TMDB ratings for true taste bar)
        let avgRating: Double = {
            if let lbAvg = letterboxd?.averageStarRating, lbAvg > 0 {
                return (lbAvg * 2.0 * 10.0).rounded() / 10.0
            }
            let ratings = allItems.compactMap { $0.rating }.filter { $0 > 0 }
            return ratings.isEmpty ? 7.8 : (ratings.reduce(0, +) / Double(ratings.count))
        }()

        // Film vs Series split
        let movieCount = allItems.filter { $0.type == .movie }.count + lbLogged
        let seriesCount = allItems.filter { $0.type == .series }.count
        let totalTyped = movieCount + seriesCount
        let filmRatio = totalTyped > 0 ? Double(movieCount) / Double(totalTyped) : 0.65

        // Dominant Decade (prefers Letterboxd weighted favorites if imported)
        var decadeCounts: [Int: Int] = [:]
        if let lb = letterboxd {
            for e in lb.entries where !e.isWatchlist {
                if let y = e.year, y >= 1920 && y <= 2035 {
                    let dec = (y / 10) * 10
                    let w = (e.rating ?? 3.0) >= 4.0 ? 2 : 1
                    decadeCounts[dec, default: 0] += w
                }
            }
        }
        for item in allItems {
            if let year = item.releaseYear {
                let dec = (year / 10) * 10
                decadeCounts[dec, default: 0] += 1
            }
        }
        let topDecadeInt = decadeCounts.max(by: { $0.value < $1.value })?.key
        let favoriteDecade: String = {
            guard let d = topDecadeInt else { return "2020s" }
            return "\(d)s"
        }()

        // Top anchor titles (for DNA telemetry & personalized catalog headings)
        let anchors: [String] = {
            var names: [String] = []
            if let lb = letterboxd {
                let top = lb.entries
                    .filter { !$0.isWatchlist && (($0.rating ?? 0) >= 4.5 || $0.isLiked) }
                    .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
                names.append(contentsOf: top.prefix(5).map(\.title))
            }
            for f in favorites.prefix(3) where !names.contains(f.title) {
                names.append(f.title)
            }
            for h in history.prefix(3) where !names.contains(h.mediaItem.title) {
                names.append(h.mediaItem.title)
            }
            return Array(names.prefix(5))
        }()

        // Poetic Cinephile Archetype
        let archetype: (title: String, subtitle: String, icon: String, tone: SoftTone) = {
            if allItems.isEmpty && lbLogged == 0 {
                return (
                    "The Blank Reel",
                    "Connect Letterboxd or screen a film to awaken your nocturnal DNA.",
                    "film.stack",
                    .mist
                )
            }
            if let d = topDecadeInt, d <= 1990 {
                return (
                    "Celluloid Archivist",
                    "Drawn to timeless \(d)s cinema, 35mm grain, and enduring classics.",
                    "sparkles.tv",
                    .sand
                )
            }
            if lbLogged >= 25 && lbFiveStar >= 5 {
                return (
                    "Festival Auteur",
                    "Letterboxd-calibrated palate with \(lbFiveStar) five-star landmarks.",
                    "laurel.leading",
                    .sage
                )
            }
            if avgRating >= 8.0 && filmRatio >= 0.6 {
                return (
                    "Nocturnal Auteur",
                    "Selective taste for acclaimed cinema and visionary directors.",
                    "moon.stars.fill",
                    .lavender
                )
            }
            if filmRatio < 0.4 {
                return (
                    "Long-Form Devotee",
                    "Immersed in prestige arcs, slow burns, and serialized worlds.",
                    "tv.inset.filled",
                    .mist
                )
            }
            if hours >= 12 || lbLogged >= 15 {
                return (
                    "Midnight Projectionist",
                    "Deep in the darkroom — a true marathoner of moving pictures.",
                    "theatermasks.fill",
                    .rose
                )
            }
            return (
                "Modern Cinephile",
                "Balanced appetite across bold new releases and modern greats.",
                "wand.and.stars",
                .sage
            )
        }()

        return CinemaDNAProfile(
            archetypeTitle: archetype.title,
            archetypeSubtitle: archetype.subtitle,
            archetypeIcon: archetype.icon,
            accentTone: archetype.tone,
            totalHoursWatched: hours,
            titlesWatched: history.count + lbLogged,
            savedCount: watchlist.count + (letterboxd?.watchlistCount ?? 0),
            averageRating: avgRating,
            filmRatio: filmRatio,
            favoriteDecade: favoriteDecade,
            completedCount: completed,
            letterboxdUsername: lbUser,
            letterboxdLoggedCount: lbLogged,
            letterboxdFiveStarCount: lbFiveStar,
            topAnchorTitles: anchors
        )
    }
}
