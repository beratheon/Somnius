//! Adaptive Bandwidth Orientation Engine.
//!
//! Calculates sustainable streaming bitrates, classifies candidate streams against
//! the user's real connection speed (e.g., 24 Mbps DSL/Cable vs. 500 Mbps Fiber),
//! and generates optimal libmpv demuxer/cache parameters.

/// Fit classification for a stream relative to the user's connection speed.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BandwidthFitTier {
    /// <= 72% of sustainable throughput: instant startup, zero buffering, effortless seeking.
    Silk = 0,
    /// <= 100% of sustainable throughput: smooth continuous playback.
    Comfortable = 1,
    /// <= 98% of raw line speed: playable when network is quiet, may pause on peaks.
    TightFit = 2,
    /// > 98% of raw line speed: mathematically exceeds connection capacity (will buffer).
    ExceedsLine = 3,
}

/// Optimal libmpv cache and buffer parameters oriented to the active bandwidth profile.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SomniusMpvTuning {
    /// Total cache window in seconds (`cache-secs`).
    pub cache_secs: i32,
    /// Forward demuxer RAM budget in MiB (`demuxer-max-bytes`).
    pub demuxer_max_mb: i32,
    /// Backward seek cache budget in MiB (`demuxer-max-back-bytes`).
    pub demuxer_back_mb: i32,
    /// Initial stream buffer in KiB (`stream-buffer-size`) — tuned small on slower lines for instant first frame.
    pub stream_buffer_kb: i32,
    /// Readahead seconds (`demuxer-readahead-secs`).
    pub readahead_secs: i32,
    /// Seconds to wait before resuming after a cache pause (`cache-pause-wait`).
    pub cache_pause_wait_secs: f64,
    /// Network timeout in seconds (`network-timeout`).
    pub network_timeout_secs: i32,
    /// Sustainable usable bitrate budget in Mbps.
    pub usable_mbps: f64,
    /// Recommended max file size in GB for the given runtime (0.0 = unlimited).
    pub recommended_max_gb: f64,
}

/// Returns the sustainable bitrate budget in Mbps given raw downstream speed and delivery mode.
///
/// - Real-Debrid / HTTP CDN: ~75% headroom (absorbs VBR video spikes up to 1.33x average bitrate)
/// - Debridless P2P: ~60% headroom (accounts for swarm peer variance & protocol overhead)
pub fn sustainable_mbps(bandwidth_mbps: f64, is_debrid_mode: bool) -> f64 {
    let clamped = bandwidth_mbps.clamp(4.0, 10_000.0);
    let factor = if is_debrid_mode { 0.75 } else { 0.60 };
    clamped * factor
}

/// Estimates the average required bitrate (Mbps) for a stream.
///
/// If file size in GB is known, uses exact math: `(size_gb * 8192.0) / runtime_secs`.
/// Otherwise falls back to realistic codec-aware bitrate heuristics.
pub fn estimate_stream_mbps(
    size_gb: f64,
    runtime_secs: f64,
    quality_tier: i32, // 4=4K, 3=1080p, 2=720p, 1=SD
    is_hevc: bool,
    is_remux: bool,
) -> f64 {
    let safe_runtime = if runtime_secs >= 600.0 {
        runtime_secs
    } else {
        7080.0 // ~118 min feature default
    };

    if size_gb > 0.05 {
        // 1 GiB = 8589.934592 Megabits; use 8192 for clean conservative MB/s -> Mbps alignment
        let mbps = (size_gb * 8192.0) / safe_runtime;
        return mbps.clamp(0.4, 160.0);
    }

    // Heuristic bitrate when size metadata is absent
    match quality_tier {
        4 => {
            if is_remux {
                64.0
            } else if is_hevc {
                16.0
            } else {
                24.0
            }
        }
        3 => {
            if is_remux {
                26.0
            } else if is_hevc {
                5.5
            } else {
                10.5
            }
        }
        2 => {
            if is_hevc {
                2.4
            } else {
                4.2
            }
        }
        _ => 1.6,
    }
}

/// Classifies how well a stream's bitrate fits the user's connection speed.
pub fn classify_fit(
    estimated_mbps: f64,
    bandwidth_mbps: f64,
    is_debrid_mode: bool,
) -> BandwidthFitTier {
    let raw = bandwidth_mbps.clamp(4.0, 10_000.0);
    let usable = sustainable_mbps(raw, is_debrid_mode);

    if estimated_mbps <= usable * 0.72 {
        BandwidthFitTier::Silk
    } else if estimated_mbps <= usable {
        BandwidthFitTier::Comfortable
    } else if estimated_mbps <= raw * 0.96 {
        BandwidthFitTier::TightFit
    } else {
        BandwidthFitTier::ExceedsLine
    }
}

/// Computes optimal libmpv demuxer & cache settings for the user's connection speed.
pub fn compute_mpv_tuning(
    bandwidth_mbps: f64,
    is_debrid_mode: bool,
    runtime_secs: f64,
) -> SomniusMpvTuning {
    let raw = bandwidth_mbps.clamp(4.0, 10_000.0);
    let usable = sustainable_mbps(raw, is_debrid_mode);
    let safe_runtime = if runtime_secs >= 600.0 {
        runtime_secs
    } else {
        7080.0
    };

    // Recommended max GB that fits comfortably inside sustainable throughput
    let recommended_max_gb = if raw >= 180.0 {
        0.0 // Fiber: unlimited
    } else {
        let gb = (usable * safe_runtime) / 8192.0;
        (gb * 10.0).round() / 10.0
    };

    // Debridless P2P benefits from a 1 MiB fast-start stream buffer so Frame 1 pops immediately
    // once initial pieces arrive from peers, while still keeping a deep 90s readahead cushion!
    let p2p_fast_buf = if !is_debrid_mode { 1024 } else { 2048 };
    let p2p_pause_wait = if !is_debrid_mode { 1.0 } else { 1.5 };

    if raw <= 16.0 {
        // Low-bandwidth / cellular / constrained DSL
        SomniusMpvTuning {
            cache_secs: 75,
            demuxer_max_mb: 128,
            demuxer_back_mb: 48,
            stream_buffer_kb: 1024, // 1 MiB fast first-frame start
            readahead_secs: 40,
            cache_pause_wait_secs: if !is_debrid_mode { 1.2 } else { 1.8 },
            network_timeout_secs: 10,
            usable_mbps: usable,
            recommended_max_gb,
        }
    } else if raw <= 35.0 {
        // 24 Mbps sweet spot: fast start + resilient cushion for VBR spikes
        SomniusMpvTuning {
            cache_secs: 90,
            demuxer_max_mb: 192,
            demuxer_back_mb: 64,
            stream_buffer_kb: p2p_fast_buf,
            readahead_secs: 50,
            cache_pause_wait_secs: p2p_pause_wait,
            network_timeout_secs: 8,
            usable_mbps: usable,
            recommended_max_gb,
        }
    } else if raw <= 120.0 {
        // Mid-high broadband (50–100 Mbps)
        SomniusMpvTuning {
            cache_secs: 120,
            demuxer_max_mb: 256,
            demuxer_back_mb: 128,
            stream_buffer_kb: if !is_debrid_mode { 1536 } else { 4096 },
            readahead_secs: 75,
            cache_pause_wait_secs: 1.0,
            network_timeout_secs: 7,
            usable_mbps: usable,
            recommended_max_gb,
        }
    } else {
        // Fiber (150+ Mbps): massive instant seek cushion for 4K Remuxes
        SomniusMpvTuning {
            cache_secs: 180,
            demuxer_max_mb: 512,
            demuxer_back_mb: 192,
            stream_buffer_kb: if !is_debrid_mode { 2048 } else { 8192 },
            readahead_secs: 120,
            cache_pause_wait_secs: 0.9,
            network_timeout_secs: 6,
            usable_mbps: usable,
            recommended_max_gb,
        }
    }
}
