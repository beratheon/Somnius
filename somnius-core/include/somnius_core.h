#ifndef SOMNIUS_CORE_H
#define SOMNIUS_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * somnius-core C-ABI Header (v2.0.0)
 *
 * Portable native Rust engine shared across:
 *   - macOS (arm64 / x86_64 Swift + Metal HDR libmpv)
 *   - iOS / iPadOS (arm64 Swift + Metal EDR / AVFoundation)
 *   - Android (arm64-v8a JNI / Kotlin + Vulkan libmpv or Media3 ExoPlayer)
 *   - Windows (x86_64 MSVC P/Invoke / WinUI + D3D11 HDR libmpv)
 *   - Web (wasm32 + Shaka/HLS + WebGPU HDR)
 * ========================================================================== */

/** Returns static NUL-terminated engine version string. */
const char *somnius_core_version(void);

/**
 * Computes optimal player buffer & cache tuning oriented to bandwidth_mbps.
 * out_ints (len >= 6):    [cache_secs, demuxer_max_mb, demuxer_back_mb, stream_buffer_kb, readahead_secs, network_timeout_secs]
 * out_doubles (len >= 3): [cache_pause_wait_secs, usable_mbps, recommended_max_gb]
 */
int32_t somnius_compute_mpv_tuning_flat(
    double bandwidth_mbps,
    int32_t is_debrid_mode,
    double runtime_secs,
    int32_t *out_ints,
    double *out_doubles
);

/**
 * Evaluates `count` streams in a single Structure-of-Arrays zero-allocation batch.
 * in_ints stride 10:       [seeds, quality_tier, is_cached, has_hdr, has_dv, has_surround, is_hevc, is_remux, is_mismatched, addon_latency_ms]
 * cfg_doubles (len 2):     [bandwidth_mbps, max_gb_override]
 * cfg_ints (len 5):        [is_debrid_mode, preferred_quality, prefer_dv, prefer_hdr, prefer_surround]
 * out_fit_and_safe str 2:  [fit_tier (0=Silk,1=Smooth,2=Tight,3=Exceeds), safe_for_autoplay]
 */
size_t somnius_evaluate_streams_flat(
    size_t count,
    const double *in_size_gb,
    const double *in_runtime_secs,
    const int32_t *in_ints,
    const double *cfg_doubles,
    const int32_t *cfg_ints,
    int64_t *out_scores,
    double *out_mbps,
    int32_t *out_fit_and_safe
);

/** Normalizes Stremio v3 manifest URLs (stremio:// -> https://, | -> %7C). */
size_t somnius_normalize_manifest_url(
    const char *raw_url,
    char *out_buf,
    size_t out_capacity
);

/** Adaptive Add-on Circuit Breaker: record outcome of an add-on host request. */
void somnius_addon_record_outcome(
    const char *host,
    uint32_t latency_ms,
    int32_t succeeded,
    uint32_t result_count,
    uint64_t now_epoch_secs
);

/** Returns adaptive timeout in ms for an add-on host (0 = circuit open, skip immediately). */
uint32_t somnius_addon_timeout_ms(
    const char *host,
    uint32_t default_timeout_ms,
    uint64_t now_epoch_secs
);

/** Returns rolling EWMA latency in ms for an add-on host. */
int32_t somnius_addon_latency_ms(const char *host);

/** Copies canonical Somnius Design System tokens JSON into out_buf. */
size_t somnius_design_tokens_json(char *out_buf, size_t out_capacity);

/**
 * Copies the reference HDR / Dolby Vision player profile JSON for a target platform.
 * platform_id: 0=macOS, 1=iOS, 2=Android, 3=Windows, 4=Web
 */
size_t somnius_platform_player_profile_json(
    int32_t platform_id,
    char *out_buf,
    size_t out_capacity
);

#ifdef __cplusplus
}
#endif

#endif /* SOMNIUS_CORE_H */
