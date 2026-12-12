import Foundation
import SwiftUI
import Combine

// MARK: - Playback Pipeline Stage Telemetry
enum PlaybackStage: Equatable {
    case idle
    case scanningProviders(foundCount: Int)
    case selectingBestSource(quality: String, source: String)
    case resolvingCloud(quality: String)
    case openingPlayer

    var headline: String {
        switch self {
        case .idle:
            return "Preparing Screening…"
        case .scanningProviders(let count):
            return count > 0 ? "Found \(count) Sources — Ranking Quality…" : "Scanning Cinema Add-ons…"
        case .selectingBestSource(let quality, _):
            return "Locking \(quality) Master Stream…"
        case .resolvingCloud(let quality):
            return "Initializing \(quality) Direct Pipeline…"
        case .openingPlayer:
            return "Dimming the Lights…"
        }
    }

    var stepIndex: Int {
        switch self {
        case .idle: return 0
        case .scanningProviders: return 1
        case .selectingBestSource: return 2
        case .resolvingCloud: return 3
        case .openingPlayer: return 4
        }
    }
}

// MARK: - Speculative Pre-Warm Status
enum PrewarmStatus: Equatable {
    case idle
    case warming(foundCount: Int)
    case ready(count: Int, bestBadge: String, hasInstant: Bool)
    case empty
}

// MARK: - Modular Playback Coordinator (with Speculative Background Pre-Warming)
@MainActor
final class PlaybackCoordinator: ObservableObject {
    static let shared = PlaybackCoordinator()

    @Published var selectedMediaItem: MediaItem? = nil
    @Published var detailMediaItem: MediaItem? = nil
    @Published var playingSeason: Int? = nil
    @Published var playingEpisode: Int? = nil

    @Published var scrapedLinks: [AggregatedLink] = []
    @Published var selectedStreamURL: URL? = nil
    @Published var selectedResolvedLinkID: String? = nil
    @Published var showPlayer: Bool = false
    @Published var isFetchingStreams: Bool = false
    @Published var hasFinishedScraping: Bool = false

    @Published var showStreamPicker: Bool = false
    @Published var isPreparingStream: Bool = false
    @Published var preparingStreamTitle: String? = nil
    @Published var preparingStreamSubtitle: String? = nil
    @Published var preparingBackdropURL: URL? = nil
    @Published var preparingStage: PlaybackStage = .idle
    @Published var preparingQualityBadge: String? = nil
    @Published var errorMessage: String? = nil

    // Speculative Pre-Warming Cache (12-minute TTL)
    @Published private(set) var prewarmStatusMap: [String: PrewarmStatus] = [:]

    private struct PrewarmCacheEntry {
        let links: [AggregatedLink]
        let timestamp: Date
    }

    private var prewarmCache: [String: PrewarmCacheEntry] = [:]
    private var prewarmTasks: [String: Task<[AggregatedLink], Never>] = [:]
    private let prewarmTTL: TimeInterval = 720 // 12 minutes
    private var activeTask: Task<Void, Never>? = nil

    private init() {}

    // MARK: - Pre-Warm Key & Status Lookup
    func prewarmKey(for item: MediaItem, season: Int?, episode: Int?) -> String {
        if item.type == .series {
            return "\(item.id)_s\(season ?? 1)_e\(episode ?? 1)"
        }
        return item.id
    }

    func statusFor(item: MediaItem, season: Int?, episode: Int?) -> PrewarmStatus {
        let key = prewarmKey(for: item, season: season, episode: episode)
        if let entry = prewarmCache[key], Date().timeIntervalSince(entry.timestamp) > prewarmTTL {
            return .idle
        }
        return prewarmStatusMap[key] ?? .idle
    }

    func cachedPrewarmLinks(for item: MediaItem, season: Int?, episode: Int?) -> [AggregatedLink]? {
        let key = prewarmKey(for: item, season: season, episode: episode)
        guard let entry = prewarmCache[key],
              Date().timeIntervalSince(entry.timestamp) <= prewarmTTL else {
            return nil
        }
        return entry.links
    }

    /// Quietly fetches and ranks sources in the background the moment a user opens a Detail View.
    func prewarmMediaItem(_ item: MediaItem, season: Int? = nil, episode: Int? = nil) {
        // Don't pre-warm unreleased future titles
        if let date = item.releaseDate, date > Date().addingTimeInterval(86400 * 3) {
            return
        }

        let key = prewarmKey(for: item, season: season, episode: episode)

        // Reuse valid warm cache
        if let cached = prewarmCache[key], Date().timeIntervalSince(cached.timestamp) <= prewarmTTL, !cached.links.isEmpty {
            updatePrewarmStatus(key: key, links: cached.links, item: item)
            return
        }

        // Already warming this exact title/episode
        if prewarmTasks[key] != nil {
            return
        }

        prewarmStatusMap[key] = .warming(foundCount: 0)

        let task = Task<[AggregatedLink], Never> { [weak self] in
            guard let self else { return [] }
            var lastTick = Date.distantPast
            do {
                let links = try await AggregatorService().fetchBestLinks(
                    tmdbID: item.id,
                    imdbID: item.resolvedIMDbID ?? item.imdbID,
                    type: item.type,
                    title: item.title,
                    year: item.releaseYear,
                    season: season,
                    episode: episode,
                    onBatch: { partial in
                        let now = Date()
                        guard now.timeIntervalSince(lastTick) >= 0.4 else { return }
                        lastTick = now
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if !partial.isEmpty {
                                self.prewarmCache[key] = PrewarmCacheEntry(links: partial, timestamp: Date())
                                self.prewarmStatusMap[key] = .warming(foundCount: partial.count)
                            }
                        }
                    }
                )
                await MainActor.run {
                    self.prewarmCache[key] = PrewarmCacheEntry(links: links, timestamp: Date())
                    self.updatePrewarmStatus(key: key, links: links, item: item)
                    self.prewarmTasks[key] = nil
                }
                return links
            } catch {
                await MainActor.run {
                    if let partial = self.prewarmCache[key]?.links, !partial.isEmpty {
                        self.updatePrewarmStatus(key: key, links: partial, item: item)
                    } else {
                        self.prewarmStatusMap[key] = .empty
                    }
                    self.prewarmTasks[key] = nil
                }
                return []
            }
        }

        prewarmTasks[key] = task
    }

    private func updatePrewarmStatus(key: String, links: [AggregatedLink], item: MediaItem) {
        guard !links.isEmpty else {
            prewarmStatusMap[key] = .empty
            return
        }
        let best = AggregatedLink.selectBestStream(
            from: links,
            targetTitle: item.title,
            targetYear: item.releaseYear,
            runtimeSecs: item.estimatedRuntimeSeconds
        ) ?? links.first!
        let badge = [best.resolutionBadge, best.hdrTag].compactMap { $0 }.joined(separator: " ")
        let hasInstant = links.contains(where: { $0.isCached })
        prewarmStatusMap[key] = .ready(count: links.count, bestBadge: badge, hasInstant: hasInstant)

        // In Debridless mode, speculatively warm DHT/trackers & MKV header for the #1 Rust-ranked swarm!
        if !Config.isDebridMode {
            AggregatorService.speculativePreWarmP2PSwarm(for: best)
        }
    }

    func invalidatePrewarmCache() {
        for (_, task) in prewarmTasks { task.cancel() }
        prewarmTasks.removeAll()
        prewarmCache.removeAll()
        prewarmStatusMap.removeAll()
    }

    // MARK: - Detail Navigation
    func openDetails(for item: MediaItem) {
        withAnimation(.easeInOut(duration: 0.22)) {
            detailMediaItem = item
        }
        AmbientPaletteEngine.shared.extract(from: item.backdropUrl ?? item.posterUrl)
    }

    func dismissDetails() {
        withAnimation(.easeInOut(duration: 0.2)) {
            detailMediaItem = nil
        }
    }

    func cancelPreparing() {
        activeTask?.cancel()
        activeTask = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            isPreparingStream = false
            isFetchingStreams = false
            preparingStage = .idle
        }
        AggregatorService.stopAndCleanAllTorrentMissions()
        KSPlayerEngine.shared.shutdown()
    }

    func dismissPlayerToDetails() {
        showPlayer = false
        selectedStreamURL = nil
        isPreparingStream = false
        preparingStage = .idle
        KSPlayerEngine.shared.shutdown()
        AggregatorService.stopAndCleanAllTorrentMissions()
        if let sel = selectedMediaItem {
            detailMediaItem = sel
        }
    }

    func dismissPlayerToHome() {
        showPlayer = false
        selectedStreamURL = nil
        isPreparingStream = false
        preparingStage = .idle
        selectedMediaItem = nil
        detailMediaItem = nil
        KSPlayerEngine.shared.shutdown()
        AggregatorService.stopAndCleanAllTorrentMissions()
    }

    func selectRecommendationFromPlayer(_ recMovie: MediaItem) {
        showPlayer = false
        selectedStreamURL = nil
        isPreparingStream = false
        preparingStage = .idle
        selectedMediaItem = recMovie
        detailMediaItem = recMovie
        KSPlayerEngine.shared.shutdown()
        AggregatorService.stopAndCleanAllTorrentMissions()
    }

    // MARK: - Source Picker (Instant from Pre-Warm Cache when available)
    func selectMediaAndScrape(_ item: MediaItem, season: Int? = nil, episode: Int? = nil) async {
        selectedMediaItem = item
        playingSeason = season
        playingEpisode = episode

        let key = prewarmKey(for: item, season: season, episode: episode)

        // 1. Instant hit if pre-warm already completed
        if let cached = cachedPrewarmLinks(for: item, season: season, episode: episode),
           !cached.isEmpty,
           prewarmTasks[key] == nil {
            scrapedLinks = cached
            isFetchingStreams = false
            hasFinishedScraping = true
            showStreamPicker = true
            return
        }

        // 2. Join in-flight pre-warm task if currently warming
        if let inFlight = prewarmTasks[key] {
            scrapedLinks = prewarmCache[key]?.links ?? []
            isFetchingStreams = true
            hasFinishedScraping = false
            showStreamPicker = true
            let finalLinks = await inFlight.value
            scrapedLinks = finalLinks.isEmpty ? (prewarmCache[key]?.links ?? []) : finalLinks
            isFetchingStreams = false
            hasFinishedScraping = true
            return
        }

        // 3. Fresh live scrape
        isFetchingStreams = true
        hasFinishedScraping = false
        scrapedLinks = []
        showStreamPicker = true

        var lastBatchTime: Date = .distantPast
        do {
            let links = try await AggregatorService().fetchBestLinks(
                tmdbID: item.id,
                imdbID: item.resolvedIMDbID ?? item.imdbID,
                type: item.type,
                title: item.title,
                year: item.releaseYear,
                season: season,
                episode: episode,
                onBatch: { partialLinks in
                    let now = Date()
                    guard now.timeIntervalSince(lastBatchTime) >= 0.35 else { return }
                    lastBatchTime = now
                    Task { @MainActor in
                        self.scrapedLinks = partialLinks
                    }
                }
            )
            scrapedLinks = links
            prewarmCache[key] = PrewarmCacheEntry(links: links, timestamp: Date())
            updatePrewarmStatus(key: key, links: links, item: item)
            isFetchingStreams = false
            hasFinishedScraping = true
        } catch {
            isFetchingStreams = false
            hasFinishedScraping = true
            errorMessage = "Scraper error: \(error.localizedDescription)"
        }
    }

    // MARK: - Auto-Play (Instant Launch via Pre-Warm Cache)
    func autoPlayMediaItem(_ item: MediaItem, season: Int? = nil, episode: Int? = nil) async {
        selectedMediaItem = item
        playingSeason = season
        playingEpisode = episode

        AmbientPaletteEngine.shared.extract(from: item.backdropUrl ?? item.posterUrl)
        let key = prewarmKey(for: item, season: season, episode: episode)
        let epTag = (season != nil && episode != nil) ? " · S\(season!) E\(episode!)" : ""

        // FAST PATH: Pre-warm cache hit -> skip scraping completely!
        if let cached = cachedPrewarmLinks(for: item, season: season, episode: episode),
           !cached.isEmpty,
           prewarmTasks[key] == nil {
            scrapedLinks = cached
            isFetchingStreams = false
            hasFinishedScraping = true
            withAnimation(.easeInOut(duration: 0.2)) {
                isPreparingStream = true
                preparingStreamTitle = item.title + epTag
                preparingBackdropURL = item.backdropUrl ?? item.posterUrl
                preparingStreamSubtitle = "Pre-warmed \(cached.count) sources — matching \(Int(BandwidthEngine.shared.effectiveBandwidthMbps)) Mbps…"
                preparingStage = .selectingBestSource(quality: cached.first?.resolutionBadge ?? "HD", source: cached.first?.source ?? "Cache")
            }
            // 0ms if speed was measured recently; otherwise measures current speed before choosing file size!
            _ = await BandwidthEngine.shared.ensureFreshMeasurement(maxAgeSeconds: 240.0)
            await autoPlayTopLink()
            return
        }

        // JOIN PATH: Pre-warm is already halfway done -> await it in parallel with fresh speed check!
        if let inFlight = prewarmTasks[key] {
            isFetchingStreams = true
            hasFinishedScraping = false
            scrapedLinks = prewarmCache[key]?.links ?? []
            withAnimation(.easeInOut(duration: 0.22)) {
                isPreparingStream = true
                preparingStreamTitle = item.title + epTag
                preparingBackdropURL = item.backdropUrl ?? item.posterUrl
                preparingStreamSubtitle = "Finishing background pre-warm (\(scrapedLinks.count) found)…"
                preparingStage = .scanningProviders(foundCount: scrapedLinks.count)
            }
            async let freshSpeed = BandwidthEngine.shared.ensureFreshMeasurement(maxAgeSeconds: 240.0)
            let links = await inFlight.value
            _ = await freshSpeed
            scrapedLinks = links.isEmpty ? (prewarmCache[key]?.links ?? []) : links
            isFetchingStreams = false
            hasFinishedScraping = true

            guard !scrapedLinks.isEmpty else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    self.isPreparingStream = false
                    self.preparingStage = .idle
                }
                self.errorMessage = "No playable media sources found for this title. You can check installed add-ons or try selecting sources manually."
                return
            }

            await autoPlayTopLink()
            return
        }

        // STANDARD PATH: Early-Launch Quorum Racing + Parallel Live Speed Check (0ms overhead!)
        // Launches playback the moment a high-confidence bandwidth-fit stream arrives (+450ms quorum)
        // while verifying the user's CURRENT internet speed concurrently so oversized files are NEVER picked!
        isFetchingStreams = true
        hasFinishedScraping = false
        scrapedLinks = []

        let speedCheckTask = Task<Double, Never> {
            await BandwidthEngine.shared.ensureFreshMeasurement(maxAgeSeconds: 240.0)
        }

        withAnimation(.easeInOut(duration: 0.25)) {
            isPreparingStream = true
            preparingStreamTitle = item.title + epTag
            preparingStreamSubtitle = "Checking current speed & racing add-ons…"
            preparingBackdropURL = item.backdropUrl ?? item.posterUrl
            preparingQualityBadge = nil
            preparingStage = .scanningProviders(foundCount: 0)
        }

        let runtimeSecs: Double = item.estimatedRuntimeSeconds
        let isDebrid = Config.isDebridMode

        var didEarlyLaunch = false
        var quorumContinuation: CheckedContinuation<[AggregatedLink], Never>? = nil
        var quorumTimerTask: Task<Void, Never>? = nil
        var batchCount = 0

        let fastLinks: [AggregatedLink] = await withCheckedContinuation { continuation in
            quorumContinuation = continuation

            Task {
                var lastAutoBatchTime: Date = .distantPast
                do {
                    let links = try await AggregatorService().fetchBestLinks(
                        tmdbID: item.id,
                        imdbID: item.resolvedIMDbID ?? item.imdbID,
                        type: item.type,
                        title: item.title,
                        year: item.releaseYear,
                        season: season,
                        episode: episode,
                        onBatch: { partialLinks in
                            let now = Date()
                            guard now.timeIntervalSince(lastAutoBatchTime) >= 0.2 else { return }
                            lastAutoBatchTime = now
                            Task { @MainActor in
                                batchCount += 1
                                self.scrapedLinks = partialLinks
                                self.preparingStage = .scanningProviders(foundCount: partialLinks.count)
                                let liveBw = BandwidthEngine.shared.effectiveBandwidthMbps
                                self.preparingStreamSubtitle = "Discovered \(partialLinks.count) streams — fitting for \(Int(liveBw)) Mbps…"

                                // Don't jump the gun on tiny early YTS/single-provider batches before Torrentio/TorrentsDB/Comet arrive!
                                if !didEarlyLaunch && quorumTimerTask == nil && !partialLinks.isEmpty && !BandwidthEngine.shared.isMeasuring {
                                    let evalMap = BandwidthEngine.evaluateBatch(
                                        links: Array(partialLinks.prefix(15)),
                                        bandwidthMbps: liveBw,
                                        isDebridMode: isDebrid,
                                        runtimeSecs: runtimeSecs,
                                        targetTitle: item.title,
                                        targetYear: item.releaseYear
                                    )
                                    let hasQuorumWinner: Bool = {
                                        if isDebrid {
                                            let hasCachedFit = partialLinks.prefix(15).contains { link in
                                                link.isCached && (evalMap[link.id]?.safeForAutoPlay == true)
                                            }
                                            if hasCachedFit { return true }
                                            return batchCount >= 2 && partialLinks.count >= 15 && partialLinks.prefix(15).contains {
                                                (evalMap[$0.id]?.safeForAutoPlay == true) && ($0.seeds ?? 0) >= 20
                                            }
                                        } else {
                                            guard batchCount >= 2 && partialLinks.count >= 12 else { return false }
                                            return partialLinks.prefix(15).contains { link in
                                                (evalMap[link.id]?.safeForAutoPlay == true) && (link.seeds ?? 0) >= 20
                                            }
                                        }
                                    }()
                                    if hasQuorumWinner {
                                        quorumTimerTask = Task { @MainActor in
                                            try? await Task.sleep(nanoseconds: 1_100_000_000)
                                            if !didEarlyLaunch, let cont = quorumContinuation {
                                                didEarlyLaunch = true
                                                quorumContinuation = nil
                                                print("⚡️ [PlaybackCoordinator] Early-launch quorum hit with \(self.scrapedLinks.count) streams at \(Int(BandwidthEngine.shared.effectiveBandwidthMbps)) Mbps!")
                                                cont.resume(returning: self.scrapedLinks)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    )

                    await MainActor.run {
                        self.scrapedLinks = links
                        self.prewarmCache[key] = PrewarmCacheEntry(links: links, timestamp: Date())
                        self.updatePrewarmStatus(key: key, links: links, item: item)
                        self.isFetchingStreams = false
                        self.hasFinishedScraping = true
                        quorumTimerTask?.cancel()
                        if !didEarlyLaunch, let cont = quorumContinuation {
                            didEarlyLaunch = true
                            quorumContinuation = nil
                            cont.resume(returning: links)
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.isFetchingStreams = false
                        self.hasFinishedScraping = true
                        quorumTimerTask?.cancel()
                        if !didEarlyLaunch, let cont = quorumContinuation {
                            didEarlyLaunch = true
                            quorumContinuation = nil
                            cont.resume(returning: self.scrapedLinks)
                        }
                    }
                }
            }
        }

        // Guarantee current internet speed measurement completed before final stream pick (almost always already done!)
        _ = await speedCheckTask.value

        guard !fastLinks.isEmpty else {
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            self.errorMessage = "No playable media sources found for this title. You can check installed add-ons or try selecting sources manually."
            return
        }

        await autoPlayTopLink()
    }

    func autoPlayTopLink() async {
        guard !scrapedLinks.isEmpty else {
            isFetchingStreams = false
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            errorMessage = "No media sources available."
            return
        }
        isFetchingStreams = true

        let runtimeSecs = selectedMediaItem?.estimatedRuntimeSeconds ?? 7080.0
        let liveMbps = BandwidthEngine.shared.effectiveBandwidthMbps

        guard let bestLink = AggregatedLink.selectBestStream(
            from: scrapedLinks,
            targetTitle: selectedMediaItem?.title,
            targetYear: selectedMediaItem?.releaseYear,
            runtimeSecs: runtimeSecs
        ) ?? scrapedLinks.first else {
            isFetchingStreams = false
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            errorMessage = "No working media source found."
            return
        }

        let eval = BandwidthEngine.evaluateBatch(
            links: [bestLink],
            bandwidthMbps: liveMbps,
            isDebridMode: Config.isDebridMode,
            runtimeSecs: runtimeSecs,
            targetTitle: selectedMediaItem?.title,
            targetYear: selectedMediaItem?.releaseYear
        )[bestLink.id]

        let sizePart = bestLink.sizeString.map { " · \($0)" } ?? ""
        let fitPart = eval.map { " (\($0.formattedMbps) · \($0.fit.badgeLabel) for \(Int(liveMbps)) Mbps)" } ?? ""

        withAnimation(.easeInOut(duration: 0.2)) {
            self.preparingQualityBadge = [bestLink.resolutionBadge, bestLink.hdrTag, bestLink.audioTag].compactMap { $0 }.joined(separator: " · ")
            self.preparingStage = .selectingBestSource(quality: bestLink.resolutionBadge, source: bestLink.source)
            self.preparingStreamSubtitle = "Locking \(bestLink.resolutionBadge)\(sizePart)\(fitPart)"
        }

        do {
            self.preparingStage = .resolvingCloud(quality: bestLink.resolutionBadge)
            let (url, resolvedLink) = try await AggregatorService().resolveStreamURLWithFallback(
                startingLink: bestLink,
                allLinks: scrapedLinks,
                runtimeSecs: runtimeSecs
            )
            isFetchingStreams = false
            print("[PlaybackCoordinator] Resolved stream via fallback: \(resolvedLink.title) (net=\(Int(liveMbps)) Mbps)")

            self.preparingStage = .openingPlayer
            self.selectedResolvedLinkID = resolvedLink.id
            self.selectedStreamURL = url
            withAnimation(.easeInOut(duration: 0.3)) {
                self.showPlayer = true
                self.isPreparingStream = false
                self.detailMediaItem = nil
                self.preparingStage = .idle
            }
        } catch {
            isFetchingStreams = false
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            self.errorMessage = "Failed to resolve stream: \(error.localizedDescription)"
        }
    }

    func playStream(link: AggregatedLink) async {
        isFetchingStreams = true
        let runtimeSecs = selectedMediaItem?.estimatedRuntimeSeconds ?? 7080.0
        withAnimation(.easeInOut(duration: 0.25)) {
            self.isPreparingStream = true
            self.preparingStreamTitle = selectedMediaItem?.title ?? "Media Stream"
            self.preparingBackdropURL = selectedMediaItem?.backdropUrl ?? selectedMediaItem?.posterUrl
            self.preparingQualityBadge = [link.resolutionBadge, link.hdrTag, link.audioTag].compactMap { $0 }.joined(separator: " · ")
            self.preparingStage = .resolvingCloud(quality: link.resolutionBadge)
            self.preparingStreamSubtitle = "Resolving \(link.resolutionBadge) stream via \(link.source)…"
        }
        do {
            let (url, resolvedLink) = try await AggregatorService().resolveStreamURLWithFallback(
                startingLink: link,
                allLinks: scrapedLinks,
                runtimeSecs: runtimeSecs
            )
            isFetchingStreams = false

            self.preparingStage = .openingPlayer
            self.selectedResolvedLinkID = resolvedLink.id
            self.selectedStreamURL = url
            withAnimation(.easeInOut(duration: 0.3)) {
                self.showPlayer = true
                self.isPreparingStream = false
                self.detailMediaItem = nil
                self.preparingStage = .idle
            }
        } catch {
            isFetchingStreams = false
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            errorMessage = "Failed to resolve stream: \(error.localizedDescription)"
        }
    }

    func playDirectLink(_ linkString: String) async {
        guard let directCandidate = URL(string: linkString), directCandidate.scheme == "http" || directCandidate.scheme == "https" else {
            errorMessage = "Invalid video stream URL: \(linkString)"
            return
        }

        let ext = directCandidate.pathExtension.lowercased()
        if ["mp4", "mkv", "m3u8", "mov", "webm", "ts"].contains(ext) || linkString.contains("commondatastorage.googleapis.com") || linkString.contains("googlevideo.com") {
            self.selectedStreamURL = directCandidate
            self.showPlayer = true
            return
        }

        isFetchingStreams = true
        withAnimation(.easeInOut(duration: 0.25)) {
            self.isPreparingStream = true
            self.preparingStreamTitle = "Direct Cinema Stream"
            self.preparingBackdropURL = nil
            self.preparingQualityBadge = "DIRECT"
            self.preparingStage = .resolvingCloud(quality: "HD")
            self.preparingStreamSubtitle = "Unrestricting & initializing pipeline…"
        }
        do {
            let rd = RealDebridService()
            let resolved = try await rd.unrestrict(urlString: linkString)
            isFetchingStreams = false

            self.preparingStage = .openingPlayer
            self.selectedStreamURL = resolved
            withAnimation(.easeInOut(duration: 0.3)) {
                self.showPlayer = true
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
        } catch {
            isFetchingStreams = false
            withAnimation(.easeInOut(duration: 0.25)) {
                self.isPreparingStream = false
                self.preparingStage = .idle
            }
            errorMessage = "Failed to unrestrict link: \(error.localizedDescription)"
        }
    }
}
