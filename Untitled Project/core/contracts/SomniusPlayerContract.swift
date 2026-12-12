import Foundation
import Combine

// MARK: - Portable Somnius Cinema Player Contract
/// Platform-agnostic contract implemented by every Somnius video rendering backend:
/// - macOS:   `MPVPlayerEngine` (libmpv `vo=gpu-next` + MoltenVK + `CAMetalLayer` XDR/EDR + VideoToolbox)
/// - iOS:     `IOSMetalPlayerEngine` (libmpv Metal EDR / AVSampleBufferDisplayLayer Dolby Vision)
/// - Android: `AndroidVulkanPlayerEngine` (libmpv Vulkan or Media3 ExoPlayer + MediaCodec HDR10+/DV)
/// - Windows: `WindowsD3D11PlayerEngine` (libmpv D3D11va + DXGI BT.2020 PQ + WASAPI Atmos)
/// - Web:     `WebShakaPlayerEngine` (Shaka/HLS.js + WebGPU Rec.2100 PQ + WebCodecs)
@MainActor
public protocol SomniusPlayerBackend: ObservableObject {
    // Playback State
    var currentTime: Double { get }
    var duration: Double { get }
    var bufferedFraction: Double { get }
    var isPlaying: Bool { get }
    var isBuffering: Bool { get }
    var playbackRate: Double { get }
    var volume: Double { get }
    var isMuted: Bool { get }
    var hasRenderedFirstFrame: Bool { get }

    // HDR / XDR / Dolby Vision Display Telemetry
    var hdrAvailable: Bool { get }
    var edrRange: Double { get }

    // Video Scaling, Picture Calibration & Audio Dynamics
    var currentScaleMode: VideoScaleMode { get }
    var currentPicturePreset: CinemaPicturePreset { get }
    var currentAudioDynamics: AudioDynamicsMode { get }

    // Tracks
    var availableAudioTracks: [MPVTrackInfo] { get }
    var selectedAudioTrackId: Int32? { get }
    var availableSubtitleTracks: [MPVTrackInfo] { get }
    var selectedSubtitleTrackId: Int32? { get }

    // Lifecycle & Transport
    func loadStream(url: URL, startTime: Double, imdbID: String?, isExternalAudio: Bool)
    func play()
    func pause()
    func seek(to seconds: Double)
    func setVolume(_ vol: Double)
    func toggleMute()
    func setScaleMode(_ mode: VideoScaleMode)
    func applyPicturePreset(_ preset: CinemaPicturePreset)
    func applyAudioDynamics(_ mode: AudioDynamicsMode)
    func stepFrameForward()
    func stepFrameBackward()
    func fetchLiveStats() async -> CinemaStreamStats
    func stop()
    func shutdown()
}

// MARK: - macOS Metal XDR Backend Conformance
extension MPVPlayerEngine: SomniusPlayerBackend {}
