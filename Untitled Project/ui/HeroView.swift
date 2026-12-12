import SwiftUI
import Combine

struct HeroView: View {
    let items: [MediaItem]
    var onPlayTap: ((MediaItem) -> Void)? = nil
    var onDetailsTap: ((MediaItem) -> Void)? = nil

    @State private var currentIndex: Int = 0
    @State private var isHovering: Bool = false
    @State private var slideProgress: CGFloat = 0.0
    @State private var kenBurnsActive: Bool = false
    @State private var tickTimer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    @StateObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared
    @State private var logoURL: URL? = nil
    @State private var isLoadingLogo: Bool = true
    @State private var prefetchedLogos: [String: URL] = [:]
    @State private var resolvedLogoIDs: Set<String> = []

    private let slideDuration: Double = 7.5
    private let tmdbService = TMDBService()

    var currentItem: MediaItem? {
        guard !items.isEmpty else { return nil }
        return items[currentIndex % items.count]
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 1. Living Cinema Backdrop Layer with Gentle Ken Burns Drift
            if let item = currentItem {
                ZStack {
                    CachedImage(url: item.backdropUrl ?? item.posterUrl, maxPixel: 1600)
                        .id(item.id)
                        .transition(.opacity.animation(.easeInOut(duration: 0.55)))
                        .contrast(isHovering ? 1.04 : 1.02)
                        .saturation(isHovering ? 1.08 : 1.02)
                        .brightness(isHovering ? 0.02 : 0.0)
                        .scaleEffect(isHovering ? 1.035 : (kenBurnsActive ? 1.03 : 1.0))
                        .animation(.easeInOut(duration: isHovering ? 0.35 : slideDuration), value: isHovering)
                        .animation(.easeInOut(duration: slideDuration), value: kenBurnsActive)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 530)
                .clipped()
            }

            // 2. Cinematic Progressive Vignettes
            LinearGradient(
                colors: [
                    Color.clear,
                    Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.35),
                    Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.94),
                    Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.62),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 760)

            // Subtle ambient rim glow tinted by extracted film palette
            LinearGradient(
                colors: [
                    paletteEngine.currentPalette.luminousAccent.opacity(0.14),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .center
            )
            .allowsHitTesting(false)

            // 3. Cinema Metadata & Action Controls
            VStack(alignment: .leading, spacing: 14) {
                if let item = currentItem {
                    // Eyebrow: Featured pill, type, year, rating, estimated finish clock
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(paletteEngine.currentPalette.luminousAccent)
                                .frame(width: 6, height: 6)
                                .shadow(color: paletteEngine.currentPalette.luminousAccent.opacity(0.9), radius: 4)
                            Text("FEATURED")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.4)
                                .foregroundColor(.white.opacity(0.88))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))

                        Text(item.type == .series ? "SERIES" : "FILM")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(1.4)
                            .foregroundColor(.white.opacity(0.65))

                        if let date = item.releaseDate {
                            Text("·").foregroundColor(.white.opacity(0.3))
                            Text(String(Calendar.current.component(.year, from: date)))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.65))
                        }

                        if let rating = item.rating, rating > 0 {
                            Text("·").foregroundColor(.white.opacity(0.3))
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill").font(.system(size: 8.5))
                                Text(String(format: "%.1f", rating)).font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(SoftTone.sand.color)
                        }

                        Text("·").foregroundColor(.white.opacity(0.3))
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 9))
                            Text("Ends ~\(CinemaOracleEngine.estimatedFinishClock(for: item))")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .foregroundColor(.white.opacity(0.55))
                    }

                    // Logo Art Header — NEVER flash plain text while logo art is resolving!
                    Group {
                        if let logo = logoURL {
                            CachedImage(url: logo, maxPixel: 900, contentMode: .fit, transparentBackground: true)
                                .id(logo.absoluteString)
                                .frame(maxWidth: 440, maxHeight: 98, alignment: .leading)
                                .shadow(color: .black.opacity(0.85), radius: 12, x: 0, y: 4)
                                .transition(.opacity.animation(.easeOut(duration: 0.2)))
                        } else if !isLoadingLogo {
                            Text(item.title)
                                .font(.custom("Baskerville-Bold", size: 42))
                                .foregroundColor(.white)
                                .lineLimit(2)
                                .shadow(color: .black.opacity(0.85), radius: 8, x: 0, y: 3)
                                .transition(.opacity.animation(.easeOut(duration: 0.2)))
                        } else {
                            // Reserved transparent slot while 80ms single-shot logo resolves (zero text-to-logo flicker!)
                            Color.clear
                                .frame(maxWidth: 440, maxHeight: 98, alignment: .leading)
                        }
                    }
                    .frame(height: 98, alignment: .bottomLeading)

                    // Synopsis
                    if let desc = item.description, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundColor(.white.opacity(0.86))
                            .lineLimit(3)
                            .lineSpacing(3.5)
                            .frame(maxWidth: 620, alignment: .leading)
                            .shadow(color: .black.opacity(0.75), radius: 4, x: 0, y: 2)
                    }

                    // Action Buttons Row
                    HStack(spacing: 12) {
                        // Primary Play Button (when play handler is available) or Details
                        if let onPlay = onPlayTap {
                            Button(action: {
                                onPlay(item)
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Play Now")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                .foregroundColor(.black)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 12)
                                .background(Color.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PlainButtonStyle())
                            .modifier(ShiningRisingModifier(tintColor: .white, isWhitePlayButton: true))

                            if let onDetails = onDetailsTap {
                                Button(action: {
                                    onDetails(item)
                                }) {
                                    HStack(spacing: 7) {
                                        Image(systemName: "info.circle")
                                            .font(.system(size: 13.5, weight: .semibold))
                                        Text("Details")
                                            .font(.system(size: 13.5, weight: .semibold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 1))
                                }
                                .buttonStyle(PlainButtonStyle())
                                .modifier(ShiningNavModifier())
                            }
                        } else {
                            Button(action: {
                                onDetailsTap?(item)
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 14, weight: .bold))
                                    Text("Details")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                .foregroundColor(.black)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 12)
                                .background(Color.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PlainButtonStyle())
                            .modifier(ShiningRisingModifier(tintColor: .white, isWhitePlayButton: true))
                        }

                        // Watchlist Button
                        let isSaved = watchlistManager.isWatchlisted(id: item.id)
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                watchlistManager.toggleWatchlist(item)
                            }
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: isSaved ? "checkmark" : "plus")
                                    .font(.system(size: 13, weight: .bold))
                                Text(isSaved ? "In Watchlist" : "Watchlist")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(isSaved ? SoftTone.sand.color : .white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(
                                    isSaved ? SoftTone.sand.color.opacity(0.45) : Color.white.opacity(0.18),
                                    lineWidth: 1
                                )
                            )
                        }
                        .buttonStyle(PlainButtonStyle())
                        .modifier(ShiningNavModifier())

                        Spacer()

                        // Animated Progress Slide Indicators
                        if items.count > 1 {
                            HStack(spacing: 6) {
                                ForEach(0..<items.count, id: \.self) { idx in
                                    let isActive = idx == (currentIndex % items.count)
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.white.opacity(0.24))
                                            .frame(width: isActive ? 34 : 7, height: 5.5)

                                        if isActive {
                                            Capsule()
                                                .fill(Color.white)
                                                .frame(width: max(6, 34 * slideProgress), height: 5.5)
                                        }
                                    }
                                    .animation(.easeInOut(duration: 0.28), value: currentIndex)
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.4)) {
                                            currentIndex = idx
                                            slideProgress = 0
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 38)
            .padding(.bottom, 34)

            // Side Navigation Chevrons (Appear on Hover)
            if items.count > 1 && isHovering {
                HStack {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            currentIndex = (currentIndex - 1 + items.count) % items.count
                            slideProgress = 0
                        }
                    }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                    }
                    .buttonStyle(PlainButtonStyle())

                    Spacer()

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            currentIndex = (currentIndex + 1) % items.count
                            slideProgress = 0
                        }
                    }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 210)
                .transition(.opacity.animation(.easeInOut(duration: 0.2)))
            }
        }
        .frame(height: 530)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            paletteEngine.currentPalette.luminousAccent.opacity(0.26),
                            Color.white.opacity(0.10),
                            Color.white.opacity(0.05)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(
            color: paletteEngine.currentPalette.primary.opacity(0.18),
            radius: 30,
            x: 0,
            y: 14
        )
        .padding(.horizontal, 28)
        .onHover { hovering in
            isHovering = hovering
        }
        .onReceive(tickTimer) { _ in
            guard items.count > 1, !isHovering else { return }
            let step = CGFloat(0.1 / slideDuration)
            if slideProgress + step >= 1.0 {
                withAnimation(.easeInOut(duration: 0.6)) {
                    currentIndex = (currentIndex + 1) % items.count
                    slideProgress = 0
                }
            } else {
                slideProgress += step
            }
        }
        .onAppear {
            prefetchAllHeroAssets()
            syncHeroState()
        }
        .onChange(of: currentIndex) { _ in
            syncHeroState()
        }
        .onChange(of: items.count) { _ in
            if currentIndex >= items.count { currentIndex = 0 }
            prefetchAllHeroAssets()
            syncHeroState()
        }
    }

    private func prefetchAllHeroAssets() {
        let heroItems = Array(items.prefix(7))
        guard !heroItems.isEmpty else { return }

        // 1. Immediately warm all Hero backdrops into RAM in parallel
        let backdropURLs = heroItems.compactMap { $0.backdropUrl ?? $0.posterUrl }
        Task(priority: .userInitiated) {
            await ImagePipeline.shared.prefetch(urls: backdropURLs, maxPixel: 1600)
        }

        // 2. Immediately resolve & decode every Hero slide's logo art ahead of slide transitions!
        for slide in heroItems {
            if resolvedLogoIDs.contains(slide.id) { continue }
            Task(priority: .userInitiated) {
                let details = await tmdbService.fetchMediaLogoAndDetails(
                    id: slide.id,
                    imdbID: slide.imdbID,
                    type: slide.type,
                    title: slide.title,
                    year: slide.releaseYear
                )
                let chosenLogo = details.logoURL ?? slide.initialLogoURL
                if let logo = chosenLogo {
                    _ = await ImagePipeline.shared.image(for: logo, maxPixel: 900)
                }
                await MainActor.run {
                    self.resolvedLogoIDs.insert(slide.id)
                    if let logo = chosenLogo {
                        self.prefetchedLogos[slide.id] = logo
                    }
                    if self.currentItem?.id == slide.id {
                        self.logoURL = chosenLogo
                        self.isLoadingLogo = false
                    }
                }
            }
        }
    }

    private func syncHeroState() {
        slideProgress = 0
        kenBurnsActive = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            kenBurnsActive = true
        }
        loadLogo(for: currentItem)
        if let item = currentItem {
            AmbientPaletteEngine.shared.extract(from: item.backdropUrl ?? item.posterUrl)
        }
    }

    private func loadLogo(for item: MediaItem?) {
        guard let item = item else {
            self.logoURL = nil
            self.isLoadingLogo = false
            return
        }

        // 0ms instant RAM hit from prefetched Hero logos or TMDB extended cache!
        if let cachedLogo = prefetchedLogos[item.id]
            ?? TMDBService.cachedMediaDetails(id: item.id, imdbID: item.imdbID, type: item.type)?.logoURL {
            self.logoURL = cachedLogo
            self.isLoadingLogo = false
            return
        }

        if resolvedLogoIDs.contains(item.id) {
            self.logoURL = nil
            self.isLoadingLogo = false
            return
        }

        if let initial = item.initialLogoURL {
            self.logoURL = initial
            self.isLoadingLogo = false
            return
        }

        self.isLoadingLogo = true
        self.logoURL = nil

        Task {
            let details = await tmdbService.fetchMediaLogoAndDetails(
                id: item.id,
                imdbID: item.imdbID,
                type: item.type,
                title: item.title,
                year: item.releaseYear
            )
            let finalLogo = details.logoURL ?? item.initialLogoURL
            if let logo = finalLogo {
                _ = await ImagePipeline.shared.image(for: logo, maxPixel: 900)
            }
            await MainActor.run {
                self.resolvedLogoIDs.insert(item.id)
                if let logo = finalLogo {
                    self.prefetchedLogos[item.id] = logo
                }
                if currentItem?.id == item.id {
                    self.logoURL = finalLogo
                    self.isLoadingLogo = false
                }
            }
        }
    }
}
