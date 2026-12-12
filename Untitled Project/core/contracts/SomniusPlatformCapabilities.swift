import Foundation
#if os(macOS)
import AppKit
#endif

// MARK: - Portable Platform Capabilities Abstraction
/// Isolates OS-specific hardware capabilities (HDR/XDR EDR headroom, display scale,
/// target platform ID for `somnius-core`) behind one clean interface so UI & engine layers
/// remain cleanly separable across macOS, iOS, Android, Windows, and Web.
enum SomniusTargetPlatform: Int32, CaseIterable {
    case macOS = 0
    case iOS = 1
    case android = 2
    case windows = 3
    case web = 4

    static var current: SomniusTargetPlatform {
        #if os(macOS)
        return .macOS
        #elseif os(iOS)
        return .iOS
        #else
        return .macOS
        #endif
    }
}

struct SomniusDisplayCapabilities {
    let supportsExtendedDynamicRange: Bool
    let maxEDRHeadroom: Double
    let backingScaleFactor: Double
    let platform: SomniusTargetPlatform

    @MainActor
    static func detectCurrent() -> SomniusDisplayCapabilities {
        #if os(macOS)
        let screen = NSScreen.main
        let maxEDR = Double(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0)
        let scale = Double(screen?.backingScaleFactor ?? 2.0)
        return SomniusDisplayCapabilities(
            supportsExtendedDynamicRange: maxEDR > 1.0,
            maxEDRHeadroom: maxEDR,
            backingScaleFactor: scale,
            platform: .macOS
        )
        #else
        return SomniusDisplayCapabilities(
            supportsExtendedDynamicRange: true,
            maxEDRHeadroom: 2.0,
            backingScaleFactor: 2.0,
            platform: .iOS
        )
        #endif
    }
}
