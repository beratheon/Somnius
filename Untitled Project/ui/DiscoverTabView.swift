import SwiftUI

// MARK: - Somnius Cinema Lounge (Reimagined Discover Experience)
/// Combines a live Hero Spotlight, Cinephile DNA Telemetry, Tonight's Screening Mood Oracle
/// with 35mm Ticket Stubs, a Curated Double Feature Composer, and editorial shelves.
struct DiscoverTabView: View {
    @ObservedObject var viewModel: ContentViewModel
    @ObservedObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared
    @ObservedObject private var letterboxdEngine = LetterboxdImportEngine.shared
    @ObservedObject private var seasonalEngine = SeasonalCinemaEngine.shared

    var onMediaSelected: (MediaItem) -> Void
    var onPlayMedia: ((MediaItem) -> Void)? = nil

    // Tonight's Screening (Projectionist Oracle) State
    @State private var selectedMood: ScreeningMood = .nocturnal
    @State private var selectedFormat: ScreeningFormat = .any
    @State private var selectedEra: ScreeningEra = .any
    @State private var dealtScreening: MediaItem? = nil
    @State private var seenDeals: Set<String> = []
    @State private var isSpinningReel: Bool = false

    // Double Feature Composer State
    @State private var doubleFeature: DoubleFeatureBill? = nil
    @State private var showDoubleFeature: Bool = true

    // Watchlist Roulette State
    @State private var roulettePicks: [MediaItem] = []

    private var dna: CinemaDNAProfile {
        TasteProfileEngine.analyze(
            history: watchlistManager.history,
            watchlist: watchlistManager.watchlist,
            favorites: watchlistManager.favorites,
            letterboxd: letterboxdEngine.profile
        )
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                // 1. Curated Hero Spotlight
                let heroItems = viewModel.discoverHeroItems
                if !heroItems.isEmpty {
                    HeroView(
                        items: heroItems,
                        onPlayTap: { item in
                            onPlayMedia?(item)
                        },
                        onDetailsTap: { item in
                            onMediaSelected(item)
                        }
                    )
                    .padding(.top, 14)
                }

                // 2. Cinema DNA Telemetry Ribbon
                cinemaDNARibbon
                    .padding(.horizontal, 28)

                // 2B. Living Letterboxd Vault (Star Histogram + 5★ Hall of Fame + Sync)
                if let lb = letterboxdEngine.profile, lb.totalLogged > 0 {
                    letterboxdVaultSection(profile: lb)
                        .padding(.horizontal, 28)
                }

                // 2C. Seasonal Cinema Pavilion (Winter Snow / Frosted Icy Showcase + 4-Season Switcher!)
                seasonalPavilionSection
                    .padding(.horizontal, 28)

                // 3. Tonight's Screening — The Somnius Projectionist (Interactive Mood Oracle)
                projectionistOracleSection
                    .padding(.horizontal, 28)

                // 4. Curated Double Feature Marquee
                if showDoubleFeature, let bill = doubleFeature {
                    doubleFeatureSection(bill: bill)
                        .padding(.horizontal, 28)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // 4B. Watchlist Roulette ("Spin 3 From Your Unwatched Watchlist")
                if !combinedUnwatchedWatchlist.isEmpty {
                    watchlistRouletteSection
                        .padding(.horizontal, 28)
                }

                // 4C. Auteur Study (Director Spotlight)
                auteurSpotlightSection
                    .padding(.horizontal, 28)

                // 4D. Blindspot Challenge (Unseen Masterpieces in the Canon vs Your Watched History!)
                let blindspots = seasonalEngine.computeBlindspots(canonPool: canonPool)
                if blindspots.totalCount >= 8 && !blindspots.unseenItems.isEmpty {
                    blindspotChallengeSection(report: blindspots)
                        .padding(.horizontal, 28)
                }

                // 5. Live Algorithmic Editorial Shelves
                VStack(alignment: .leading, spacing: 36) {
                    let tasteItems = !seasonalEngine.tailoredTasteItems.isEmpty
                        ? seasonalEngine.tailoredTasteItems
                        : (viewModel.curatedCollections.first?.items ?? [])
                    if !tasteItems.isEmpty {
                        discoverSection(
                            eyebrow: "LIVE DNA ALGORITHM",
                            title: "Curated For Your Taste",
                            subtitle: "Dynamically ranked unseen cinema calibrated to your Letterboxd & screening DNA",
                            items: tasteItems
                        )
                    }

                    if let anchor = seasonalEngine.becauseYouLovedAnchor, !seasonalEngine.becauseYouLovedItems.isEmpty {
                        discoverSection(
                            eyebrow: "LIVE RESONANCE",
                            title: "Because You Watched \(anchor.title)",
                            subtitle: "Live TMDB recommendation graph echoing its tone, rhythm & visual grammar",
                            items: seasonalEngine.becauseYouLovedItems
                        )
                    }

                    let canonItems = !seasonalEngine.acclaimedCanonItems.isEmpty
                        ? seasonalEngine.acclaimedCanonItems
                        : viewModel.topRatedMovies
                    if !canonItems.isEmpty {
                        discoverSection(
                            eyebrow: "LIVE CANON",
                            title: "Critics' Choice & Masterpieces",
                            subtitle: "Bayesian-ranked acclaimed cinema prioritized with your unseen masterpieces first",
                            items: canonItems
                        )
                    }

                    if !seasonalEngine.hiddenGemsItems.isEmpty {
                        discoverSection(
                            eyebrow: "UNDERSEEN CULT ALGORITHM",
                            title: "Hidden Gems & Cult Hits",
                            subtitle: "High-craft overlooked cinema outside the mainstream radar — refreshed live",
                            items: seasonalEngine.hiddenGemsItems
                        )
                    }
                }
                .padding(.horizontal, 28)

                Spacer(minLength: 60)
            }
        }
        .onAppear {
            if dealtScreening == nil {
                dealNewScreening(animated: false)
            }
            if doubleFeature == nil {
                regenerateDoubleFeature(anchor: nil)
            }
            if roulettePicks.isEmpty {
                spinWatchlistRoulette()
            }
            Task {
                await seasonalEngine.loadCurrentSeason(force: false)
                await seasonalEngine.loadLiveDiscoverShelves(force: false)
                await seasonalEngine.loadActiveAuteurFilms()
            }
        }
        .onChange(of: letterboxdEngine.profile?.totalLogged ?? 0) { _ in
            Task {
                await seasonalEngine.loadCurrentSeason(force: true)
                await seasonalEngine.loadLiveDiscoverShelves(force: true)
            }
        }
        .onChange(of: viewModel.liveCatalogs.count) { _ in
            if dealtScreening == nil {
                dealNewScreening(animated: false)
            }
            if doubleFeature == nil {
                regenerateDoubleFeature(anchor: nil)
            }
        }
        .onChange(of: watchlistManager.watchlist.count) { _ in
            if roulettePicks.isEmpty {
                spinWatchlistRoulette()
            }
        }
    }

    // MARK: - Cinema DNA Ribbon
    private var cinemaDNARibbon: some View {
        HStack(spacing: 20) {
            // Archetype Emblem
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(dna.accentTone.color.opacity(0.18))
                        .frame(width: 48, height: 48)
                        .overlay(
                            Circle().stroke(dna.accentTone.color.opacity(0.45), lineWidth: 1)
                        )
                    Image(systemName: dna.archetypeIcon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(dna.accentTone.color)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("YOUR CINEMA DNA")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(1.4)
                            .foregroundColor(dna.accentTone.color)
                        if let lbUser = dna.letterboxdUsername, !lbUser.isEmpty {
                            Text("LETTERBOXD · @\(lbUser)")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(SoftTone.sage.color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SoftTone.sage.color.opacity(0.14))
                                .clipShape(Capsule())
                        } else if dna.letterboxdLoggedCount > 0 {
                            Text("LETTERBOXD · \(dna.letterboxdLoggedCount) FILMS")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(SoftTone.sage.color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SoftTone.sage.color.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    Text(dna.archetypeTitle)
                        .font(.custom("Baskerville", size: 22))
                        .foregroundColor(.white)
                    Text(dna.archetypeSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 16)

            // Live Telemetry Metrics
            HStack(spacing: 22) {
                dnaMetric(
                    value: dna.totalHoursWatched >= 1 ? String(format: "%.1fh", dna.totalHoursWatched) : "\(dna.titlesWatched)",
                    label: dna.totalHoursWatched >= 1 ? "Screened" : "In Journal"
                )
                dividerDot
                dnaMetric(
                    value: String(format: "%.1f ★", dna.averageRating),
                    label: "Taste Bar"
                )
                dividerDot
                dnaMetric(
                    value: dna.favoriteDecade,
                    label: "Peak Era"
                )
                dividerDot
                // Film vs Series Balance Bar
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("\(Int(dna.filmRatio * 100))% Film")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                        Text("· \(100 - Int(dna.filmRatio * 100))% Series")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [dna.accentTone.color, SoftTone.mist.color],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(8, geo.size.width * CGFloat(dna.filmRatio)))
                        }
                    }
                    .frame(width: 118, height: 5)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [dna.accentTone.color.opacity(0.30), Color.white.opacity(0.08)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 1
                        )
                )
        )
    }

    private func dnaMetric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.white.opacity(0.45))
        }
    }

    private var dividerDot: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: 26)
    }

    // MARK: - Tonight's Screening (Projectionist Mood Oracle + 35mm Ticket)
    private var projectionistOracleSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("THE SOMNIUS PROJECTIONIST")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.6)
                        .foregroundColor(selectedMood.tone.color)
                    Text("Tonight's Screening")
                        .font(.custom("Baskerville", size: 30))
                        .foregroundColor(.white)
                    Text(selectedMood.tagline)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.55))
                }

                Spacer()

                // Era & Format Compact Controls
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(ScreeningFormat.allCases) { fmt in
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedFormat = fmt
                                    dealNewScreening(animated: true)
                                }
                            }) {
                                Text(fmt.rawValue)
                                    .font(.system(size: 11.5, weight: selectedFormat == fmt ? .bold : .medium))
                                    .foregroundColor(selectedFormat == fmt ? .black : .white.opacity(0.7))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(selectedFormat == fmt ? Color.white : Color.clear)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())

                    HStack(spacing: 4) {
                        ForEach(ScreeningEra.allCases) { era in
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedEra = era
                                    dealNewScreening(animated: true)
                                }
                            }) {
                                Text(era.rawValue)
                                    .font(.system(size: 11.5, weight: selectedEra == era ? .bold : .medium))
                                    .foregroundColor(selectedEra == era ? .black : .white.opacity(0.7))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(selectedEra == era ? Color.white : Color.clear)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                }
            }

            // Mood Selector Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ScreeningMood.allCases) { mood in
                        let isSelected = selectedMood == mood
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                selectedMood = mood
                                seenDeals.removeAll()
                                dealNewScreening(animated: true)
                            }
                        }) {
                            HStack(spacing: 7) {
                                Image(systemName: mood.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(isSelected ? .black : mood.tone.color)
                                Text(mood.rawValue)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(isSelected ? .black : .white.opacity(0.85))
                            }
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .background(
                                Capsule()
                                    .fill(isSelected ? mood.tone.color : Color.white.opacity(0.06))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.clear : Color.white.opacity(0.12), lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 35mm Screening Ticket Card
            if let pick = dealtScreening {
                screeningTicketCard(item: pick)
            } else {
                HStack {
                    Spacer()
                    VStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("Loading reels for tonight's screening…")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.55))
                    }
                    .padding(.vertical, 44)
                    Spacer()
                }
                .background(Color.white.opacity(0.03))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    private func screeningTicketCard(item: MediaItem) -> some View {
        HStack(spacing: 0) {
            // Left: High-res Cinema Poster / Backdrop Frame
            ZStack(alignment: .bottomLeading) {
                CachedImage(url: item.backdropUrl ?? item.posterUrl, maxPixel: 1200)
                    .id(item.id)
                    .frame(width: 390, height: 226)
                    .clipped()

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.85)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                HStack(spacing: 8) {
                    Text("ADMIT ONE")
                        .font(.system(size: 9.5, weight: .black, design: .monospaced))
                        .tracking(1.6)
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(selectedMood.tone.color)
                        .clipShape(Capsule())

                    Text("REEL #\(abs(item.id.hashValue) % 89 + 11)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(14)
            }
            .frame(width: 390, height: 226)
            .clipped()

            // Perforated Vertical Ticket Stub Divider
            VStack(spacing: 6) {
                ForEach(0..<16, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1.5, height: 7)
                }
            }
            .frame(width: 18)
            .padding(.vertical, 10)

            // Right: Ticket Details & Instant Controls
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(item.type == .series ? "SERIES" : "FEATURE FILM")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.3)
                        .foregroundColor(selectedMood.tone.color)

                    if let yr = item.releaseYear {
                        Text("·").foregroundColor(.white.opacity(0.3))
                        Text(String(yr))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                    }

                    if let r = item.rating, r > 0 {
                        Text("·").foregroundColor(.white.opacity(0.3))
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill").font(.system(size: 9))
                            Text(String(format: "%.1f", r))
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(SoftTone.sand.color)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 10))
                        Text("Ends ~\(CinemaOracleEngine.estimatedFinishClock(for: item))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Capsule())
                }

                Text(item.title)
                    .font(.custom("Baskerville-Bold", size: 28))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(
                    (item.description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? item.description!
                        : "Selected by the Somnius Projectionist for tonight's \(selectedMood.rawValue.lowercased()) mood."
                )
                .font(.system(size: 12.5))
                .foregroundColor(.white.opacity(0.70))
                .lineLimit(3)
                .lineSpacing(3)

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    Button(action: {
                        if let play = onPlayMedia {
                            play(item)
                        } else {
                            onMediaSelected(item)
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text("Start Screening")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Color.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .shiningRise(tint: .white, isWhitePlay: true)

                    Button(action: {
                        onMediaSelected(item)
                    }) {
                        Text("Details")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.09))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        dealNewScreening(animated: true)
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "dice.fill")
                                .font(.system(size: 11.5))
                                .rotationEffect(.degrees(isSpinningReel ? 360 : 0))
                            Text("Deal Another")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(selectedMood.tone.color)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(selectedMood.tone.color.opacity(0.13))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(selectedMood.tone.color.opacity(0.32), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)

                    if item.type == .movie {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                showDoubleFeature = true
                                regenerateDoubleFeature(anchor: item)
                            }
                        }) {
                            HStack(spacing: 5) {
                                Image(systemName: "film.stack")
                                    .font(.system(size: 11))
                                Text("Pair Double Bill")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.05))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
        }
        .frame(height: 226)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.88))
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [selectedMood.tone.color.opacity(0.40), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 10)
    }

    // MARK: - Curated Double Feature Marquee
    private func doubleFeatureSection(bill: DoubleFeatureBill) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CURATED DOUBLE FEATURE")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.6)
                        .foregroundColor(SoftTone.sand.color)
                    HStack(spacing: 10) {
                        Text(bill.themeName)
                            .font(.custom("Baskerville", size: 24))
                            .foregroundColor(.white)
                        Text("~\(bill.estimatedTotalMinutes / 60)h \(bill.estimatedTotalMinutes % 60)m · Ends ~\(bill.estimatedEndTimeString)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.55))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                    }
                }

                Spacer()

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        regenerateDoubleFeature(anchor: nil)
                    }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11, weight: .bold))
                        Text("Shuffle Pairing")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.82))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 16) {
                doubleFeatureCard(label: "FEATURE I · OPENING", item: bill.opener)

                // Intermission Badge
                VStack(spacing: 6) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 13))
                        .foregroundColor(SoftTone.sand.color)
                    Text("10m")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.75))
                    Text("INTERMISSION")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(1.0)
                        .foregroundColor(.white.opacity(0.4))
                }
                .frame(width: 82)

                doubleFeatureCard(label: "FEATURE II · MIDNIGHT", item: bill.midnightFeature)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1)
                )
        )
    }

    private func doubleFeatureCard(label: String, item: MediaItem) -> some View {
        Button(action: { onMediaSelected(item) }) {
            HStack(spacing: 14) {
                UniversalPosterImage(item: item, maxPixel: 300)
                    .frame(width: 72, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.white.opacity(0.15), lineWidth: 0.8)
                    )

                VStack(alignment: .leading, spacing: 5) {
                    Text(label)
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(1.2)
                        .foregroundColor(SoftTone.sand.color)

                    Text(item.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        if let yr = item.releaseYear {
                            Text(String(yr))
                        }
                        if let r = item.rating, r > 0 {
                            Text("·")
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill").font(.system(size: 8))
                                Text(String(format: "%.1f", r))
                            }
                            .foregroundColor(SoftTone.sand.color)
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))

                    Spacer(minLength: 2)

                    HStack(spacing: 8) {
                        if let play = onPlayMedia {
                            Button(action: { play(item) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "play.fill").font(.system(size: 9))
                                    Text("Play").font(.system(size: 11, weight: .bold))
                                }
                                .foregroundColor(.black)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Color.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Inspect →")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Editorial Shelf
    private func discoverSection(eyebrow: String, title: String, subtitle: String, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(eyebrow)
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(1.5)
                    .foregroundColor(paletteEngine.currentPalette.luminousAccent.opacity(0.85))
                Text(title)
                    .font(.custom("Baskerville", size: 25))
                    .foregroundColor(.white)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.52))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(items) { item in
                        MoviePosterCard(item: item, posterWidth: 196, posterHeight: 294) {
                            onMediaSelected(item)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Actions
    private func dealNewScreening(animated: Bool) {
        if animated {
            withAnimation(.easeInOut(duration: 0.45)) {
                isSpinningReel.toggle()
            }
        }
        let pick = CinemaOracleEngine.pickScreening(
            mood: selectedMood,
            format: selectedFormat,
            era: selectedEra,
            catalogs: viewModel.liveCatalogs,
            watchlist: watchlistManager.watchlist,
            excludingIDs: seenDeals
        )
        if let pick {
            seenDeals.insert(pick.id)
            withAnimation(.easeInOut(duration: 0.28)) {
                dealtScreening = pick
            }
            AmbientPaletteEngine.shared.extract(from: pick.backdropUrl ?? pick.posterUrl)
        }
    }

    private func regenerateDoubleFeature(anchor: MediaItem?) {
        doubleFeature = CinemaOracleEngine.buildDoubleFeature(
            anchor: anchor,
            catalogs: viewModel.liveCatalogs,
            watchlist: watchlistManager.watchlist
        )
    }

    // MARK: - Helpers for New Discover Sections
    private var combinedUnwatchedWatchlist: [MediaItem] {
        var out: [MediaItem] = []
        var seen = Set<String>()
        let allWL = watchlistManager.watchlist + (letterboxdEngine.profile?.resolvedWatchlist ?? [])
        for item in allWL {
            if item.type == .movie && (watchlistManager.isMovieWatched(item) || letterboxdEngine.letterboxdEntry(for: item) != nil) {
                continue
            }
            if seen.insert(item.id).inserted {
                out.append(item)
            }
        }
        return out
    }

    private var canonPool: [MediaItem] {
        var pool: [MediaItem] = []
        pool.append(contentsOf: viewModel.topRatedMovies)
        for cat in viewModel.liveCatalogs where cat.category == "Top Rated & IMDb" || cat.name.contains("1001") || cat.name.contains("A24") {
            pool.append(contentsOf: cat.items)
        }
        return pool
    }

    private func spinWatchlistRoulette() {
        let pool = combinedUnwatchedWatchlist
        guard !pool.isEmpty else {
            roulettePicks = []
            return
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            roulettePicks = Array(pool.shuffled().prefix(3))
        }
    }

    // MARK: - Living Letterboxd Vault (Star Distribution + 5★ Hall of Fame + Sync)
    private func letterboxdVaultSection(profile: LetterboxdProfileData) -> some View {
        let histogram = letterboxdEngine.starHistogram
        let hallOfFame = profile.resolvedFavorites

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 1.0, green: 0.50, blue: 0.0)).frame(width: 8, height: 8)
                    Circle().fill(Color(red: 0.0, green: 0.88, blue: 0.33)).frame(width: 8, height: 8)
                    Circle().fill(Color(red: 0.25, green: 0.74, blue: 0.96)).frame(width: 8, height: 8)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.username != nil ? "LETTERBOXD ARCHIVE · @\(profile.username!.uppercased())" : "YOUR LETTERBOXD ARCHIVE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundColor(SoftTone.sage.color)
                    Text("Your 5★ Hall of Fame & Rating Pulse")
                        .font(.custom("Baskerville-Bold", size: 22))
                        .foregroundColor(.white)
                }

                Spacer()

                // Compact Live Counters
                HStack(spacing: 16) {
                    vaultStat(value: "\(profile.totalLogged)", label: "Watched", color: SoftTone.sage.color)
                    vaultStat(value: "\(profile.ratedCount)", label: "Rated", color: SoftTone.sand.color)
                    vaultStat(value: "\(profile.likedCount)", label: "Liked ♥", color: Color(red: 1.0, green: 0.48, blue: 0.35))
                    vaultStat(value: "\(profile.watchlistCount)", label: "Watchlist", color: SoftTone.mist.color)
                }

                Button(action: {
                    Task {
                        await letterboxdEngine.syncLibraryToSomnius(maxWatchlistBatch: 60, maxWatchedBatch: 60)
                    }
                }) {
                    HStack(spacing: 5) {
                        if letterboxdEngine.isSyncingLibrary {
                            ProgressView().controlSize(.mini).scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(letterboxdEngine.isSyncingLibrary ? "Syncing…" : "Sync Lists")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(SoftTone.sage.color)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(SoftTone.sage.color.opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(SoftTone.sage.color.opacity(0.32), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(letterboxdEngine.isSyncingLibrary)
            }

            // Star Rating Histogram Spark-Bars
            if !histogram.isEmpty {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(histogram) { bucket in
                        VStack(spacing: 5) {
                            Text("\(bucket.count)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(.white.opacity(0.65))
                            GeometryReader { geo in
                                VStack {
                                    Spacer()
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [SoftTone.sage.color, SoftTone.mist.color.opacity(0.65)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .frame(height: max(5, geo.size.height * CGFloat(bucket.fraction)))
                                }
                            }
                            .frame(height: 36)
                            Text(bucket.label)
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(.white.opacity(0.45))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.03))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // 5★ Hall of Fame Horizontal Poster Strip
            if !hallOfFame.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(hallOfFame.prefix(16)) { film in
                            MoviePosterCard(item: film, posterWidth: 142, posterHeight: 213) {
                                onMediaSelected(film)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(22)
        .background(
            LinearGradient(
                colors: [SoftTone.sage.color.opacity(0.08), Color.white.opacity(0.025)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SoftTone.sage.color.opacity(0.22), lineWidth: 1))
    }

    private func vaultStat(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundColor(color)
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(.white.opacity(0.48))
        }
    }

    // MARK: - Seasonal Cinema Pavilion (Winter Snow / Icy Atmosphere + 4-Season Switcher!)
    private var seasonalPavilionSection: some View {
        let season = seasonalEngine.activeSeason
        let items = seasonalEngine.seasonalItems[season] ?? []

        return ZStack {
            // Frosted Seasonal Gradient Canvas
            LinearGradient(
                colors: season.backdropGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle icy / seasonal radial atmospheric bloom
            RadialGradient(
                colors: [season.accentColor.opacity(0.20), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 460
            )

            // Real-time 30fps Snowflakes / Petals / Fireflies / Leaves Overlay!
            SeasonalParticlesCanvas(season: season, particleCount: 52)

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Image(systemName: season.icon)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(season.accentColor)
                            Text(season.eyebrow)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .tracking(1.6)
                                .foregroundColor(season.accentColor)
                        }
                        Text(season.headline)
                            .font(.custom("Baskerville-Bold", size: 28))
                            .foregroundColor(.white)
                        Text(season.subtitle)
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.66))
                    }

                    Spacer()

                    // Current Calendar Season Live Pill + Shuffle (strictly locked to the season we are in right now)
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: season.icon)
                                .font(.system(size: 10.5, weight: .bold))
                            Text("\(season.rawValue) · Live")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(season.accentColor)
                        .clipShape(Capsule())

                        Button(action: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                seasonalEngine.shuffleActiveSeason()
                            }
                        }) {
                            Image(systemName: "shuffle")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(season.accentColor)
                                .frame(width: 28, height: 28)
                                .background(season.accentColor.opacity(0.16))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(season.accentColor.opacity(0.35), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .help("Refresh live \(season.rawValue) picks")
                    }
                }

                if seasonalEngine.isLoadingSeason && items.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(season.accentColor)
                        Text("Curating \(season.rawValue.lowercased()) cinema…")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .padding(.vertical, 40)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(items) { item in
                                MoviePosterCard(item: item, posterWidth: 168, posterHeight: 252) {
                                    onMediaSelected(item)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(24)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [season.accentColor.opacity(0.45), season.secondaryColor.opacity(0.15), Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: season.accentColor.opacity(0.14), radius: 24, x: 0, y: 10)
    }

    // MARK: - Watchlist Roulette ("Spin 3 From Your Unwatched Watchlist")
    private var watchlistRouletteSection: some View {
        let picks = roulettePicks.isEmpty ? Array(combinedUnwatchedWatchlist.prefix(3)) : roulettePicks
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("WATCHLIST ROULETTE · \(combinedUnwatchedWatchlist.count) UNWATCHED")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundColor(SoftTone.sand.color)
                    Text("Can't Decide? Pick One From Your Queue")
                        .font(.custom("Baskerville-Bold", size: 22))
                        .foregroundColor(.white)
                }

                Spacer()

                Button(action: spinWatchlistRoulette) {
                    HStack(spacing: 6) {
                        Image(systemName: "die.face.5.fill")
                            .font(.system(size: 12))
                        Text("Spin 3 New")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(SoftTone.sand.color)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 16) {
                ForEach(picks) { item in
                    HStack(spacing: 14) {
                        UniversalPosterImage(item: item, maxPixel: 420)
                            .frame(width: 78, height: 117)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.8))

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title)
                                .font(.custom("Baskerville-Bold", size: 16))
                                .foregroundColor(.white)
                                .lineLimit(2)

                            HStack(spacing: 6) {
                                if let y = item.releaseYear {
                                    Text("\(y)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.white.opacity(0.55))
                                }
                                if let r = item.rating, r > 0 {
                                    Text(String(format: "★ %.1f", r))
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(SoftTone.sand.color)
                                }
                                Text("Ends ~\(CinemaOracleEngine.estimatedFinishClock(for: item))")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.45))
                            }

                            Spacer(minLength: 2)

                            HStack(spacing: 8) {
                                if let play = onPlayMedia {
                                    Button(action: { play(item) }) {
                                        HStack(spacing: 4) {
                                            Image(systemName: "play.fill").font(.system(size: 9.5))
                                            Text("Play").font(.system(size: 11, weight: .bold))
                                        }
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5.5)
                                        .background(Color.white)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button(action: { onMediaSelected(item) }) {
                                    Text("Details")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.8))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5.5)
                                        .background(Color.white.opacity(0.08))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
                }
            }
        }
        .padding(22)
        .background(Color.white.opacity(0.028))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SoftTone.sand.color.opacity(0.20), lineWidth: 1))
    }

    // MARK: - Auteur Study (Director Spotlight)
    private var auteurSpotlightSection: some View {
        let auteur = seasonalEngine.activeAuteur
        let films = seasonalEngine.auteurFilms[auteur.id] ?? []
        let seenByUser = films.filter { watchlistManager.isMovieWatched($0) || letterboxdEngine.letterboxdEntry(for: $0) != nil }.count

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("AUTEUR STUDY · \(auteur.era.uppercased())")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(1.4)
                            .foregroundColor(auteur.tone.color)
                        if !films.isEmpty {
                            Text("\(seenByUser)/\(films.count) SEEN")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(SoftTone.sage.color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SoftTone.sage.color.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    Text(auteur.name)
                        .font(.custom("Baskerville-Bold", size: 26))
                        .foregroundColor(.white)
                    Text(auteur.signature)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.56))
                }

                Spacer()

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        seasonalEngine.cycleNextAuteur()
                    }
                }) {
                    HStack(spacing: 5) {
                        Text("Next Director")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundColor(auteur.tone.color)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(auteur.tone.color.opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(auteur.tone.color.opacity(0.32), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }

            if seasonalEngine.isLoadingAuteur && films.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(auteur.tone.color)
                    Text("Loading \(auteur.name)'s filmography…")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(.vertical, 28)
            } else if !films.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(films) { film in
                            MoviePosterCard(item: film, posterWidth: 164, posterHeight: 246) {
                                onMediaSelected(film)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(22)
        .background(
            LinearGradient(
                colors: [auteur.tone.color.opacity(0.08), Color.white.opacity(0.025)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(auteur.tone.color.opacity(0.22), lineWidth: 1))
    }

    // MARK: - Blindspot Challenge (Unseen Masterpieces vs Your Watched Library!)
    private func blindspotChallengeSection(report: CanonBlindspotReport) -> some View {
        let pct = Int((report.completionFraction * 100.0).rounded())
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BLINDSPOT CHALLENGE · UNSEEN CANON")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundColor(SoftTone.lavender.color)
                    Text("Iconic Masterpieces You Haven't Seen Yet")
                        .font(.custom("Baskerville-Bold", size: 22))
                        .foregroundColor(.white)
                    Text("Filtered against your \(max(watchlistManager.watchedMovieItems.count, letterboxdEngine.profile?.totalLogged ?? 0)) watched films — every title below is fresh.")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.54))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(report.seenCount) / \(report.totalCount) Canon Seen (\(pct)%)")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(SoftTone.lavender.color)

                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10)).frame(width: 170, height: 6)
                        Capsule()
                            .fill(LinearGradient(colors: [SoftTone.lavender.color, SoftTone.sage.color], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, 170 * CGFloat(report.completionFraction)), height: 6)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(report.unseenItems.prefix(20)) { item in
                        MoviePosterCard(item: item, posterWidth: 168, posterHeight: 252) {
                            onMediaSelected(item)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(22)
        .background(Color.white.opacity(0.028))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SoftTone.lavender.color.opacity(0.22), lineWidth: 1))
    }
}
