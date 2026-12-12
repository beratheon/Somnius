pub mod bandwidth;
pub mod circuit_breaker;
pub mod design_tokens;
pub mod ffi;
pub mod player_profile;
pub mod scoring;

#[cfg(test)]
mod tests {
    use super::bandwidth::{classify_fit, compute_mpv_tuning, estimate_stream_mbps, BandwidthFitTier};
    use super::circuit_breaker::{recommended_timeout_ms, record_addon_outcome};
    use super::design_tokens::SOMNIUS_DESIGN_TOKENS_JSON;
    use super::player_profile::{platform_player_profile_json, SomniusPlatform};
    use super::scoring::{evaluate_stream, SomniusScoringConfig, SomniusStreamInput};

    #[test]
    fn test_24mbps_prefers_smooth_4k_hevc_over_buffering_remux() {
        let cfg = SomniusScoringConfig {
            bandwidth_mbps: 24.0,
            is_debrid_mode: 1,
            preferred_quality: 4,
            prefer_dv: 1,
            prefer_hdr: 1,
            prefer_surround: 1,
            max_gb_override: 0.0,
        };

        // 72 GB 4K Remux for a 2h film -> ~82 Mbps (WILL buffer on 24 Mbps!)
        let remux_72gb = SomniusStreamInput {
            size_gb: 72.0,
            runtime_secs: 7200.0,
            seeds: 200,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 1,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 1,
            is_mismatched: 0,
            addon_latency_ms: 150,
        };

        // 11 GB 4K HDR HEVC WEB-DL -> ~12.5 Mbps (Silk fit on 24 Mbps!)
        let webdl_4k_11gb = SomniusStreamInput {
            size_gb: 11.0,
            runtime_secs: 7200.0,
            seeds: 150,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 1,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 150,
        };

        // 5.2 GB 1080p HEVC -> ~5.9 Mbps (Silk fit on 24 Mbps!)
        let fhd_5gb = SomniusStreamInput {
            size_gb: 5.2,
            runtime_secs: 7200.0,
            seeds: 180,
            quality_tier: 3,
            is_cached: 1,
            has_hdr: 0,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 150,
        };

        let eval_remux = evaluate_stream(&remux_72gb, &cfg);
        let eval_webdl = evaluate_stream(&webdl_4k_11gb, &cfg);
        let eval_fhd = evaluate_stream(&fhd_5gb, &cfg);

        assert_eq!(eval_remux.fit_tier, BandwidthFitTier::ExceedsLine as i32);
        assert_eq!(eval_remux.safe_for_autoplay, 0);

        assert_eq!(eval_webdl.fit_tier, BandwidthFitTier::Silk as i32);
        assert_eq!(eval_webdl.safe_for_autoplay, 1);

        assert!(eval_webdl.score > eval_fhd.score);
        assert!(eval_fhd.score > eval_remux.score);
    }

    #[test]
    fn test_debridless_24mbps_picks_fast_high_seeder_hevc() {
        let cfg = SomniusScoringConfig {
            bandwidth_mbps: 24.0,
            is_debrid_mode: 0,
            preferred_quality: 4,
            prefer_dv: 1,
            prefer_hdr: 1,
            prefer_surround: 1,
            max_gb_override: 0.0,
        };

        // Slow 2-seeder 20 GB 4K torrent
        let slow_4k = SomniusStreamInput {
            size_gb: 20.0,
            runtime_secs: 7200.0,
            seeds: 2,
            quality_tier: 4,
            is_cached: 0,
            has_hdr: 1,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 200,
        };

        // Fast 450-seeder 4.5 GB 1080p HEVC torrent (~5.1 Mbps)
        let fast_1080p = SomniusStreamInput {
            size_gb: 4.5,
            runtime_secs: 7200.0,
            seeds: 450,
            quality_tier: 3,
            is_cached: 0,
            has_hdr: 0,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 200,
        };

        let eval_slow = evaluate_stream(&slow_4k, &cfg);
        let eval_fast = evaluate_stream(&fast_1080p, &cfg);
        assert!(eval_fast.score > eval_slow.score);
        assert_eq!(eval_fast.safe_for_autoplay, 1);
    }

    #[test]
    fn test_24mbps_mpv_tuning_profile() {
        let tuning = compute_mpv_tuning(24.0, true, 7200.0);
        assert_eq!(tuning.stream_buffer_kb, 2048);
        assert_eq!(tuning.cache_secs, 90);
        assert!((tuning.usable_mbps - 18.0).abs() < 0.01);
        assert!(tuning.recommended_max_gb > 14.0 && tuning.recommended_max_gb < 17.0);

        let mbps = estimate_stream_mbps(10.0, 7200.0, 4, true, false);
        assert_eq!(classify_fit(mbps, 24.0, true), BandwidthFitTier::Silk);
    }

    #[test]
    fn test_circuit_breaker_cools_down_failing_addon() {
        let host = "slow-dead-addon.example.test";
        let now = 1_700_000_000;
        assert_eq!(recommended_timeout_ms(host, 5000, now), 5000);
        record_addon_outcome(host, 5000, false, 0, now);
        assert!(recommended_timeout_ms(host, 5000, now + 1) <= 2400);
        record_addon_outcome(host, 5000, false, 0, now + 2);
        // 2 consecutive failures -> circuit open (0ms skip)
        assert_eq!(recommended_timeout_ms(host, 5000, now + 10), 0);
        // After cooldown expires -> recovers
        assert!(recommended_timeout_ms(host, 5000, now + 120) > 0);
    }

    #[test]
    fn test_cross_platform_hdr_profiles_and_design_tokens() {
        for p in [
            SomniusPlatform::MacOS,
            SomniusPlatform::IOS,
            SomniusPlatform::Android,
            SomniusPlatform::Windows,
            SomniusPlatform::Web,
        ] {
            let json = platform_player_profile_json(p);
            assert!(json.contains("hdr_pipeline"));
            assert!(json.contains("dolby_vision"));
        }
        assert!(SOMNIUS_DESIGN_TOKENS_JSON.contains("Baskerville"));
        assert!(SOMNIUS_DESIGN_TOKENS_JSON.contains("#9EC2A8"));
    }

    #[test]
    fn test_weak_12mbps_rejects_large_4k_and_picks_smooth_1080p() {
        let cfg = SomniusScoringConfig {
            bandwidth_mbps: 12.0,
            is_debrid_mode: 1,
            preferred_quality: 4,
            prefer_dv: 1,
            prefer_hdr: 1,
            prefer_surround: 1,
            max_gb_override: 0.0,
        };

        // 22 GB 4K HDR -> ~25 Mbps (exceeds 12 Mbps!)
        let big_4k = SomniusStreamInput {
            size_gb: 22.0,
            runtime_secs: 7080.0,
            seeds: 300,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 1,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 120,
        };

        // 4.2 GB 1080p HEVC -> ~4.9 Mbps (Silk fit on 12 Mbps!)
        let light_1080p = SomniusStreamInput {
            size_gb: 4.2,
            runtime_secs: 7080.0,
            seeds: 90,
            quality_tier: 3,
            is_cached: 1,
            has_hdr: 0,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 120,
        };

        let eval_big = evaluate_stream(&big_4k, &cfg);
        let eval_light = evaluate_stream(&light_1080p, &cfg);

        assert_eq!(eval_big.fit_tier, BandwidthFitTier::ExceedsLine as i32);
        assert_eq!(eval_big.safe_for_autoplay, 0);
        assert_eq!(eval_light.fit_tier, BandwidthFitTier::Silk as i32);
        assert_eq!(eval_light.safe_for_autoplay, 1);
        assert!(eval_light.score > eval_big.score);
    }

    #[test]
    fn test_episode_runtime_accurately_blocks_oversized_24mbps_episode() {
        let cfg = SomniusScoringConfig {
            bandwidth_mbps: 24.0,
            is_debrid_mode: 1,
            preferred_quality: 4,
            prefer_dv: 1,
            prefer_hdr: 1,
            prefer_surround: 1,
            max_gb_override: 0.0,
        };

        // 9.5 GB 48-minute episode (2880s) -> ~27.0 Mbps (exceeds 24 Mbps!)
        let heavy_ep = SomniusStreamInput {
            size_gb: 9.5,
            runtime_secs: 2880.0,
            seeds: 200,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 1,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 140,
        };

        // 3.2 GB 48-minute 4K HEVC episode -> ~9.1 Mbps (Silk on 24 Mbps!)
        let smooth_ep = SomniusStreamInput {
            size_gb: 3.2,
            runtime_secs: 2880.0,
            seeds: 140,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 140,
        };

        let eval_heavy = evaluate_stream(&heavy_ep, &cfg);
        let eval_smooth = evaluate_stream(&smooth_ep, &cfg);

        assert_eq!(eval_heavy.fit_tier, BandwidthFitTier::ExceedsLine as i32);
        assert_eq!(eval_heavy.safe_for_autoplay, 0);
        assert_eq!(eval_smooth.fit_tier, BandwidthFitTier::Silk as i32);
        assert_eq!(eval_smooth.safe_for_autoplay, 1);
        assert!(eval_smooth.score > eval_heavy.score);
    }

    #[test]
    fn test_weak_connection_prefers_verified_size_over_unknown_4k() {
        let cfg = SomniusScoringConfig {
            bandwidth_mbps: 18.0,
            is_debrid_mode: 1,
            preferred_quality: 4,
            prefer_dv: 1,
            prefer_hdr: 1,
            prefer_surround: 1,
            max_gb_override: 0.0,
        };

        let unknown_4k = SomniusStreamInput {
            size_gb: 0.0,
            runtime_secs: 7080.0,
            seeds: 100,
            quality_tier: 4,
            is_cached: 1,
            has_hdr: 1,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 150,
        };

        let verified_1080p = SomniusStreamInput {
            size_gb: 5.0,
            runtime_secs: 7080.0,
            seeds: 100,
            quality_tier: 3,
            is_cached: 1,
            has_hdr: 0,
            has_dv: 0,
            has_surround: 1,
            is_hevc: 1,
            is_remux: 0,
            is_mismatched: 0,
            addon_latency_ms: 150,
        };

        let eval_unknown = evaluate_stream(&unknown_4k, &cfg);
        let eval_verified = evaluate_stream(&verified_1080p, &cfg);
        assert!(eval_verified.score > eval_unknown.score);
        assert_eq!(eval_verified.safe_for_autoplay, 1);
    }
}
