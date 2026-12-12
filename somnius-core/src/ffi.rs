//! C-ABI Foreign Function Interface for linking `somnius-core` natively into macOS Swift.
//! Uses pure C primitive arrays (Structure-of-Arrays) for zero-copy, zero-header Swift `@convention(c)` compatibility.

use std::ffi::CStr;
use std::os::raw::c_char;

use crate::bandwidth::{compute_mpv_tuning, SomniusMpvTuning};
use crate::circuit_breaker::{host_latency_ms, recommended_timeout_ms, record_addon_outcome};
use crate::design_tokens::SOMNIUS_DESIGN_TOKENS_JSON;
use crate::player_profile::{platform_player_profile_json, SomniusPlatform};
use crate::scoring::{evaluate_stream, SomniusScoringConfig, SomniusStreamEval, SomniusStreamInput};

static ENGINE_VERSION: &[u8] = b"somnius-core 2.0.0 (rust-arm64)\0";

/// Returns a static NUL-terminated version identifier proving native Rust execution.
#[no_mangle]
pub extern "C" fn somnius_core_version() -> *const c_char {
    ENGINE_VERSION.as_ptr() as *const c_char
}

/// Computes optimal libmpv buffer and cache tuning into flat C primitive arrays:
/// - `out_ints` (len >= 6): `[cache_secs, demuxer_max_mb, demuxer_back_mb, stream_buffer_kb, readahead_secs, network_timeout_secs]`
/// - `out_doubles` (len >= 3): `[cache_pause_wait_secs, usable_mbps, recommended_max_gb]`
#[no_mangle]
pub unsafe extern "C" fn somnius_compute_mpv_tuning_flat(
    bandwidth_mbps: f64,
    is_debrid_mode: i32,
    runtime_secs: f64,
    out_ints: *mut i32,
    out_doubles: *mut f64,
) -> i32 {
    if out_ints.is_null() || out_doubles.is_null() {
        return 0;
    }
    let t: SomniusMpvTuning = compute_mpv_tuning(bandwidth_mbps, is_debrid_mode != 0, runtime_secs);
    let ints = std::slice::from_raw_parts_mut(out_ints, 6);
    ints[0] = t.cache_secs;
    ints[1] = t.demuxer_max_mb;
    ints[2] = t.demuxer_back_mb;
    ints[3] = t.stream_buffer_kb;
    ints[4] = t.readahead_secs;
    ints[5] = t.network_timeout_secs;

    let doubles = std::slice::from_raw_parts_mut(out_doubles, 3);
    doubles[0] = t.cache_pause_wait_secs;
    doubles[1] = t.usable_mbps;
    doubles[2] = t.recommended_max_gb;
    1
}

/// Evaluates `count` streams in a single Structure-of-Arrays Rust FFI call.
///
/// Layout per stream `i`:
/// - `in_size_gb[i]`, `in_runtime_secs[i]`
/// - `in_ints` stride 10: `[seeds, quality_tier, is_cached, has_hdr, has_dv, has_surround, is_hevc, is_remux, is_mismatched, addon_latency_ms]`
/// - `cfg_doubles` (len 2): `[bandwidth_mbps, max_gb_override]`
/// - `cfg_ints` (len 5): `[is_debrid_mode, preferred_quality, prefer_dv, prefer_hdr, prefer_surround]`
///
/// Outputs per stream `i`:
/// - `out_scores[i]` (i64)
/// - `out_mbps[i]` (f64)
/// - `out_fit_and_safe` stride 2: `[fit_tier, safe_for_autoplay]`
#[no_mangle]
pub unsafe extern "C" fn somnius_evaluate_streams_flat(
    count: usize,
    in_size_gb: *const f64,
    in_runtime_secs: *const f64,
    in_ints: *const i32,
    cfg_doubles: *const f64,
    cfg_ints: *const i32,
    out_scores: *mut i64,
    out_mbps: *mut f64,
    out_fit_and_safe: *mut i32,
) -> usize {
    if count == 0
        || in_size_gb.is_null()
        || in_runtime_secs.is_null()
        || in_ints.is_null()
        || cfg_doubles.is_null()
        || cfg_ints.is_null()
        || out_scores.is_null()
        || out_mbps.is_null()
        || out_fit_and_safe.is_null()
    {
        return 0;
    }

    let cd = std::slice::from_raw_parts(cfg_doubles, 2);
    let ci = std::slice::from_raw_parts(cfg_ints, 5);
    let cfg = SomniusScoringConfig {
        bandwidth_mbps: cd[0],
        is_debrid_mode: ci[0],
        preferred_quality: ci[1],
        prefer_dv: ci[2],
        prefer_hdr: ci[3],
        prefer_surround: ci[4],
        max_gb_override: cd[1],
    };

    let sizes = std::slice::from_raw_parts(in_size_gb, count);
    let runtimes = std::slice::from_raw_parts(in_runtime_secs, count);
    let ints = std::slice::from_raw_parts(in_ints, count * 10);

    let scores = std::slice::from_raw_parts_mut(out_scores, count);
    let mbps_out = std::slice::from_raw_parts_mut(out_mbps, count);
    let fit_out = std::slice::from_raw_parts_mut(out_fit_and_safe, count * 2);

    for i in 0..count {
        let base = i * 10;
        let input = SomniusStreamInput {
            size_gb: sizes[i],
            runtime_secs: runtimes[i],
            seeds: ints[base],
            quality_tier: ints[base + 1],
            is_cached: ints[base + 2],
            has_hdr: ints[base + 3],
            has_dv: ints[base + 4],
            has_surround: ints[base + 5],
            is_hevc: ints[base + 6],
            is_remux: ints[base + 7],
            is_mismatched: ints[base + 8],
            addon_latency_ms: ints[base + 9],
        };
        let eval: SomniusStreamEval = evaluate_stream(&input, &cfg);
        scores[i] = eval.score;
        mbps_out[i] = eval.estimated_mbps;
        fit_out[i * 2] = eval.fit_tier;
        fit_out[i * 2 + 1] = eval.safe_for_autoplay;
    }

    count
}

/// Normalizes a Stremio v3 manifest URL (`stremio://` -> `https://`, pipe encoding) into a caller buffer.
#[no_mangle]
pub unsafe extern "C" fn somnius_normalize_manifest_url(
    raw_url: *const c_char,
    out_buf: *mut c_char,
    out_capacity: usize,
) -> usize {
    if raw_url.is_null() || out_buf.is_null() || out_capacity < 2 {
        return 0;
    }
    let Ok(s) = CStr::from_ptr(raw_url).to_str() else {
        return 0;
    };

    let mut clean = s.trim().trim_matches(|c| c == '"' || c == '\'' || c == '<' || c == '>').to_string();
    if let Some(rest) = clean.strip_prefix("stremio://") {
        clean = format!("https://{rest}");
    }
    if !clean.starts_with("http://") && !clean.starts_with("https://") {
        clean = format!("https://{clean}");
    }
    if !clean.ends_with("/manifest.json") {
        if clean.ends_with('/') {
            clean.push_str("manifest.json");
        } else {
            clean.push_str("/manifest.json");
        }
    }
    let encoded = clean.replace('|', "%7C");
    let bytes = encoded.as_bytes();
    let copy_len = bytes.len().min(out_capacity - 1);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out_buf as *mut u8, copy_len);
    *out_buf.add(copy_len) = 0;
    copy_len
}

/// Records an add-on query result into the Rust adaptive circuit breaker.
#[no_mangle]
pub unsafe extern "C" fn somnius_addon_record_outcome(
    host: *const c_char,
    latency_ms: u32,
    succeeded: i32,
    result_count: u32,
    now_epoch_secs: u64,
) {
    if host.is_null() {
        return;
    }
    if let Ok(h) = CStr::from_ptr(host).to_str() {
        record_addon_outcome(h, latency_ms, succeeded != 0, result_count, now_epoch_secs);
    }
}

/// Returns adaptive timeout in ms for an add-on host (`0` = circuit open / skip immediately).
#[no_mangle]
pub unsafe extern "C" fn somnius_addon_timeout_ms(
    host: *const c_char,
    default_timeout_ms: u32,
    now_epoch_secs: u64,
) -> u32 {
    if host.is_null() {
        return default_timeout_ms;
    }
    match CStr::from_ptr(host).to_str() {
        Ok(h) => recommended_timeout_ms(h, default_timeout_ms, now_epoch_secs),
        Err(_) => default_timeout_ms,
    }
}

/// Returns the rolling EWMA latency in ms for an add-on host.
#[no_mangle]
pub unsafe extern "C" fn somnius_addon_latency_ms(host: *const c_char) -> i32 {
    if host.is_null() {
        return 0;
    }
    match CStr::from_ptr(host).to_str() {
        Ok(h) => host_latency_ms(h),
        Err(_) => 0,
    }
}

/// Copies the canonical Somnius Design Tokens JSON into a caller buffer (returns bytes written).
#[no_mangle]
pub unsafe extern "C" fn somnius_design_tokens_json(out_buf: *mut c_char, out_capacity: usize) -> usize {
    if out_buf.is_null() || out_capacity < 2 {
        return 0;
    }
    let bytes = SOMNIUS_DESIGN_TOKENS_JSON.as_bytes();
    let copy_len = bytes.len().min(out_capacity - 1);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out_buf as *mut u8, copy_len);
    *out_buf.add(copy_len) = 0;
    copy_len
}

/// Copies the reference HDR/Dolby Vision player profile JSON for any target platform
/// (`0=macOS, 1=iOS, 2=Android, 3=Windows, 4=Web`) into a caller buffer.
#[no_mangle]
pub unsafe extern "C" fn somnius_platform_player_profile_json(
    platform_id: i32,
    out_buf: *mut c_char,
    out_capacity: usize,
) -> usize {
    if out_buf.is_null() || out_capacity < 2 {
        return 0;
    }
    let platform = match platform_id {
        0 => SomniusPlatform::MacOS,
        1 => SomniusPlatform::IOS,
        2 => SomniusPlatform::Android,
        3 => SomniusPlatform::Windows,
        _ => SomniusPlatform::Web,
    };
    let bytes = platform_player_profile_json(platform).as_bytes();
    let copy_len = bytes.len().min(out_capacity - 1);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out_buf as *mut u8, copy_len);
    *out_buf.add(copy_len) = 0;
    copy_len
}
