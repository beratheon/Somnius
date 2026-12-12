import SwiftUI
import AppKit

// MARK: - Editorial 35mm Film Tone Palette & Cached Film Grain (Warm Ink · Candlelight · Parchment Rule)
enum CinematicFilmTone {
    /// Warm obsidian ink (#0C0A09)
    static let ink = Color(red: 12.0/255.0, green: 10.0/255.0, blue: 9.0/255.0)
    /// Elevated warm ink (#141110)
    static let ink2 = Color(red: 20.0/255.0, green: 17.0/255.0, blue: 16.0/255.0)
    /// Warm bone parchment (#F4EFE7)
    static let bone = Color(red: 244.0/255.0, green: 239.0/255.0, blue: 231.0/255.0)
    /// Muted parchment border hover (#8A817A)
    static let boneMuted = Color(red: 138.0/255.0, green: 129.0/255.0, blue: 122.0/255.0)
    /// Signature warm candlelight film glaze (#F2B34B)
    static let candle = Color(red: 242.0/255.0, green: 179.0/255.0, blue: 75.0/255.0)
    /// Subtle hairline rule (#F4EFE7 at ~14%)
    static let rule = Color(red: 244.0/255.0, green: 239.0/255.0, blue: 231.0/255.0).opacity(0.14)
}

/// Generates a single cached 240×240 seamless 35mm celluloid film-grain tile once in RAM (0% ongoing CPU).
final class FilmGrainTileCache {
    static let shared = FilmGrainTileCache()
    let tileImage: NSImage

    private init() {
        let size = 240
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        // Deterministic fast xorshift64* fine monochrome grain centered around neutral mid-gray (128)
        // so `.blendMode(.overlay)` adds subtle film texture without darkening or brightening the image!
        var state: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<(size * size) {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let r1 = Double((state &* 2685821657736338717) >> 56) / 255.0
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let r2 = Double((state &* 2685821657736338717) >> 56) / 255.0
            // Triangular distribution centered at 0.5 -> organic 35mm silver halide grain
            let g = (r1 + r2) * 0.5
            // Subtle warm film tint in grain itself (tiny +3 R, +1 G, -3 B)
            let base = Int((0.20 + g * 0.60) * 255.0)
            let idx = i * 4
            pixels[idx]     = UInt8(clamping: base + 3)
            pixels[idx + 1] = UInt8(clamping: base + 1)
            pixels[idx + 2] = UInt8(clamping: base - 3)
            pixels[idx + 3] = 255
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if let provider = CGDataProvider(data: Data(pixels) as CFData),
           let cgImage = CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
           ) {
            self.tileImage = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
        } else {
            self.tileImage = NSImage(size: NSSize(width: 4, height: 4))
        }
    }
}

struct FilmGrainOverlay: View {
    var opacity: Double = 0.14

    var body: some View {
        Image(nsImage: FilmGrainTileCache.shared.tileImage)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}

// MARK: - Ambient Cinema Backdrop (GPU-Light Dynamic Color Atmosphere)
/// Renders a living, subtly breathing theatrical atmosphere behind the Somnius shell,
/// continuously adapted to the dominant color palette of the hero film or active detail view.
struct AmbientCinemaBackdrop: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared

    var body: some View {
        ZStack {
            // Base foundation driven by active AppTheme (OLED Black / Somnius Zinc / Navy Blue)
            themeManager.baseColor
                .ignoresSafeArea()

            if themeManager.enableAmbientAura {
                let intensity = themeManager.ambientAuraIntensity
                let palette = paletteEngine.currentPalette

                // Upper-left cinema key light
                RadialGradient(
                    colors: [
                        palette.primary.opacity(intensity),
                        palette.primary.opacity(intensity * 0.35),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.18, y: 0.08),
                    startRadius: 20,
                    endRadius: 680
                )
                .ignoresSafeArea()

                // Upper-right harmonic counter-glow
                RadialGradient(
                    colors: [
                        palette.secondary.opacity(intensity * 0.82),
                        palette.secondary.opacity(intensity * 0.22),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.86, y: 0.16),
                    startRadius: 30,
                    endRadius: 620
                )
                .ignoresSafeArea()

                // Subtle warm candlelight ambient bloom + screening-room edge vignette
                RadialGradient(
                    colors: [
                        CinematicFilmTone.candle.opacity(0.055),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.35),
                    startRadius: 20,
                    endRadius: 720
                )
                .ignoresSafeArea()

                // Subtle deep bottom theater vignette for crisp card contrast
                LinearGradient(
                    colors: [
                        Color.clear,
                        themeManager.baseColor.opacity(0.60),
                        themeManager.baseColor
                    ],
                    startPoint: UnitPoint(x: 0.5, y: 0.34),
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // Cinema screening-room edge vignette & ultra-fine 35mm grain
                RadialGradient(
                    colors: [
                        Color.clear,
                        CinematicFilmTone.ink.opacity(0.45)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.45),
                    startRadius: 260,
                    endRadius: 960
                )
                .ignoresSafeArea()

                FilmGrainOverlay(opacity: 0.08)
                    .ignoresSafeArea()
            }
        }
        .animation(.easeInOut(duration: 1.05), value: paletteEngine.currentPalette)
        .animation(.easeInOut(duration: 0.45), value: themeManager.currentTheme)
        .allowsHitTesting(false)
    }
}

// MARK: - Theatrical Screening Curtain Overlay
/// Elevated stream preparation overlay with blurred film backdrop, luminous lunar aperture,
/// live 3-step pipeline telemetry, and quality badge preview.
struct CinematicCurtainOverlay: View {
    let title: String
    let subtitle: String
    let backdropURL: URL?
    let stage: PlaybackStage
    let qualityBadge: String?
    var onCancel: () -> Void

    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared
    @State private var pulseRing: Bool = false
    @State private var rotateArc: Bool = false

    private let stageLabels: [(index: Int, label: String)] = [
        (1, "Indexers"),
        (2, "Quality Match"),
        (3, "Cloud Pipeline")
    ]

    var body: some View {
        ZStack {
            // Atmospheric blurred artwork backdrop
            if let url = backdropURL {
                CachedImage(url: url, maxPixel: 900)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .blur(radius: 42)
                    .scaleEffect(1.12)
                    .opacity(0.32)
                    .ignoresSafeArea()
            }

            Color.black.opacity(0.76)
                .ignoresSafeArea()

            // Ambient color aura behind the curtain card
            RadialGradient(
                colors: [
                    paletteEngine.currentPalette.luminousAccent.opacity(0.22),
                    paletteEngine.currentPalette.secondary.opacity(0.10),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 380
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                // Luminous Lunar Aperture Loader
                ZStack {
                    // Outer breathing halo
                    Circle()
                        .stroke(paletteEngine.currentPalette.luminousAccent.opacity(pulseRing ? 0.35 : 0.12), lineWidth: 1.5)
                        .frame(width: 92, height: 92)
                        .scaleEffect(pulseRing ? 1.12 : 0.96)
                        .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: pulseRing)

                    // Spinning precision shutter arc
                    Circle()
                        .trim(from: 0.0, to: 0.28)
                        .stroke(
                            LinearGradient(
                                colors: [Color.white, paletteEngine.currentPalette.luminousAccent.opacity(0.15)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                        )
                        .frame(width: 72, height: 72)
                        .rotationEffect(.degrees(rotateArc ? 360 : 0))
                        .animation(.linear(duration: 1.35).repeatForever(autoreverses: false), value: rotateArc)

                    // Inner Somnius moon disk
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white, Color(white: 0.82)],
                                center: .center,
                                startRadius: 2,
                                endRadius: 14
                            )
                        )
                        .frame(width: 22, height: 22)
                        .shadow(color: Color.white.opacity(0.65), radius: 10, x: 0, y: 0)
                }
                .padding(.top, 4)

                // Title & Stage Headlines
                VStack(spacing: 8) {
                    Text(stage.headline)
                        .font(.custom("Baskerville", size: 24))
                        .foregroundColor(.white)
                        .tracking(0.5)
                        .multilineTextAlignment(.center)

                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    if let badge = qualityBadge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundColor(SoftTone.sand.color)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(SoftTone.sand.color.opacity(0.14))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(SoftTone.sand.color.opacity(0.32), lineWidth: 0.8))
                            .padding(.top, 2)
                    }

                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(.white.opacity(0.62))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 18)

                // Live 3-Stage Pipeline Indicator
                HStack(spacing: 10) {
                    ForEach(stageLabels, id: \.index) { item in
                        let isDone = stage.stepIndex > item.index
                        let isCurrent = stage.stepIndex == item.index
                        HStack(spacing: 5) {
                            Circle()
                                .fill(
                                    isDone
                                        ? SoftTone.sage.color
                                        : (isCurrent ? Color.white : Color.white.opacity(0.22))
                                )
                                .frame(width: 6, height: 6)
                                .shadow(color: isCurrent ? Color.white.opacity(0.8) : .clear, radius: 4)

                            Text(item.label)
                                .font(.system(size: 10.5, weight: isCurrent ? .semibold : .medium))
                                .foregroundColor(
                                    isDone
                                        ? SoftTone.sage.color
                                        : (isCurrent ? .white : .white.opacity(0.4))
                                )
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isCurrent ? Color.white.opacity(0.10) : Color.white.opacity(0.03))
                        )
                    }
                }

                // Cancel Pill
                Button(action: onCancel) {
                    Text("Cancel Screening")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.22),
                                        paletteEngine.currentPalette.luminousAccent.opacity(0.22),
                                        Color.white.opacity(0.06)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: Color.black.opacity(0.75), radius: 40, x: 0, y: 18)
            )
            .frame(maxWidth: 440)
            .onAppear {
                pulseRing = true
                rotateArc = true
            }
        }
    }
}

// MARK: - Live Cinema Telemetry HUD Card (Press 'I' in Player)
struct CinemaTelemetryHUDCard: View {
    let stats: CinemaStreamStats?
    let picturePreset: CinemaPicturePreset
    let audioDynamics: AudioDynamicsMode
    let hdrAvailable: Bool
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(SoftTone.sage.color)
                        .frame(width: 6, height: 6)
                        .shadow(color: SoftTone.sage.color, radius: 4)
                    Text("CINEMA TELEMETRY")
                        .font(.system(size: 9.5, weight: .black, design: .monospaced))
                        .tracking(1.3)
                        .foregroundColor(.white.opacity(0.85))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white.opacity(0.55))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            Divider().background(Color.white.opacity(0.10))

            if let s = stats {
                let bw = BandwidthEngine.shared
                let tuning = bw.currentMpvTuning()
                VStack(alignment: .leading, spacing: 6) {
                    telemetryRow("Core Engine", bw.engineVersion)
                    telemetryRow("Bandwidth", String(format: "%.0f Mbps (Usable %.0f)", bw.effectiveBandwidthMbps, tuning.usableMbps))
                    telemetryRow("Video", "\(s.resolutionLabel) · \(s.videoCodec)")
                    telemetryRow("Frame Rate", s.fps > 0 ? String(format: "%.2f fps", s.fps) : "—")
                    telemetryRow("Decoder", "\(s.hwdec) · Metal")
                    telemetryRow("Dynamic Range", hdrAvailable || s.hdrPeak > 1.0 ? String(format: "HDR / EDR (%.1fx)", max(1.0, s.hdrPeak)) : "SDR Rec.709")
                    telemetryRow("Audio", "\(s.audioCodec) · \(s.audioChannels > 0 ? "\(s.audioChannels)ch" : "—")")
                    telemetryRow("Bitrate / Cache", String(format: "%.1f Mbps · +%.0fs ahead", max(0, s.bitrateMbps), max(0, s.cacheSecs)))
                    telemetryRow("Grade / Mix", "\(picturePreset.rawValue) · \(audioDynamics.rawValue)")
                }
            } else {
                Text("Sampling libmpv pipeline…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
        .padding(14)
        .frame(width: 310)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.76))
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 8)
    }

    private func telemetryRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.45))
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}
