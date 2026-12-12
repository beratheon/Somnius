//! Adaptive Add-on Circuit Breaker & Latency Tracker.
//!
//! Tracks rolling latency and consecutive failures per add-on/indexer host in pure Rust
//! so dead or throttled endpoints enter a short automatic cooldown instead of stalling
//! every playback attempt for 5–8 seconds.

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

#[derive(Debug, Clone)]
struct HostStats {
    ewma_latency_ms: f64,
    consecutive_failures: u32,
    cooldown_until_epoch_secs: u64,
    success_count: u32,
}

impl Default for HostStats {
    fn default() -> Self {
        Self {
            ewma_latency_ms: 450.0,
            consecutive_failures: 0,
            cooldown_until_epoch_secs: 0,
            success_count: 0,
        }
    }
}

fn registry() -> &'static Mutex<HashMap<String, HostStats>> {
    static REGISTRY: OnceLock<Mutex<HashMap<String, HostStats>>> = OnceLock::new();
    REGISTRY.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Records the outcome of an add-on query.
/// - On success (`succeeded == true` and `result_count > 0`): resets failure streak and updates EWMA latency.
/// - On failure / timeout: increments consecutive failures; at >= 2 consecutive failures, activates a 90s cooldown.
pub fn record_addon_outcome(host: &str, latency_ms: u32, succeeded: bool, result_count: u32, now_epoch_secs: u64) {
    let key = host.trim().to_lowercase();
    if key.is_empty() {
        return;
    }
    let Ok(mut map) = registry().lock() else { return };
    let entry = map.entry(key).or_default();

    if succeeded {
        let clamped_ms = (latency_ms as f64).clamp(15.0, 12_000.0);
        if entry.success_count == 0 {
            entry.ewma_latency_ms = clamped_ms;
        } else {
            entry.ewma_latency_ms = entry.ewma_latency_ms * 0.65 + clamped_ms * 0.35;
        }
        entry.success_count = entry.success_count.saturating_add(1);
        if result_count > 0 {
            entry.consecutive_failures = 0;
            entry.cooldown_until_epoch_secs = 0;
        }
    } else {
        entry.consecutive_failures = entry.consecutive_failures.saturating_add(1);
        if entry.consecutive_failures >= 2 {
            // Escalating cooldown: 90s on 2nd failure, 180s on 3rd+
            let cooldown = if entry.consecutive_failures == 2 { 90 } else { 180 };
            entry.cooldown_until_epoch_secs = now_epoch_secs.saturating_add(cooldown);
        }
    }
}

/// Returns recommended timeout in milliseconds for a given add-on host:
/// - `0` means the host is currently in circuit-breaker cooldown (skip immediately!).
/// - Fast healthy hosts get crisp timeouts (`2800..4500ms`) instead of blocking for 8s.
/// - Hosts with 1 recent failure get a tight probe timeout (`2200ms`).
pub fn recommended_timeout_ms(host: &str, default_timeout_ms: u32, now_epoch_secs: u64) -> u32 {
    let key = host.trim().to_lowercase();
    if key.is_empty() {
        return default_timeout_ms;
    }
    let Ok(map) = registry().lock() else {
        return default_timeout_ms;
    };
    let Some(entry) = map.get(&key) else {
        return default_timeout_ms;
    };

    if entry.cooldown_until_epoch_secs > now_epoch_secs {
        return 0; // Circuit open: skip immediately!
    }

    if entry.consecutive_failures == 1 {
        return default_timeout_ms.min(2_400);
    }

    if entry.success_count >= 2 {
        // Adaptive tight timeout: 3x rolling EWMA clamped between 2.2s and default
        let adaptive = (entry.ewma_latency_ms * 3.2) as u32;
        return adaptive.clamp(2_200, default_timeout_ms);
    }

    default_timeout_ms
}

/// Returns the rolling EWMA latency in ms for tie-breaking in stream scoring.
pub fn host_latency_ms(host: &str) -> i32 {
    let key = host.trim().to_lowercase();
    let Ok(map) = registry().lock() else { return 0 };
    map.get(&key).map(|e| e.ewma_latency_ms as i32).unwrap_or(0)
}
