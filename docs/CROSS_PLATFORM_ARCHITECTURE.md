# Somnius Cross-Platform Architecture (macOS · iOS · Android · Windows · Web)

Somnius is structured into **three cleanly decoupled layers** so every platform shares the exact same Rust streaming intelligence, adaptive bandwidth orientation, add-on circuit breaker, design system tokens, and cinema player contract while using each OS's best native HDR / Dolby Vision rendering pipeline.

```
┌─────────────────────────────────────────────────────────────────────────┐
│ LAYER 3: Native Platform UI Shells                                      │
│  macOS (SwiftUI) · iOS (SwiftUI) · Android (Compose) · WinUI · Web      │
│  Consumes `somnius_design_tokens_json()` for identical Somnius luxury   │
├─────────────────────────────────────────────────────────────────────────┤
│ LAYER 2: Portable Player & Platform Contracts                           │
│  SomniusPlayerBackend · SomniusDisplayCapabilities · PlaybackCoordinator│
│  Native HDR / Dolby Vision / Spatial Audio surface per OS               │
├─────────────────────────────────────────────────────────────────────────┤
│ LAYER 1: `somnius-core` (Zero-Dependency Rust Crate + C-ABI / WASM)     │
│  bandwidth.rs · scoring.rs · circuit_breaker.rs · player_profile.rs     │
│  design_tokens.rs · include/somnius_core.h                              │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 1. Shared Rust Core (`somnius-core/`)
`somnius-core` has **zero third-party crate dependencies** (`std`-only Rust) and exposes a flat Structure-of-Arrays C-ABI in [`somnius-core/include/somnius_core.h`](../somnius-core/include/somnius_core.h).

| Target Platform | Rust Build Target | Linking Mechanism |
|---|---|---|
| **macOS** (live) | `aarch64-apple-darwin` / `x86_64-apple-darwin` | Embedded `libsomnius_core.dylib` (`dlopen` / C-ABI) |
| **iOS / iPadOS** | `aarch64-apple-ios` | Static `XCFramework` (`libsomnius_core.a`) |
| **Android** | `aarch64-linux-android` / `armv7-linux-androideabi` | `libsomnius_core.so` via JNI / JNA |
| **Windows** | `x86_64-pc-windows-msvc` / `aarch64-pc-windows-msvc` | `somnius_core.dll` via P/Invoke or Rust FFI |
| **Web** | `wasm32-unknown-unknown` | WebAssembly module loaded in Web Worker |

### Capabilities Owned by `somnius-core`
1. **Adaptive Bandwidth Orientation (`bandwidth.rs`)**: Exact bitrate math (`(size_gb * 8192) / runtime_secs`), sustainable throughput headroom (75% CDN / 60% P2P), stream fit classification (`Silk`, `Smooth`, `Tight`, `Heavy`), and optimal player buffer profiles (e.g. `1024–2048 KiB` fast-start buffer on 24 Mbps lines).
2. **Zero-Copy Stream Ranking (`scoring.rs`)**: Evaluates hundreds of streams in a single Structure-of-Arrays call, orienting rankings around real connection speed, HEVC/AV1 efficiency, Dolby Vision/HDR/Atmos preferences, and Debridless P2P Swarm Velocity (`log2(seeds + 1) / size^0.38`).
3. **Adaptive Add-on Circuit Breaker (`circuit_breaker.rs`)**: Tracks rolling EWMA latency and consecutive failure streaks per add-on host, automatically cooling down dead/throttled endpoints for 90–180s (`0ms` skip) so slow hosts never stall playback.
4. **Canonical Design Tokens (`design_tokens.rs`)**: Single JSON source of truth for Somnius's typography (`Baskerville`), palettes (`OLED`, `Zinc`, `Navy`), `SoftTone` accents, radii, and motion curves.
5. **Cross-Platform HDR / Dolby Vision Profile Matrix (`player_profile.rs`)**: Queryable via `somnius_platform_player_profile_json(platform_id)`.

---

## 2. Reference HDR & Dolby Vision Player Mapping Per Device

Every platform implements the same contract defined in [`SomniusPlayerContract.swift`](../Untitled%20Project/core/contracts/SomniusPlayerContract.swift) (`loadStream`, `play/pause/seek`, `hdrAvailable`, `edrRange`, `applyPicturePreset`, `applyAudioDynamics`, `fetchLiveStats`):

| Platform | Video Engine | GPU / HDR Surface | Hardware Decoder | Dolby Vision & Tone Mapping | Audio Output |
|---|---|---|---|---|---|
| **macOS** (live) | `libmpv` (`vo=gpu-next`) | `CAMetalLayer` EDR/XDR via MoltenVK | `VideoToolbox` | `libplacebo` + `libdovi` Profile 5/7/8 + `bt.2446a` | CoreAudio Spatial |
| **iOS / iPadOS** | `libmpv` Metal or `AVSampleBufferDisplayLayer` | `CAMetalLayer` (`wantsExtendedDynamicRangeContent`) | `VideoToolbox` | Native EDR / `libdovi` Profile 5/8 | AVAudioSession Spatial Atmos |
| **Android / Android TV** | `libmpv` (`vo=gpu-next`) or Media3 ExoPlayer | `SurfaceView` BT.2020 PQ/HLG + Vulkan | `MediaCodec` | Hardware DV Profile 5/8 with `libplacebo` fallback | AudioTrack E-AC-3 JOC / Atmos |
| **Windows** | `libmpv` (`vo=gpu-next`, `gpu-api=d3d11`) | `DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020` | `D3D11VA` | `libplacebo` + `libdovi` + Windows Auto HDR | WASAPI Exclusive Atmos |
| **Web** | Shaka Player / HLS.js | WebGPU Rec.2100 PQ + `dynamic-range: high` | WebCodecs | Browser-native DV / HDR10 PQ fallback | WebAudio 5.1 |

---

## 3. Zero-Wait Playback Pipeline (Debrid & Debridless)
1. **App Launch**: Pre-probes downstream Mbps (`BandwidthEngine`) and silently pre-boots the local P2P streaming engine (`AggregatorService.preBootLocalEngineIfNeeded()`).
2. **Detail View Open**: Speculatively pre-warms add-on streams in memory (`PlaybackCoordinator.prewarmMediaItem`). In Debridless mode, immediately pre-warms DHT/trackers & piece #0 (MKV/MP4 header) for the #1 Rust-ranked swarm (`speculativePreWarmP2PSwarm`).
3. **Click Play**:
   - **Pre-Warm Hit**: Reuses cached streams AND live pre-warmed P2P swarm (`0ms` wait, no `/removeAll` wipe!).
   - **Cold Click**: Early-Launch Quorum Racing starts playback 450ms after the first Rust-verified `Silk`/`Smooth` stream arrives rather than waiting 5–8s for slow add-ons.
   - **Real-Debrid**: Races waves of 3 bandwidth-fit candidates in parallel with 30-minute resolved CDN caching.
   - **Player Startup**: `libmpv` launches with `demuxer-lavf-probesize=1MiB`, `analyzeduration=1.5s`, auto-reconnect, and Rust-tuned `1–2 MiB` fast-start buffer.
