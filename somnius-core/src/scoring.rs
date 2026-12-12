//! Zero-Copy Bandwidth-Oriented Stream Scoring Engine.
//!
//! Ranks hundreds of streams from external Stremio add-ons in microseconds,
//! orienting every decision around the user's real internet speed (e.g. 24 Mbps),
//! delivery mode (Real-Debrid CDN vs. Debridless P2P swarm velocity), and hardware preferences.

use crate::bandwidth::{classify_fit, estimate_stream_mbps, BandwidthFitTier};

/// Input descriptor for a single candidate stream passed across C FFI.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SomniusStreamInput {
    /// File size in gigabytes (0.0 if unknown).
    pub size_gb: f64,
    /// Video runtime in seconds (e.g. 7200.0 for a 2h film, 3000.0 for a 50m episode).
    pub runtime_secs: f64,
    /// Active seeder count (0 if unknown).
    pub seeds: i32,
    /// 4 = 4K UHD, 3 = 1080p FHD, 2 = 720p HD, 1 = SD.
    pub quality_tier: i32,
    /// 1 if pre-cached on cloud debrid, 0 otherwise.
    pub is_cached: i32,
    /// 1 if HDR10/HDR10+, 0 otherwise.
    pub has_hdr: i32,
    /// 1 if Dolby Vision, 0 otherwise.
    pub has_dv: i32,
    /// 1 if Atmos/TrueHD/5.1/7.1 surround, 0 otherwise.
    pub has_surround: i32,
    /// 1 if HEVC/x265/AV1 efficient codec, 0 otherwise.
    pub is_hevc: i32,
    /// 1 if uncompressed Remux, 0 otherwise.
    pub is_remux: i32,
    /// 1 if year/spinoff mismatch detected, 0 if clean match.
    pub is_mismatched: i32,
    /// Rolling latency of the originating add-on in ms (0 if unknown).
    pub addon_latency_ms: i32,
}

/// User playback & connection preferences passed across C FFI.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SomniusScoringConfig {
    /// User's connection speed in Mbps (e.g. 24.0).
    pub bandwidth_mbps: f64,
    /// 1 for Real-Debrid / cloud mode, 0 for Debridless P2P mode.
    pub is_debrid_mode: i32,
    /// Preferred quality tier: 4 = 4K, 3 = 1080p, 2 = 720p.
    pub preferred_quality: i32,
    /// 1 to boost Dolby Vision.
    pub prefer_dv: i32,
    /// 1 to boost HDR10.
    pub prefer_hdr: i32,
    /// 1 to boost surround audio.
    pub prefer_surround: i32,
    /// Optional hard max file size in GB (0.0 = automatic via bandwidth engine).
    pub max_gb_override: f64,
}

/// Evaluation output returned by Rust for each candidate stream.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SomniusStreamEval {
    /// Final composite ranking score (higher = better).
    pub score: i64,
    /// Estimated average stream bitrate in Mbps.
    pub estimated_mbps: f64,
    /// 0 = Silk, 1 = Comfortable, 2 = TightFit, 3 = ExceedsLine.
    pub fit_tier: i32,
    /// 1 if safe for smooth auto-play on the user's connection, 0 if likely to buffer.
    pub safe_for_autoplay: i32,
}

pub fn evaluate_stream(input: &SomniusStreamInput, cfg: &SomniusScoringConfig) -> SomniusStreamEval {
    let is_debrid = cfg.is_debrid_mode != 0;
    let is_cached = input.is_cached != 0;
    let is_hevc = input.is_hevc != 0;
    let is_remux = input.is_remux != 0;
    let bandwidth = cfg.bandwidth_mbps.clamp(4.0, 10_000.0);

    let est_mbps = estimate_stream_mbps(
        input.size_gb,
        input.runtime_secs,
        input.quality_tier,
        is_hevc,
        is_remux,
    );

    let fit = classify_fit(est_mbps, bandwidth, is_debrid);

    let mut score: i64 = 0;

    // 1. Mismatch penalty (never auto-play wrong year / spin-off)
    if input.is_mismatched != 0 {
        score -= 500_000;
    }

    // 2. Bandwidth Orientation — The heart of zero-buffer playback (especially on weak & 24 Mbps lines!)
    match fit {
        BandwidthFitTier::Silk => score += 150_000,
        BandwidthFitTier::Comfortable => score += 122_000,
        BandwidthFitTier::TightFit => score += 28_000,
        BandwidthFitTier::ExceedsLine => {
            // Strictly penalize proportionally to how far it overshoots the user's current connection
            let overshoot = (est_mbps - bandwidth).max(1.0);
            score -= 260_000 + (overshoot * 2_500.0) as i64;
        }
    }

    // On constrained connections (<= 40 Mbps), strongly prefer streams with verified file sizes
    // and avoid gambling on unlabelled high-tier 4K releases whose true size may be 40+ GB.
    if bandwidth <= 40.0 {
        if input.size_gb > 0.05 {
            if matches!(fit, BandwidthFitTier::Silk | BandwidthFitTier::Comfortable) {
                score += 6_500;
            }
        } else if input.quality_tier >= 4 {
            score -= 22_000;
        }
    }

    // Hard user / stall-recovery size guardrail if configured
    if cfg.max_gb_override > 0.0 && input.size_gb > cfg.max_gb_override {
        score -= 180_000;
    }

    // 3. Resolution & Fidelity (within what the line can actually play smoothly)
    let base_quality_score: i64 = match input.quality_tier {
        4 => 42_000,
        3 => 30_000,
        2 => 16_000,
        _ => 6_000,
    };
    score += base_quality_score;

    // Reward matching user's preferred resolution target
    if input.quality_tier == cfg.preferred_quality {
        score += 8_000;
    } else if input.quality_tier > cfg.preferred_quality && cfg.preferred_quality > 0 {
        // User explicitly asked for 1080p or 720p — don't force 4K above it
        score -= 12_000;
    }

    // 4. HDR / Dolby Vision / Surround Audio bonuses
    if input.has_dv != 0 && cfg.prefer_dv != 0 {
        score += 5_500;
    } else if input.has_hdr != 0 && cfg.prefer_hdr != 0 {
        score += 3_800;
    }
    if input.has_surround != 0 && cfg.prefer_surround != 0 {
        score += 2_400;
    }

    // 5. Codec efficiency bonus on constrained connections (<= 45 Mbps, e.g. 24 Mbps)
    // HEVC/x265/AV1 delivers dramatically higher visual fidelity per Mbps!
    if is_hevc {
        if bandwidth <= 45.0 {
            score += 7_500;
        } else {
            score += 2_000;
        }
    }

    // Remux bonus ONLY when the user's internet can actually sustain it cleanly
    if is_remux {
        match fit {
            BandwidthFitTier::Silk | BandwidthFitTier::Comfortable => score += 6_000,
            BandwidthFitTier::TightFit => score -= 4_000,
            BandwidthFitTier::ExceedsLine => score -= 25_000,
        }
    }

    // 6. Delivery Mode Optimization: Real-Debrid Instant Cache vs. Debridless P2P Swarm Velocity
    if is_debrid {
        if is_cached {
            score += 65_000;
        }
        // Higher seeders strongly correlate with Real-Debrid cache presence even when unbadged
        if input.seeds > 0 {
            let seed_boost = ((input.seeds as f64 + 1.0).log2() * 1_600.0) as i64;
            score += seed_boost.min(18_000);
        }
    } else {
        // Debridless P2P mode: balance fast healthy swarms with real picture quality.
        // Never let tiny 1.4 GB rips crush well-seeded (>= 20) 4K/FHD streams that already fit the line!
        if input.seeds <= 0 {
            score -= 120_000;
        } else {
            let seed_log = (input.seeds as f64 + 1.0).log2();
            if matches!(fit, BandwidthFitTier::Silk | BandwidthFitTier::Comfortable) && input.seeds >= 20 {
                // Healthy swarm that fits the user's connection: reward seeder depth gently without punishing quality size
                let seed_score = (seed_log * 4_200.0) as i64;
                score += seed_score.min(34_000);
                if input.seeds >= 40 {
                    score += 8_000;
                }
            } else {
                // Low-seeder or tight swarm: prioritize faster seeder-to-size velocity so playback still starts cleanly
                let effective_size = input.size_gb.max(1.5);
                let velocity = (seed_log * 6_500.0) / effective_size.powf(0.22);
                score += (velocity as i64).min(36_000);
                if input.seeds < 5 {
                    score -= 26_000;
                } else if input.seeds < 15 {
                    score -= 8_000;
                }
            }
        }
    }

    // 7. Subtle fast-addon bonus (prefer responsive add-ons on tie-breaks)
    if input.addon_latency_ms > 0 && input.addon_latency_ms < 800 {
        score += (800 - input.addon_latency_ms) as i64 * 2;
    }

    let safe_for_autoplay = match fit {
        BandwidthFitTier::Silk | BandwidthFitTier::Comfortable => {
            if input.is_mismatched == 0 && (is_debrid || input.seeds > 0) {
                1
            } else {
                0
            }
        }
        _ => 0,
    };

    SomniusStreamEval {
        score,
        estimated_mbps: (est_mbps * 10.0).round() / 10.0,
        fit_tier: fit as i32,
        safe_for_autoplay,
    }
}
