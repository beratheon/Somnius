import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import Combine

// MARK: - Extracted Cinema Palette
struct AmbientCinemaPalette: Equatable {
    let primary: Color
    let secondary: Color
    let luminousAccent: Color

    static let somniusDefault = AmbientCinemaPalette(
        primary: Color(red: 0.26, green: 0.34, blue: 0.52),
        secondary: Color(red: 0.38, green: 0.26, blue: 0.44),
        luminousAccent: Color(red: 0.72, green: 0.80, blue: 0.94)
    )
}

// MARK: - Ambient Cinema Aura Engine
/// Extracts dominant atmospheric film colors off the main thread from any backdrop/poster URL
/// so the entire Somnius UI gently breathes with the color grade of the film in focus.
@MainActor
final class AmbientPaletteEngine: ObservableObject {
    static let shared = AmbientPaletteEngine()

    @Published private(set) var currentPalette: AmbientCinemaPalette = .somniusDefault
    @Published private(set) var activeSourceURL: URL? = nil

    private var paletteCache: [URL: AmbientCinemaPalette] = [:]
    private var extractionTask: Task<Void, Never>? = nil

    private init() {}

    func extract(from url: URL?) {
        guard let url = url else { return }
        if activeSourceURL == url { return }
        activeSourceURL = url

        if let cached = paletteCache[url] {
            withAnimation(.easeInOut(duration: 0.95)) {
                self.currentPalette = cached
            }
            return
        }

        extractionTask?.cancel()
        extractionTask = Task { [weak self] in
            guard let image = await ImagePipeline.shared.image(for: url, maxPixel: 180) else { return }
            guard !Task.isCancelled else { return }

            let palette = await Task.detached(priority: .utility) {
                AmbientPaletteEngine.computePalette(from: image)
            }.value

            guard !Task.isCancelled else { return }
            self?.paletteCache[url] = palette
            if self?.activeSourceURL == url {
                withAnimation(.easeInOut(duration: 1.05)) {
                    self?.currentPalette = palette
                }
            }
        }
    }

    func resetToDefault() {
        activeSourceURL = nil
        withAnimation(.easeInOut(duration: 0.8)) {
            self.currentPalette = .somniusDefault
        }
    }

    // MARK: - Fast CoreGraphics 24x24 Quantizer
    nonisolated private static func computePalette(from image: NSImage) -> AmbientCinemaPalette {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .somniusDefault
        }

        let size = 24
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: size * size * 4)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .somniusDefault
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        // Bucket colors into 12 hue slices (30° each) weighted by saturation & mid-luminance
        struct HueBucket {
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
            var weight: Double = 0
        }

        var buckets = Array(repeating: HueBucket(), count: 12)
        var avgR: Double = 0, avgG: Double = 0, avgB: Double = 0, count: Double = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0

            avgR += r; avgG += g; avgB += b; count += 1

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let lum = (maxC + minC) * 0.5

            // Skip crushed blacks and blown-out whites
            guard lum > 0.08 && lum < 0.90 else { continue }
            let sat = delta == 0 ? 0 : delta / (1.0 - abs(2.0 * lum - 1.0))
            guard sat > 0.14 else { continue }

            var hue: Double = 0
            if delta > 0 {
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    hue = ((b - r) / delta) + 2.0
                } else {
                    hue = ((r - g) / delta) + 4.0
                }
                hue *= 60.0
                if hue < 0 { hue += 360.0 }
            }

            let bucketIdx = min(11, max(0, Int(hue / 30.0)))
            // Favor rich mid-tones and cinema saturation
            let lumBell = 1.0 - abs(lum - 0.45) * 1.4
            let w = sat * max(0.2, lumBell)
            buckets[bucketIdx].rSum += r * w
            buckets[bucketIdx].gSum += g * w
            buckets[bucketIdx].bSum += b * w
            buckets[bucketIdx].weight += w
        }

        let sortedIndices = buckets.indices.sorted { buckets[$0].weight > buckets[$1].weight }

        func colorFromBucket(_ idx: Int, liftSaturation: Bool = false) -> Color {
            let b = buckets[idx]
            guard b.weight > 0.01 else {
                let r = max(0.18, min(0.65, avgR / max(1, count)))
                let g = max(0.18, min(0.65, avgG / max(1, count)))
                let bl = max(0.22, min(0.72, avgB / max(1, count)))
                return Color(red: r, green: g, blue: bl)
            }
            var r = b.rSum / b.weight
            var g = b.gSum / b.weight
            var bl = b.bSum / b.weight

            // Clamp luminance so ambient glow stays moody & legible behind white typography
            let maxVal = max(r, max(g, bl))
            let targetMax = liftSaturation ? 0.88 : 0.68
            if maxVal > 0.05 {
                let scale = targetMax / maxVal
                r = min(1.0, r * scale)
                g = min(1.0, g * scale)
                bl = min(1.0, bl * scale)
            }
            return Color(red: r, green: g, blue: bl)
        }

        let topIdx = sortedIndices[0]
        // Pick a secondary hue that's at least 2 buckets (60°) apart for rich cinematic depth
        let secondIdx = sortedIndices.first(where: { idx in
            let dist = min(abs(idx - topIdx), 12 - abs(idx - topIdx))
            return dist >= 2 && buckets[idx].weight > 0.05
        }) ?? sortedIndices[min(1, sortedIndices.count - 1)]

        guard buckets[topIdx].weight > 0.08 else {
            return .somniusDefault
        }

        return AmbientCinemaPalette(
            primary: colorFromBucket(topIdx, liftSaturation: false),
            secondary: colorFromBucket(secondIdx, liftSaturation: false),
            luminousAccent: colorFromBucket(topIdx, liftSaturation: true)
        )
    }
}
