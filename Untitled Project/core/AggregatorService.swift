import Foundation

// MARK: - Generic Stream Provider Protocol
protocol StreamProvider {
    var name: String { get }
    func fetchLinks(imdbID: String, tmdbID: String, type: MediaItem.MediaType, season: Int?, episode: Int?) async throws -> [AggregatedLink]
}

// MARK: - Master Stremio-Agnostic Aggregator Service
class AggregatorService {
    private let rdService = RealDebridService()
    private let tmdbService = TMDBService()

    init() {}

    func fetchBestLinks(
        tmdbID: String,
        imdbID: String? = nil,
        type: MediaItem.MediaType,
        title: String? = nil,
        year: Int? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        onBatch: (([AggregatedLink]) -> Void)? = nil
    ) async throws -> [AggregatedLink] {
        return try await getBestLinks(tmdbID: tmdbID, imdbID: imdbID, type: type, title: title, year: year, season: season, episode: episode, onBatch: onBatch)
    }

    func getBestLinks(
        tmdbID: String,
        imdbID: String? = nil,
        type: MediaItem.MediaType,
        title: String? = nil,
        year: Int? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        onBatch: (([AggregatedLink]) -> Void)? = nil
    ) async throws -> [AggregatedLink] {
        let cleanID = tmdbService.cleanNumericTMDBID(tmdbID) ?? tmdbID

        // Resolve IMDb ID once so providers don't duplicate TMDB calls
        var resolvedIMDb: String? = (imdbID?.hasPrefix("tt") == true) ? imdbID : nil
        if resolvedIMDb == nil {
            if cleanID.hasPrefix("tt") {
                resolvedIMDb = cleanID
            } else if let num = tmdbService.cleanNumericTMDBID(cleanID) {
                resolvedIMDb = try? await tmdbService.fetchIMDbID(tmdbID: num, type: type)
            }
        }

        // Title-based fallback for searched items with missing or non-standard external IDs
        if resolvedIMDb == nil || resolvedIMDb!.isEmpty {
            var candidateTitle = title
            if candidateTitle == nil || candidateTitle!.isEmpty {
                candidateTitle = try? await tmdbService.fetchTitle(tmdbID: cleanID, type: type)
            }
            if let t = candidateTitle, !t.isEmpty, !t.hasPrefix("tmdb:"), !t.hasPrefix("tt") {
                resolvedIMDb = await tmdbService.resolveIMDbIDByTitle(title: t, type: type, year: year)
            }
        }

        guard let baseIMDb = resolvedIMDb, !baseIMDb.isEmpty else {
            return []
        }

        // Also fetch title if available to empower indexers like ThePirateBay
        var streamTitle = title
        if streamTitle == nil || streamTitle!.isEmpty {
            streamTitle = try? await tmdbService.fetchTitle(tmdbID: cleanID, type: type)
        }

        var accumulatedLinks: [AggregatedLink] = []

        let runtimeSecs: Double = (type == .series) ? 2880.0 : 7080.0
        let allLinks: [AggregatedLink] = await StremioAddonManager.shared.fetchStreams(
            imdbID: baseIMDb,
            tmdbID: tmdbID,
            type: type,
            title: streamTitle ?? title,
            season: season,
            episode: episode,
            onBatch: { newBatch in
                accumulatedLinks.append(contentsOf: newBatch)
                let currentSorted = self.processAndSort(
                    links: accumulatedLinks,
                    expectedTitle: streamTitle ?? title,
                    expectedYear: year,
                    runtimeSecs: runtimeSecs
                )
                onBatch?(currentSorted)
            }
        )

        accumulatedLinks = allLinks

        // Note: Real-Debrid disabled /torrents/instantAvailability (HTTP 403).
        // Skipping that dead endpoint eliminates up to 4 seconds of wasted latency per title!
        let finalSorted = self.processAndSort(
            links: accumulatedLinks,
            expectedTitle: streamTitle ?? title,
            expectedYear: year,
            runtimeSecs: runtimeSecs
        )
        onBatch?(finalSorted)
        return finalSorted
    }

    private func processAndSort(
        links: [AggregatedLink],
        expectedTitle: String? = nil,
        expectedYear: Int? = nil,
        runtimeSecs: Double = 7080.0
    ) -> [AggregatedLink] {
        // 3. Deduplicate links by infoHash or URL
        var seenHashes = Set<String>()
        var seenURLs = Set<String>()
        var uniqueLinks: [AggregatedLink] = []

        for link in links {
            if let hash = link.infoHash, !hash.isEmpty {
                let cleanHash = hash.uppercased()
                if seenHashes.contains(cleanHash) { continue }
                seenHashes.insert(cleanHash)
            } else if let url = link.url {
                let uStr = url.absoluteString
                if seenURLs.contains(uStr) { continue }
                seenURLs.insert(uStr)
            }
            uniqueLinks.append(link)
        }

        // 4. Filter based on setup mode: Classic vs Debrid
        if !Config.isDebridMode {
            let hasSeededLinks = uniqueLinks.contains { ($0.seeds ?? 0) >= 1 }
            if hasSeededLinks {
                uniqueLinks = uniqueLinks.filter { link in
                    if let seeds = link.seeds {
                        return seeds > 0
                    }
                    return link.url?.scheme?.lowercased() == "http" || link.url?.scheme?.lowercased() == "https"
                }
            }
        } else if Config.showOnlyCachedResults {
            let cachedLinks = uniqueLinks.filter { $0.isCached }
            if cachedLinks.count >= 4 {
                uniqueLinks = cachedLinks
            }
        }

        // 5. Rust `somnius-core` Zero-Copy Batch Evaluation oriented to the user's CURRENT live bandwidth!
        let effectiveMbps = BandwidthEngine.liveEffectiveMbps
        let adaptiveOn = BandwidthEngine.liveAdaptiveEnabled

        let evalMap = BandwidthEngine.evaluateBatch(
            links: uniqueLinks,
            bandwidthMbps: adaptiveOn ? effectiveMbps : 500.0,
            isDebridMode: Config.isDebridMode,
            runtimeSecs: runtimeSecs,
            targetTitle: expectedTitle,
            targetYear: expectedYear
        )

        var finalResult = uniqueLinks.sorted { l1, l2 in
            let s1 = evalMap[l1.id]?.score ?? Int64(l1.score)
            let s2 = evalMap[l2.id]?.score ?? Int64(l2.score)
            if s1 != s2 { return s1 > s2 }
            return (l1.seeds ?? 0) > (l2.seeds ?? 0)
        }

        if !finalResult.isEmpty {
            finalResult[0].isBestInCategory = true
        }

        return finalResult
    }

    private func qualityRank(for link: AggregatedLink) -> Int {
        var score = 0
        switch link.quality {
        case "4K": score += 40000
        case "FHD": score += 20000
        case "HD": score += 10000
        default: score += 5000
        }

        if let hdr = link.hdrTag?.uppercased() {
            if hdr.contains("DV") { score += 5000 }
            else if hdr.contains("HDR10+") { score += 4000 }
            else if hdr.contains("HDR") { score += 3000 }
        }

        let upper = link.rawTitle.uppercased()
        if upper.contains("REMUX") { score += 2500 }
        else if upper.contains("BLURAY") || upper.contains("BDRIP") { score += 1500 }
        else if upper.contains("WEB-DL") || upper.contains("WEBDL") { score += 1000 }

        if let audio = link.audioTag?.uppercased() {
            if audio.contains("ATMOS") || audio.contains("TRUEHD") { score += 500 }
            else if audio.contains("5.1") || audio.contains("7.1") { score += 300 }
        }

        return score
    }

    private static var activeEngineProcess: Process?
    private static var activePrewarmedHash: String? = nil
    private static var activePrewarmedFileIdx: Int? = nil

    /// Silently warms up the local P2P streaming daemon on app launch (debridless mode)
    /// so zero boot latency occurs when the user clicks Play.
    public static func preBootLocalEngineIfNeeded() {
        guard !Config.isDebridMode else { return }
        Task.detached(priority: .utility) {
            let service = AggregatorService()
            let alive = await service.ensureLocalTorrentEngineIsRunning()
            if alive {
                print("⚡️ [AggregatorService] Local P2P streaming engine pre-booted and warm on :11470")
            }
        }
    }

    /// Speculatively pre-warms DHT, trackers, and piece #0 (MKV/MP4 header) for the #1 Rust-ranked
    /// debridless candidate the moment the user opens a Detail View — making Play feel instant!
    public static func speculativePreWarmP2PSwarm(for link: AggregatedLink) {
        guard !Config.isDebridMode else { return }
        let service = AggregatorService()
        var hash = link.infoHash
        if (hash == nil || hash!.isEmpty), let u = link.url, u.scheme?.lowercased() == "magnet" {
            hash = service.extractInfoHash(from: u)
        }
        guard let infoHash = hash?.lowercased(), infoHash.count == 40 else { return }
        if activePrewarmedHash == infoHash { return }

        var allTrackers = link.trackers ?? []
        if let u = link.url, u.scheme?.lowercased() == "magnet" {
            allTrackers.append(contentsOf: service.extractTrackers(from: u))
        }
        allTrackers.append(contentsOf: Self.defaultTrackers)
        var seen = Set<String>()
        let uniqueTrackers = allTrackers.filter { seen.insert($0).inserted }

        Task.detached(priority: .userInitiated) {
            let ready = await service.ensureLocalTorrentEngineIsRunning()
            guard ready else { return }
            // Clear any old pre-warmed swarm so we never waste background bandwidth
            if Self.activePrewarmedHash != nil && Self.activePrewarmedHash != infoHash {
                await Self.stopAllTorrentMissions()
            }
            let chosenIdx = await service.preWarmTorrentEngine(
                infoHash: infoHash,
                requestedFileIdx: link.fileIdx,
                trackers: uniqueTrackers
            )
            Self.activePrewarmedHash = infoHash
            Self.activePrewarmedFileIdx = chosenIdx
            print("⚡️ [AggregatorService] Speculatively pre-warmed P2P swarm \(infoHash.prefix(10)) (fileIdx=\(chosenIdx))")
        }
    }

    private func isPlayableDirectURL(_ url: URL) -> Bool {
        let str = url.absoluteString.lowercased()
        if str.contains("failed_access") ||
           str.contains("error.mp4") ||
           str.contains("invalid") ||
           str.contains("downloading") ||
           str.contains("download_failed") ||
           str.contains("/videos/download") ||
           str.contains("torrentio.strem.fun/videos") ||
           str.contains("torrentio.strem.fun/playback_error") ||
           str.contains("playback_error") ||
           str.contains("stream_error") ||
           str.contains("null") {
            return false
        }
        return true
    }

    func resolveStreamURLWithFallback(startingLink: AggregatedLink, allLinks: [AggregatedLink], runtimeSecs: Double = 7080.0) async throws -> (URL, AggregatedLink) {
        let safeOthers = AggregatedLink.bandwidthSafeFallbacks(
            from: allLinks.filter { $0.id != startingLink.id },
            runtimeSecs: runtimeSecs
        )
        let candidates = [startingLink] + safeOthers
        let key = Config.realDebridApiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Direct playable HTTP/HTTPS stream check for requested startingLink
        if let directURL = startingLink.url,
           let scheme = directURL.scheme?.lowercased(),
           (scheme == "http" || scheme == "https") {
            if let resolved = await resolveHttpRedirect(url: directURL), isPlayableDirectURL(resolved) {
                return (resolved, startingLink)
            }
            print("[Aggregator] Starting link \(startingLink.title) failed direct playback validation. Moving to fallback candidates...")
        }

        // 2. Real-Debrid Parallel Hedged Racing (races top 3 bandwidth-fit candidates simultaneously!)
        if !key.isEmpty {
            let otherCandidates = candidates.filter { $0.id != startingLink.id }
            let cachedOthers = otherCandidates.filter { $0.isCached }
            let uncachedOthers = otherCandidates.filter { !$0.isCached }
            let debridCandidates = [startingLink] + cachedOthers + Array(uncachedOthers.prefix(11))

            // Race in fast parallel waves of 3 — returns the instant the first cached CDN stream succeeds!
            let waveSize = 3
            for waveStart in stride(from: 0, to: debridCandidates.count, by: waveSize) {
                let wave = Array(debridCandidates[waveStart..<min(waveStart + waveSize, debridCandidates.count)])
                if let winner = await raceDebridWave(wave) {
                    return winner
                }
            }
        }

        // 3. Local P2P Streaming Engine resolution (127.0.0.1:11470) for instant debridless playback
        let isEngineReady = await ensureLocalTorrentEngineIsRunning()
        if isEngineReady {
            // Preserve Rust bandwidth-oriented swarm velocity order (startingLink first, then top velocity candidates!)
            let p2pCandidates = candidates
            for candidate in p2pCandidates {
                var hashToResolve = candidate.infoHash
                if (hashToResolve == nil || hashToResolve!.isEmpty), let u = candidate.url, u.scheme?.lowercased() == "magnet" {
                    hashToResolve = extractInfoHash(from: u)
                }

                if let rawHash = hashToResolve, !rawHash.isEmpty {
                    let infoHash = rawHash.lowercased()
                    var allTrackers = candidate.trackers ?? []
                    if let u = candidate.url, u.scheme?.lowercased() == "magnet" {
                        allTrackers.append(contentsOf: extractTrackers(from: u))
                    }
                    allTrackers.append(contentsOf: Self.defaultTrackers)
                    var seen = Set<String>()
                    let uniqueTrackers = allTrackers.filter { seen.insert($0).inserted }

                    // ZERO-WAIT HIT: If this exact torrent was already pre-warmed on Detail open,
                    // DO NOT wipe its peers/buffered header with /removeAll — jump straight to playback!
                    let chosenFileIdx: Int
                    if Self.activePrewarmedHash == infoHash {
                        chosenFileIdx = candidate.fileIdx ?? Self.activePrewarmedFileIdx ?? 0
                        print("⚡️ [AggregatorService] 0ms P2P warm-swarm reuse for \(infoHash.prefix(10))!")
                    } else {
                        await Self.stopAllTorrentMissions()
                        chosenFileIdx = await preWarmTorrentEngine(infoHash: infoHash, requestedFileIdx: candidate.fileIdx, trackers: uniqueTrackers)
                        Self.activePrewarmedHash = infoHash
                        Self.activePrewarmedFileIdx = chosenFileIdx
                    }

                    if let localStreamURL = buildLocalStreamURL(infoHash: infoHash, fileIdx: chosenFileIdx, trackers: uniqueTrackers) {
                        return (localStreamURL, candidate)
                    }
                }
            }
        }

        // 4. Direct HTTP/HTTPS stream from any candidate
        for candidate in candidates {
            if let directURL = candidate.url,
               let scheme = directURL.scheme?.lowercased(),
               (scheme == "http" || scheme == "https") {
                if let resolved = await resolveHttpRedirect(url: directURL), isPlayableDirectURL(resolved) {
                    return (resolved, candidate)
                }
            }
        }

        throw NSError(
            domain: "AggregatorService",
            code: 404,
            userInfo: [
                NSLocalizedDescriptionKey: "No working stream found. In debridless mode, please connect Real-Debrid in Settings or ensure Stremio / IINA / VLC is available."
            ]
        )
    }

    /// Races a wave of up to 3 Real-Debrid candidates concurrently, returning the instant the first valid CDN URL resolves.
    private func raceDebridWave(_ wave: [AggregatedLink]) async -> (URL, AggregatedLink)? {
        guard !wave.isEmpty else { return nil }
        return await withTaskGroup(of: (URL, AggregatedLink)?.self) { group in
            for candidate in wave {
                group.addTask {
                    if Task.isCancelled { return nil }
                    if let directURL = candidate.url,
                       let scheme = directURL.scheme?.lowercased(),
                       (scheme == "http" || scheme == "https") {
                        if let resolved = await self.resolveHttpRedirect(url: directURL), self.isPlayableDirectURL(resolved) {
                            return (resolved, candidate)
                        }
                    }
                    var hashToResolve = candidate.infoHash
                    if (hashToResolve == nil || hashToResolve!.isEmpty),
                       let u = candidate.url, u.scheme?.lowercased() == "magnet" {
                        hashToResolve = self.extractInfoHash(from: u)
                    }
                    if let infoHash = hashToResolve, !infoHash.isEmpty, !Task.isCancelled {
                        if let resolvedURL = try? await self.rdService.addMagnetAndGetLink(infoHash: infoHash, fileIdx: candidate.fileIdx),
                           self.isPlayableDirectURL(resolvedURL) {
                            return (resolvedURL, candidate)
                        }
                    }
                    return nil
                }
            }

            for await result in group {
                if let winner = result {
                    group.cancelAll()
                    return winner
                }
            }
            return nil
        }
    }

    private func resolveHttpRedirect(url: URL) async -> URL? {
        if let host = url.host?.lowercased(),
           host == "127.0.0.1" || host == "localhost" || host.contains("download.real-debrid.com") {
            return url
        }

        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 1.8
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

        final class RedirectDetector: NSObject, URLSessionTaskDelegate {
            var finalURL: URL?
            func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
                self.finalURL = request.url
                completionHandler(nil)
            }
        }

        let detector = RedirectDetector()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.8
        let session = URLSession(configuration: cfg, delegate: detector, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var finalCandidate: URL? = nil
        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse {
                // Reject HTML challenge/error pages masquerading as HTTP 200 streams!
                let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if contentType.contains("text/html") && detector.finalURL == nil {
                    print("[Aggregator] Rejected HTML error/challenge page pretending to be stream: \(url.absoluteString)")
                    return nil
                }
                if let target = detector.finalURL {
                    finalCandidate = target
                } else if (200...399).contains(http.statusCode) {
                    finalCandidate = url
                }
            }
        } catch {
            var getReq = URLRequest(url: url)
            getReq.httpMethod = "GET"
            getReq.timeoutInterval = 1.8
            getReq.setValue("bytes=0-16383", forHTTPHeaderField: "Range")
            getReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            do {
                let (probeData, resp) = try await session.data(for: getReq)
                if let http = resp as? HTTPURLResponse {
                    let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                    if contentType.contains("text/html") && detector.finalURL == nil {
                        return nil
                    }
                    // Sniff first bytes for HTML tags if Content-Type was omitted
                    if detector.finalURL == nil,
                       let headStr = String(data: probeData.prefix(64), encoding: .utf8)?.lowercased(),
                       (headStr.contains("<!doctype html") || headStr.contains("<html")) {
                        return nil
                    }
                    if let target = detector.finalURL {
                        finalCandidate = target
                    } else if (200...399).contains(http.statusCode) {
                        finalCandidate = url
                    }
                }
            } catch {
                return nil
            }
        }

        let resolved = finalCandidate ?? detector.finalURL ?? url
        if !isPlayableDirectURL(resolved) {
            print("[Aggregator] URL redirected to unplayable/stub target: \(resolved.absoluteString)")
            return nil
        }
        return resolved
    }

    func isLocalStreamingEngineAlive() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:11470/stats.json") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.8
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func ensureLocalTorrentEngineIsRunning() async -> Bool {
        if await isLocalStreamingEngineAlive() {
            return true
        }

        let candidates = [
            (bin: "/Applications/Stremio.app/Contents/MacOS/node", arg: "/Applications/Stremio.app/Contents/Resources/server.js"),
            (bin: "/Applications/StremioService.app/Contents/MacOS/stremio-runtime", arg: "/Applications/StremioService.app/Contents/MacOS/server.js"),
            (bin: "/Applications/StremioService.app/Contents/MacOS/stremio-service", arg: ""),
            (bin: "/Applications/Stremio Enhanced.app/Contents/MacOS/node", arg: "/Applications/Stremio Enhanced.app/Contents/Resources/server.js"),
            (bin: "/usr/local/bin/node", arg: "/Applications/Stremio.app/Contents/Resources/server.js"),
            (bin: "/opt/homebrew/bin/node", arg: "/Applications/Stremio.app/Contents/Resources/server.js")
        ]

        for item in candidates {
            if FileManager.default.fileExists(atPath: item.bin) {
                if !item.arg.isEmpty && !FileManager.default.fileExists(atPath: item.arg) {
                    continue
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: item.bin)
                if !item.arg.isEmpty {
                    process.arguments = [item.arg]
                }
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    Self.activeEngineProcess = process
                    break
                } catch {
                    continue
                }
            }
        }

        for _ in 0..<16 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if await isLocalStreamingEngineAlive() {
                return true
            }
        }

        return false
    }

    private func extractInfoHash(from url: URL) -> String? {
        let str = url.absoluteString
        guard let range = str.range(of: "urn:btih:", options: .caseInsensitive) else { return nil }
        let sub = str[range.upperBound...]
        let endIdx = sub.firstIndex(where: { $0 == "&" || $0 == "/" }) ?? sub.endIndex
        let hash = String(sub[..<endIdx])
        return hash.isEmpty ? nil : hash
    }

    /// High-uptime global tracker supercharger pool injected into every bare/weak add-on hash
    /// so even minimal providers achieve rapid multi-peer swarm discovery without a Debrid account.
    public static let defaultTrackers: [String] = [
        "udp://tracker.opentrackr.org:1337/announce",
        "udp://open.demonii.com:1337/announce",
        "udp://open.stealth.si:80/announce",
        "udp://tracker.torrent.eu.org:451/announce",
        "udp://exodus.desync.com:6969/announce",
        "udp://explodie.org:6969/announce",
        "udp://tracker.dler.org:6969/announce",
        "udp://open.tracker.cl:1337/announce",
        "udp://tracker.tiny-vps.com:6969/announce",
        "udp://p4p.arenabg.com:1337/announce",
        "udp://movies.zsw.ca:6969/announce",
        "udp://tracker.moeking.me:6969/announce",
        "udp://tracker.bitsearch.to:1337/announce",
        "udp://tracker.theoks.net:6969/announce",
        "udp://tracker.skyts.net:6969/announce",
        "udp://tracker.tryhackx.org:6969/announce",
        "udp://opentracker.io:6969/announce",
        "udp://retracker01-msk-virt.corbina.net:80/announce",
        "udp://tracker.coppersurfer.tk:6969/announce",
        "udp://9.rarbg.com:2810/announce",
        "http://tracker.openbittorrent.com:80/announce",
        "http://tracker.opentrackr.org:1337/announce",
        "https://tracker.tamersunion.org:443/announce",
        "https://tracker.gbitt.info:443/announce",
        "wss://tracker.openwebtorrent.com",
        "wss://tracker.btorrent.xyz"
    ]

    private func extractTrackers(from url: URL) -> [String] {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        return components.queryItems?.filter { $0.name == "tr" }.compactMap { $0.value } ?? []
    }

    private func preWarmTorrentEngine(infoHash: String, requestedFileIdx: Int?, trackers: [String]) async -> Int {
        if let requestedIdx = requestedFileIdx {
            // Addon already specified the target video file: fire pre-warm in the background without blocking player launch
            Task.detached {
                await Self.pingCreateEndpoint(infoHash: infoHash, trackers: trackers)
            }
            return requestedIdx
        }

        guard let url = URL(string: "http://127.0.0.1:11470/\(infoHash)/create") else {
            return 0
        }

        var magnetStr = "magnet:?xt=urn:btih:\(infoHash)"
        for tr in trackers {
            if let encoded = tr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                magnetStr += "&tr=\(encoded)"
            }
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0 // Fast 2s timeout so we never freeze the UI
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["torrent": magnetStr]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return 0
            }

            if let guessedIdx = json["guessedFileIdx"] as? Int {
                return guessedIdx
            }

            if let files = json["files"] as? [[String: Any]] {
                var bestIdx = 0
                var maxLen: Int64 = -1
                for (idx, file) in files.enumerated() {
                    let len = (file["length"] as? NSNumber)?.int64Value ?? 0
                    let name = (file["name"] as? String)?.lowercased() ?? ""
                    let isVideo = name.hasSuffix(".mkv") || name.hasSuffix(".mp4") || name.hasSuffix(".avi") || name.hasSuffix(".ts") || name.hasSuffix(".m4v") || name.hasSuffix(".webm") || name.hasSuffix(".mov")
                    let score = isVideo ? (len * 2) : len
                    if score > maxLen {
                        maxLen = score
                        bestIdx = idx
                    }
                }
                return bestIdx
            }
        } catch {
            print("[AggregatorService] preWarmTorrentEngine fast fallback: \(error.localizedDescription)")
        }

        return 0
    }

    private static func pingCreateEndpoint(infoHash: String, trackers: [String]) async {
        guard let url = URL(string: "http://127.0.0.1:11470/\(infoHash)/create") else { return }
        var magnetStr = "magnet:?xt=urn:btih:\(infoHash)"
        for tr in trackers {
            if let encoded = tr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                magnetStr += "&tr=\(encoded)"
            }
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["torrent": magnetStr])
        _ = try? await URLSession.shared.data(for: req)
    }

    private func buildLocalStreamURL(infoHash: String, fileIdx: Int, trackers: [String]) -> URL? {
        var components = URLComponents(string: "http://127.0.0.1:11470/\(infoHash)/\(fileIdx)")
        var queryItems = [URLQueryItem]()
        for tr in trackers {
            queryItems.append(URLQueryItem(name: "tr", value: tr))
        }
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        return components?.url
    }

    /// Stops all running background torrent swarms on the local engine. Awaits completion so subsequent /create doesn't race.
    public static func stopAllTorrentMissions() async {
        Self.activePrewarmedHash = nil
        Self.activePrewarmedFileIdx = nil
        guard let url = URL(string: "http://127.0.0.1:11470/removeAll") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 0.8
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Terminates any background torrent engine process spawned by Somnius so it stops consuming CPU/network/disk
    public static func terminateActiveEngineProcess() {
        if let proc = activeEngineProcess, proc.isRunning {
            proc.terminate()
            activeEngineProcess = nil
        }
    }

    /// Stops all running background torrent swarms on the engine. On full app termination, also terminates the child process and cleans disk cache.
    public static func stopAndCleanAllTorrentMissions(terminateDaemon: Bool = false) {
        Task {
            await stopAllTorrentMissions()
            if terminateDaemon {
                terminateActiveEngineProcess()
            }
        }

        if terminateDaemon {
            // Clear any lingering torrent cache in stremio-cache directory on full app exit
            DispatchQueue.global(qos: .utility).async {
                let cachePath = ("~/Library/Application Support/stremio-server/stremio-cache" as NSString).expandingTildeInPath
                let fm = FileManager.default
                guard fm.fileExists(atPath: cachePath) else { return }
                if let items = try? fm.contentsOfDirectory(atPath: cachePath) {
                    for item in items {
                        let fullPath = (cachePath as NSString).appendingPathComponent(item)
                        try? fm.removeItem(atPath: fullPath)
                    }
                }
            }
        }
    }
}
