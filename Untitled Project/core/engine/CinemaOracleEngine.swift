import Foundation
import SwiftUI

// MARK: - Moods & Constraints for "Tonight's Screening"
enum ScreeningMood: String, CaseIterable, Identifiable {
    case nocturnal = "Nocturnal"
    case cerebral = "Mind-Bender"
    case masterpiece = "Masterpiece"
    case adrenaline = "Edge of Seat"
    case cult = "Cult & A24"
    case watchlist = "My Watchlist"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .nocturnal: return "moon.stars.fill"
        case .cerebral: return "brain.head.profile"
        case .masterpiece: return "crown.fill"
        case .adrenaline: return "bolt.fill"
        case .cult: return "sparkles"
        case .watchlist: return "bookmark.fill"
        }
    }

    var tagline: String {
        switch self {
        case .nocturnal: return "Atmospheric, hypnotic & late-night cinema"
        case .cerebral: return "Twists, psychology & reality-bending plots"
        case .masterpiece: return "Highest-rated acclaimed essentials (8.0+)"
        case .adrenaline: return "High stakes, kinetic pacing & pure tension"
        case .cult: return "Arthouse gems, offbeat voices & festival icons"
        case .watchlist: return "Stop scrolling — finally watch what you saved"
        }
    }

    var tone: SoftTone {
        switch self {
        case .nocturnal: return .lavender
        case .cerebral: return .mist
        case .masterpiece: return .sand
        case .adrenaline: return .rose
        case .cult: return .sage
        case .watchlist: return .sand
        }
    }
}

enum ScreeningEra: String, CaseIterable, Identifiable {
    case any = "Any Era"
    case newWave = "2020s"
    case modern = "2000–2019"
    case classic = "Pre-2000"

    var id: String { rawValue }

    func matches(year: Int?) -> Bool {
        guard self != .any else { return true }
        guard let y = year else { return false }
        switch self {
        case .any: return true
        case .newWave: return y >= 2020
        case .modern: return y >= 2000 && y <= 2019
        case .classic: return y < 2000
        }
    }
}

enum ScreeningFormat: String, CaseIterable, Identifiable {
    case any = "All"
    case film = "Films"
    case series = "Series"

    var id: String { rawValue }

    func matches(type: MediaItem.MediaType) -> Bool {
        switch self {
        case .any: return true
        case .film: return type == .movie
        case .series: return type == .series
        }
    }
}

// MARK: - Double Feature Pairing Model
struct DoubleFeatureBill: Identifiable, Equatable {
    let id = UUID()
    let themeName: String
    let opener: MediaItem
    let midnightFeature: MediaItem
    let intermissionMinutes: Int = 10

    var estimatedTotalMinutes: Int {
        // Sensible cinema feature estimate (~118m per film, ~52m per series pilot)
        let first = opener.type == .movie ? 116 : 54
        let second = midnightFeature.type == .movie ? 122 : 54
        return first + intermissionMinutes + second
    }

    var estimatedEndTimeString: String {
        let endDate = Date().addingTimeInterval(Double(estimatedTotalMinutes * 60))
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: endDate)
    }

    static func == (lhs: DoubleFeatureBill, rhs: DoubleFeatureBill) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Cinema Oracle Engine
enum CinemaOracleEngine {
    static func pickScreening(
        mood: ScreeningMood,
        format: ScreeningFormat,
        era: ScreeningEra,
        catalogs: [LiveCatalog],
        watchlist: [MediaItem],
        excludingIDs: Set<String> = []
    ) -> MediaItem? {
        let candidates = candidatePool(mood: mood, format: format, era: era, catalogs: catalogs, watchlist: watchlist)
        let fresh = candidates.filter { !excludingIDs.contains($0.id) }
        if let pick = fresh.randomElement() {
            return pick
        }
        return candidates.randomElement()
    }

    static func candidatePool(
        mood: ScreeningMood,
        format: ScreeningFormat,
        era: ScreeningEra,
        catalogs: [LiveCatalog],
        watchlist: [MediaItem]
    ) -> [MediaItem] {
        var rawPool: [MediaItem] = []

        switch mood {
        case .watchlist:
            rawPool = watchlist
        case .cerebral:
            let matching = catalogs.filter { cat in
                let hay = "\(cat.id) \(cat.name) \(cat.category)".lowercased()
                return hay.contains("mind") || hay.contains("sci") || hay.contains("thrill") || hay.contains("mystery") || hay.contains("psych")
            }
            rawPool = matching.flatMap { $0.items }
        case .masterpiece:
            let matching = catalogs.filter { cat in
                let hay = "\(cat.id) \(cat.name) \(cat.category)".lowercased()
                return hay.contains("top") || hay.contains("imdb") || hay.contains("oscar") || hay.contains("criterion") || hay.contains("letterboxd")
            }
            rawPool = matching.flatMap { $0.items }.filter { ($0.rating ?? 0) >= 7.6 }
        case .cult:
            let matching = catalogs.filter { cat in
                let hay = "\(cat.id) \(cat.name) \(cat.category)".lowercased()
                return hay.contains("a24") || hay.contains("cult") || hay.contains("indie") || hay.contains("letterboxd") || hay.contains("criterion") || hay.contains("hidden")
            }
            rawPool = matching.flatMap { $0.items }
        case .adrenaline:
            let matching = catalogs.filter { cat in
                let hay = "\(cat.id) \(cat.name) \(cat.category)".lowercased()
                return hay.contains("action") || hay.contains("trending") || hay.contains("popular") || hay.contains("latest")
            }
            rawPool = matching.flatMap { $0.items }
        case .nocturnal:
            // All high-atmosphere picks across catalogs + watchlist
            rawPool = catalogs.flatMap { $0.items } + watchlist
        }

        // Broaden fallback if specialized catalogs haven't finished syncing yet
        if rawPool.isEmpty {
            rawPool = catalogs.flatMap { $0.items } + watchlist
        }

        // Deduplicate while applying format + era filters
        var seen = Set<String>()
        let filtered = rawPool.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            return format.matches(type: item.type) && era.matches(year: item.releaseYear)
        }

        if !filtered.isEmpty {
            return filtered
        }

        // Soft fallback ignoring era if strict era filter yielded 0
        var seenFallback = Set<String>()
        return rawPool.filter { item in
            guard seenFallback.insert(item.id).inserted else { return false }
            return format.matches(type: item.type)
        }
    }

    static func buildDoubleFeature(
        anchor: MediaItem? = nil,
        catalogs: [LiveCatalog],
        watchlist: [MediaItem]
    ) -> DoubleFeatureBill? {
        var seen = Set<String>()
        let moviePool = (watchlist + catalogs.flatMap { $0.items }).filter { item in
            item.type == .movie && seen.insert(item.id).inserted
        }
        guard moviePool.count >= 2 else { return nil }

        let opener = anchor ?? moviePool.randomElement()!
        let remaining = moviePool.filter { $0.id != opener.id }

        // Prefer a companion from a similar era or high rating for genuine double-bill chemistry
        let openerYear = opener.releaseYear ?? 2020
        let companionPool = remaining.filter { item in
            if let y = item.releaseYear, abs(y - openerYear) <= 12 { return true }
            return (item.rating ?? 0) >= 7.4
        }
        let second = (companionPool.isEmpty ? remaining : companionPool).randomElement() ?? remaining[0]

        let billThemes = [
            "Nocturne Double Bill",
            "Midnight Projection Pairing",
            "35mm Arthouse Matinee",
            "After-Hours Double Feature",
            "Somnius Director's Night"
        ]
        let theme = billThemes[abs(opener.id.hashValue ^ second.id.hashValue) % billThemes.count]

        return DoubleFeatureBill(
            themeName: theme,
            opener: opener,
            midnightFeature: second
        )
    }

    static func estimatedFinishClock(for item: MediaItem, playbackSpeed: Double = 1.0) -> String {
        let approxMinutes = item.type == .movie ? 118.0 : 52.0
        let endDate = Date().addingTimeInterval((approxMinutes * 60.0) / max(0.5, playbackSpeed))
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: endDate)
    }
}
