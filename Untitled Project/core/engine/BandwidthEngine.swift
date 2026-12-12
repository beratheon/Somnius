import Foundation
import SwiftUI
import Combine
import Darwin
import Network

// MARK: - Swift Models for Adaptive Bandwidth Orientation
enum StreamBandwidthFit: Int, Comparable {
    case silk = 0        // <= 72% usable speed: instant start, zero buffer
    case comfortable = 1 // <= 100% usable speed: smooth
    case tightFit = 2    // <= 96% raw speed: possible peaks
    case exceedsLine = 3 // > 96% raw speed: will buffer

    static func < (lhs: StreamBandwidthFit, rhs: StreamBandwidthFit) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var badgeLabel: String {
        switch self {
        case .silk: return "Silk"
        case .comfortable: return "Smooth"
        case .tightFit: return "Tight"
        case .exceedsLine: return "Heavy"
        }
    }

    var tone: SoftTone {
        switch self {
        case .silk: return .sage
        case .comfortable: return .mist
        case .tightFit: return .sand
        case .exceedsLine: return .rose
        }
    }
}

struct StreamBandwidthEvaluation: Equatable {
    let score: Int64
    let estimatedMbps: Double
    let fit: StreamBandwidthFit
    let safeForAutoPlay: Bool

    var formattedMbps: String {
        if estimatedMbps >= 10 {
            return String(format: "%.0f Mbps", estimatedMbps)
        }
        return String(format: "%.1f Mbps", estimatedMbps)
    }
}

struct MpvBandwidthTuning: Equatable {
    let cacheSecs: Int
    let demuxerMaxMB: Int
    let demuxerBackMB: Int
    let streamBufferKB: Int
    let readaheadSecs: Int
    let cachePauseWaitSecs: Double
    let networkTimeoutSecs: Int
    let usableMbps: Double
    let recommendedMaxGB: Double
}

// MARK: - Native Rust FFI Loader (`libsomnius_core.dylib`)
private final class SomniusRustFFI {
    static let shared = SomniusRustFFI()

    typealias VersionFn = @convention(c) () -> UnsafePointer<CChar>?
    typealias MpvTuningFlatFn = @convention(c) (
        Double, Int32, Double,
        UnsafeMutablePointer<Int32>?,
        UnsafeMutablePointer<Double>?
    ) -> Int32
    typealias EvalFlatFn = @convention(c) (
        Int,
        UnsafePointer<Double>?,
        UnsafePointer<Double>?,
        UnsafePointer<Int32>?,
        UnsafePointer<Double>?,
        UnsafePointer<Int32>?,
        UnsafeMutablePointer<Int64>?,
        UnsafeMutablePointer<Double>?,
        UnsafeMutablePointer<Int32>?
    ) -> Int
    typealias RecordAddonFn = @convention(c) (UnsafePointer<CChar>?, UInt32, Int32, UInt32, UInt64) -> Void
    typealias AddonTimeoutFn = @convention(c) (UnsafePointer<CChar>?, UInt32, UInt64) -> UInt32
    typealias AddonLatencyFn = @convention(c) (UnsafePointer<CChar>?) -> Int32
    typealias PlatformProfileFn = @convention(c) (Int32, UnsafeMutablePointer<CChar>?, Int) -> Int

    private var handle: UnsafeMutableRawPointer?
    let versionFn: VersionFn?
    let mpvTuningFn: MpvTuningFlatFn?
    let evalFlatFn: EvalFlatFn?
    let recordAddonFn: RecordAddonFn?
    let addonTimeoutFn: AddonTimeoutFn?
    let addonLatencyFn: AddonLatencyFn?
    let platformProfileFn: PlatformProfileFn?

    var isLoaded: Bool { handle != nil && evalFlatFn != nil && mpvTuningFn != nil }

    var engineVersion: String {
        if let fn = versionFn, let ptr = fn() {
            return String(cString: ptr)
        }
        return "somnius-core 2.0.0 (swift-fallback)"
    }

    private init() {
        var searchPaths: [String] = []
        if let fw = Bundle.main.privateFrameworksPath {
            searchPaths.append("\(fw)/libsomnius_core.dylib")
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
            searchPaths.append("\(execDir)/../Frameworks/libsomnius_core.dylib")
        }
        searchPaths.append("/Users/umut/Documents/COMPLETE/somnius-core/target/release/libsomnius_core.dylib")
        searchPaths.append("/Users/umut/Documents/Somnius dev/COMPLETE/somnius-core/target/release/libsomnius_core.dylib")

        var loadedHandle: UnsafeMutableRawPointer? = nil
        for path in searchPaths {
            if FileManager.default.fileExists(atPath: path) {
                if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                    loadedHandle = h
                    print("🦀 [SomniusRustFFI] Loaded native Rust engine from: \(path)")
                    break
                }
            }
        }

        self.handle = loadedHandle
        if let h = loadedHandle {
            self.versionFn = dlsym(h, "somnius_core_version").map { unsafeBitCast($0, to: VersionFn.self) }
            self.mpvTuningFn = dlsym(h, "somnius_compute_mpv_tuning_flat").map { unsafeBitCast($0, to: MpvTuningFlatFn.self) }
            self.evalFlatFn = dlsym(h, "somnius_evaluate_streams_flat").map { unsafeBitCast($0, to: EvalFlatFn.self) }
            self.recordAddonFn = dlsym(h, "somnius_addon_record_outcome").map { unsafeBitCast($0, to: RecordAddonFn.self) }
            self.addonTimeoutFn = dlsym(h, "somnius_addon_timeout_ms").map { unsafeBitCast($0, to: AddonTimeoutFn.self) }
            self.addonLatencyFn = dlsym(h, "somnius_addon_latency_ms").map { unsafeBitCast($0, to: AddonLatencyFn.self) }
            self.platformProfileFn = dlsym(h, "somnius_platform_player_profile_json").map { unsafeBitCast($0, to: PlatformProfileFn.self) }
        } else {
            self.versionFn = nil
            self.mpvTuningFn = nil
            self.evalFlatFn = nil
            self.recordAddonFn = nil
            self.addonTimeoutFn = nil
            self.addonLatencyFn = nil
            self.platformProfileFn = nil
            print("⚠️ [SomniusRustFFI] Native dylib not found; using identical Swift engine fallback.")
        }
    }
}

// MARK: - Thread-Safe Live Bandwidth Snapshot (Readable from any background thread / actor)
private final class LiveBandwidthSnapshot: @unchecked Sendable {
    static let shared = LiveBandwidthSnapshot()
    private let lock = NSLock()
    private var _effectiveMbps: Double = 250.0
    private var _adaptiveEnabled: Bool = true

    var effectiveMbps: Double {
        lock.lock()
        defer { lock.unlock() }
        return _effectiveMbps
    }

    var adaptiveEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _adaptiveEnabled
    }

    func update(effectiveMbps: Double, adaptiveEnabled: Bool) {
        lock.lock()
        _effectiveMbps = max(5.0, min(2000.0, effectiveMbps))
        _adaptiveEnabled = adaptiveEnabled
        lock.unlock()
    }
}

// MARK: - Adaptive Bandwidth Engine (Powered by Rust `somnius-core` + Live NWPathMonitor)
@MainActor
final class BandwidthEngine: ObservableObject {
    static let shared = BandwidthEngine()

    /// Always-current live speed readable safely from non-MainActor tasks (AggregatorService, Models).
    nonisolated static var liveEffectiveMbps: Double {
        LiveBandwidthSnapshot.shared.effectiveMbps
    }

    nonisolated static var liveAdaptiveEnabled: Bool {
        LiveBandwidthSnapshot.shared.adaptiveEnabled
    }

    @AppStorage("Somnius_Bandwidth_AutoDetect") var autoDetectBandwidth: Bool = true {
        didSet {
            objectWillChange.send()
            syncLiveSnapshot()
        }
    }

    /// 0.0 = Auto / Adaptive (never artificially caps 500 Mbps+ fiber before an accurate measurement)
    @AppStorage("Somnius_Bandwidth_Mbps") var configuredBandwidthMbps: Double = 0.0 {
        didSet {
            objectWillChange.send()
            syncLiveSnapshot()
            PlaybackCoordinator.shared.invalidatePrewarmCache()
        }
    }

    @AppStorage("Somnius_Bandwidth_AdaptiveEnabled") var adaptiveOrientationEnabled: Bool = true {
        didSet {
            objectWillChange.send()
            syncLiveSnapshot()
            PlaybackCoordinator.shared.invalidatePrewarmCache()
        }
    }

    @Published private(set) var isMeasuring: Bool = false
    @Published private(set) var lastMeasuredMbps: Double? = nil
    @Published private(set) var lastMeasuredDate: Date? = nil
    @Published private(set) var measurementStatus: String? = nil
    @Published private(set) var isConstrainedOrExpensiveNetwork: Bool = false
    /// Temporary session cap learned from real-time MPV throughput stalls (resets on network change or fresh probe).
    @Published private(set) var observedCeilingMbps: Double? = nil

    var isRustEngineActive: Bool { SomniusRustFFI.shared.isLoaded }
    var engineVersion: String { SomniusRustFFI.shared.engineVersion }

    var effectiveBandwidthMbps: Double {
        var raw: Double
        if autoDetectBandwidth {
            if let measured = lastMeasuredMbps, measured >= 4.0 {
                raw = measured
            } else if isConstrainedOrExpensiveNetwork {
                // Hotspot / Low Data Mode before probe completes: start conservative so we never pick 4K Remuxes
                raw = 18.0
            } else if configuredBandwidthMbps >= 5.0 {
                raw = configuredBandwidthMbps
            } else {
                raw = 250.0 // Uncapped default until accurately measured
            }
            if let ceiling = observedCeilingMbps, ceiling >= 4.0 {
                raw = min(raw, ceiling)
            }
        } else {
            raw = configuredBandwidthMbps >= 5.0 ? configuredBandwidthMbps : 250.0
        }
        return max(5.0, min(2000.0, raw))
    }

    var profileTierName: String {
        let mbps = effectiveBandwidthMbps
        if mbps <= 16 { return "Lite (\(Int(mbps)) Mbps)" }
        if mbps <= 35 { return "Standard (\(Int(mbps)) Mbps)" }
        if mbps <= 120 { return "High-Speed (\(Int(mbps)) Mbps)" }
        return "Fiber (\(Int(mbps)) Mbps)"
    }

    private var hasAutoProbedThisSession = false
    private var inFlightProbeTask: Task<Double, Never>? = nil
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.beratheon.somnius.nwpath", qos: .utility)
    private var lastNetworkFingerprint: String? = nil

    private init() {
        syncLiveSnapshot()
        startNetworkMonitor()
    }

    private func syncLiveSnapshot() {
        LiveBandwidthSnapshot.shared.update(
            effectiveMbps: effectiveBandwidthMbps,
            adaptiveEnabled: adaptiveOrientationEnabled
        )
    }

    /// Watches live macOS network transitions (Wi-Fi <-> Hotspot, VPN toggle, Low Data Mode).
    /// Whenever the network path changes, clears stale speed readings, clears pre-warmed heavy links,
    /// and silently re-measures current throughput in the background!
    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let interfaces = path.availableInterfaces.map { "\($0.type.hashValue):\($0.name)" }.sorted().joined(separator: ",")
            let fingerprint = "\(path.status)|\(interfaces)|exp:\(path.isExpensive)|con:\(path.isConstrained)"
            let constrained = path.isExpensive || path.isConstrained
            let isSatisfied = (path.status == .satisfied)

            Task { @MainActor [weak self] in
                guard let self else { return }
                let previous = self.lastNetworkFingerprint
                self.lastNetworkFingerprint = fingerprint
                self.isConstrainedOrExpensiveNetwork = constrained

                if previous == nil {
                    self.syncLiveSnapshot()
                    return
                }

                if previous != fingerprint && isSatisfied {
                    print("🌐 [BandwidthEngine] Network path changed (\(constrained ? "Constrained/Hotspot" : "Standard")) — invalidating stale speed & re-probing")
                    self.lastMeasuredMbps = nil
                    self.lastMeasuredDate = nil
                    self.observedCeilingMbps = nil
                    self.syncLiveSnapshot()
                    PlaybackCoordinator.shared.invalidatePrewarmCache()
                    if self.autoDetectBandwidth {
                        Task { await self.measureBandwidth(fastMode: true) }
                    }
                } else {
                    self.syncLiveSnapshot()
                }
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    func probeIfNeededOnLaunch() {
        guard autoDetectBandwidth, !hasAutoProbedThisSession else { return }
        hasAutoProbedThisSession = true
        Task {
            await measureBandwidth(fastMode: false)
        }
    }

    /// Ensures we have a fresh measurement of the user's CURRENT internet speed before picking a stream.
    /// - Returns in 0ms if measured within `maxAgeSeconds` on the current network.
    /// - Deduplicates with any already-running probe (e.g. launch probe or network-switch probe).
    /// - Runs a fast ~1.0s multi-stream check if stale/unmeasured (designed to run in parallel with add-on scraping!).
    @discardableResult
    func ensureFreshMeasurement(maxAgeSeconds: TimeInterval = 240.0) async -> Double {
        guard autoDetectBandwidth else { return effectiveBandwidthMbps }

        if let task = inFlightProbeTask {
            return await task.value
        }

        if let measured = lastMeasuredMbps,
           let date = lastMeasuredDate,
           measured >= 4.0,
           Date().timeIntervalSince(date) <= maxAgeSeconds {
            return effectiveBandwidthMbps
        }

        return await measureBandwidth(fastMode: true)
    }

    /// Real-time feedback from MPV when a stream stalls due to weak/congested internet.
    /// Immediately lowers the active session ceiling so failover AND the next "Play" avoid oversized streams!
    func observePlaybackStall(streamMbps: Double?, deliveredMbps: Double?) {
        guard autoDetectBandwidth else { return }
        var candidateCeiling: Double? = nil

        if let delivered = deliveredMbps, delivered >= 2.5 {
            // Live CDN/swarm delivered speed is the clearest ground truth
            candidateCeiling = max(6.0, delivered * 1.15)
        } else if let stream = streamMbps, stream >= 8.0 {
            // Stream stalled at `stream Mbps`, so safe line capacity is conservatively ~65% of that
            candidateCeiling = max(6.0, stream * 0.65)
        }

        guard let newCeiling = candidateCeiling else { return }
        let current = observedCeilingMbps ?? effectiveBandwidthMbps
        if newCeiling < current {
            observedCeilingMbps = (newCeiling * 10.0).rounded() / 10.0
            measurementStatus = String(format: "Adapted to %.0f Mbps (live)", observedCeilingMbps!)
            syncLiveSnapshot()
            PlaybackCoordinator.shared.invalidatePrewarmCache()
            print("📉 [BandwidthEngine] Live stall feedback lowered session ceiling to \(observedCeilingMbps!) Mbps")
        }
    }

    /// Accurately measures real downstream throughput using 4 parallel HTTP streams while strictly
    /// EXCLUDING DNS, TCP handshake, TLS 1.3 negotiation, and the initial 180ms TCP slow-start ramp.
    /// Accurately distinguishes 12–24 Mbps weak lines from 500–1000 Mbps fiber in ~1.0–1.6 seconds!
    @discardableResult
    func measureBandwidth(fastMode: Bool = false) async -> Double {
        if let existing = inFlightProbeTask {
            return await existing.value
        }

        let task = Task<Double, Never> { @MainActor in
            self.isMeasuring = true
            self.measurementStatus = "Measuring current speed…"
            defer {
                self.isMeasuring = false
                self.inFlightProbeTask = nil
                self.syncLiveSnapshot()
            }

            let bytesPerStream = fastMode ? 8_000_000 : 12_000_000
            let windowSeconds = fastMode ? 1.05 : 1.55
            let measured = await ParallelThroughputProbe.run(
                streamCount: 4,
                bytesPerStream: bytesPerStream,
                windowSeconds: windowSeconds
            )
            if let mbps = measured, mbps >= 3.5 {
                let clamped = max(5.0, min(2000.0, (mbps * 10.0).rounded() / 10.0))
                let previous = self.lastMeasuredMbps ?? self.configuredBandwidthMbps
                self.lastMeasuredMbps = clamped
                self.lastMeasuredDate = Date()
                self.observedCeilingMbps = nil
                if self.autoDetectBandwidth {
                    self.configuredBandwidthMbps = clamped
                }
                self.measurementStatus = String(format: "Measured %.0f Mbps", clamped)
                self.syncLiveSnapshot()
                // Invalidate pre-warmed picks if speed shifted meaningfully (> 25%)
                if previous > 0 && abs(clamped - previous) / previous > 0.25 {
                    PlaybackCoordinator.shared.invalidatePrewarmCache()
                }
                print("⚡️ [BandwidthEngine] Accurate multi-stream throughput: \(clamped) Mbps (via \(self.engineVersion))")
                return clamped
            }

            self.measurementStatus = "Using \(Int(self.effectiveBandwidthMbps)) Mbps profile"
            return self.effectiveBandwidthMbps
        }

        self.inFlightProbeTask = task
        return await task.value
    }

    /// Computes optimal libmpv buffer & demuxer tuning via Rust `somnius_compute_mpv_tuning_flat`.
    func currentMpvTuning(runtimeSecs: Double = 7080.0) -> MpvBandwidthTuning {
        let mbps = effectiveBandwidthMbps
        let isDebrid: Int32 = Config.isDebridMode ? 1 : 0

        if let fn = SomniusRustFFI.shared.mpvTuningFn {
            var ints = [Int32](repeating: 0, count: 6)
            var doubles = [Double](repeating: 0, count: 3)
            let ok = ints.withUnsafeMutableBufferPointer { iPtr in
                doubles.withUnsafeMutableBufferPointer { dPtr in
                    fn(mbps, isDebrid, runtimeSecs, iPtr.baseAddress, dPtr.baseAddress)
                }
            }
            if ok == 1 {
                return MpvBandwidthTuning(
                    cacheSecs: Int(ints[0]),
                    demuxerMaxMB: Int(ints[1]),
                    demuxerBackMB: Int(ints[2]),
                    streamBufferKB: Int(ints[3]),
                    readaheadSecs: Int(ints[4]),
                    cachePauseWaitSecs: doubles[0],
                    networkTimeoutSecs: Int(ints[5]),
                    usableMbps: doubles[1],
                    recommendedMaxGB: doubles[2]
                )
            }
        }

        let usable = mbps * (Config.isDebridMode ? 0.75 : 0.60)
        let recGB: Double = mbps >= 180.0 ? 0.0 : ((usable * runtimeSecs) / 8192.0 * 10.0).rounded() / 10.0
        return MpvBandwidthTuning(
            cacheSecs: mbps <= 35 ? 90 : 120,
            demuxerMaxMB: mbps <= 35 ? 192 : 256,
            demuxerBackMB: mbps <= 35 ? 64 : 128,
            streamBufferKB: mbps <= 35 ? (Config.isDebridMode ? 2048 : 1024) : 4096,
            readaheadSecs: mbps <= 35 ? 50 : 75,
            cachePauseWaitSecs: mbps <= 35 ? (Config.isDebridMode ? 1.5 : 1.0) : 1.2,
            networkTimeoutSecs: 8,
            usableMbps: usable,
            recommendedMaxGB: recGB
        )
    }

    // MARK: - Rust Adaptive Add-on Circuit Breaker Bridge
    nonisolated static func recordAddonOutcome(host: String, latencyMs: Int, succeeded: Bool, resultCount: Int) {
        guard let fn = SomniusRustFFI.shared.recordAddonFn else { return }
        let now = UInt64(max(0, Date().timeIntervalSince1970))
        host.withCString { cHost in
            fn(cHost, UInt32(max(0, latencyMs)), succeeded ? 1 : 0, UInt32(max(0, resultCount)), now)
        }
    }

    /// Returns adaptive timeout in seconds for an add-on host (`nil` = circuit breaker open, skip immediately!).
    nonisolated static func adaptiveTimeoutSeconds(forHost host: String, defaultSeconds: TimeInterval) -> TimeInterval? {
        guard let fn = SomniusRustFFI.shared.addonTimeoutFn else { return defaultSeconds }
        let now = UInt64(max(0, Date().timeIntervalSince1970))
        let defaultMs = UInt32(max(500, Int(defaultSeconds * 1000)))
        let ms = host.withCString { cHost in
            fn(cHost, defaultMs, now)
        }
        if ms == 0 { return nil }
        return Double(ms) / 1000.0
    }

    nonisolated static func addonLatencyMs(forHost host: String) -> Int32 {
        guard let fn = SomniusRustFFI.shared.addonLatencyFn else { return 0 }
        return host.withCString { cHost in fn(cHost) }
    }

    nonisolated static func platformPlayerProfileJSON(for platform: SomniusTargetPlatform = .current) -> String {
        guard let fn = SomniusRustFFI.shared.platformProfileFn else { return "{}" }
        var buf = [CChar](repeating: 0, count: 1024)
        let written = buf.withUnsafeMutableBufferPointer { ptr in
            fn(platform.rawValue, ptr.baseAddress, ptr.count)
        }
        guard written > 0 else { return "{}" }
        return String(cString: buf)
    }

    /// Batch-evaluates hundreds of streams in a single zero-allocation Rust Structure-of-Arrays FFI call.
    nonisolated static func evaluateBatch(
        links: [AggregatedLink],
        bandwidthMbps: Double,
        isDebridMode: Bool,
        runtimeSecs: Double = 7080.0,
        targetTitle: String? = nil,
        targetYear: Int? = nil,
        maxGbOverride: Double? = nil
    ) -> [String: StreamBandwidthEvaluation] {
        guard !links.isEmpty else { return [:] }
        let count = links.count

        var sizes = [Double](repeating: 0, count: count)
        var runtimes = [Double](repeating: runtimeSecs, count: count)
        var ints = [Int32](repeating: 0, count: count * 10)

        for i in 0..<count {
            let link = links[i]
            sizes[i] = link.sizeInGigabytes ?? 0.0
            let tier: Int32 = {
                switch link.quality {
                case "4K": return 4
                case "FHD": return 3
                case "HD": return 2
                default: return 1
                }
            }()
            let hdrUpper = (link.hdrTag ?? "").uppercased()
            let hasDV: Int32 = hdrUpper.contains("DV") ? 1 : 0
            let hasHDR: Int32 = (link.hdrTag != nil) ? 1 : 0
            let hasSurround: Int32 = (link.audioTag != nil) ? 1 : 0
            let upper = "\(link.codecTag ?? "") \(link.rawTitle)".uppercased()
            let isHEVC: Int32 = (upper.contains("HEVC") || upper.contains("X265") || upper.contains("H265") || upper.contains("H.265") || upper.contains("AV1")) ? 1 : 0
            let isRemux: Int32 = upper.contains("REMUX") ? 1 : 0
            let mismatch: Int32 = AggregatedLink.evaluateSourceMatch(link: link, targetTitle: targetTitle, targetYear: targetYear).isMismatched ? 1 : 0

            let base = i * 10
            ints[base] = Int32(link.seeds ?? 0)
            ints[base + 1] = tier
            ints[base + 2] = link.isCached ? 1 : 0
            ints[base + 3] = hasHDR
            ints[base + 4] = hasDV
            ints[base + 5] = hasSurround
            ints[base + 6] = isHEVC
            ints[base + 7] = isRemux
            ints[base + 8] = mismatch
            ints[base + 9] = 0
        }

        let prefQ: Int32 = {
            let p = Config.autoPlayPreferredQuality.lowercased()
            if p.contains("4k") || p.contains("2160") { return 4 }
            if p.contains("1080") || p.contains("fhd") { return 3 }
            if p.contains("720") || p.contains("hd") { return 2 }
            return 4
        }()

        let effectiveMaxGb = maxGbOverride ?? Config.autoPlayMaxGbSize
        let cfgDoubles: [Double] = [bandwidthMbps, effectiveMaxGb]
        let cfgInts: [Int32] = [
            isDebridMode ? 1 : 0,
            prefQ,
            Config.autoPlayPreferDolbyVision ? 1 : 0,
            Config.autoPlayPreferHDR ? 1 : 0,
            Config.autoPlayPreferSurround ? 1 : 0
        ]

        var resultMap: [String: StreamBandwidthEvaluation] = Dictionary(minimumCapacity: count)

        if let fn = SomniusRustFFI.shared.evalFlatFn {
            var outScores = [Int64](repeating: 0, count: count)
            var outMbps = [Double](repeating: 0, count: count)
            var outFitSafe = [Int32](repeating: 0, count: count * 2)

            let evaluated = sizes.withUnsafeBufferPointer { sPtr in
                runtimes.withUnsafeBufferPointer { rPtr in
                    ints.withUnsafeBufferPointer { iPtr in
                        cfgDoubles.withUnsafeBufferPointer { cdPtr in
                            cfgInts.withUnsafeBufferPointer { ciPtr in
                                outScores.withUnsafeMutableBufferPointer { scPtr in
                                    outMbps.withUnsafeMutableBufferPointer { mPtr in
                                        outFitSafe.withUnsafeMutableBufferPointer { fsPtr in
                                            fn(
                                                count,
                                                sPtr.baseAddress,
                                                rPtr.baseAddress,
                                                iPtr.baseAddress,
                                                cdPtr.baseAddress,
                                                ciPtr.baseAddress,
                                                scPtr.baseAddress,
                                                mPtr.baseAddress,
                                                fsPtr.baseAddress
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if evaluated == count {
                for i in 0..<count {
                    resultMap[links[i].id] = StreamBandwidthEvaluation(
                        score: outScores[i],
                        estimatedMbps: outMbps[i],
                        fit: StreamBandwidthFit(rawValue: Int(outFitSafe[i * 2])) ?? .comfortable,
                        safeForAutoPlay: outFitSafe[i * 2 + 1] != 0
                    )
                }
                return resultMap
            }
        }

        // Pure-Swift fallback matching Rust semantics
        let usable = bandwidthMbps * (isDebridMode ? 0.75 : 0.60)
        for i in 0..<count {
            let sizeGB = sizes[i]
            let tier = ints[i * 10 + 1]
            let isCached = ints[i * 10 + 2] != 0
            let isRemux = ints[i * 10 + 7] != 0
            let isMismatch = ints[i * 10 + 8] != 0
            let estMbps: Double = sizeGB > 0.05
                ? min(160.0, max(0.4, (sizeGB * 8192.0) / max(600.0, runtimeSecs)))
                : (tier == 4 ? (isRemux ? 64.0 : 16.0) : (tier == 3 ? 6.0 : 3.0))
            let fit: StreamBandwidthFit
            if estMbps <= usable * 0.72 { fit = .silk }
            else if estMbps <= usable { fit = .comfortable }
            else if estMbps <= bandwidthMbps * 0.96 { fit = .tightFit }
            else { fit = .exceedsLine }

            var score: Int64 = (fit == .silk ? 140_000 : (fit == .comfortable ? 118_000 : (fit == .tightFit ? 35_000 : -180_000)))
            score += Int64(tier) * 10_000
            if isCached { score += 65_000 }
            if isMismatch { score -= 500_000 }

            resultMap[links[i].id] = StreamBandwidthEvaluation(
                score: score,
                estimatedMbps: (estMbps * 10.0).rounded() / 10.0,
                fit: fit,
                safeForAutoPlay: (fit == .silk || fit == .comfortable) && !isMismatch
            )
        }
        return resultMap
    }
}

// MARK: - Multi-Stream Transfer-Only Throughput Probe (Excludes DNS/TCP/TLS Handshake!)
private final class ParallelThroughputProbe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var firstByteTime: CFAbsoluteTime? = nil
    private var steadyStartTime: CFAbsoluteTime? = nil
    private var steadyBytes: Int64 = 0
    private var totalBytes: Int64 = 0
    private var lastByteTime: CFAbsoluteTime = 0
    private var completedTasks: Int = 0
    private var totalTasks: Int = 0
    private var finished: Bool = false
    private var continuation: CheckedContinuation<Double?, Never>? = nil
    private var session: URLSession? = nil
    private let warmupSeconds: Double = 0.18
    private var steadyTargetSeconds: Double = 1.25

    static func run(streamCount: Int, bytesPerStream: Int, windowSeconds: Double) async -> Double? {
        let probe = ParallelThroughputProbe()
        return await probe.execute(streamCount: streamCount, bytesPerStream: bytesPerStream, windowSeconds: windowSeconds)
    }

    private func execute(streamCount: Int, bytesPerStream: Int, windowSeconds: Double) async -> Double? {
        await withCheckedContinuation { cont in
            self.continuation = cont
            self.totalTasks = streamCount
            self.steadyTargetSeconds = max(0.65, windowSeconds - 0.22)

            let cfg = URLSessionConfiguration.ephemeral
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            cfg.httpMaximumConnectionsPerHost = streamCount + 2
            cfg.timeoutIntervalForRequest = 4.0
            cfg.timeoutIntervalForResource = windowSeconds + 2.5

            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let sess = URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
            self.session = sess

            for idx in 0..<streamCount {
                let cacheBust = "\(Int(Date().timeIntervalSince1970))_\(idx)"
                guard let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytesPerStream)&cb=\(cacheBust)") else { continue }
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                let task = sess.dataTask(with: req)
                task.resume()
            }

            // Hard stop after measurement window so gigabit lines don't over-download and slow lines don't stall
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + windowSeconds + 0.65) { [weak self] in
                self?.finishProbe()
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let now = CFAbsoluteTimeGetCurrent()
        let count = Int64(data.count)
        var shouldStop = false

        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        if firstByteTime == nil {
            firstByteTime = now
        }
        totalBytes += count
        lastByteTime = now

        if let first = firstByteTime, (now - first) >= warmupSeconds {
            if steadyStartTime == nil {
                steadyStartTime = now
            } else {
                steadyBytes += count
            }
            if let sStart = steadyStartTime, (now - sStart) >= steadyTargetSeconds {
                shouldStop = true
            }
        }
        lock.unlock()

        if shouldStop {
            finishProbe()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        var allDone = false
        lock.lock()
        completedTasks += 1
        if completedTasks >= totalTasks {
            allDone = true
        }
        lock.unlock()
        if allDone {
            finishProbe()
        }
    }

    private func finishProbe() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let sStart = steadyStartTime
        let sBytes = steadyBytes
        let fTime = firstByteTime
        let tBytes = totalBytes
        let lTime = lastByteTime
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        lock.unlock()

        sess?.invalidateAndCancel()

        var resultMbps: Double? = nil
        if let sStart = sStart, sBytes > 64_000 {
            let elapsed = max(0.05, lTime - sStart)
            resultMbps = (Double(sBytes) * 8.0) / (elapsed * 1_000_000.0)
        } else if let fTime = fTime, tBytes > 64_000 {
            let elapsed = max(0.05, lTime - fTime)
            resultMbps = (Double(tBytes) * 8.0) / (elapsed * 1_000_000.0)
        }

        cont?.resume(returning: resultMbps)
    }
}
