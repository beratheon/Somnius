//! Cross-Platform HDR / Dolby Vision Player Profile Matrix.
//!
//! Defines the canonical hardware-accelerated HDR / Dolby Vision / EDR rendering pipeline
//! across every Somnius target platform (macOS XDR, iOS/iPadOS, Android, Windows, Web)
//! so converting Somnius to any device preserves cinema-reference color accuracy.

/// Target operating system / runtime platform identifier across C-ABI.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SomniusPlatform {
    MacOS = 0,
    IOS = 1,
    Android = 2,
    Windows = 3,
    Web = 4,
}

/// Canonical JSON description of a platform's reference HDR/DV player configuration.
pub fn platform_player_profile_json(platform: SomniusPlatform) -> &'static str {
    match platform {
        SomniusPlatform::MacOS => {
            r#"{"platform":"macos","backend":"libmpv-metal","vo":"gpu-next","gpu_api":"vulkan-moltenvk","hwdec":"videotoolbox","hdr_pipeline":"CAMetalLayer-EDR-XDR","dolby_vision":"libplacebo-dovi-profile5-8","tone_mapping":"auto-bt2446a","colorspace_hint":true,"audio_passthrough":"CoreAudio-Spatial"}"#
        }
        SomniusPlatform::IOS => {
            r#"{"platform":"ios","backend":"libmpv-metal-or-avfoundation","vo":"gpu-next","gpu_api":"metal-edr","hwdec":"videotoolbox","hdr_pipeline":"CAMetalLayer-wantsExtendedDynamicRangeContent","dolby_vision":"Native-EDR-DV-Profile5-8","tone_mapping":"auto-bt2446a","colorspace_hint":true,"audio_passthrough":"AVAudioSession-SpatialAtmos"}"#
        }
        SomniusPlatform::Android => {
            r#"{"platform":"android","backend":"libmpv-vulkan-or-media3-exoplayer","vo":"gpu-next","gpu_api":"vulkan-android","hwdec":"mediacodec-copy","hdr_pipeline":"SurfaceView-BT2020-PQ-HLG","dolby_vision":"MediaCodec-DolbyVision-Fallback-Libplacebo","tone_mapping":"bt.2446a","colorspace_hint":true,"audio_passthrough":"AudioTrack-EAC3-JOC-Atmos"}"#
        }
        SomniusPlatform::Windows => {
            r#"{"platform":"windows","backend":"libmpv-d3d11","vo":"gpu-next","gpu_api":"d3d11","hwdec":"d3d11va","hdr_pipeline":"DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020","dolby_vision":"libplacebo-dovi-d3d11","tone_mapping":"bt.2446a","colorspace_hint":true,"audio_passthrough":"WASAPI-Exclusive-Atmos"}"#
        }
        SomniusPlatform::Web => {
            r#"{"platform":"web","backend":"shaka-hls-webgpu","vo":"canvas-webgpu-hdr","gpu_api":"webgpu-rec2100-pq","hwdec":"WebCodecs-Hardware","hdr_pipeline":"MediaCapabilities-PQ-HLG-EDR","dolby_vision":"Browser-Native-DV-Fallback-HDR10","tone_mapping":"css-dynamic-range-high","colorspace_hint":true,"audio_passthrough":"WebAudio-EC3-5.1"}"#
        }
    }
}
