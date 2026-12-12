import SwiftUI

struct ContentDiscoveryView: View {
    @ObservedObject var viewModel: ContentViewModel
    @StateObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var liveCatalogService = LiveCatalogService.shared
    @ObservedObject private var livingCatalogEngine = LivingCatalogEngine.shared
    var filterCategory: String = "All"
    var onMediaSelected: (MediaItem) -> Void
    var onOpenProfile: () -> Void
    var onOpenWatchlist: (() -> Void)? = nil
    var onPlayMedia: ((MediaItem) -> Void)? = nil
    var onPlayContinueWatching: ((WatchHistoryItem) -> Void)? = nil

    @State private var selectedCatalogCategory: String = "All"
    @State private var expandedCatalog: (title: String, items: [MediaItem])? = nil

    private let categories = [
        "All",
        "For You · Live",
        "Movies",
        "TV Shows",
        "Letterboxd & Curated",
        "Gemini AI & Custom",
        "Trending & Latest",
        "Top Rated & IMDb",
        "Networks & Studios",
        "Curated & Cult",
        "Cinema Decades",
        "My Watchlist"
    ]

    var body: some View {
        Group {
            if let expanded = expandedCatalog {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                expandedCatalog = nil
                            }
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 13, weight: .bold))
                                Text("Back to Discovery")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Text(expanded.title)
                            .font(.title2.weight(.bold))
                            .foregroundColor(.white)

                        Text("\(expanded.items.count) titles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white.opacity(0.5))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())

                        Spacer()
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 16)

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 216, maximum: 245), spacing: 22)], spacing: 26) {
                            ForEach(expanded.items) { item in
                                MoviePosterCard(item: item) {
                                    onMediaSelected(item)
                                }
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.bottom, 40)
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 32) {

                // 1. Search Results Mode
                if viewModel.isSearching || !viewModel.searchQuery.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text("Search Results for \"\(viewModel.searchQuery)\"")
                                .font(.title2.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                            Button("Clear") {
                                viewModel.clearSearch()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white.opacity(0.7))
                        }
                        .padding(.horizontal, 28)

                        if viewModel.isSearching {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(1.1)
                                Spacer()
                            }
                            .padding(.vertical, 40)
                        } else if viewModel.searchResults.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 36))
                                    .foregroundColor(.white.opacity(0.3))
                                Text("No movies or TV shows found matching \"\(viewModel.searchQuery)\"")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        } else {
                            if let topMatch = viewModel.searchResults.first {
                                BestMatchSpotlightCard(item: topMatch) {
                                    onMediaSelected(topMatch)
                                }
                                .padding(.horizontal, 28)
                            }

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 216, maximum: 245), spacing: 22)], spacing: 26) {
                                ForEach(viewModel.searchResults) { item in
                                    MoviePosterCard(item: item) {
                                        onMediaSelected(item)
                                    }
                                }
                            }
                            .padding(.horizontal, 28)
                        }
                    }
                } else {
                    // 2. Main Catalog Sections Mode
                    let heroItems = !viewModel.featuredHeroItems.isEmpty ? viewModel.featuredHeroItems : Array(viewModel.trendingMovies.prefix(6))
                    if !heroItems.isEmpty {
                        HeroView(
                            items: heroItems,
                            onPlayTap: onPlayMedia,
                            onDetailsTap: { selectedMedia in
                                onMediaSelected(selectedMedia)
                            }
                        )
                        .padding(.top, 14)
                    }

                    // Quiet sync indicator
                    HStack(spacing: 8) {
                        if liveCatalogService.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white.opacity(0.6))
                        }
                        Spacer()
                        Button(action: { viewModel.fetchContent() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.55))
                                .frame(width: 26, height: 26)
                                .background(Color.white.opacity(0.06))
                                .clipShape(Circle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Refresh catalogs")
                        .disabled(liveCatalogService.isSyncing)
                    }
                    .padding(.horizontal, 28)

                    // Category Filter Pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.self) { cat in
                                let isSelected = selectedCatalogCategory == cat
                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        selectedCatalogCategory = cat
                                    }
                                }) {
                                    Text(cat)
                                        .font(.system(size: 13, weight: .semibold))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 7)
                                        .background(isSelected ? Color.white : Color.white.opacity(0.08))
                                        .foregroundColor(isSelected ? .black : .white.opacity(0.85))
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .stroke(isSelected ? Color.clear : Color.white.opacity(0.12), lineWidth: 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 28)
                    }

                    if let user = viewModel.realDebridUser {
                        RealDebridUserBanner(user: user, onProfileTap: onOpenProfile)
                            .padding(.horizontal, 28)
                    }

                    // Continue Watching Section (Always visible if history exists)
                    if !watchlistManager.history.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("Continue Watching")
                                    .font(.title3.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Button("View All") {
                                    if let onOpenWatchlist = onOpenWatchlist {
                                        onOpenWatchlist()
                                    } else {
                                        onOpenProfile()
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white.opacity(0.6))
                            }
                            .padding(.horizontal, 28)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 16) {
                                    ForEach(watchlistManager.history.prefix(10)) { hist in
                                        ContinueWatchingCard(item: hist) {
                                            if let playHandler = onPlayContinueWatching {
                                                playHandler(hist)
                                            } else {
                                                onMediaSelected(hist.mediaItem)
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 28)
                            }
                        }
                    }

                    // Category-Filtered Content Rows
                    if selectedCatalogCategory == "My Watchlist" {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("My Watchlist (\(watchlistManager.watchlist.count))")
                                .font(.title3.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 28)

                            if watchlistManager.watchlist.isEmpty {
                                Text("Your watchlist is empty. Bookmark any title to add it here.")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.5))
                                    .padding(.horizontal, 28)
                                    .padding(.vertical, 24)
                            } else {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 216, maximum: 245), spacing: 22)], spacing: 26) {
                                    ForEach(watchlistManager.watchlist) { item in
                                        MoviePosterCard(item: item) {
                                            onMediaSelected(item)
                                        }
                                    }
                                }
                                .padding(.horizontal, 28)
                            }
                        }
                    } else {
                        // Regular / Filtered sections using live catalogs
                        let filteredCatalogs = viewModel.liveCatalogs.filter { cat in
                            cat.isEnabled && !cat.items.isEmpty && matchesCategoryFilter(catalog: cat, filter: selectedCatalogCategory)
                        }

                        if !filteredCatalogs.isEmpty {
                            ForEach(filteredCatalogs) { catalog in
                                ContentSection(
                                    title: catalogDisplayName(catalog),
                                    subtitle: catalog.subtitle,
                                    eyebrowBadge: catalogEyebrow(catalog),
                                    accentColor: catalogAccentColor(catalog),
                                    isLiveAuto: catalog.isAutoPersonalized,
                                    isRefreshingAuto: livingCatalogEngine.isRefreshing,
                                    items: catalog.items,
                                    onShuffleAuto: catalog.isAutoPersonalized ? {
                                        Task { await livingCatalogEngine.shuffleAndRefresh() }
                                    } : nil,
                                    onSeeAll: {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            expandedCatalog = (title: catalogDisplayName(catalog), items: catalog.items)
                                        }
                                    },
                                    onSelect: onMediaSelected
                                )
                            }
                        } else {
                            // Fallback if live sync is in progress on fresh run
                            if (selectedCatalogCategory == "All" || selectedCatalogCategory == "Movies") && !viewModel.trendingMovies.isEmpty {
                                ContentSection(
                                    title: "Trending Movies",
                                    items: viewModel.trendingMovies,
                                    onSeeAll: {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            expandedCatalog = (title: "Trending Movies", items: viewModel.trendingMovies)
                                        }
                                    },
                                    onSelect: onMediaSelected
                                )
                            }
                            if (selectedCatalogCategory == "All" || selectedCatalogCategory == "TV Shows") && !viewModel.popularSeries.isEmpty {
                                ContentSection(
                                    title: "Popular TV Series",
                                    items: viewModel.popularSeries,
                                    onSeeAll: {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            expandedCatalog = (title: "Popular TV Series", items: viewModel.popularSeries)
                                        }
                                    },
                                    onSelect: onMediaSelected
                                )
                            }
                            if (selectedCatalogCategory == "All" || selectedCatalogCategory == "Top Rated & IMDb") && !viewModel.topRatedMovies.isEmpty {
                                ContentSection(
                                    title: "Top Rated Masterpieces",
                                    items: viewModel.topRatedMovies,
                                    onSeeAll: {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            expandedCatalog = (title: "Top Rated Masterpieces", items: viewModel.topRatedMovies)
                                        }
                                    },
                                    onSelect: onMediaSelected
                                )
                            }
                            }
                        }
                    }
                }

                if viewModel.isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.1)
                        Text("Loading catalog...")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white.opacity(0.6))
                            .padding(.leading, 8)
                        Spacer()
                    }
                    .padding(.vertical, 40)
                }

                // MARK: - Main Page Aesthetic Footer (Somnius & TMDB Attribution)
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                        .background(Color.white.opacity(0.08))
                        .padding(.bottom, 6)

                    // Somnius community tagline (No © icon)
                    Text("2026 Somnius — built by the community, for the community.")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.white.opacity(0.42))
                        .tracking(0.2)

                    // TMDB Badge and Attribution
                    HStack(spacing: 12) {
                        // Official TMDB Logo Badge
                        HStack(spacing: 2) {
                            Text("TM")
                                .font(.system(size: 12, weight: .black, design: .rounded))
                                .foregroundColor(Color(red: 0.05, green: 0.71, blue: 0.83))
                            Text("DB")
                                .font(.system(size: 12, weight: .black, design: .rounded))
                                .foregroundColor(Color(red: 0.56, green: 0.81, blue: 0.54))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Color(red: 0.03, green: 0.15, blue: 0.22).opacity(0.9))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Color(red: 0.05, green: 0.71, blue: 0.83).opacity(0.35), lineWidth: 0.8)
                        )

                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundColor(.white.opacity(0.38))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 48)
            }
        }
    }
    .background(Color(red: 0.07, green: 0.07, blue: 0.08).ignoresSafeArea())
    .onAppear {
        selectedCatalogCategory = filterCategory
    }
    .onChange(of: filterCategory) { newCat in
        selectedCatalogCategory = newCat
    }
}

    private func matchesCategoryFilter(catalog: LiveCatalog, filter: String) -> Bool {
        switch filter {
        case "All":
            return true
        case "For You · Live":
            return catalog.isAutoPersonalized || catalog.category == "For You · Live"
        case "Movies":
            return catalog.type == "movie"
        case "TV Shows":
            return catalog.type == "series"
        case "Letterboxd & Curated":
            return catalog.category.contains("Letterboxd") || catalog.category.contains("Acclaimed") || catalog.category.contains("Studios") || catalog.id.contains("letterboxd") || catalog.category.contains("World Cinema") || (catalog.sourceBadge ?? "").contains("LETTERBOXD")
        case "Gemini AI & Custom":
            return catalog.isUserCustom || catalog.category.contains("Gemini") || catalog.category.contains("Custom") || catalog.category.contains("Mix") || catalog.id.hasPrefix("gemini.") || catalog.id.hasPrefix("mixer.")
        case "Trending & Latest", "Top Rated & IMDb", "Networks & Studios", "Curated & Cult", "Cinema Decades":
            return catalog.category == filter
        default:
            return true
        }
    }

    private func catalogDisplayName(_ catalog: LiveCatalog) -> String {
        return catalog.name
    }

    private func catalogEyebrow(_ catalog: LiveCatalog) -> String? {
        if let badge = catalog.sourceBadge, !badge.isEmpty { return badge }
        if catalog.isAutoPersonalized { return "SOMNIUS DNA" }
        if catalog.isUserCustom { return "MY CATALOG" }
        switch catalog.category {
        case "Networks & Studios": return "STUDIO VAULT"
        case "Top Rated & IMDb": return "CANON"
        case "Curated & Cult": return "CURATED"
        case "Cinema Decades": return "ERA ARCHIVE"
        default: return nil
        }
    }

    private func catalogAccentColor(_ catalog: LiveCatalog) -> Color {
        if let hex = catalog.accentHex?.uppercased() {
            switch hex {
            case "#9EC2A8": return SoftTone.sage.color
            case "#DEC7A4": return SoftTone.sand.color
            case "#C5B4D4": return SoftTone.lavender.color
            case "#A8C3D6": return SoftTone.mist.color
            case "#D9A7AE": return SoftTone.rose.color
            default: break
            }
        }
        if catalog.isAutoPersonalized { return SoftTone.sage.color }
        if catalog.isUserCustom { return SoftTone.lavender.color }
        switch catalog.category {
        case "Trending & Latest": return SoftTone.mist.color
        case "Top Rated & IMDb": return SoftTone.sand.color
        case "Networks & Studios": return SoftTone.lavender.color
        case "Curated & Cult": return SoftTone.rose.color
        case "Cinema Decades": return SoftTone.sand.color
        default: return SoftTone.mist.color
        }
    }
}

// MARK: - Content Section Row (Vivid Editorial Cinema Shelf)
struct ContentSection: View {
    let title: String
    var subtitle: String? = nil
    var eyebrowBadge: String? = nil
    var accentColor: Color = SoftTone.mist.color
    var isLiveAuto: Bool = false
    var isRefreshingAuto: Bool = false
    let items: [MediaItem]
    var onShuffleAuto: (() -> Void)? = nil
    var onSeeAll: (() -> Void)? = nil
    var onSelect: (MediaItem) -> Void

    @State private var scrollIndex: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    // Subtle vertical vivid accent bar
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accentColor, accentColor.opacity(0.25)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: isLiveAuto ? 3.5 : 2.5, height: subtitle != nil ? 38 : 24)

                    VStack(alignment: .leading, spacing: 3) {
                        if let badge = eyebrowBadge {
                            HStack(spacing: 6) {
                                if isLiveAuto {
                                    Circle()
                                        .fill(accentColor)
                                        .frame(width: 5.5, height: 5.5)
                                        .shadow(color: accentColor.opacity(0.8), radius: 4)
                                }
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .tracking(1.3)
                                    .foregroundColor(accentColor.opacity(0.95))
                            }
                        }

                        Button(action: {
                            onSeeAll?()
                        }) {
                            HStack(spacing: 8) {
                                Text(title)
                                    .font(isLiveAuto ? .custom("Baskerville-Bold", size: 22) : .title3.weight(.bold))
                                    .foregroundColor(.white)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white.opacity(0.45))
                            }
                        }
                        .buttonStyle(.plain)

                        if let subtitle = subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundColor(.white.opacity(0.52))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                if let onShuffle = onShuffleAuto {
                    Button(action: onShuffle) {
                        HStack(spacing: 5) {
                            if isRefreshingAuto {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text("Refresh Mix")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(accentColor)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(accentColor.opacity(0.13))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(accentColor.opacity(0.3), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshingAuto)
                    .help("Generate a fresh personalized rotation online")
                }

                if let onSeeAll = onSeeAll {
                    Button(action: onSeeAll) {
                        HStack(spacing: 4) {
                            Text("See All (\(items.count))")
                                .font(.system(size: 12, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }

                // Left (≤) and Right (≥) Navigation Buttons
                if items.count > 4 {
                    HStack(spacing: 6) {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                scrollIndex = max(0, scrollIndex - 4)
                            }
                        }) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(scrollIndex > 0 ? .white : .white.opacity(0.25))
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(scrollIndex > 0 ? 0.08 : 0.03))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(scrollIndex > 0 ? 0.14 : 0.05), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(scrollIndex <= 0)

                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                scrollIndex = min(max(0, items.count - 1), scrollIndex + 4)
                            }
                        }) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(scrollIndex < items.count - 4 ? .white : .white.opacity(0.25))
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(scrollIndex < items.count - 4 ? 0.08 : 0.03))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(scrollIndex < items.count - 4 ? 0.14 : 0.05), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(scrollIndex >= items.count - 4)
                    }
                }
            }
            .padding(.horizontal, 28)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 20) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            MoviePosterCard(item: item) {
                                onSelect(item)
                            }
                            .id(index)
                        }
                    }
                    .padding(.horizontal, 28)
                }
                .onChange(of: scrollIndex) { newIdx in
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(newIdx, anchor: .leading)
                    }
                }
            }
        }
    }
}

// MARK: - Movie Poster Card (Apple TV+ / macOS Native Style - 75% Larger)
struct MoviePosterCard: View {
    let item: MediaItem
    var posterWidth: CGFloat = 216
    var posterHeight: CGFloat = 324
    var onSelect: (() -> Void)? = nil
    @State private var isHovered: Bool = false
    @State private var cardGlobalFrame: CGRect = .zero
    @ObservedObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var letterboxdEngine = LetterboxdImportEngine.shared
    @ObservedObject private var hoverCoordinator = PosterHoverCoordinator.shared

    var body: some View {
        let lbEntry = (item.type == .movie) ? letterboxdEngine.letterboxdEntry(for: item) : nil
        let isMovieWatched = (item.type == .movie && (watchlistManager.isMovieWatched(item) || lbEntry != nil))
        let isSeriesWatched = (item.type == .series && watchlistManager.watchedCount(showID: item.id) > 0)
        let isWatched = isMovieWatched || isSeriesWatched
        let isWatchlisted = watchlistManager.isWatchlisted(id: item.id) || (item.type == .movie && !isWatched && letterboxdEngine.isWatchlistedOnLetterboxd(item))
        let isEffectivelyHovered = isHovered || (hoverCoordinator.activeHoveredID == item.id)

        Button(action: {
            hoverCoordinator.triggerSelect(id: item.id, action: onSelect)
        }) {
            ZStack(alignment: .bottomLeading) {
                // Exact editorial 35mm film poster treatment:
                // At rest: grayscale(0.45) + crisp contrast(1.10) + warm candlelight (#F2B34B) overlay glaze + 35mm fine grain (never muddy/dark!)
                // On hover: grayscale melts smoothly to 0.0, image blooms 1.035 inside its frame with radiant specular highlight
                UniversalPosterImage(item: item, maxPixel: 700)
                    .frame(width: posterWidth, height: posterHeight)
                    .scaleEffect(isEffectivelyHovered ? 1.035 : 1.0)
                    .grayscale(isEffectivelyHovered ? 0.0 : 0.45)
                    .contrast(isEffectivelyHovered ? 1.05 : 1.10)
                    .saturation(isEffectivelyHovered ? 1.08 : 0.96)
                    .brightness(isEffectivelyHovered ? 0.035 : 0.0)

                // Warm Candlelight (#F2B34B) overlay glaze — creates the warm silver-halide film tone instead of cold grey
                CinematicFilmTone.candle
                    .blendMode(.overlay)
                    .opacity(isEffectivelyHovered ? 0.025 : 0.11)
                    .allowsHitTesting(false)

                // Ultra-fine 35mm celluloid film grain texture (blended seamlessly via overlay)
                FilmGrainOverlay(opacity: isEffectivelyHovered ? 0.05 : 0.16)

                // Radiant hover specular sheen across top-left glass edge
                LinearGradient(
                    colors: [
                        CinematicFilmTone.bone.opacity(0.16),
                        CinematicFilmTone.candle.opacity(0.05),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .center
                )
                .blendMode(.screen)
                .opacity(isEffectivelyHovered ? 1.0 : 0.0)
                .allowsHitTesting(false)

                // Bottom Leading Indicators: Pastel Green for Watched + Letterboxd ★/♥ pill, Pastel Yellow for Watchlisted
                HStack(spacing: 6) {
                    if isWatched {
                        if let entry = lbEntry, (entry.rating != nil || entry.isLiked) {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.55))
                                if let r = entry.rating, r > 0 {
                                    Text(String(format: r.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f★" : "%.1f★", r))
                                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                                        .foregroundColor(Color(red: 0.96, green: 0.84, blue: 0.44))
                                }
                                if entry.isLiked {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.35))
                                }
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 4.5)
                            .background(Color.black.opacity(0.82))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color(red: 0.45, green: 0.85, blue: 0.55).opacity(0.45), lineWidth: 0.8))
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.55))
                                .padding(6)
                                .background(Color.black.opacity(0.8))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color(red: 0.45, green: 0.85, blue: 0.55).opacity(0.4), lineWidth: 0.8))
                        }
                    }

                    if isWatchlisted {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(red: 0.96, green: 0.84, blue: 0.44))
                            .padding(6)
                            .background(Color.black.opacity(0.8))
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color(red: 0.96, green: 0.84, blue: 0.44).opacity(0.4), lineWidth: 0.8))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(width: posterWidth, height: posterHeight)
            .compositingGroup()
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isEffectivelyHovered ? CinematicFilmTone.bone.opacity(0.62) : CinematicFilmTone.rule,
                        lineWidth: isEffectivelyHovered ? 1.35 : 0.9
                    )
            )
            .offset(y: isEffectivelyHovered ? -4 : 0)
            .shadow(
                color: isEffectivelyHovered ? CinematicFilmTone.bone.opacity(0.28) : Color.black.opacity(0.35),
                radius: isEffectivelyHovered ? 16 : 6,
                x: 0,
                y: isEffectivelyHovered ? 7 : 2
            )
            .help(item.title)
        }
        .buttonStyle(.plain)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        cardGlobalFrame = geo.frame(in: .global)
                    }
                    .onChange(of: geo.frame(in: .global)) { newFrame in
                        cardGlobalFrame = newFrame
                        if hoverCoordinator.activeHoveredID == item.id || isHovered {
                            hoverCoordinator.activePosterWindowFrame = newFrame
                        }
                    }
                    .onChange(of: hoverCoordinator.activeHoveredID) { activeID in
                        if activeID == item.id {
                            hoverCoordinator.activePosterWindowFrame = geo.frame(in: .global)
                        }
                    }
                    .onChange(of: isHovered) { hovered in
                        if hovered {
                            hoverCoordinator.activePosterWindowFrame = geo.frame(in: .global)
                        }
                    }
            }
        )
        .animation(.easeOut(duration: 0.36), value: isEffectivelyHovered)
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                hoverCoordinator.cursorEntered(item: item, frame: cardGlobalFrame, onSelect: onSelect)
            } else {
                hoverCoordinator.cursorExited(id: item.id)
            }
        }
    }
}

// MARK: - RealDebrid User Banner
struct RealDebridUserBanner: View {
    let user: RealDebridUser
    var onProfileTap: () -> Void

    var body: some View {
        HStack {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.green)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Debrid Cloud: \(user.username)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)

                    Text("Status: \(user.type.capitalized) • Points: \(user.points)")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(.white.opacity(0.5))
                }
            }

            Spacer()

            Button(action: onProfileTap) {
                Text("Manage Cloud")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Continue Watching Card (2-Click Fixed-Spot X Removal + Stacked Watchlist Button)
struct ContinueWatchingCard: View {
    let item: WatchHistoryItem
    var onTap: () -> Void
    @State private var isHovered: Bool = false
    @State private var isRemoveArmed: Bool = false
    @ObservedObject private var watchlistManager = WatchlistManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                // Main Playable Artwork Card
                Button(action: {
                    if isRemoveArmed {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isRemoveArmed = false
                        }
                    } else {
                        onTap()
                    }
                }) {
                    ZStack(alignment: .bottomLeading) {
                        CachedImage(url: item.mediaItem.backdropUrl ?? item.mediaItem.posterUrl, maxPixel: 640)
                            .frame(width: 288, height: 162)
                            .scaleEffect(isHovered ? 1.03 : 1.0)
                            .grayscale(isHovered ? 0.0 : 0.45)
                            .contrast(isHovered ? 1.04 : 1.10)
                            .saturation(isHovered ? 1.06 : 0.96)
                            .brightness(isHovered ? 0.03 : 0.0)
                            .overlay(
                                CinematicFilmTone.candle
                                    .blendMode(.overlay)
                                    .opacity(isHovered ? 0.02 : 0.10)
                            )
                            .overlay(FilmGrainOverlay(opacity: isHovered ? 0.04 : 0.14))
                            .compositingGroup()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .animation(.easeOut(duration: 0.36), value: isHovered)

                        // Overlay Horizontal Logo Art if available
                        if let logo = item.mediaItem.initialLogoURL {
                            CachedImage(url: logo, maxPixel: 400, contentMode: .fit, transparentBackground: true)
                                .frame(maxWidth: 160, maxHeight: 44, alignment: .bottomLeading)
                                .shadow(color: .black.opacity(0.85), radius: 6, x: 0, y: 2)
                                .padding(12)
                                .padding(.bottom, 6)
                        }

                        // Center translucent play button only on hover (hidden while X is armed)
                        if isHovered && !isRemoveArmed {
                            Circle()
                                .fill(Color.black.opacity(0.65))
                                .frame(width: 44, height: 44)
                                .overlay(
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(.white)
                                        .offset(x: 1.5)
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                                .transition(.opacity)
                        }

                        // Bottom progress bar
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(Color.black.opacity(0.6))
                                    .frame(height: 3.5)
                                Rectangle()
                                    .fill(Color(red: 0.92, green: 0.22, blue: 0.22))
                                    .frame(width: geo.size.width * CGFloat(item.progressFraction), height: 3.5)
                            }
                        }
                        .frame(height: 3.5)
                    }
                    .frame(width: 288, height: 162)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Top-Right Action Stack:
                // 1st click on X -> arms removal (X stays in EXACT same spot!) and reveals Bookmark button directly underneath it
                // 2nd click on X -> removes item from Continue Watching immediately
                VStack(alignment: .trailing, spacing: 6) {
                    Button(action: {
                        if isRemoveArmed {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                isRemoveArmed = false
                                watchlistManager.removeHistory(id: item.mediaItem.id)
                            }
                        } else {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                                isRemoveArmed = true
                            }
                        }
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(
                                isRemoveArmed
                                    ? Color(red: 0.88, green: 0.20, blue: 0.24).opacity(0.95)
                                    : Color.black.opacity(0.75)
                            )
                            .clipShape(Circle())
                            .overlay(
                                Circle().stroke(
                                    isRemoveArmed ? Color.white.opacity(0.65) : Color.white.opacity(0.20),
                                    lineWidth: isRemoveArmed ? 1.1 : 0.8
                                )
                            )
                            .shadow(
                                color: isRemoveArmed ? Color(red: 0.90, green: 0.20, blue: 0.24).opacity(0.55) : .clear,
                                radius: isRemoveArmed ? 8 : 0
                            )
                    }
                    .buttonStyle(.plain)
                    .help(isRemoveArmed ? "Click again to remove from Continue Watching" : "Remove or save to Watchlist")

                    // Second Button Appears Directly Underneath X
                    if isRemoveArmed {
                        let isSaved = watchlistManager.isWatchlisted(id: item.mediaItem.id)
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                watchlistManager.toggleWatchlist(item.mediaItem)
                                isRemoveArmed = false
                            }
                        }) {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(isSaved ? SoftTone.sand.color : .white)
                                .frame(width: 26, height: 26)
                                .background(Color.black.opacity(0.84))
                                .clipShape(Circle())
                                .overlay(
                                    Circle().stroke(
                                        isSaved ? SoftTone.sand.color.opacity(0.65) : Color.white.opacity(0.25),
                                        lineWidth: 0.9
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(isSaved ? "Remove from Watchlist" : "Add to Watchlist")
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(8)
            }
            .frame(width: 288, height: 162)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isHovered ? Color.white.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1.2)
            )
            .shadow(
                color: Color.white.opacity(isHovered ? 0.38 : 0.0),
                radius: isHovered ? 16 : 0,
                x: 0,
                y: isHovered ? 5 : 0
            )
            .offset(y: isHovered ? -3 : 0)

            // Clean Typography: NO BOX around the text
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.mediaItem.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(isHovered ? .white : .white.opacity(0.92))
                        .lineLimit(1)

                    if item.mediaItem.type == .series, let s = item.seasonNumber, let e = item.episodeNumber {
                        HStack(spacing: 6) {
                            Text("S\(s):E\(e)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))

                            let isLinear = watchlistManager.isLinearWatchingRun(showID: item.mediaItem.id, currentSeason: s, currentEpisode: e)
                            if isLinear {
                                let pct = watchlistManager.showProgressPercent(showID: item.mediaItem.id, currentSeason: s, currentEpisode: e)
                                HStack(spacing: 3) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.55))
                                    Text("\(pct)%")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.55))
                                }
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Capsule())
                            }
                        }
                    } else {
                        Text("Movie")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 288)
        .animation(.easeInOut(duration: 0.22), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
            if !hovering && isRemoveArmed {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isRemoveArmed = false
                }
            }
        }
    }
}

// MARK: - Best Match Spotlight Card
struct BestMatchSpotlightCard: View {
    let item: MediaItem
    var onPlayTap: () -> Void

    var body: some View {
        HStack(spacing: 20) {
            UniversalPosterImage(item: item, maxPixel: 400)
                .frame(width: 120, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("TOP MATCH")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.18))
                        .foregroundColor(.white)
                        .cornerRadius(4)

                    Text(item.type == .series ? "Series" : "Movie")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.5))
                }

                Text(item.title)
                    .font(.title2.weight(.bold))
                    .foregroundColor(.white)

                if let desc = item.description {
                    Text(desc)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.white.opacity(0.7))
                        .lineSpacing(3)
                        .lineLimit(3)
                }

                Button(action: onPlayTap) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("Watch Now")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Color.white)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            Spacer()
        }
        .padding(18)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}
